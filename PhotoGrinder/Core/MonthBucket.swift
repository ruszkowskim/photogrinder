import Foundation

/// A contiguous slice inside a descending-sorted photo collection belonging to one month.
public struct IndexedMonthSlice: Equatable, Hashable, Sendable {
    public let yearMonth: YearMonth
    public let range: Range<Int>
    public let coverAssetID: String

    public init(yearMonth: YearMonth, range: Range<Int>, coverAssetID: String) {
        self.yearMonth = yearMonth
        self.range = range
        self.coverAssetID = coverAssetID
    }

    public var count: Int {
        range.count
    }
}

/// UI-ready summary of a month's photos and cleaning progress.
public struct MonthBucket: Identifiable, Hashable, Sendable {
    public let yearMonth: YearMonth
    public let assetCount: Int
    public let range: Range<Int>?
    public let coverAssetID: String
    public var keptCount: Int
    public var trashedCount: Int

    public init(
        yearMonth: YearMonth,
        assetCount: Int,
        range: Range<Int>?,
        coverAssetID: String,
        keptCount: Int = 0,
        trashedCount: Int = 0
    ) {
        self.yearMonth = yearMonth
        self.assetCount = assetCount
        self.range = range
        self.coverAssetID = coverAssetID
        self.keptCount = keptCount
        self.trashedCount = trashedCount
    }

    public var id: String {
        yearMonth.id
    }

    public var reviewedCount: Int {
        min(assetCount, keptCount + trashedCount)
    }

    public var remainingCount: Int {
        max(0, assetCount - reviewedCount)
    }

    public var progress: Double {
        guard assetCount > 0 else { return 0 }
        return min(1.0, Double(reviewedCount) / Double(assetCount))
    }

    public var isCompleted: Bool {
        assetCount > 0 && remainingCount == 0
    }
}
