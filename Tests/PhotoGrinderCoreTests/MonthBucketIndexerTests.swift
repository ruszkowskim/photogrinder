import Foundation
import Testing
@testable import PhotoGrinderCore

struct MonthBucketIndexerTests {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func makeDate(year: Int, month: Int, day: Int, hour: Int = 12, minute: Int = 0, second: Int = 0) -> Date {
        let components = DateComponents(
            calendar: utcCalendar,
            timeZone: utcCalendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )
        return components.date!
    }

    @Test func emptyCollection() {
        let result = MonthBucketIndexer.indexDescending(
            count: 0,
            dateAt: { _ in fatalError("Should not be called") },
            idAt: { _ in fatalError("Should not be called") },
            calendar: utcCalendar
        )

        #expect(result.slices.isEmpty)
        #expect(result.inspectedCount == 0)
    }

    @Test func singlePhoto() {
        let date = makeDate(year: 2022, month: 12, day: 15)
        let result = MonthBucketIndexer.indexDescending(
            count: 1,
            dateAt: { _ in date },
            idAt: { _ in "asset-0" },
            calendar: utcCalendar
        )

        #expect(result.slices.count == 1)
        #expect(result.slices[0] == IndexedMonthSlice(
            yearMonth: YearMonth(year: 2022, month: 12),
            range: 0..<1,
            coverAssetID: "asset-0"
        ))
    }

    @Test func monthBoundaryTimestamps() {
        let items: [(id: String, date: Date)] = [
            ("dec-late", makeDate(year: 2022, month: 12, day: 31, hour: 23, minute: 59, second: 59)),
            ("dec-midnight", makeDate(year: 2022, month: 12, day: 1, hour: 0, minute: 0, second: 0)),
            ("nov-last-sec", makeDate(year: 2022, month: 11, day: 30, hour: 23, minute: 59, second: 59)),
            ("nov-first", makeDate(year: 2022, month: 11, day: 1, hour: 8, minute: 0, second: 0))
        ]

        let result = MonthBucketIndexer.indexDescending(
            count: items.count,
            dateAt: { items[$0].date },
            idAt: { items[$0].id },
            calendar: utcCalendar
        )

        #expect(result.slices == [
            IndexedMonthSlice(yearMonth: YearMonth(year: 2022, month: 12), range: 0..<2, coverAssetID: "dec-late"),
            IndexedMonthSlice(yearMonth: YearMonth(year: 2022, month: 11), range: 2..<4, coverAssetID: "nov-last-sec")
        ])
    }

    @Test func multiYearGapsSkipEmptyMonths() {
        let items: [(id: String, date: Date)] = [
            ("2026-03", makeDate(year: 2026, month: 3, day: 10)),
            ("2022-12-a", makeDate(year: 2022, month: 12, day: 20)),
            ("2022-12-b", makeDate(year: 2022, month: 12, day: 2)),
            ("1970-01", makeDate(year: 1970, month: 1, day: 1))
        ]

        let result = MonthBucketIndexer.indexDescending(
            count: items.count,
            dateAt: { items[$0].date },
            idAt: { items[$0].id },
            calendar: utcCalendar
        )

        #expect(result.slices.map(\.yearMonth) == [
            YearMonth(year: 2026, month: 3),
            YearMonth(year: 2022, month: 12),
            YearMonth(year: 1970, month: 1)
        ])
        #expect(result.slices.map(\.count) == [1, 2, 1])
    }

    @Test func largeLibraryComplexityIsLogarithmicPerMonth() {
        let monthCount = 100
        let photosPerMonth = 1_000
        let totalCount = monthCount * photosPerMonth

        var dates: [Date] = []
        dates.reserveCapacity(totalCount)
        var ids: [String] = []
        ids.reserveCapacity(totalCount)

        let startYear = 2026
        let startMonth = 12
        for monthOffset in 0..<monthCount {
            let totalMonths = (startYear * 12 + (startMonth - 1)) - monthOffset
            let year = totalMonths / 12
            let month = (totalMonths % 12) + 1
            for itemIndex in 0..<photosPerMonth {
                let day = 28 - (itemIndex % 28)
                let hour = 23 - ((itemIndex / 28) % 24)
                let minute = 59 - (itemIndex % 60)
                dates.append(makeDate(year: year, month: month, day: day, hour: hour, minute: minute))
                ids.append("m\(monthOffset)-p\(itemIndex)")
            }
        }

        let result = MonthBucketIndexer.indexDescending(
            count: totalCount,
            dateAt: { dates[$0] },
            idAt: { ids[$0] },
            calendar: utcCalendar
        )

        #expect(result.slices.count == monthCount)
        #expect(result.slices.reduce(0) { $0 + $1.count } == totalCount)
        #expect(result.slices.first?.coverAssetID == "m0-p0")
        #expect(result.slices.last?.coverAssetID == "m99-p0")
        #expect(result.inspectedCount < 2_500)
    }
}
