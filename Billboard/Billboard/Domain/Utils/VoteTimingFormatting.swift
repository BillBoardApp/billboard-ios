import Foundation

/// Closing the loop on a bill the reader voted on (UX-41 concept 2, approved 2026-11-23): an Updates row prints the day
/// they voted beside their vote ("You voted Yea · Oct 3") and, after a Yea or a Nay cast before a chamber's roll call,
/// how long before ("You voted 24 days before the Senate did."). An Abstain prints its day ("You abstained · Oct 3")
/// and no timing line (UX-41, decided 2026-12-04; `timingLine`).
///
/// The server sends both values with each row of `GET /recent-actions`: `votedOn`, the Eastern calendar day the vote was
/// last saved, and `voteTiming`, only when its `daysBefore` is 1 or more. The app formats them and never counts days.
/// Both describe the server's `yourVote`, so a row prints them only for that vote, saved (`describesServerVote`); any
/// other vote shows alone. The words do not change with the outcome and set no vote above another: no colour, nothing
/// like "you won".
nonisolated enum VoteTimingFormatting {
    /// A line as printed and as VoiceOver reads it.
    nonisolated struct Line: Equatable, Sendable {
        let printed: String
        let spoken: String
    }

    /// The separator between the caption's parts: "You voted Yea · Oct 3 · Watching". Its first space does not break,
    /// so a wrapped caption never starts a line with the dot (as the tally line under How Congress voted).
    static let separator = "\u{00A0}· "

    /// Whether a row may print the vote's day and timing: the vote it shows (`shown`) is the server's `yourVote`
    /// (`serverVote`) and is not a vote this device holds unsaved (`shownIsUnsaved`: its write is still out, it is
    /// marked not saved yet, or it was saved after the list was read). The day and the timing describe the server's
    /// saved vote, as the list read it, and no other.
    static func describesServerVote(shown: VoteType?, serverVote: VoteType?, shownIsUnsaved: Bool) -> Bool {
        guard let shown, let serverVote, !shownIsUnsaved else { return false }
        return shown == serverVote
    }

    /// The day `votedOn` names ("2026-10-03"), as printed ("Oct 3") and as read ("October 3"), in the reader's region
    /// (`DocketDate`: "3 Oct" in the UK), with the year when it is not the current year in Eastern time ("Oct 3, 2025",
    /// "October 3, 2025"). The day is the server's Eastern calendar day as it is: read and formatted in UTC, so no device
    /// time zone moves it to the day before. Nil when `votedOn` is not a YYYY-MM-DD day.
    static func voteDay(_ votedOn: String?, now: Date = Date(), locale: Locale = .current) -> Line? {
        guard let date = calendarDay(votedOn) else { return nil }
        let (printed, spoken) = DocketDate.monthDay(date, now: now, locale: locale, timeZone: utc, nowTimeZone: EasternDay.timeZone)
        return Line(printed: printed, spoken: spoken)
    }

    /// The reader's vote as the ballot stamp words it ("You voted Yea", "You voted Nay", "You abstained"), with its day
    /// when known: "You voted Yea · Oct 3", read "You voted Yea on October 3"; "You abstained · Oct 3", read "You
    /// abstained on October 3" (that reading approved 2026-12-04). The printed day's spaces do not break, so "Oct 26"
    /// and "Dec 30, 2025" stay on one line at the largest sizes.
    static func votePhrase(_ vote: VoteType, day: Line?) -> Line {
        let words = VoteChoice(vote).confirmationMessage
        guard let day else { return Line(printed: words, spoken: words) }
        let printedDay = day.printed.replacingOccurrences(of: " ", with: "\u{00A0}")
        return Line(printed: words + separator + printedDay, spoken: "\(words) on \(day.spoken)")
    }

    /// An Updates row's caption: the vote with its day (`votePhrase`), then `watchingWord` for a watched bill.
    /// "You voted Yea · Oct 3 · Watching" (approved 2026-11-26), read "You voted Yea on October 3. Watching."; "You
    /// voted Yea · Watching" without a day; "Watching" alone. Nil with neither a vote nor a watch.
    static func caption(vote: VoteType?, day: Line?, isWatched: Bool, watchingWord: String) -> Line? {
        let phrase = vote.map { votePhrase($0, day: day) }
        let watching = isWatched ? watchingWord : nil
        let printed = [phrase?.printed, watching].compactMap { $0 }
        guard !printed.isEmpty else { return nil }
        return Line(printed: printed.joined(separator: separator), spoken: SpokenSentences.join([phrase?.spoken, watching]))
    }

    /// After a Yea or a Nay (`vote`, the vote the row shows): "You voted 1 day before the House did." or "You voted 24
    /// days before the Senate did.", printed and read the same. Nil after an Abstain, whatever the server sent: an
    /// Abstain row shows no timing line, printed or read (UX-41, decided 2026-12-04). Nil also when `daysBefore` is
    /// under 1 (the server sends none then) or `chamber` is neither House nor Senate.
    static func timingLine(after vote: VoteType, chamber: String, daysBefore: Int) -> String? {
        guard vote != .abstain, daysBefore >= 1, let chamber = chamberName(chamber) else { return nil }
        let days = daysBefore == 1 ? "1 day" : "\(daysBefore) days"
        return "You voted \(days) before the \(chamber) did."
    }

    // MARK: - Parts

    private static let utc = TimeZone(secondsFromGMT: 0) ?? .gmt

    /// "House" or "Senate" for the server's chamber, in any case; nil for anything else.
    private static func chamberName(_ raw: String) -> String? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "house": return "House"
        case "senate": return "Senate"
        default: return nil
        }
    }

    /// Midnight UTC of the calendar day "YYYY-MM-DD" names, or nil when `raw` is not exactly such a day (a time, a
    /// month 13 or February 30 included).
    static func calendarDay(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count == 10 else { return nil }
        let parts = raw.split(separator: "-", omittingEmptySubsequences: false)
        let digits = Set("0123456789")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ part in part.allSatisfy { digits.contains($0) } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return date
    }
}
