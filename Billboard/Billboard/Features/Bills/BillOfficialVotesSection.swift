import SwiftUI

// MARK: - How Congress voted (spec 4.45)
//
// The bill page's record of each chamber, on every bill: a chamber's roll call as a tally, then how its members voted,
// with the user's own members tagged (UX-39a) and the user's own Billboard vote in a caption above each chamber's list
// (UX-41 concept 2); a chamber without a roll call to show gets a line that says why (a project decision of
// 2026-12-21). Official Congress data, not other users' votes, so INT-11 does not seal them. `CongressSplitBar`, which
// its tallies draw, is in `BillDetailStatsSections.swift`.

/// How Congress voted (spec 4.45): each chamber's roll call as a tally in the TallySheet style, then how
/// its members voted, the user's representatives first, tagged "Your senator" or "Your representative"
/// (UX-39a), each only in their own chamber's roll call (`YourMembersOnRollCalls`). Beside them come the people who held
/// the user's seats on the day of the vote and do not now, tagged "Held your seat then", or a line at the head of the
/// list when the seat was empty, its holder isn't on the roll call or the House map has changed since
/// (`YourSeatsOnRollCall`, a project decision of 2026-12-22).
///
/// A member in the members manifest opens their page; one who has left Congress stays a plain row. Each is named first
/// name first, as on the Congress tab (`RollCallMemberNames`), in last-name order. Official Congress data, so never
/// sealed (INT-11 gates only other Billboard users' votes).
///
/// When the user holds a vote on the bill, a caption above each chamber's member list says it: "Your vote on
/// Billboard: Yea" (UX-41 concept 2, approved 2026-11-23). It is the user's own vote from this device's vote store
/// (`yourVote`), never anything from the roll call, in a band of its own between dotted rules, apart from the tally
/// above and the official list below. The same look for every vote and every outcome: `caption` in ink 2, no vote
/// colour, no symbol. Nothing without a vote.
///
/// The section is on every bill, the same way every time (a project decision of 2026-12-21): one block per chamber the
/// measure goes through (`AfterVoteSummary.chambers(of:)`: a simple resolution only its own), House first. Each
/// chamber shows the first of these that holds (`entries`):
/// 1. its roll call on this bill: the tally and the member list;
/// 2. its passage on this bill, read from the passage action alone (`AfterVoteSummary.evidence`): when those words
///    name a recorded vote no roll call here holds yet, "The Senate held a recorded vote on it. The member votes aren't
///    in yet."; else "The Senate passed it by unanimous consent, so there are no member votes." ("by voice vote", or
///    "without a recorded vote" when the action does not say, the form a project decision of 2026-12-11 approved for
///    this section; "agreed to it" for a simple or concurrent resolution); and when only the President or a veto shows
///    the passage, its action not stored, not known (item 6);
/// 3. its failure on this bill, the same way: a recorded vote not in yet, or "The House voted it down by voice vote, so
///    there are no member votes.";
/// 4. any other action on this bill that mentions the chamber's recorded vote no roll call here holds yet: the
///    recorded vote not in yet;
/// 5. the same from a companion group's other member, an identical bill (this bill's own record always wins): a
///    companion's roll call first, its tally and member list under the docket line "Vote on S. 1874"; else a line that
///    names the first companion with a record ("The Senate passed S. 1874 by unanimous consent, so there are no member
///    votes.");
/// 6. not known: this bill's passage known only from the President or a veto; a companion that goes through the
///    chamber and is not loaded, or is loaded and stores a full page of actions (`storedActionsPage`); or this bill
///    storing a full page, whose older actions may hold the chamber's vote: "The Senate's vote on this bill isn't in
///    yet." (or "…on S. 1874…");
/// 7. not voted yet: the chamber's name and line in ink 3 with an empty tally bar, "The House hasn't voted on it yet.",
///    or, once the bill's Congress has ended (noon Eastern on January 3, as the page's ENDED stamp reads it), "The
///    House didn't vote on it in the 119th Congress."
/// Every line but the last is ink 2 under the chamber's name in ink; none has a member list. Each is one VoiceOver
/// element, read as the line, which names the chamber, so grey is never the only cue. The words are
/// `AfterVoteCopy`'s, and What happens next reads each chamber from `entries` too.
struct BillOfficialVotesSection: View {
    let bill: Bill
    let userStateCode: String
    let userDistrictValue: String
    /// The user's own vote on the bill, Abstain included, as this device's vote store holds it, found by companion group
    /// (`BillsStore.heldVote(forBillGUID:)`); nil when there is none, and then no caption shows.
    var yourVote: VoteType?
    var showsRule = true
    /// When the page is drawn, which says whether the bill's Congress has ended; nil is now (`CongressCalendar.now()`).
    /// Tests pin it.
    var now: Date?
    /// A companion group's other members, each with its loaded bill or nil while it is not loaded; empty for a bill in
    /// no group. A chamber this bill has no record of shows theirs.
    var companions: [Companion] = []

