import Foundation
import Observation
import Photos

/// Coordinates PhotoKit permissions, O(K log N) month indexing, session loading, and batched deletion.
@MainActor
@Observable
final class PhotoLibraryService: NSObject, PHPhotoLibraryChangeObserver {
    var authorizationStatus: PHAuthorizationStatus
    var isIndexing = false
    var monthBuckets: [MonthBucket] = []
    var smartBuckets: [SmartBucket] = []
    var totalPhotoCount = 0
    var totalStagedTrashCount = 0
    var totalDeletedPhotos = 0
    var totalBytesFreed: Int64 = 0
    var lastErrorMessage: String?

    let progressStore: ReviewProgressStore
    let imageLoader: PhotoImageLoader

    private var datedFetchResult: PHFetchResult<PHAsset>?
    private var undatedFetchResult: PHFetchResult<PHAsset>?
    private var videosFetchResult: PHFetchResult<PHAsset>?
    private var screenshotsFetchResult: PHFetchResult<PHAsset>?
    private var largePhotosAssets: [PHAsset] = []
    private var albumFetchResults: [String: PHFetchResult<PHAsset>] = [:]
    private var assetsByIDCache: [String: PHAsset] = [:]
    private var isRegisteredObserver = false

    init(
        progressStore: ReviewProgressStore = ReviewProgressStore(),
        imageLoader: PhotoImageLoader? = nil
    ) {
        self.progressStore = progressStore
        self.imageLoader = imageLoader ?? PhotoImageLoader()
        self.authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        self.totalStagedTrashCount = progressStore.totalStagedTrashCount
        self.totalDeletedPhotos = progressStore.state.totalDeletedPhotos
        self.totalBytesFreed = progressStore.state.totalBytesFreed
        super.init()
        registerObserverIfAuthorized()
    }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    func refreshAuthorizationStatus() {
        authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        registerObserverIfAuthorized()
    }

