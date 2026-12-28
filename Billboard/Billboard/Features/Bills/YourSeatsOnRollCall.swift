import Foundation

/// Who held the user's seats in Congress on the day of one chamber's roll call, for How Congress voted (a project decision
/// of 2026-12-22): the people to tag "Held your seat then", and a line when the roll call doesn't show how the seat
/// voted. Every rule about days and seats is here; the section only draws the answer.
///
/// For each seat, the first of these that holds:
/// 1. the user's own member is on the roll call, tagged as such (`YourMembersOnRollCalls`): nothing to add;
/// 2. a person who held the seat that day is on it: tagged. The day a seat changed hands belongs to both people, and the
///    one on the roll call is the one who voted;
/// 3. the seat was empty that day: a line, only inside a stretch the seat history gives as empty;
/// 4. someone held the House seat that day and is not on the roll call: a line that says only that, since the Speaker is
///    usually left off. Only from a whole list of members: one that stops short can't say who isn't on it. And only up to
///    the day the history was read: by a later vote, the member listed may have left, and the seat been empty or its next
///    holder's. In DC and the territories, whose delegates never vote when the House passes a bill, the line says that
///    instead, whatever the list, and after that day too, since it is true of whoever holds the seat (the Clerk of the
///    House, https://clerk.house.gov/Help/ViewMemberFAQs, read 2026-12-25);
/// 5. not known: nothing. That is a day before the history begins, a day it says nothing of, or no history at all (the
///    members list has not loaded, or its server does not send one).
///
/// The app knows a person's House district on today's map only. So once a state's new map has begun, a House roll call from
/// before it cannot be tied to the user's seat, and a line says that in place of 2 to 4. On the new map's first
/// day, which is also the old one's last, a district's number can stand for either, so nothing is added.
struct YourSeatsOnRollCall: Equatable {
    enum Line: Hashable {
        case houseSeatEmpty
        case senateSeatEmpty(stateName: String)
        case houseHolderNotOnRollCall
        case houseDelegateCannotVote
        /// `since` is the new map's first day.
        case houseMapChanged(stateName: String, since: String)

        /// Printed, and read by VoiceOver as printed.
        var text: String {
            switch self {
            case .houseSeatEmpty:
                return "No one held your House seat on the day of this vote."
            case .senateSeatEmpty(let stateName):
                return "One of \(stateName)'s Senate seats was empty on the day of this vote."
            case .houseHolderNotOnRollCall:
                return "The person who held your House seat isn't on this roll call."
            case .houseDelegateCannotVote:
                return "Your member of the House can't vote when the House passes a bill."
            case .houseMapChanged(let stateName, let since):
                return "House maps in \(stateName) changed in \(Self.monthAndYear(of: since)), so we can't show who held your seat."
            }
        }

        /// "January 2027" for "2027-01-03".
        private static func monthAndYear(of day: String) -> String {
            guard let date = FlexibleISO8601.parse(day) else { return String(day.prefix(4)) }
            let style = Date.FormatStyle(locale: Locale(identifier: "en_US"), calendar: Calendar(identifier: .gregorian), timeZone: .gmt)
            return date.formatted(style.month(.wide).year())
        }
    }

    /// The people on the roll call who held one of the user's seats that day and are not the user's member now, by
    /// upper-cased bioguide ID.
    private(set) var roles: [String: YourMemberRole] = [:]
    private(set) var lines: [Line] = []

