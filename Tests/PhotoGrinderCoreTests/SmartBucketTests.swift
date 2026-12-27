import Foundation
import Testing
@testable import PhotoGrinderCore

final class SmartBucketTests {
    private let tempDir: URL
    private let tempFileURL: URL

    init() {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoGrinderSmartTests-\(UUID().uuidString)", isDirectory: true)
        tempFileURL = tempDir.appendingPathComponent("review_progress.json")
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    @Test func smartBucketProgressAndCompletion() {
        let bucket = SmartBucket(
            kind: .videos,
            assetCount: 10,
            coverAssetID: "v1",
            keptCount: 7,
            trashedCount: 3
        )

        #expect(bucket.id == "smart-videos")
        #expect(bucket.title == "Videos")
        #expect(bucket.reviewedCount == 10)
        #expect(bucket.remainingCount == 0)
        #expect(bucket.progress == 1.0)
        #expect(bucket.isCompleted)
    }

    @Test func assetSizeRankingSortsLargestFirstDeterministically() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let entries = [
            SizedAssetEntry(assetID: "small", byteSize: 4_000_000, pixelArea: 12_000_000, creationDate: now),
            SizedAssetEntry(assetID: "huge-video", byteSize: 420_000_000, pixelArea: 8_294_400, creationDate: now.addingTimeInterval(-3600)),
            SizedAssetEntry(assetID: "med-hi-res", byteSize: 18_000_000, pixelArea: 48_000_000, creationDate: now),
            SizedAssetEntry(assetID: "med-lo-res", byteSize: 18_000_000, pixelArea: 12_000_000, creationDate: now)
        ]

        #expect(AssetSizeRanking.sortLargestFirst(entries) == [
            "huge-video",
            "med-hi-res",
            "med-lo-res",
            "small"
        ])
    }

    @Test func progressStoreDeduplicatesStagedTrashAcrossMonthAndSmartBuckets() {
        let store = ReviewProgressStore(fileURL: tempFileURL)
        let dec2022 = YearMonth(year: 2022, month: 12)

        store.update(yearMonth: dec2022, decisions: [
            "shared-shot": .trash,
            "month-only": .trash
        ])
        store.update(key: SmartBucketKind.screenshots.storageKey, decisions: [
            "shared-shot": .trash,
            "screen-only": .trash
        ])

        let staged = store.allStagedTrashIDs()
        #expect(staged.count == 3)
        #expect(Set(staged) == ["shared-shot", "month-only", "screen-only"])
        #expect(store.totalStagedTrashCount == 3)
        #expect(store.stagedTrashCount(forKey: SmartBucketKind.screenshots.storageKey) == 2)
    }

    @Test func progressStoreConfirmedDeletionCleansBothMonthAndSmartKeys() {
        let store = ReviewProgressStore(fileURL: tempFileURL)
        let dec2022 = YearMonth(year: 2022, month: 12)

        store.update(yearMonth: dec2022, decisions: ["shared": .trash, "kept": .keep])
        store.update(key: SmartBucketKind.videos.storageKey, decisions: ["shared": .trash, "vid2": .trash])

        store.recordConfirmedDeletion(assetIDs: ["shared", "vid2"], bytesFreed: 250_000_000)

        #expect(store.totalStagedTrashCount == 0)
        #expect(store.keptCount(for: dec2022) == 1)
        #expect(store.stagedTrashCount(forKey: SmartBucketKind.videos.storageKey) == 0)
        #expect(store.state.totalDeletedPhotos == 2)
        #expect(store.state.totalBytesFreed == 250_000_000)
    }
}