    /// A companion group's other member: an identical bill, as a rule in the other chamber.
    struct Companion {
        let guid: String
        /// Its loaded bill with details, or nil while In Congress has not loaded it.
        let bill: Bill?

        /// "S. 1874".
        var number: String { CompanionGroupIndex.billNumber(forGUID: guid) }

        /// The chambers it goes through, from its type, which its guid gives while it is not loaded: an S.Res. never
        /// holds the House's vote.
        var chambers: [CongressChamber] {
            let typeCode = bill.map { AfterVoteSummary.typeCode(of: $0) }
                ?? BillDisplayFormatting.billTypeCode(billType: nil, billNumber: nil, guid: guid)
            return AfterVoteSummary.chambers(ofType: typeCode)
        }
    }

    static let title = "How Congress voted"

    /// "Your vote on Billboard: Yea" or "…: Nay" (UX-41 concept 2, approved 2026-11-23), or "…: Abstain" (approved
    /// 2026-12-04); nil without a vote.
    static func yourVoteCaption(_ vote: VoteType?) -> String? {
        vote.map { "Your vote on Billboard: \(VoteChoice($0).title)" }
    }

    /// The caption's id in each chamber: "bill.congress.house.yourVote".
    static func yourVoteIdentifier(for chamber: CongressChamber) -> String {
        "\(CongressChamberTallyView.identifier(for: chamber)).yourVote"
    }

    /// The id of a line about the user's seat in each chamber: "bill.congress.house.yourSeat".
    static func yourSeatIdentifier(for chamber: CongressChamber) -> String {
        "\(CongressChamberTallyView.identifier(for: chamber)).yourSeat"
    }

    @EnvironmentObject private var congressManifestStore: CongressMembersManifestStore
    @State private var showAllHouseVotes = false
    @State private var showAllSenateVotes = false

    /// The most actions a processed bill stores: one congress.gov page, the newest first (the server's fetch stores only
    /// the newest 250).
    static let storedActionsPage = 250

    /// What the section shows for one chamber: a roll call, or a line in its place.
    enum ChamberEntry: Equatable {
        /// This bill's roll call, or a companion's (`CongressChamberTally.onBill` names it), with the vote whose member
        /// list follows it.
        case rollCall(CongressChamberTally, vote: Bill.OfficialChamberVote?)
        case line(ChamberLine)

        var chamber: CongressChamber {
            switch self {
            case .rollCall(let tally, _): return tally.chamber
            case .line(let line): return line.chamber
            }
        }
    }

    /// A chamber without a roll call to show: why, in `AfterVoteCopy`'s words.
    struct ChamberLine: Equatable {
        enum Kind: String {
            case passedWithoutRecordedVote
            case failedWithoutRecordedVote
            case recordedVotePending
            case notKnown
            /// Grey: the chamber has not voted on the measure.
            case notVotedYet
        }

        let chamber: CongressChamber
        let kind: Kind
        let text: String

        /// The line as VoiceOver reads it: its words, with a bill number spoken ("Senate bill 1874").
        var accessibilityLabel: String { BillSlipContent.spokenBillNumbers(in: text) }

        /// "bill.congress.senate.passedWithoutRecordedVote".
        var identifier: String { BillOfficialVotesSection.lineIdentifier(kind, for: chamber) }
    }

    /// Each chamber the measure goes through, House first, with the first state that holds (see the type's comment).
    static func entries(for bill: Bill, companions: [Companion] = [], now: Date = CongressCalendar.now()) -> [ChamberEntry] {
        AfterVoteSummary.chambers(of: [bill]).map { chamber in
            if let own = entry(for: chamber, on: bill, companion: nil) { return own }
            let loaded = companions.compactMap { member in member.bill.map { (number: member.number, bill: $0) } }
            if let roll = loaded.first(where: { AfterVoteSummary.evidence(of: chamber, on: $0.bill) == .rollCall }),
               let entry = entry(for: chamber, on: roll.bill, companion: roll.number) {
                return entry
            }
            if let entry = loaded.lazy.compactMap({ entry(for: chamber, on: $0.bill, companion: $0.number) }).first {
                return entry
            }
            // A companion that goes through the chamber and is not loaded, or whose older actions may hold its vote.
            if let unknown = companions.first(where: { member in
                member.chambers.contains(chamber) && (member.bill.map { storesFullPage($0) } ?? true)
            }) {
                return .line(ChamberLine(chamber: chamber, kind: .notKnown, text: AfterVoteCopy.voteNotKnown(in: chamber, companion: unknown.number)))
            }
            if storesFullPage(bill) {
                return .line(ChamberLine(chamber: chamber, kind: .notKnown, text: AfterVoteCopy.voteNotKnown(in: chamber)))
            }
            let text = hasEnded(bill, at: now)
                ? AfterVoteCopy.didNotVote(in: chamber, congress: congress(of: bill))
                : AfterVoteCopy.notVotedYet(in: chamber)
            return .line(ChamberLine(chamber: chamber, kind: .notVotedYet, text: text))
        }
    }

