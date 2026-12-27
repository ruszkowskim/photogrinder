import Foundation

/// Live statistics for an active month swipe session.
public struct SwipeSessionStats: Equatable, Sendable {
    public let totalCount: Int
    public let keptCount: Int
    public let trashedCount: Int
    public let reviewedCount: Int
    public let remainingCount: Int
    public let progress: Double

    public init(
        totalCount: Int,
        keptCount: Int,
        trashedCount: Int,
        reviewedCount: Int,
        remainingCount: Int,
        progress: Double
    ) {
        self.totalCount = totalCount
        self.keptCount = keptCount
        self.trashedCount = trashedCount
        self.reviewedCount = reviewedCount
        self.remainingCount = remainingCount
        self.progress = progress
    }
}

/// Pure, deterministic state machine managing a single month's swipe queue, undo stack, and trash staging.
public struct SwipeSessionEngine: Equatable, Sendable {
    public let yearMonth: YearMonth
    public private(set) var allAssetIDs: [String]
    public private(set) var decisions: [String: SwipeDecision]
    public private(set) var undoStack: [SwipeAction]
    public private(set) var focusedAssetID: String?

    public init(
        yearMonth: YearMonth,
        assetIDs: [String],
        existingDecisions: [String: SwipeDecision] = [:]
    ) {
        self.yearMonth = yearMonth
        self.allAssetIDs = assetIDs
        let validIDs = Set(assetIDs)
        self.decisions = existingDecisions.filter { validIDs.contains($0.key) }
        self.undoStack = []
        self.focusedAssetID = nil
    }

    public var remainingAssetIDs: [String] {
        allAssetIDs.filter { decisions[$0] == nil }
    }

    public var currentAssetID: String? {
        if let focused = focusedAssetID, allAssetIDs.contains(focused) {
            return focused
        }
        return remainingAssetIDs.first
    }

    public func visibleDeckIDs(limit: Int = 3) -> [String] {
        guard limit > 0, let current = currentAssetID else { return [] }
        var result: [String] = [current]
        guard limit > 1, let currentIdx = allAssetIDs.firstIndex(of: current) else {
            return result
        }

        // Prefer unreviewed photos after the focused index, then wrap to earlier unreviewed photos.
        for idx in (currentIdx + 1)..<allAssetIDs.count where result.count < limit {
            let id = allAssetIDs[idx]
            if decisions[id] == nil && id != current {
                result.append(id)
            }
        }
        for idx in 0..<currentIdx where result.count < limit {
            let id = allAssetIDs[idx]
            if decisions[id] == nil && id != current {
                result.append(id)
            }
        }
        return result
    }

    public mutating func focus(assetID: String) {
        guard allAssetIDs.contains(assetID) else { return }
        focusedAssetID = assetID
    }

    public var stagedTrashIDs: [String] {
        allAssetIDs.filter { decisions[$0] == .trash }
    }

    public var keptIDs: [String] {
        allAssetIDs.filter { decisions[$0] == .keep }
    }

    public var canUndo: Bool {
        !undoStack.isEmpty
    }

    public var stats: SwipeSessionStats {
        let total = allAssetIDs.count
        var kept = 0
        var trashed = 0
        for id in allAssetIDs {
            switch decisions[id] {
            case .keep:
                kept += 1
            case .trash:
                trashed += 1
            case nil:
                break
            }
        }
        let reviewed = kept + trashed
        let remaining = max(0, total - reviewed)
        let progress = total > 0 ? Double(reviewed) / Double(total) : 0
        return SwipeSessionStats(
            totalCount: total,
            keptCount: kept,
            trashedCount: trashed,
            reviewedCount: reviewed,
            remainingCount: remaining,
            progress: progress
        )
    }

    @discardableResult
    public mutating func decide(_ decision: SwipeDecision) -> SwipeAction? {
        guard let assetID = currentAssetID else { return nil }
        let currentIndex = allAssetIDs.firstIndex(of: assetID)
        let previous = decisions[assetID]
        decisions[assetID] = decision
        let action = SwipeAction(
            assetID: assetID,
            yearMonth: yearMonth,
            decision: decision,
            previousDecision: previous
        )
        undoStack.append(action)

        if let currentIndex {
            focusedAssetID = allAssetIDs[(currentIndex + 1)...].first { decisions[$0] == nil }
        } else {
            focusedAssetID = nil
        }
        return action
    }

    @discardableResult
    public mutating func swipeLeftTrash() -> SwipeAction? {
        decide(.trash)
    }

    @discardableResult
    public mutating func swipeRightKeep() -> SwipeAction? {
        decide(.keep)
    }

    @discardableResult
    public mutating func undo() -> SwipeAction? {
        guard let last = undoStack.popLast() else { return nil }
        if let previous = last.previousDecision {
            decisions[last.assetID] = previous
        } else {
            decisions.removeValue(forKey: last.assetID)
        }
        focusedAssetID = allAssetIDs.contains(last.assetID) ? last.assetID : nil
        return last
    }

    public mutating func setDecision(_ decision: SwipeDecision?, for assetID: String) {
        guard allAssetIDs.contains(assetID) else { return }
        if let decision {
            decisions[assetID] = decision
        } else {
            decisions.removeValue(forKey: assetID)
        }
    }

    public mutating func rescueFromTrash(assetID: String) {
        guard allAssetIDs.contains(assetID) else { return }
        decisions[assetID] = .keep
        undoStack.removeAll { $0.assetID == assetID }
    }

    public mutating func applyConfirmedDeletions(_ deletedIDs: Set<String>) {
        guard !deletedIDs.isEmpty else { return }
        allAssetIDs.removeAll { deletedIDs.contains($0) }
        for id in deletedIDs {
            decisions.removeValue(forKey: id)
        }
        undoStack.removeAll { deletedIDs.contains($0.assetID) }
        if let focused = focusedAssetID, deletedIDs.contains(focused) {
            focusedAssetID = nil
        }
    }

    public mutating func resetAllDecisions() {
        decisions.removeAll()
        undoStack.removeAll()
        focusedAssetID = nil
    }

    public mutating func reorder(sortOrder: MonthSortOrder, canonicalNewestFirstIDs: [String]) {
        switch sortOrder {
        case .newestFirst:
            allAssetIDs = canonicalNewestFirstIDs
        case .oldestFirst:
            allAssetIDs = canonicalNewestFirstIDs.reversed()
        }
        focusedAssetID = nil
    }

    public mutating func reorder(assetIDs: [String]) {
        allAssetIDs = assetIDs
        focusedAssetID = nil
    }
}
