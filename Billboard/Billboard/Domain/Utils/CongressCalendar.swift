import Foundation

/// Which Congress and session a date falls in (Civic Record spec 3.21). Computed, never typed, so the
/// Bills masthead's dateline, the Congress deck line and any "119th Congress" copy roll over by
/// themselves when a new Congress meets.
///
/// A Congress meets on January 3 of every odd year (20th Amendment) and has two sessions, one per
/// year. In the America/New_York time zone, let `y` be the date's year, minus 1 when the date is
/// before January 3; the Congress is `(y - 1789) / 2 + 1` (integer division) and the session is the
/// 1st when `y` is odd, else the 2nd. Saturday, October 17, 2026 is in the 119th Congress, 2nd
/// session; January 3, 2027 starts the 120th Congress, 1st session.
nonisolated enum CongressCalendar {
    /// Congress keeps Washington's calendar.
    static let timeZone = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: -5 * 3600)!

    /// A Congress and its session.
    struct Session: Equatable, Sendable {
        /// The Congress, such as 119.
        let congress: Int
        /// The session, 1 or 2.
        let session: Int

        /// "119th Congress".
        var congressTitle: String { "\(SpokenForm.ordinal(congress)) Congress" }

        /// "2nd session".
        var sessionTitle: String { "\(SpokenForm.ordinal(session)) session" }

        /// "119th Congress · 2nd session": the masthead's right-hand dateline (the `dateline` role
        /// sets it in capitals).
        var title: String { "\(congressTitle) · \(sessionTitle)" }

        /// "119th Congress, 2nd session": what VoiceOver reads for `title`.
        var spokenTitle: String { "\(congressTitle), \(sessionTitle)" }
    }

    /// The Congress and session on `date`.
    static func session(on date: Date) -> Session {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = parts.year ?? 1789
        let isBeforeJanuaryThird = parts.month == 1 && (parts.day ?? 1) < 3
        let sessionYear = isBeforeJanuaryThird ? year - 1 : year
        let congress = (sessionYear - 1789) / 2 + 1
        let session = sessionYear % 2 == 1 ? 1 : 2
        return Session(congress: congress, session: session)
    }
}

// MARK: - When a Congress ends (REL-46)

nonisolated extension CongressCalendar {
    /// The clock the past-Congress rules read when a caller passes no date (`now()`): the device's. The unit
    /// tests pin it to a day in the 119th Congress before any test runs, so a test that builds 119th bills reads
    /// the same on either side of a changeover; the changeover tests pass their own dates.
    nonisolated(unsafe) static var clock: () -> Date = { Date() }

    /// The time by `clock`.
    static func now() -> Date {
        clock()
    }

    /// The first Congress whose two years end at noon on January 3 (20th Amendment); earlier ones ended on March 4.
    static let firstJanuaryCongress = 74

    /// The year `congress` ends in: the odd year after its two years, 1789 + 2 × congress (2027 for the 119th).
    static func endYear(ofCongress congress: Int) -> Int {
        1789 + 2 * congress
    }

    /// When `congress` ends and the next one starts: noon Eastern on January 3 of `endYear(ofCongress:)`, which is
    /// 17:00 UTC (January keeps standard time). The 119th ends at 2027-01-03T17:00Z and the 120th at
    /// 2029-01-03T17:00Z, as the backend's shared-bill page counts it (website/app.js, `congressEndTime`).
    static func endTime(ofCongress congress: Int) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let components = DateComponents(year: endYear(ofCongress: congress), month: 1, day: 3, hour: 17)
        return utc.date(from: components) ?? .distantFuture
    }

    /// When `congress` starts: when the one before it ends.
    static func startTime(ofCongress congress: Int) -> Date {
        endTime(ofCongress: congress - 1)
    }

    /// Whether `congress` has ended at `date`.
    static func hasEnded(_ congress: Int, at date: Date) -> Bool {
        date >= endTime(ofCongress: congress)
    }

    /// `date`, or when that is on the wrong side of the end of `congress`, the nearest time that isn't: for a list that
    /// goes by the server's word on whether the Congress has ended. The server's list and this phone's clock can disagree
    /// for a while around that noon, and for as long as the clock is wrong.
    static func time(near date: Date = now(), whenCongress congress: Int, hasEnded: Bool) -> Date {
        let end = endTime(ofCongress: congress)
        return hasEnded ? max(date, end) : min(date, end.addingTimeInterval(-1))
    }

    /// The Congress in office at `date`, whose bills are the current ones: it changes at noon Eastern on
    /// January 3 of an odd year, when one Congress ends and the next starts. The masthead's `session(on:)` turns
    /// the page over at midnight that day; a bill's Congress has ended only from noon. So the 119th is current
    /// until 2027-01-03T17:00Z and the 120th from then.
    static func currentCongress(at date: Date = now()) -> Int {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let year = utc.component(.year, from: date)
        let congress = (year - 1789) / 2 + 1
        return date < startTime(ofCongress: congress) ? congress - 1 : congress
    }
}