    /// What `bill`'s own record shows of `chamber`, naming `companion` when the bill is a companion's; nil when it has
    /// none.
    private static func entry(for chamber: CongressChamber, on bill: Bill, companion: String?) -> ChamberEntry? {
        func line(_ kind: ChamberLine.Kind, _ text: String) -> ChamberEntry {
            .line(ChamberLine(chamber: chamber, kind: kind, text: text))
        }
        switch AfterVoteSummary.evidence(of: chamber, on: bill) {
        case .rollCall:
            guard var tally = CongressChamberTally.tallies(for: bill).first(where: { $0.chamber == chamber }) else { return nil }
            tally.onBill = companion
            return .rollCall(tally, vote: chamber == .house ? bill.officialVotes?.house : bill.officialVotes?.senate)
        case .recordedVotePending:
            return line(.recordedVotePending, AfterVoteCopy.recordedVotePending(in: chamber, companion: companion))
        case .passedWithoutRecordedVote(let method):
            let measure = AfterVoteCopy.Measure(typeCode: AfterVoteSummary.typeCode(of: bill))
            return line(
                .passedWithoutRecordedVote,
                AfterVoteCopy.passedWithoutRecordedVote(in: chamber, measure: measure, method: method, companion: companion)
            )
        case .passageNotStored:
            // Passed, but how is not known: the passage action is not stored, or not yet.
            return line(.notKnown, AfterVoteCopy.voteNotKnown(in: chamber, companion: companion))
        case .failedWithoutRecordedVote(let method):
            return line(.failedWithoutRecordedVote, AfterVoteCopy.failedWithoutRecordedVote(in: chamber, method: method, companion: companion))
        case .none:
            return nil
        }
    }

    /// The bill stores a full page of actions: its older ones, a chamber's vote among them, may not be stored.
    private static func storesFullPage(_ bill: Bill) -> Bool {
        bill.actions.count >= storedActionsPage
    }

    /// The bill's Congress has ended at `now`: from noon Eastern on January 3 (`CongressCalendar.hasEnded`), when the
    /// page's ENDED stamp and note may show. A bill whose Congress is not known counts as ended, as for the tags
    /// (`YourMembersOnRollCalls`).
    private static func hasEnded(_ bill: Bill, at now: Date) -> Bool {
        congress(of: bill).map { CongressCalendar.hasEnded($0, at: now) } ?? true
    }

    /// A line's id in each chamber: "bill.congress.senate.passedWithoutRecordedVote", "bill.congress.house.notVotedYet".
    static func lineIdentifier(_ kind: ChamberLine.Kind, for chamber: CongressChamber) -> String {
        "\(CongressChamberTallyView.identifier(for: chamber)).\(kind.rawValue)"
    }

    /// The passed-without line's id in each chamber: "bill.congress.senate.passedWithoutRecordedVote".
    static func passedWithoutRecordedVoteIdentifier(for chamber: CongressChamber) -> String {
        lineIdentifier(.passedWithoutRecordedVote, for: chamber)
    }

    /// The user's senators and House member on this bill's roll calls.
    private var yourMembers: YourMembersOnRollCalls {
        YourMembersOnRollCalls(
            state: userStateCode,
            district: userDistrictValue,
            manifest: congressManifestStore.items,
            billCongress: Self.congress(of: bill),
            now: now ?? CongressCalendar.now()
        )
    }

    /// The bill's Congress, from its `congress` field, else its guid ("BILLS-119hr1234" is the 119th).
    static func congress(of bill: Bill) -> Int? {
        if let congress = bill.congress?.trimmedNonEmpty.flatMap({ Int($0) }) { return congress }
        return bill.guid.flatMap { BillsService.deriveLocator(from: $0) }.flatMap { Int($0.congress) }
    }

