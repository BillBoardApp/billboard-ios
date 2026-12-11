import Foundation

/// The day in America/New_York (UX-39 N11): when it turns over while the app is open, the Civic Score (with
/// its weeks, which turn over at Sunday's midnight) and the Civic Profile are read again, so last night's figures
/// do not stay up all morning.
nonisolated enum EasternDay {
    static let timeZone = CongressCalendar.timeZone

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// "2026-10-28": the Eastern calendar day `date` falls on.
    static func key(for date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The Eastern calendar day `days` days before the one `date` falls on: "2026-10-21" for 7 days before any time on
    /// 2026-10-28. Counted in calendar days, so a clock change between them moves nothing.
    static func key(daysBefore days: Int, _ date: Date) -> String {
        let calendar = calendar
        let start = calendar.startOfDay(for: date)
        let earlier = calendar.date(byAdding: .day, value: -days, to: start) ?? start.addingTimeInterval(-Double(days) * 24 * 3600)
        return key(for: earlier)
    }

    /// The Eastern midnight that starts the day after `date`'s (a 23- or 25-hour day across a clock change).
    static func nextStart(after date: Date) -> Date {
        let calendar = calendar
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? date.addingTimeInterval(24 * 3600)
    }
}
