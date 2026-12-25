import Foundation

/// The House's weekly lists of the bills it may vote on, for this week and the next two, from the index of the public bill
/// files (`houseLists`). The House's majority leaders choose a list and can change it, and it names no day. So the app says
/// that the House may vote, never that it will. The Senate publishes no such list.
///
/// Every rule about dates and about pairs of identical bills is here; the screens only ask. It is asked again each time
/// something is shown, because a list stops counting by itself (`Week.showUntil`), also in a copy saved days ago.
nonisolated struct HouseLists: Equatable, Sendable {
    /// Under each list's title.
    static let meaning = "The House's majority leaders choose this list, and it can change. The Senate doesn't publish one."

    /// The list for one week.
    struct Week: Identifiable, Hashable, Sendable {
        struct ListedBill: Hashable, Sendable {
            /// The plain guid.
            let guid: String
            /// The House passed the bill before, and may now vote on changes to it.
            let hasSenateChanges: Bool
        }

        /// The Monday the week starts on, YYYY-MM-DD.
        let id: String
        /// That Monday's first moment in Washington: "this week" from here on.
        let start: Date
        /// Nothing of the list shows from this moment on.
        let showUntil: Date
        /// The listed bills in the list's order, each once, at least one.
        let bills: [ListedBill]

        /// "The House's list this week", or by its week when that is still to come, or when the list no longer counts.
        func title(at now: Date = CongressCalendar.now()) -> String {
            isThisWeek(at: now) ? "The House's list this week" : "The House's list for the week of \(monday)"
        }

        /// The listed bills the phone has, in the list's order. `find` gives one by its plain guid. A pair of identical bills
        /// is there once, on its House bill as everywhere in the app, where the list has the first of the two.
        func bills<Found>(companions: CompanionGroupIndex, find: (String) -> Found?) -> [Found] {
            var seen: Set<String> = []
            return bills.compactMap { bill in
                let members = companions.group(forGUID: bill.guid)?.memberGuids ?? [bill.guid]
                guard seen.insert(members[0]).inserted else { return nil }
                return members.lazy.compactMap(find).first
            }
        }

        private func isThisWeek(at now: Date) -> Bool {
            start <= now && now < showUntil
        }

        /// "January 11".
        private var monday: String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = CongressCalendar.timeZone
            formatter.dateFormat = "MMMM d"
            return formatter.string(from: start)
        }

        fileprivate func line(onChanges: Bool, at now: Date) -> String {
            let vote = onChanges ? "vote on changes to it" : "vote on it"
            return isThisWeek(at: now)
                ? "On the House's list for this week. The House may \(vote)."
                : "On the House's list for the week of \(monday). The House may \(vote) then."
        }

        /// Nil for a list with a date that can't be read, or without a bill.
        fileprivate init?(_ list: UserAPIContractsV1.PublicHouseList) {
            // `calendarDay` is midnight UTC of the day, when it is still the evening before in Washington.
            guard let day = VoteTimingFormatting.calendarDay(list.weekOf), let showUntil = FlexibleISO8601.parse(list.showUntil) else { return nil }
            start = EasternDay.nextStart(after: day)

            var seen: Set<String> = []
            bills = list.bills.compactMap { bill in
                guard let guid = CompanionGroupIndex.plainGuid(bill.guid), seen.insert(guid).inserted else { return nil }
                return ListedBill(guid: guid, hasSenateChanges: bill.senateChanges == true)
            }
            guard !bills.isEmpty else { return nil }
            id = list.weekOf
            self.showUntil = showUntil
        }
    }

    /// The earliest first, the ones that no longer count too: ask `weeks(at:)`.
    private let all: [Week]
    /// When what the lists say last changed by itself (`turned(at:)`).
    private var lastTurn: Date?

    /// `lists` as the index has them; none when it has none.
    init(_ lists: [UserAPIContractsV1.PublicHouseList]? = nil) {
        all = (lists ?? []).compactMap(Week.init).sorted { $0.start < $1.start }
    }

    /// The lists that count at `now`, the earliest first.
    func weeks(at now: Date = CongressCalendar.now()) -> [Week] {
        all.filter { now < $0.showUntil }
    }

    /// What the page of a bill says: "On the House's list for this week. The House may vote on it." `guids` are the bill's,
    /// or both of a pair of identical bills', which is on a list when either of the two is. On two lists, the earliest that
    /// still counts. Nil when it is on none.
    func line(for guids: [String], at now: Date = CongressCalendar.now()) -> String? {
        let guids = Set(guids.compactMap(CompanionGroupIndex.plainGuid))
        for week in weeks(at: now) {
            let listed = week.bills.filter { guids.contains($0.guid) }
            // With one of a pair up for its own vote, "vote on it" is what is true of both.
            if !listed.isEmpty { return week.line(onChanges: listed.allSatisfy(\.hasSenateChanges), at: now) }
        }
        return nil
    }

    // MARK: Changing with the clock

    /// When what the lists say next changes by itself: a week starts, or a list stops counting.
    func nextTurn(after now: Date) -> Date? {
        turns.filter { $0 > now }.min()
    }

    /// The same lists, not equal to the ones from before the last such change, so that the screens which have them from the
    /// environment are drawn again.
    func turned(at now: Date) -> HouseLists {
        var lists = self
        lists.lastTurn = turns.filter { $0 <= now }.max()
        return lists
    }

    private var turns: [Date] { all.flatMap { [$0.start, $0.showUntil] } }
}