    /// The members manifest by upper-cased bioguide ID: who has a member page to open, and each member's name.
    private var manifestByID: [String: CongressMemberManifestItem] {
        Dictionary(congressManifestStore.items.map { ($0.id.uppercased(), $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func votePositionSortOrder(_ value: String) -> Int {
        switch CongressMemberVoteRow.position(value).choice {
        case .yea: return 0
        case .nay: return 1
        default: break
        }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "present" { return 2 }
        if normalized == "not voting" { return 3 }
        return 4
    }

    /// The user's members first, then by position, then by the roll call's own name for them, which starts with the last
    /// name ("Kaine (D-VA)", "Walkinshaw, James"): the list is in last-name order, not in that of the names it shows.
    private func prioritizedMembers(for chamberVote: Bill.OfficialChamberVote?, roles: [String: YourMemberRole]) -> [Bill.OfficialVoteMember] {
        let members = chamberVote?.members ?? []
        return members.sorted { lhs, rhs in
            let lhsMine = roles[lhs.bioguideId.uppercased()] != nil
            let rhsMine = roles[rhs.bioguideId.uppercased()] != nil
            if lhsMine != rhsMine { return lhsMine && !rhsMine }

            let lhsPosition = votePositionSortOrder(lhs.votePosition)
            let rhsPosition = votePositionSortOrder(rhs.votePosition)
            if lhsPosition != rhsPosition { return lhsPosition < rhsPosition }

            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    private func defaultVisibleMemberCount(for members: [Bill.OfficialVoteMember], roles: [String: YourMemberRole]) -> Int {
        let repCount = members.filter { roles[$0.bioguideId.uppercased()] != nil }.count
        return max(8, repCount)
    }

    private func showAll(for chamber: CongressChamber) -> Binding<Bool> {
        chamber == .house ? $showAllHouseVotes : $showAllSenateVotes
    }

    var body: some View {
        let entries = Self.entries(for: bill, companions: companions, now: now ?? CongressCalendar.now())
        let yours = yourMembers
        let pages = manifestByID
        RecordSection(Self.title, showsRule: showsRule) {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.xxl) {
                ForEach(entries, id: \.chamber) { entry in
                    switch entry {
                    case .rollCall(let tally, let vote):
                        VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
                            CongressChamberTallyView(tally: tally)
                            memberVotes(for: tally.chamber, vote: vote, yours: yours, pages: pages)
                        }
                    case .line(let line):
                        CongressChamberLineView(line: line)
                    }
                }
            }
        }
    }

    /// How each member of the chamber voted on `vote` (this bill's roll call or a companion's), the user's
    /// representatives first, then Yea, Nay, Present and Not voting; eight (or all the representatives) until "Show all
    /// House votes (435)".
    @ViewBuilder
    private func memberVotes(
        for chamber: CongressChamber,
        vote: Bill.OfficialChamberVote?,
        yours: YourMembersOnRollCalls,
        pages: [String: CongressMemberManifestItem]
    ) -> some View {
        // The tags on this chamber's rows only: a senator is never tagged on the House roll call.
        let current = yours.roles(of: vote?.members ?? [], in: chamber)
        let seats = YourSeatsOnRollCall(
            chamber: chamber,
            vote: vote,
            current: current,
            state: userStateCode,
            district: userDistrictValue,
            manifest: congressManifestStore.items,
            history: congressManifestStore.seatHistory,
            now: now ?? CongressCalendar.now()
        )
        let roles = current.merging(seats.roles) { tagged, _ in tagged }
        let members = prioritizedMembers(for: vote, roles: roles)
        if !members.isEmpty {
            let names = RollCallMemberNames(members, date: vote?.actionDate, manifest: pages)
            let showAll = showAll(for: chamber)
            let defaultCount = defaultVisibleMemberCount(for: members, roles: roles)
            let visible = showAll.wrappedValue ? members : Array(members.prefix(defaultCount))
            VStack(alignment: .leading, spacing: 0) {
                if let caption = Self.yourVoteCaption(yourVote) {
                    YourBillboardVoteCaption(text: caption)
                        .accessibilityIdentifier(Self.yourVoteIdentifier(for: chamber))
                }
                ForEach(seats.lines, id: \.self) { line in
                    Text(line.text)
                        .textRole(.body)
                        .foregroundStyle(BillboardColors.secondaryText)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 10)
                        .accessibilityIdentifier(Self.yourSeatIdentifier(for: chamber))
                    HairlineRule()
                }
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, member in
                    if index > 0 {
                        HairlineRule()
                    }
                    memberRow(
                        member,
                        name: names.name(of: member),
                        chamber: chamber,
                        role: roles[member.bioguideId.uppercased()],
                        page: pages[member.bioguideId.uppercased()]
                    )
                }

                if members.count > visible.count {
                    Button(Self.showAllTitle(for: chamber, count: members.count)) {
                        withAnimation(.easeOut(duration: 0.2)) { showAll.wrappedValue = true }
                    }
                    .buttonStyle(BillboardButtonStyle(kind: .textButton))
                    .padding(.top, BillboardStyle.Space.xs)
                } else if members.count > defaultCount {
                    Button(Self.showFewerTitle) {
                        withAnimation(.easeOut(duration: 0.2)) { showAll.wrappedValue = false }
                    }
                    .buttonStyle(BillboardButtonStyle(kind: .textButton))
                    .padding(.top, BillboardStyle.Space.xs)
                }
            }
        }
    }

    /// A member's row, which opens their page when the members manifest has them.
    @ViewBuilder
    private func memberRow(
        _ member: Bill.OfficialVoteMember,
        name: String,
        chamber: CongressChamber,
        role: YourMemberRole?,
        page: CongressMemberManifestItem?
    ) -> some View {
        if let page {
            let row = CongressMemberVoteRow(member: member, name: name, chamber: chamber, yourRole: role, opensPage: true)
            NavigationLink {
                CongressMemberProfileLoaderView(manifest: page)
            } label: {
                row
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityLabel(row.accessibilityLabel)
        } else {
            CongressMemberVoteRow(member: member, name: name, chamber: chamber, yourRole: role)
                .padding(.vertical, 10)
        }
    }

    /// "Show all House votes (435)", "Show all Senate votes (100)".
    static func showAllTitle(for chamber: CongressChamber, count: Int) -> String {
        "Show all \(CongressMemberLabel.chamberWord(chamber)) votes (\(count))"
    }

    static let showFewerTitle = "Show fewer"
}

/// The user's own Billboard vote above a chamber's member list (UX-41 concept 2): "Your vote on Billboard: Yea" in
/// `caption`, ink 2, in its own band between two dotted rules, which set it apart from the official roll call on both
/// sides: the chamber's tally and result above, its member list below. No vote colour and no symbol, so it looks the
/// same whatever the vote and whatever Congress did. VoiceOver reads it as printed.
struct YourBillboardVoteCaption: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DottedRule()
            Text(text)
                .textRole(.caption)
                .foregroundStyle(BillboardColors.secondaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, BillboardStyle.Space.s)
            DottedRule()
        }
    }
}

