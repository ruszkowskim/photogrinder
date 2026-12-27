import Foundation
import Testing
@testable import PhotoGrinderCore

final class ReviewProgressStoreTests {
    private let tempDir: URL
    private let tempFileURL: URL

    init() {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoGrinderTests-\(UUID().uuidString)", isDirectory: true)
        tempFileURL = tempDir.appendingPathComponent("review_progress.json")
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    @Test func persistAndReloadDecisions() {
        let dec2022 = YearMonth(year: 2022, month: 12)
        let store1 = ReviewProgressStore(fileURL: tempFileURL)
        store1.update(yearMonth: dec2022, decisions: [
            "a1": .keep,
            "a2": .trash,
            "a3": .trash
        ])

        let store2 = ReviewProgressStore(fileURL: tempFileURL)
        #expect(store2.decisions(for: dec2022) == [
            "a1": .keep,
            "a2": .trash,
            "a3": .trash
        ])
        #expect(store2.keptCount(for: dec2022) == 1)
        #expect(store2.stagedTrashCount(for: dec2022) == 2)
        #expect(store2.totalStagedTrashCount == 2)
    }

    @Test func crossMonthTrashRescueAndConfirmedDeletion() {
        let dec2022 = YearMonth(year: 2022, month: 12)
        let jan2023 = YearMonth(year: 2023, month: 1)

        let store = ReviewProgressStore(fileURL: tempFileURL)
        store.update(yearMonth: dec2022, decisions: ["d1": .trash, "d2": .keep])
        store.update(yearMonth: jan2023, decisions: ["j1": .trash, "j2": .trash])

        #expect(store.allStagedTrashIDs() == ["j1", "j2", "d1"])

        store.rescueFromTrash(assetID: "j1")
        #expect(store.allStagedTrashIDs() == ["j2", "d1"])
        #expect(store.keptCount(for: jan2023) == 1)

        store.recordConfirmedDeletion(assetIDs: ["j2", "d1"], bytesFreed: 42_000_000)
        #expect(store.totalStagedTrashCount == 0)
        #expect(store.state.totalDeletedPhotos == 2)
        #expect(store.state.totalBytesFreed == 42_000_000)

        let reloaded = ReviewProgressStore(fileURL: tempFileURL)
        #expect(reloaded.state.totalDeletedPhotos == 2)
        #expect(reloaded.state.totalBytesFreed == 42_000_000)
        #expect(reloaded.keptCount(for: jan2023) == 1)
    }

    @Test func reconcilePrunesDeletedExternalIDs() {
        let dec2022 = YearMonth(year: 2022, month: 12)
        let store = ReviewProgressStore(fileURL: tempFileURL)
        store.update(yearMonth: dec2022, decisions: [
            "valid-keep": .keep,
            "missing-trash": .trash,
            "valid-trash": .trash
        ])

        store.reconcile(yearMonth: dec2022, validAssetIDs: ["valid-keep", "valid-trash", "unreviewed"])
        #expect(store.decisions(for: dec2022) == [
            "valid-keep": .keep,
            "valid-trash": .trash
        ])
    }
}
