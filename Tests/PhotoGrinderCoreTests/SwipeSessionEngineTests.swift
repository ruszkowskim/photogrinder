import Testing
@testable import PhotoGrinderCore

struct SwipeSessionEngineTests {
    private let dec2022 = YearMonth(year: 2022, month: 12)

    @Test func swipeLeftTrashAndSwipeRightKeep() {
        var engine = SwipeSessionEngine(
            yearMonth: dec2022,
            assetIDs: ["p1", "p2", "p3", "p4"]
        )

        #expect(engine.currentAssetID == "p1")
        #expect(engine.visibleDeckIDs(limit: 3) == ["p1", "p2", "p3"])

        let action1 = engine.swipeLeftTrash()
        #expect(action1?.assetID == "p1")
        #expect(action1?.decision == .trash)
        #expect(engine.currentAssetID == "p2")

        let action2 = engine.swipeRightKeep()
        #expect(action2?.assetID == "p2")
        #expect(action2?.decision == .keep)
        #expect(engine.currentAssetID == "p3")

        #expect(engine.stagedTrashIDs == ["p1"])
        #expect(engine.keptIDs == ["p2"])
        #expect(engine.stats == SwipeSessionStats(
            totalCount: 4,
            keptCount: 1,
            trashedCount: 1,
            reviewedCount: 2,
            remainingCount: 2,
            progress: 0.5
        ))
    }

    @Test func multiStepUndoRestoresCardAndStats() {
        var engine = SwipeSessionEngine(
            yearMonth: dec2022,
            assetIDs: ["p1", "p2", "p3"]
        )

        engine.swipeLeftTrash()
        engine.swipeRightKeep()
        #expect(engine.canUndo)
        #expect(engine.currentAssetID == "p3")

        let undone1 = engine.undo()
        #expect(undone1?.assetID == "p2")
        #expect(engine.currentAssetID == "p2")
        #expect(engine.keptIDs.isEmpty)
        #expect(engine.stagedTrashIDs == ["p1"])

        let undone2 = engine.undo()
        #expect(undone2?.assetID == "p1")
        #expect(engine.currentAssetID == "p1")
        #expect(engine.stagedTrashIDs.isEmpty)
        #expect(!engine.canUndo)
        #expect(engine.undo() == nil)
    }

    @Test func resumePartiallyReviewedMonthSkipsDecidedPhotos() {
        let engine = SwipeSessionEngine(
            yearMonth: dec2022,
            assetIDs: ["p1", "p2", "p3", "p4"],
            existingDecisions: [
                "p1": .keep,
                "p2": .trash,
                "deleted-elsewhere": .trash
            ]
        )

        #expect(engine.remainingAssetIDs == ["p3", "p4"])
        #expect(engine.currentAssetID == "p3")
        #expect(engine.stagedTrashIDs == ["p2"])
        #expect(engine.keptIDs == ["p1"])
    }

    @Test func rescueFromTrashAndConfirmDeletion() {
        var engine = SwipeSessionEngine(
            yearMonth: dec2022,
            assetIDs: ["p1", "p2", "p3"]
        )

        engine.swipeLeftTrash()
        engine.swipeLeftTrash()
        engine.swipeRightKeep()

        engine.rescueFromTrash(assetID: "p1")
        #expect(engine.stagedTrashIDs == ["p2"])
        #expect(engine.keptIDs == ["p1", "p3"])

        engine.applyConfirmedDeletions(["p2"])
        #expect(engine.allAssetIDs == ["p1", "p3"])
        #expect(engine.stagedTrashIDs.isEmpty)
        #expect(engine.stats.totalCount == 2)
        #expect(engine.stats.keptCount == 2)
    }

    @Test func resetAllDecisionsAndReorder() {
        var engine = SwipeSessionEngine(
            yearMonth: dec2022,
            assetIDs: ["p1", "p2", "p3"]
        )
        engine.swipeLeftTrash()
        engine.reorder(sortOrder: .oldestFirst, canonicalNewestFirstIDs: ["p1", "p2", "p3"])
        #expect(engine.remainingAssetIDs == ["p3", "p2"])

        engine.resetAllDecisions()
        #expect(engine.remainingAssetIDs == ["p3", "p2", "p1"])
        #expect(!engine.canUndo)
        #expect(engine.stats.reviewedCount == 0)
    }

    @Test func focusJumpsToUpcomingPhotoAndAdvancesFromThere() {
        var engine = SwipeSessionEngine(
            yearMonth: dec2022,
            assetIDs: ["p1", "p2", "p3", "p4", "p5"]
        )

        engine.focus(assetID: "p3")
        #expect(engine.currentAssetID == "p3")

        engine.swipeRightKeep()
        #expect(engine.currentAssetID == "p4")

        engine.swipeLeftTrash()
        #expect(engine.currentAssetID == "p5")

        engine.swipeRightKeep()
        // Wraps back to remaining undecided p1 after finishing end of list
        #expect(engine.currentAssetID == "p1")
    }

    @Test func focusRevisitsDecidedPhotoAndUndoRestoresPreviousDecision() {
        var engine = SwipeSessionEngine(
            yearMonth: dec2022,
            assetIDs: ["p1", "p2", "p3"]
        )

        engine.swipeLeftTrash() // p1 -> .trash
        #expect(engine.currentAssetID == "p2")

        engine.focus(assetID: "p1")
        #expect(engine.currentAssetID == "p1")

        engine.swipeRightKeep() // overrides p1 -> .keep
        #expect(engine.decisions["p1"] == .keep)
        #expect(engine.currentAssetID == "p2")

        let undone = engine.undo()
        #expect(undone?.assetID == "p1")
        #expect(engine.decisions["p1"] == .trash)
        #expect(engine.currentAssetID == "p1")
    }

    @Test func visibleDeckPeeksNextRemainingCardsAfterFocusedPhoto() {
        var engine = SwipeSessionEngine(
            yearMonth: dec2022,
            assetIDs: ["p1", "p2", "p3", "p4", "p5"],
            existingDecisions: ["p4": .keep]
        )

        engine.focus(assetID: "p3")
        // p4 is already decided, so deck peeks p3, p5, then wraps to undecided p1
        #expect(engine.visibleDeckIDs(limit: 3) == ["p3", "p5", "p1"])
    }
}