/// One chamber's roll call: the official Yea and Nay totals, and Present and Not voting when the roll call
/// has them (official Congress data, not other users' votes).
struct CongressChamberTally: Equatable {
    let chamber: CongressChamber
    let yea: Int
    let nay: Int
    var present: Int? = nil
    var notVoting: Int? = nil
    /// The roll call's result, as Congress words it ("Passed").
    var result: String? = nil
    /// The companion's number ("S. 1874") when the roll call is an identical bill's, not this bill's: the tally says
    /// whose vote it is.
    var onBill: String? = nil

    /// The House's, then the Senate's: from the roll call when there is one, else from the bill's counts.
    static func tallies(for bill: Bill) -> [CongressChamberTally] {
        let chambers: [(CongressChamber, Bill.OfficialChamberVote?, Int?, Int?)] = [
            (.house, bill.officialVotes?.house, bill.congressHouseYeaCount, bill.congressHouseNayCount),
            (.senate, bill.officialVotes?.senate, bill.congressSenateYeaCount, bill.congressSenateNayCount)
        ]
        return chambers.compactMap { chamber, vote, fallbackYea, fallbackNay in
            if let vote {
                return CongressChamberTally(
                    chamber: chamber,
                    yea: vote.yea,
                    nay: vote.nay,
                    present: vote.present,
                    notVoting: vote.notVoting,
                    result: vote.resultText?.trimmedNonEmpty
                )
            }
            guard let fallbackYea, let fallbackNay else { return nil }
            return CongressChamberTally(chamber: chamber, yea: fallbackYea, nay: fallbackNay)
        }
    }

    var chamberWord: String {
        CongressMemberLabel.chamberWord(chamber)
    }

    /// Present and Not voting are known.
    var hasOtherColumns: Bool {
        present != nil && notVoting != nil
    }

    /// "2 present · 6 not voting" under the bar (the docket face sets it in capitals); nil without them.
    var otherCaption: String? {
        guard let present, let notVoting else { return nil }
        return "\(present) present · \(notVoting) not voting"
    }

