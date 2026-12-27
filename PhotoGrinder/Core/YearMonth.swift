import Foundation

/// Represents a calendar year and month, or a special undated bucket.
public struct YearMonth: Hashable, Comparable, Codable, Sendable, Identifiable {
    public static let undated = YearMonth(year: 0, month: 0)

    public let year: Int
    public let month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public var isUndated: Bool {
        year == 0 && month == 0
    }

    public var id: String {
        storageKey
    }

    public var storageKey: String {
        if isUndated {
            return "undated"
        }
        return String(format: "%04d-%02d", year, month)
    }

    public static func < (lhs: YearMonth, rhs: YearMonth) -> Bool {
        if lhs.isUndated != rhs.isUndated {
            // Undated sorts before dated in ascending order, so newest-first puts undated last.
            return lhs.isUndated
        }
        if lhs.year != rhs.year {
            return lhs.year < rhs.year
        }
        return lhs.month < rhs.month
    }

    /// Returns midnight on the 1st of this month in the provided calendar, or nil if undated/invalid.
    public func startDate(in calendar: Calendar = .current) -> Date? {
        guard !isUndated else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: 1))
    }

    /// Returns localized month and year title, e.g., "December 2022" or "Undated".
    public func displayTitle(calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date = startDate(in: calendar) else {
            return "Undated"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("MMMM y")
        return formatter.string(from: date)
    }

    /// Returns localized month name only, e.g., "December" or "Undated".
    public func shortMonthTitle(calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date = startDate(in: calendar) else {
            return "Undated"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("MMMM")
        return formatter.string(from: date)
    }
}
