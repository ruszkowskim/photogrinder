import Foundation

/// Output of indexing a descending-sorted photo collection by calendar month.
public struct MonthIndexResult: Equatable, Sendable {
    public let slices: [IndexedMonthSlice]
    public let inspectedCount: Int

    public init(slices: [IndexedMonthSlice], inspectedCount: Int) {
        self.slices = slices
        self.inspectedCount = inspectedCount
    }
}

/// Indexes a descending-sorted photo collection into month slices in O(K log N) time,
/// where K is the number of non-empty months and N is the total number of photos.
public enum MonthBucketIndexer {
    /// Groups a collection sorted newest-first (`dateAt(0) >= dateAt(1) >= ... >= dateAt(count - 1)`)
    /// into contiguous month slices without scanning every element.
    public static func indexDescending(
        count: Int,
        dateAt: (Int) -> Date,
        idAt: (Int) -> String,
        calendar: Calendar = .current
    ) -> MonthIndexResult {
        guard count > 0 else {
            return MonthIndexResult(slices: [], inspectedCount: 0)
        }

        var slices: [IndexedMonthSlice] = []
        var inspected = 0
        var index = 0

        while index < count {
            let currentDate = dateAt(index)
            inspected += 1

            let components = calendar.dateComponents([.year, .month], from: currentDate)
            let year = components.year ?? 0
            let month = components.month ?? 0
            let yearMonth = YearMonth(year: year, month: month)

            guard let monthStart = yearMonth.startDate(in: calendar) else {
                // Fallback if calendar cannot compute month start: advance linearly past matching components.
                var next = index + 1
                while next < count {
                    let nextComponents = calendar.dateComponents([.year, .month], from: dateAt(next))
                    inspected += 1
                    if nextComponents.year != year || nextComponents.month != month {
                        break
                    }
                    next += 1
                }
                slices.append(IndexedMonthSlice(yearMonth: yearMonth, range: index..<next, coverAssetID: idAt(index)))
                index = next
                continue
            }

            // Binary search [index + 1, count) for the first position where dateAt(mid) < monthStart.
            var lo = index + 1
            var hi = count
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                inspected += 1
                if dateAt(mid) < monthStart {
                    hi = mid
                } else {
                    lo = mid + 1
                }
            }

            slices.append(
                IndexedMonthSlice(
                    yearMonth: yearMonth,
                    range: index..<lo,
                    coverAssetID: idAt(index)
                )
            )
            index = lo
        }

        return MonthIndexResult(slices: slices, inspectedCount: inspected)
    }
}