    func requestAuthorization() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authorizationStatus = status
        registerObserverIfAuthorized()
        if isAuthorized {
            await loadLibrary()
        }
    }

    func loadLibrary() async {
        guard isAuthorized else { return }
        isIndexing = true
        lastErrorMessage = nil

        let indexedData = await Task.detached(priority: .userInitiated) { () -> (
            datedResult: PHFetchResult<PHAsset>,
            undatedResult: PHFetchResult<PHAsset>,
            slices: [IndexedMonthSlice],
            coverAssets: [String: PHAsset],
            undatedCover: PHAsset?,
            videosResult: PHFetchResult<PHAsset>,
            screenshotsResult: PHFetchResult<PHAsset>,
            largePhotos: [PHAsset],
            albumEntries: [(id: String, title: String, result: PHFetchResult<PHAsset>)]
        ) in
            let datedOptions = PHFetchOptions()
            datedOptions.predicate = NSPredicate(format: "creationDate != nil")
            datedOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let datedResult = PHAsset.fetchAssets(with: .image, options: datedOptions)

            let undatedOptions = PHFetchOptions()
            undatedOptions.predicate = NSPredicate(format: "creationDate == nil")
            let undatedResult = PHAsset.fetchAssets(with: .image, options: undatedOptions)

            let indexResult = MonthBucketIndexer.indexDescending(
                count: datedResult.count,
                dateAt: { idx in
                    datedResult.object(at: idx).creationDate ?? .distantPast
                },
                idAt: { idx in
                    datedResult.object(at: idx).localIdentifier
                },
                calendar: .current
            )

            var coverAssets: [String: PHAsset] = [:]
            coverAssets.reserveCapacity(indexResult.slices.count + 16)
            for slice in indexResult.slices {
                let asset = datedResult.object(at: slice.range.lowerBound)
                coverAssets[asset.localIdentifier] = asset
            }

            let undatedCover = undatedResult.count > 0 ? undatedResult.object(at: 0) : nil
            if let undatedCover {
                coverAssets[undatedCover.localIdentifier] = undatedCover
            }

            // Smart Buckets: Videos, Screenshots, Large Photos, and User/App Albums (e.g., WhatsApp)
            let videoOptions = PHFetchOptions()
            videoOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let videosResult = PHAsset.fetchAssets(with: .video, options: videoOptions)
            if videosResult.count > 0 {
                let cover = videosResult.object(at: 0)
                coverAssets[cover.localIdentifier] = cover
            }

            let screenshotOptions = PHFetchOptions()
            screenshotOptions.predicate = NSPredicate(
                format: "(mediaSubtype & %d) != 0",
                PHAssetMediaSubtype.photoScreenshot.rawValue
            )
            screenshotOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let screenshotsResult = PHAsset.fetchAssets(with: .image, options: screenshotOptions)
            if screenshotsResult.count > 0 {
                let cover = screenshotsResult.object(at: 0)
                coverAssets[cover.localIdentifier] = cover
            }

            let scanLimit = min(datedResult.count, 500)
            var highRes: [PHAsset] = []
            for idx in 0..<scanLimit {
                let asset = datedResult.object(at: idx)
                if asset.pixelWidth * asset.pixelHeight >= 12_000_000 {
                    highRes.append(asset)
                }
            }
            highRes.sort { lhs, rhs in
                (lhs.pixelWidth * lhs.pixelHeight) > (rhs.pixelWidth * rhs.pixelHeight)
            }
            let largePhotos = Array(highRes.prefix(200))
            if let largeCover = largePhotos.first {
                coverAssets[largeCover.localIdentifier] = largeCover
            }

            let albumCollections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
            var collectedAlbums: [(id: String, title: String, result: PHFetchResult<PHAsset>)] = []
            let albumAssetOptions = PHFetchOptions()
            albumAssetOptions.predicate = NSPredicate(
                format: "mediaType == %d || mediaType == %d",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )
            albumAssetOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

            albumCollections.enumerateObjects { collection, _, _ in
                let result = PHAsset.fetchAssets(in: collection, options: albumAssetOptions)
                guard result.count > 0 else { return }
                let title = collection.localizedTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Album"
                collectedAlbums.append((id: collection.localIdentifier, title: title, result: result))
            }

            collectedAlbums.sort { lhs, rhs in
                let lhsWhatsApp = lhs.title.localizedCaseInsensitiveContains("whatsapp")
                let rhsWhatsApp = rhs.title.localizedCaseInsensitiveContains("whatsapp")
                if lhsWhatsApp != rhsWhatsApp {
                    return lhsWhatsApp
                }
                return lhs.result.count > rhs.result.count
            }
            let topAlbums = Array(collectedAlbums.prefix(6))
            for album in topAlbums {
                let cover = album.result.object(at: 0)
                coverAssets[cover.localIdentifier] = cover
            }

            return (
                datedResult,
                undatedResult,
                indexResult.slices,
                coverAssets,
                undatedCover,
                videosResult,
                screenshotsResult,
                largePhotos,
                topAlbums
            )
        }.value

        datedFetchResult = indexedData.datedResult
        undatedFetchResult = indexedData.undatedResult
        videosFetchResult = indexedData.videosResult
        screenshotsFetchResult = indexedData.screenshotsResult
        largePhotosAssets = indexedData.largePhotos
        albumFetchResults = Dictionary(
            uniqueKeysWithValues: indexedData.albumEntries.map { ($0.id, $0.result) }
        )

        for (id, asset) in indexedData.coverAssets {
            assetsByIDCache[id] = asset
        }

        var buckets: [MonthBucket] = indexedData.slices.map { slice in
            MonthBucket(
                yearMonth: slice.yearMonth,
                assetCount: slice.count,
                range: slice.range,
                coverAssetID: slice.coverAssetID,
                keptCount: progressStore.keptCount(for: slice.yearMonth),
                trashedCount: progressStore.stagedTrashCount(for: slice.yearMonth)
            )
        }

        if let undatedCover = indexedData.undatedCover {
            buckets.append(
                MonthBucket(
                    yearMonth: .undated,
                    assetCount: indexedData.undatedResult.count,
                    range: nil,
                    coverAssetID: undatedCover.localIdentifier,
                    keptCount: progressStore.keptCount(for: .undated),
                    trashedCount: progressStore.stagedTrashCount(for: .undated)
                )
            )
        }

        var smart: [SmartBucket] = []
        if indexedData.videosResult.count > 0 {
            let kind = SmartBucketKind.videos
            smart.append(
                SmartBucket(
                    kind: kind,
                    assetCount: indexedData.videosResult.count,
                    coverAssetID: indexedData.videosResult.object(at: 0).localIdentifier,
                    keptCount: progressStore.keptCount(forKey: kind.storageKey),
                    trashedCount: progressStore.stagedTrashCount(forKey: kind.storageKey)
                )
            )
        }
        if indexedData.screenshotsResult.count > 0 {
            let kind = SmartBucketKind.screenshots
            smart.append(
                SmartBucket(
                    kind: kind,
                    assetCount: indexedData.screenshotsResult.count,
                    coverAssetID: indexedData.screenshotsResult.object(at: 0).localIdentifier,
                    keptCount: progressStore.keptCount(forKey: kind.storageKey),
                    trashedCount: progressStore.stagedTrashCount(forKey: kind.storageKey)
                )
            )
        }
        if let largeCover = indexedData.largePhotos.first {
            let kind = SmartBucketKind.largePhotos
            smart.append(
                SmartBucket(
                    kind: kind,
                    assetCount: indexedData.largePhotos.count,
                    coverAssetID: largeCover.localIdentifier,
                    keptCount: progressStore.keptCount(forKey: kind.storageKey),
                    trashedCount: progressStore.stagedTrashCount(forKey: kind.storageKey)
                )
            )
        }
        for album in indexedData.albumEntries {
            let kind = SmartBucketKind.album(id: album.id, title: album.title)
            smart.append(
                SmartBucket(
                    kind: kind,
                    assetCount: album.result.count,
                    coverAssetID: album.result.object(at: 0).localIdentifier,
                    keptCount: progressStore.keptCount(forKey: kind.storageKey),
                    trashedCount: progressStore.stagedTrashCount(forKey: kind.storageKey)
                )
            )
        }

        monthBuckets = buckets
        smartBuckets = smart
        totalPhotoCount = indexedData.datedResult.count + indexedData.undatedResult.count
        syncTotalsFromStore()
        isIndexing = false
    }

    func asset(forID id: String) -> PHAsset? {
        if let cached = assetsByIDCache[id] {
            return cached
        }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let asset = fetched.firstObject else { return nil }
        assetsByIDCache[id] = asset
        return asset
    }

    func assets(forIDs ids: [String]) -> [PHAsset] {
        guard !ids.isEmpty else { return [] }
        let missingIDs = ids.filter { assetsByIDCache[$0] == nil }
        if !missingIDs.isEmpty {
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: missingIDs, options: nil)
            fetched.enumerateObjects { asset, _, _ in
                self.assetsByIDCache[asset.localIdentifier] = asset
            }
        }
        return ids.compactMap { assetsByIDCache[$0] }
    }

    func recentAssets(limit: Int = 250) -> [(asset: PHAsset, yearMonth: YearMonth)] {
        guard limit > 0 else { return [] }
        var items: [(asset: PHAsset, yearMonth: YearMonth)] = []
        let calendar = Calendar.current

        if let datedFetchResult {
            let count = min(limit, datedFetchResult.count)
            items.reserveCapacity(count)
            for idx in 0..<count {
                let asset = datedFetchResult.object(at: idx)
                assetsByIDCache[asset.localIdentifier] = asset
                let yearMonth: YearMonth
                if let date = asset.creationDate {
                    let comps = calendar.dateComponents([.year, .month], from: date)
                    yearMonth = YearMonth(year: comps.year ?? 0, month: comps.month ?? 0)
                } else {
                    yearMonth = .undated
                }
                items.append((asset, yearMonth))
            }
        }

        if items.count < limit, let undatedFetchResult {
            let remaining = min(limit - items.count, undatedFetchResult.count)
            for idx in 0..<remaining {
                let asset = undatedFetchResult.object(at: idx)
                assetsByIDCache[asset.localIdentifier] = asset
                items.append((asset, .undated))
            }
        }

        return items
    }

    func assets(for bucket: MonthBucket) -> [PHAsset] {
        var result: [PHAsset] = []
        if bucket.yearMonth.isUndated, let undatedFetchResult {
            result.reserveCapacity(undatedFetchResult.count)
            for idx in 0..<undatedFetchResult.count {
                let asset = undatedFetchResult.object(at: idx)
                assetsByIDCache[asset.localIdentifier] = asset
                result.append(asset)
            }
        } else if let range = bucket.range, let datedFetchResult {
            let clampedUpper = min(range.upperBound, datedFetchResult.count)
            let clampedLower = min(range.lowerBound, clampedUpper)
            if clampedLower < clampedUpper {
                let indexSet = IndexSet(integersIn: clampedLower..<clampedUpper)
                result = datedFetchResult.objects(at: indexSet)
                for asset in result {
                    assetsByIDCache[asset.localIdentifier] = asset
                }
            }
        }
        return result
    }

    func applyBatchDecisions(_ decisionsByMonth: [YearMonth: [String: SwipeDecision]]) {
        guard !decisionsByMonth.isEmpty else { return }
        for (yearMonth, newDecisions) in decisionsByMonth {
            var merged = progressStore.decisions(for: yearMonth)
            for (assetID, decision) in newDecisions {
                merged[assetID] = decision
            }
            progressStore.update(yearMonth: yearMonth, decisions: merged)
            updateBucketProgress(for: yearMonth)
        }
        syncTotalsFromStore()
    }

    func loadSession(
        for bucket: MonthBucket,
        sortOrder: MonthSortOrder = .newestFirst
    ) -> (engine: SwipeSessionEngine, canonicalNewestFirstIDs: [String], assetsByID: [String: PHAsset]) {
        var canonicalAssets: [PHAsset] = []

        if bucket.yearMonth.isUndated, let undatedFetchResult {
            canonicalAssets.reserveCapacity(undatedFetchResult.count)
            for idx in 0..<undatedFetchResult.count {
                canonicalAssets.append(undatedFetchResult.object(at: idx))
            }
        } else if let range = bucket.range, let datedFetchResult {
            let clampedUpper = min(range.upperBound, datedFetchResult.count)
            let clampedLower = min(range.lowerBound, clampedUpper)
            if clampedLower < clampedUpper {
                let indexSet = IndexSet(integersIn: clampedLower..<clampedUpper)
                canonicalAssets = datedFetchResult.objects(at: indexSet)
            }
        }

        var localMap: [String: PHAsset] = [:]
        localMap.reserveCapacity(canonicalAssets.count)
        for asset in canonicalAssets {
            localMap[asset.localIdentifier] = asset
            assetsByIDCache[asset.localIdentifier] = asset
        }

        let canonicalIDs = canonicalAssets.map(\.localIdentifier)
        progressStore.reconcile(yearMonth: bucket.yearMonth, validAssetIDs: Set(canonicalIDs))
        let existingDecisions = progressStore.decisions(for: bucket.yearMonth)

        let orderedIDs: [String] = sortOrder == .newestFirst ? canonicalIDs : canonicalIDs.reversed()
        let engine = SwipeSessionEngine(
            yearMonth: bucket.yearMonth,
            assetIDs: orderedIDs,
            existingDecisions: existingDecisions
        )

        updateBucketProgress(for: bucket.yearMonth)
        return (engine, canonicalIDs, localMap)
    }

    func saveSession(_ engine: SwipeSessionEngine, bucketKey: String? = nil) {
        let key = bucketKey ?? engine.yearMonth.storageKey
        progressStore.update(key: key, decisions: engine.decisions)
        refreshBucketCountsFromStore()
        syncTotalsFromStore()
    }

    func loadSmartSession(
        for bucket: SmartBucket,
        sortLargestFirst: Bool
    ) async -> (
        engine: SwipeSessionEngine,
        canonicalNewestFirstIDs: [String],
        largestFirstIDs: [String],
        assetsByID: [String: PHAsset],
        fileSizesByID: [String: Int64]
    ) {
        var canonicalAssets: [PHAsset] = []
        let fetchResult: PHFetchResult<PHAsset>?
        switch bucket.kind {
        case .videos:
            fetchResult = videosFetchResult
        case .screenshots:
            fetchResult = screenshotsFetchResult
        case .largePhotos:
            fetchResult = nil
            canonicalAssets = largePhotosAssets
        case .album(let id, _):
            fetchResult = albumFetchResults[id]
        }

        if let fetchResult {
            let cap = min(fetchResult.count, 400)
            canonicalAssets.reserveCapacity(cap)
            for idx in 0..<cap {
                canonicalAssets.append(fetchResult.object(at: idx))
            }
        }

        var localMap: [String: PHAsset] = [:]
        localMap.reserveCapacity(canonicalAssets.count)
        for asset in canonicalAssets {
            localMap[asset.localIdentifier] = asset
            assetsByIDCache[asset.localIdentifier] = asset
        }

        let canonicalNewestFirstIDs = canonicalAssets.map(\.localIdentifier)
        let shouldMeasureSizes = bucket.kind == .videos || bucket.kind == .largePhotos
        let assetIDsToMeasure = Array(canonicalNewestFirstIDs.prefix(250))

        let sizeSummary = await Task.detached(priority: .userInitiated) { () -> (sizes: [String: Int64], entries: [SizedAssetEntry]) in
            var sizes: [String: Int64] = [:]
            var entries: [SizedAssetEntry] = []
            guard shouldMeasureSizes, !assetIDsToMeasure.isEmpty else {
                return (sizes, entries)
            }
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: assetIDsToMeasure, options: nil)
            fetched.enumerateObjects { asset, _, _ in
                let bytes = Self.primaryFileSize(for: asset)
                sizes[asset.localIdentifier] = bytes
                entries.append(
                    SizedAssetEntry(
                        assetID: asset.localIdentifier,
                        byteSize: bytes,
                        pixelArea: asset.pixelWidth * asset.pixelHeight,
                        creationDate: asset.creationDate
                    )
                )
            }
            return (sizes, entries)
        }.value

        let largestFirstIDs: [String]
        if sizeSummary.entries.isEmpty {
            largestFirstIDs = canonicalNewestFirstIDs
        } else {
            let rankedPrefix = AssetSizeRanking.sortLargestFirst(sizeSummary.entries)
            let rankedSet = Set(rankedPrefix)
            largestFirstIDs = rankedPrefix + canonicalNewestFirstIDs.filter { !rankedSet.contains($0) }
        }

        let key = bucket.kind.storageKey
        progressStore.reconcile(key: key, validAssetIDs: Set(canonicalNewestFirstIDs))
        let existingDecisions = progressStore.decisions(forKey: key)

        let orderedIDs = sortLargestFirst ? largestFirstIDs : canonicalNewestFirstIDs
        let engine = SwipeSessionEngine(
            yearMonth: .undated,
            assetIDs: orderedIDs,
            existingDecisions: existingDecisions
        )

        refreshBucketCountsFromStore()
        return (engine, canonicalNewestFirstIDs, largestFirstIDs, localMap, sizeSummary.sizes)
    }

    func toggleFavorite(for asset: PHAsset) async throws -> Bool {
        let newValue = !asset.isFavorite
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetChangeRequest(for: asset)
            request.isFavorite = newValue
        }
        return newValue
    }

    func rescueFromTrash(assetID: String) {
        progressStore.rescueFromTrash(assetID: assetID)
        refreshBucketCountsFromStore()
        syncTotalsFromStore()
    }

    func keepAllStagedTrash(for yearMonth: YearMonth? = nil, bucketKey: String? = nil) {
        if let bucketKey {
            var decisions = progressStore.decisions(forKey: bucketKey)
            for (id, decision) in decisions where decision == .trash {
                decisions[id] = .keep
            }
            progressStore.update(key: bucketKey, decisions: decisions)
        } else if let yearMonth {
            var decisions = progressStore.decisions(for: yearMonth)
            for (id, decision) in decisions where decision == .trash {
                decisions[id] = .keep
            }
            progressStore.update(yearMonth: yearMonth, decisions: decisions)
        } else {
            for key in Array(progressStore.state.months.keys) {
                var decisions = progressStore.decisions(forKey: key)
                var changed = false
                for (id, decision) in decisions where decision == .trash {
                    decisions[id] = .keep
                    changed = true
                }
                if changed {
                    progressStore.update(key: key, decisions: decisions)
                }
            }
        }
        refreshBucketCountsFromStore()
        syncTotalsFromStore()
    }

    func estimateSize(forIDs ids: [String]) async -> Int64 {
        guard !ids.isEmpty else { return 0 }
        return await Task.detached(priority: .utility) {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
            var totalBytes: Int64 = 0
            fetchResult.enumerateObjects { asset, _, _ in
                totalBytes += Self.primaryFileSize(for: asset)
            }
            return totalBytes
        }.value
    }

    nonisolated private static func primaryFileSize(for asset: PHAsset) -> Int64 {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferredTypes: [PHAssetResourceType] = asset.mediaType == .video
            ? [.video, .fullSizeVideo]
            : [.photo, .fullSizePhoto]
        let primary = resources.first(where: { preferredTypes.contains($0.type) }) ?? resources.first
        return (primary?.value(forKey: "fileSize") as? Int64) ?? 0
    }

    /// Moves all confirmed `assetIDs` to iOS Photos → Recently Deleted in a single batched PhotoKit change request.
    /// Returns `(0, 0)` without throwing if the user taps Cancel on the system confirmation dialog.
    func confirmDelete(assetIDs: [String]) async throws -> (deletedCount: Int, bytesFreed: Int64) {
        guard !assetIDs.isEmpty else { return (0, 0) }
        let estimatedBytes = await estimateSize(forIDs: assetIDs)
        let targetFetch = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
        guard targetFetch.count > 0 else {
            progressStore.recordConfirmedDeletion(assetIDs: Set(assetIDs), bytesFreed: 0)
            refreshBucketCountsFromStore()
            syncTotalsFromStore()
            return (0, 0)
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(targetFetch)
            }
            let deletedCount = targetFetch.count
            progressStore.recordConfirmedDeletion(assetIDs: Set(assetIDs), bytesFreed: estimatedBytes)
            syncTotalsFromStore()
            await loadLibrary()
            return (deletedCount, estimatedBytes)
        } catch let error as PHPhotosError where error.code == .userCancelled {
            return (0, 0)
        } catch let error as NSError where error.domain == PHPhotosError.errorDomain && error.code == 3072 {
            return (0, 0)
        }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            guard self.isAuthorized else { return }
            if let dated = self.datedFetchResult, changeInstance.changeDetails(for: dated) != nil {
                await self.loadLibrary()
                return
            }
            if let undated = self.undatedFetchResult, changeInstance.changeDetails(for: undated) != nil {
                await self.loadLibrary()
                return
            }
            if let videos = self.videosFetchResult, changeInstance.changeDetails(for: videos) != nil {
                await self.loadLibrary()
            }
        }
    }

    private func registerObserverIfAuthorized() {
        guard isAuthorized, !isRegisteredObserver else { return }
        PHPhotoLibrary.shared().register(self)
        isRegisteredObserver = true
    }

    private func updateBucketProgress(for yearMonth: YearMonth) {
        guard let index = monthBuckets.firstIndex(where: { $0.yearMonth == yearMonth }) else { return }
        monthBuckets[index].keptCount = progressStore.keptCount(for: yearMonth)
        monthBuckets[index].trashedCount = progressStore.stagedTrashCount(for: yearMonth)
    }

    private func refreshBucketCountsFromStore() {
        for index in monthBuckets.indices {
            let ym = monthBuckets[index].yearMonth
            monthBuckets[index].keptCount = progressStore.keptCount(for: ym)
            monthBuckets[index].trashedCount = progressStore.stagedTrashCount(for: ym)
        }
        for index in smartBuckets.indices {
            let key = smartBuckets[index].kind.storageKey
            smartBuckets[index].keptCount = progressStore.keptCount(forKey: key)
            smartBuckets[index].trashedCount = progressStore.stagedTrashCount(forKey: key)
        }
    }

    private func syncTotalsFromStore() {
        totalStagedTrashCount = progressStore.totalStagedTrashCount
        totalDeletedPhotos = progressStore.state.totalDeletedPhotos
        totalBytesFreed = progressStore.state.totalBytesFreed
    }
}