    /// "Yea 231", "Nay 196", "Present 2", "Not voting 6": the stacked form's figures (after the vote
    /// symbols), each kept on one line with no-break spaces.
    var stackedFigures: [String] {
        var parts = ["Yea \(yea)", "Nay \(nay)"]
        if let present { parts.append("Present \(present)") }
        if let notVoting { parts.append("Not voting \(notVoting)") }
        return parts.map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
    }

    /// "House: 231 Yea, 196 Nay, 2 present, 6 not voting." with the result after it, and for a companion's roll call
    /// whose vote it is: "… Passed. Vote on Senate bill 1874."
    var accessibilityLabel: String {
        var parts = ["\(yea) Yea", "\(nay) Nay"]
        if let present { parts.append("\(present) present") }
        if let notVoting { parts.append("\(notVoting) not voting") }
        var label = "\(chamberWord): \(parts.joined(separator: ", "))."
        if let result {
            label += " \(SpokenSentences.sentence(result))"
        }
        if let onBill {
            label += " \(SpokenSentences.sentence(AfterVoteCopy.companionVote(SpokenForm.billNumber(onBill))))"
        }
        return label
    }
}

/// A chamber's roll call set like a tally sheet (spec 4.45), in the first of three forms that fits:
///
/// 1. Four figure columns, YEA, NAY, PRESENT and NOT VOTING, only where they fit (a wide screen; never a
///    phone at the default text size).
/// 2. The phone form: two columns, "✓ YEA" and "✕ NAY" in the vote colours, a heavy header rule, the
///    chamber row with its figures, the split bar with its 50% tick, and "2 PRESENT · 6 NOT VOTING" under it.
/// 3. Stacked, at accessibility sizes and wherever two columns do not fit: the chamber, then "✓ Yea 231 ·
///    ✕ Nay 196 · Present 2 · Not voting 6" on its own line, then the bar.
///
/// A companion's roll call ends with whose vote it is, "VOTE ON S. 1874", in the docket face.
///
/// One VoiceOver element: "House: 231 Yea, 196 Nay, 2 present, 6 not voting."
struct CongressChamberTallyView: View {
    enum Form: CaseIterable {
        case automatic
        case columns
        case split
        case stacked
    }

    let tally: CongressChamberTally
    var form: Form = .automatic

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The chamber column's least width, and each figure column's (scaled with the figures).
    @ScaledMetric(relativeTo: .callout) private var chamberColumn: CGFloat = 88
    @ScaledMetric(relativeTo: .callout) private var wideFigureColumn: CGFloat = 84
    @ScaledMetric(relativeTo: .callout) private var figureColumn: CGFloat = 64

    static func identifier(for chamber: CongressChamber) -> String {
        "bill.congress.\(chamber.rawValue.lowercased())"
    }