    /// - Parameters:
    ///   - vote: the chamber's roll call; with no members or no day, nothing is known.
    ///   - current: the tags of the user's own members on it (`YourMembersOnRollCalls.roles(of:in:)`).
    ///   - manifest: the members list, from the same answer as `history`.
    ///   - now: when the page is drawn, which says whether a new House map has begun.
    init(
        chamber: CongressChamber,
        vote: Bill.OfficialChamberVote?,
        current: [String: YourMemberRole],
        state rawState: String,
        district: String,
        manifest: [CongressMemberManifestItem],
        history: CongressSeatHistory?,
        now: Date
    ) {
        let state = rawState.uppercasedTrimmed
        guard let history, let vote, !vote.members.isEmpty, let day = Self.day(of: vote),
              let stateName = USStateNames.name(forPostalCode: state) else { return }
        let onRollCall = Set(vote.members.map { $0.bioguideId.uppercased() })
        let members = CongressTabModel.representatives(state: state, district: district, in: manifest)
            .filter { CongressMemberLabel.chamber(of: $0) == chamber }
            .map { $0.id.uppercased() }

        switch chamber {
        case .house:
            guard current.isEmpty, DistrictNormalization.normalize(district, userState: state) != nil else { return }
            let today = EasternDay.key(for: now)
            if let change = history.houseMapChanges.first(where: { $0.states.contains(state) && day <= $0.from && $0.from <= today }) {
                if day < change.from { lines = [.houseMapChanged(stateName: stateName, since: change.from)] }
                return
            }
            let seat = history.house.first {
                $0.state.uppercasedTrimmed == state
                    && CongressTabModel.isUsersDistrict($0.district ?? "", userDistrict: district, state: state)
            }
            // A seat the history leaves out has had one holder since it begins: the member listed for it.
            let holders = seat.map { Self.holders(of: $0, on: day, asOf: history.asOf, listed: members) }
                ?? (day >= history.from ? members : [])
            let voted = holders.filter(onRollCall.contains)
            if !voted.isEmpty {
                for id in voted { roles[id] = .heldHouseSeat }
            } else if !holders.isEmpty, DistrictPickerModel.state(forCode: state)?.hasDelegateOnly == true {
                lines = [.houseDelegateCannotVote]
            } else if !holders.isEmpty {
                // The server reads the list in pages, so one that holds fewer people than voted has stopped short.
                if day <= history.asOf, vote.members.count >= vote.yea + vote.nay { lines = [.houseHolderNotOnRollCall] }
            } else if let seat, Self.isEmpty(seat, on: day) {
                lines = [.houseSeatEmpty]
            }

        case .senate:
            for seat in history.senate where seat.state.uppercasedTrimmed == state {
                let holders = Self.holders(of: seat, on: day, asOf: history.asOf, listed: members)
                let voted = holders.filter(onRollCall.contains)
                if !voted.isEmpty {
                    for id in voted where current[id] == nil { roles[id] = .heldSenateSeat }
                } else if holders.isEmpty, Self.isEmpty(seat, on: day),
                          !seat.holders.contains(where: { current[$0.bioguideId.uppercased()] != nil }) {
                    // Not beside a row that already stands for this seat: the Senate's roll calls carry no IDs, and a
                    // vote can be stored under a later holder's.
                    let line = Line.senateSeatEmpty(stateName: stateName)
                    if !lines.contains(line) { lines.append(line) }
                }
            }
        }
    }

    /// The roll call's own day, "2026-10-13", as Congress records it: the start of the text, never converted to a time
    /// zone. The House's is a day alone; the Senate's has the Senate's own clock time after it, marked as if it were UTC.
    private static func day(of vote: Bill.OfficialChamberVote) -> String? {
        guard let date = vote.actionDate?.trimmed,
              let range = date.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}"#, options: .regularExpression) else { return nil }
        return String(date[range])
    }

    /// Everyone who held `seat` on `day`, by upper-cased bioguide ID. A holder with no last day held it on `asOf`; after
    /// that, only while the members list still names them for the seat (`listed`).
    private static func holders(of seat: CongressSeatHistory.Seat, on day: String, asOf: String, listed: [String]) -> [String] {
        seat.holders.filter { holder in
            guard holder.from <= day else { return false }
            if let through = holder.through { return day <= through }
            return day <= asOf || listed.contains(holder.bioguideId.uppercased())
        }
        .map { $0.bioguideId.uppercased() }
    }

    private static func isEmpty(_ seat: CongressSeatHistory.Seat, on day: String) -> Bool {
        seat.empty.contains { $0.from <= day && day <= $0.through }
    }
}
