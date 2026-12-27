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
    var totalPhotoCount = 0
    var totalStagedTrashCount = 0
    var totalDeletedPhotos = 0
    var totalBytesFreed: Int64 = 0
    var lastErrorMessage: String?

    let progressStore: ReviewProgressStore
    let imageLoader: PhotoImageLoader

    private var datedFetchResult: PHFetchResult<PHAsset>?
    private var undatedFetchResult: PHFetchResult<PHAsset>?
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
            undatedCover: PHAsset?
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
            coverAssets.reserveCapacity(indexResult.slices.count + 1)
            for slice in indexResult.slices {
                let asset = datedResult.object(at: slice.range.lowerBound)
                coverAssets[asset.localIdentifier] = asset
            }

            let undatedCover = undatedResult.count > 0 ? undatedResult.object(at: 0) : nil
            if let undatedCover {
                coverAssets[undatedCover.localIdentifier] = undatedCover
            }

            return (datedResult, undatedResult, indexResult.slices, coverAssets, undatedCover)
        }.value

        datedFetchResult = indexedData.datedResult
        undatedFetchResult = indexedData.undatedResult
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

        monthBuckets = buckets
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

    func saveSession(_ engine: SwipeSessionEngine) {
        progressStore.update(yearMonth: engine.yearMonth, decisions: engine.decisions)
        updateBucketProgress(for: engine.yearMonth)
        syncTotalsFromStore()
    }

    func rescueFromTrash(assetID: String) {
        progressStore.rescueFromTrash(assetID: assetID)
        refreshBucketCountsFromStore()
        syncTotalsFromStore()
    }

    func keepAllStagedTrash(for yearMonth: YearMonth? = nil) {
        if let yearMonth {
            var decisions = progressStore.decisions(for: yearMonth)
            for (id, decision) in decisions where decision == .trash {
                decisions[id] = .keep
            }
            progressStore.update(yearMonth: yearMonth, decisions: decisions)
        } else {
            for bucket in monthBuckets where bucket.trashedCount > 0 {
                var decisions = progressStore.decisions(for: bucket.yearMonth)
                for (id, decision) in decisions where decision == .trash {
                    decisions[id] = .keep
                }
                progressStore.update(yearMonth: bucket.yearMonth, decisions: decisions)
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
                let resources = PHAssetResource.assetResources(for: asset)
                if let primary = resources.first(where: { $0.type == .photo || $0.type == .fullSizePhoto }) ?? resources.first,
                   let fileSize = primary.value(forKey: "fileSize") as? Int64 {
                    totalBytes += fileSize
                }
            }
            return totalBytes
        }.value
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
    }

    private func syncTotalsFromStore() {
        totalStagedTrashCount = progressStore.totalStagedTrashCount
        totalDeletedPhotos = progressStore.state.totalDeletedPhotos
        totalBytesFreed = progressStore.state.totalBytesFreed
    }
}