    var body: some View {
        Group {
            switch form {
            case .columns: columns
            case .split: split
            case .stacked: stacked
            case .automatic:
                if dynamicTypeSize.isAccessibilitySize {
                    stacked
                } else if tally.hasOtherColumns {
                    ViewThatFits(in: .horizontal) {
                        columns
                        split
                        stacked
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        split
                        stacked
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tally.accessibilityLabel)
        .accessibilityIdentifier(Self.identifier(for: tally.chamber))
    }

    // MARK: Forms

    private var columns: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.s) {
                Color.clear
                    .frame(minWidth: chamberColumn, maxWidth: .infinity, maxHeight: 0)
                voteHead(.yea).frame(width: wideFigureColumn, alignment: .trailing)
                voteHead(.nay).frame(width: wideFigureColumn, alignment: .trailing)
                plainHead("Present").frame(width: wideFigureColumn, alignment: .trailing)
                plainHead("Not voting").frame(width: wideFigureColumn, alignment: .trailing)
            }
            HeavyRule(width: 1.5)
                .padding(.top, 6)
            HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.s) {
                chamberName
                    .frame(minWidth: chamberColumn, maxWidth: .infinity, alignment: .leading)
                figure(tally.yea).frame(width: wideFigureColumn, alignment: .trailing)
                figure(tally.nay).frame(width: wideFigureColumn, alignment: .trailing)
                figure(tally.present ?? 0).frame(width: wideFigureColumn, alignment: .trailing)
                figure(tally.notVoting ?? 0).frame(width: wideFigureColumn, alignment: .trailing)
            }
            .padding(.top, BillboardStyle.Space.s)
            CongressSplitBar(yea: tally.yea, nay: tally.nay)
                .padding(.top, BillboardStyle.Space.xs)
            resultLine
            companionLine
        }
    }

    private var split: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.s) {
                Color.clear
                    .frame(minWidth: chamberColumn, maxWidth: .infinity, maxHeight: 0)
                voteHead(.yea).frame(width: figureColumn, alignment: .trailing)
                voteHead(.nay).frame(width: figureColumn, alignment: .trailing)
            }
            HeavyRule(width: 1.5)
                .padding(.top, 6)
            HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.s) {
                chamberName
                    .frame(minWidth: chamberColumn, maxWidth: .infinity, alignment: .leading)
                figure(tally.yea).frame(width: figureColumn, alignment: .trailing)
                figure(tally.nay).frame(width: figureColumn, alignment: .trailing)
            }
            .padding(.top, BillboardStyle.Space.s)
            CongressSplitBar(yea: tally.yea, nay: tally.nay)
                .padding(.top, BillboardStyle.Space.xs)
            if let caption = tally.otherCaption {
                Text(caption)
                    .textRole(.docket)
                    .foregroundStyle(BillboardColors.dimText)
                    .fixedSize()
                    .padding(.top, 2)
            }
            resultLine
            companionLine
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 6) {
            chamberName
            stackedFigures
            CongressSplitBar(yea: tally.yea, nay: tally.nay)
            resultLine
            companionLine
        }
    }

    // MARK: Parts

    private var chamberName: some View {
        Text(tally.chamberWord)
            .textRole(.body)
            .foregroundStyle(BillboardColors.primaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// "✓ YEA" or "✕ NAY" in the vote colour: a column head is a symbol and a word.
    private func voteHead(_ choice: VoteChoice) -> some View {
        HStack(spacing: 3) {
            Image(systemName: choice.symbolName)
            Text(choice.title)
        }
        .textRole(.label)
        .foregroundStyle(choice.color)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func plainHead(_ title: String) -> some View {
        Text(title)
            .textRole(.label)
            .foregroundStyle(BillboardColors.secondaryText)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func figure(_ value: Int) -> some View {
        Text(value.formatted())
            .textRole(.figure)
            .foregroundStyle(BillboardColors.primaryText)
            .monospacedDigit()
            .fixedSize()
    }

    /// "✓ Yea 231 · ✕ Nay 196 · Present 2 · Not voting 6", wrapping as one line of figures.
    private var stackedFigures: some View {
        let figures = tally.stackedFigures
        // No-break spaces keep each symbol with its word and each "·" at the end of a line.
        let yea = Text("\(Image(systemName: VoteChoice.yea.symbolName))\u{00A0}\(figures[0])")
        let nay = Text("\(Image(systemName: VoteChoice.nay.symbolName))\u{00A0}\(figures[1])")
        let rest = figures.dropFirst(2).map { "\u{00A0}· \($0)" }.joined()
        return Text("\(yea)\u{00A0}· \(nay)\(rest)")
            .textRole(.figure)
            .foregroundStyle(BillboardColors.primaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var resultLine: some View {
        if let result = tally.result {
            Text(result)
                .textRole(.caption)
                .foregroundStyle(BillboardColors.secondaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, BillboardStyle.Space.xs)
        }
    }

    /// "VOTE ON S. 1874" under a companion's roll call, in the docket face and ink 3, as the tally's other docket line;
    /// the number kept on one line.
    @ViewBuilder
    private var companionLine: some View {
        if let onBill = tally.onBill {
            Text(BillSlipContent.printedBillNumbers(in: AfterVoteCopy.companionVote(onBill)))
                .textRole(.docket)
                .foregroundStyle(BillboardColors.dimText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, BillboardStyle.Space.xs)
        }
    }
}

/// A chamber without a roll call to show (a project decision of 2026-12-21): the chamber's name as the tally sets it,
/// body in ink, then the line that says why, body in ink 2, wrapping and never truncated, a companion's number kept on
/// one line. A chamber that has not voted on the measure is greyed whole: its name and line in ink 3 with an empty
/// tally bar between them (`TallyBlankBar`, outlined in rule 2: no split bar, no vote colour, no zeros). One VoiceOver
/// element, read as the line, which names the chamber: "The House hasn't voted on it yet."
struct CongressChamberLineView: View {
    let line: BillOfficialVotesSection.ChamberLine

    private var isGrey: Bool { line.kind == .notVotedYet }

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
            Text(CongressMemberLabel.chamberWord(line.chamber))
                .textRole(.body)
                .foregroundStyle(isGrey ? BillboardColors.dimText : BillboardColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            if isGrey {
                TallyBlankBar()
            }
            Text(BillSlipContent.printedBillNumbers(in: line.text))
                .textRole(.body)
                .foregroundStyle(isGrey ? BillboardColors.dimText : BillboardColors.secondaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.accessibilityLabel)
        .accessibilityIdentifier(line.identifier)
    }
}

/// How one member voted (spec 4.45): the party disc, the name, the docket affiliation led by the party
/// letter ("D · SENATE · VA"), and the position: "✓ Yea" or "✕ Nay" in the vote colour, Present and Not
/// voting as plain words. The user's own members carry an ink tag under the name, "Your senator" or "Your
/// representative" (UX-39a), or "Held your seat then", and a row that opens the member's page ends in the chevron. At
/// accessibility sizes each part takes its own line. One VoiceOver element: "Senator Tim Kaine, Democrat, Virginia, your
/// senator, Yea".
struct CongressMemberVoteRow: View {
    let member: Bill.OfficialVoteMember
    /// The member's name as the row prints and VoiceOver reads it, "Tim Kaine" (`RollCallMemberNames`). The roll call's
    /// party and state stay only on two members who would otherwise read the same.
    let name: String
    let chamber: CongressChamber
    /// The user's senator or House member, now or on the day of the vote, tagged as such.
    var yourRole: YourMemberRole?
    /// The row is a link to the member's page.
    var opensPage = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The party disc stands beside the name with its letter in the affiliation, at 19 pt (spec 3.14).
    @ScaledMetric(relativeTo: .callout) private var discSize: CGFloat = 19

    /// A roll-call position as the page words it: Yea for "Yea", "Yes" and "Aye", Nay for "Nay" and "No"
    /// (one word per concept), "Not voting" in sentence case, anything else as Congress gave it.
    static func position(_ raw: String) -> (choice: VoteChoice?, word: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "yea", "yes", "aye": return (.yea, VoteChoice.yea.title)
        case "nay", "no": return (.nay, VoteChoice.nay.title)
        case "not voting": return (nil, "Not voting")
        case "present": return (nil, "Present")
        default: return (nil, trimmed)
        }
    }

    private var party: PoliticalParty? {
        PoliticalParty.from(raw: member.party)
    }

    var affiliation: String? {
        CongressMemberLabel.affiliation(party: party, state: member.state, district: member.district, chamber: chamber)
    }

    /// "Representative Jordan Ellis, Republican, Texas's 7th district, Yea", in the one spoken form
    /// (`CongressMemberLabel.spokenDescription`).
    var accessibilityLabel: String {
        let who = CongressMemberLabel.spokenDescription(
            name: name,
            party: party,
            state: member.state,
            district: member.district,
            chamber: chamber
        )
        let parts = [who, yourRole?.spoken, Self.position(member.votePosition).word]
        return parts.compactMap { $0.trimmedNonEmpty }.joined(separator: ", ")
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
                    HStack(alignment: .center, spacing: BillboardStyle.Space.s) {
                        disc
                        nameText
                    }
                    affiliationText
                    roleTag
                    // The chevron ends the last line, so the name keeps the line's width.
                    HStack(alignment: .center, spacing: BillboardStyle.Space.s) {
                        positionLabel
                        if opensPage {
                            Spacer(minLength: BillboardStyle.Space.s)
                            RowChevron()
                        }
                    }
                }
            } else {
                HStack(alignment: .center, spacing: BillboardStyle.Space.s) {
                    disc
                    VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.s) {
                                nameText.fixedSize()
                                affiliationText.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                nameText
                                affiliationText
                            }
                        }
                        roleTag
                    }
                    Spacer(minLength: BillboardStyle.Space.s)
                    positionLabel
                        .fixedSize()
                    if opensPage {
                        RowChevron()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    @ViewBuilder
    private var disc: some View {
        if let party {
            PartyDisc(party: party, diameter: discSize, ringColor: nil)
                .accessibilityHidden(true)
        }
    }

    /// "YOUR SENATOR" with the `person` glyph, in ink: no hue, as every index tag.
    @ViewBuilder
    private var roleTag: some View {
        if let yourRole {
            IndexTag(title: yourRole.tagTitle, systemImage: "person")
        }
    }

    private var nameText: some View {
        Text(name)
            .textRole(.body)
            .foregroundStyle(BillboardColors.primaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var affiliationText: some View {
        if let affiliation {
            Text(CongressMemberLabel.docketText(affiliation))
                .textRole(.docket)
                .foregroundStyle(BillboardColors.dimText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "✓ Yea", "✕ Nay" in the vote colour; "Present", "Not voting" in ink 2.
    private var positionLabel: some View {
        let position = Self.position(member.votePosition)
        let choice = position.choice
        return HStack(spacing: 3) {
            if let choice {
                Image(systemName: choice.symbolName)
                    .accessibilityHidden(true)
            }
            Text(position.word)
        }
        .textRole(.subheadline)
        .foregroundStyle(choice?.color ?? BillboardColors.secondaryText)
    }
}
