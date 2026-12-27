import Foundation

/// User triage decision for a single photo.
public enum SwipeDecision: String, Codable, Sendable {
    case keep
    case trash
}

/// Recorded swipe event used for deterministic undo.
public struct SwipeAction: Equatable, Codable, Sendable {
    public let assetID: String
    public let yearMonth: YearMonth
    public let decision: SwipeDecision
    public let previousDecision: SwipeDecision?

    public init(
        assetID: String,
        yearMonth: YearMonth,
        decision: SwipeDecision,
        previousDecision: SwipeDecision? = nil
    ) {
        self.assetID = assetID
        self.yearMonth = yearMonth
        self.decision = decision
        self.previousDecision = previousDecision
    }
}

/// Sort order for photos within a month's swipe deck.
public enum MonthSortOrder: String, Codable, Sendable, CaseIterable {
    case newestFirst
    case oldestFirst
}
