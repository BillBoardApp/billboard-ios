import SwiftUI

// MARK: - What happens next (UX-41 concept 1)
//
// Right after a vote made on the bill page, in place of Compare with Congress (the rebuild UX-34 N1 offered): the
// bill's latest action, the person's own members of Congress and how each voted on this bill under their own vote,
// and whether they'll be told when Congress acts. A project decision of 2026-11-23 approved the block and
// its words (`AfterVoteCopy`). It shows official Congress data and the person's own vote, never another user's, so
// INT-11 does not seal it.

/// What the What happens next block says after a vote made on the page (UX-41 concept 1), worked out from the bill,
/// the vote, the person's members and their notification settings, so it is tested without a page.
///
/// It reads each chamber as How Congress voted shows it (`BillOfficialVotesSection.entries`), so the two never
/// disagree: the same chambers (a simple resolution only its own), this bill's own record before a companion group's
/// other member's, the same roll call for the person's members, and the same words for a passage without a recorded
/// vote. It never says a chamber has no recorded vote unless it knows: a chamber whose vote How Congress voted says is
/// not in yet or not known (a recorded vote no roll call holds yet, a companion not loaded, a passage known only from
/// the President, a full page of actions) gets no line. A representative missing from their chamber's roll call (sworn
/// in later) gets no row, never "Not voting", and the person's members are not listed while the members manifest has
/// not loaded.
///
/// Neutral by construction: only the "You" row depends on the vote, the members come in roster order, and nothing
/// compares the vote with theirs. The link to their offices is the same after every vote and names no bill.
struct AfterVoteSummary: Equatable {
    /// What the page knows of the person's members of Congress.
    enum Representatives {
        /// The profile has loaded and has no state.
        case noAddress
        /// The profile, or the members manifest, has not loaded: Your representatives is left out until it has.
        case notLoaded
        /// The person's state and district, and the members manifest (`CongressMembersManifestStore.items`).
        case known(state: String, district: String, manifest: [CongressMemberManifestItem])
    }

    /// The bill's last action as Congress words it, and its date.
    struct LatestAction: Equatable {
        let text: String
        /// "Oct 27", with the year when it is not this year; nil when the action has no date.
        let date: String?
        /// "October 27".
        let spokenDate: String?

        /// "Latest action: Referred to the Committee on Energy and Commerce. October 27."
        var accessibilityLabel: String {
            "\(AfterVoteCopy.latestActionLabel): \(SpokenSentences.join([text, spokenDate]))"
        }
    }

    /// One of the person's members, as their chamber's roll call on this bill records them.
    struct MemberRow: Equatable, Identifiable {
        let member: Bill.OfficialVoteMember
        /// "Tim Kaine", as How Congress voted and the Congress tab name them (`RollCallMemberNames`).
        let name: String
        let chamber: CongressChamber

        var id: String { member.bioguideId.uppercased() }

        /// How Congress voted's row for the member, with no "your senator" tag: the subhead says whose they are.
        private var row: CongressMemberVoteRow {
            CongressMemberVoteRow(member: member, name: name, chamber: chamber)
        }

        /// "✓ Yea", "✕ Nay", "Present" or "Not voting", worded as How Congress voted words them.
        var position: (choice: VoteChoice?, word: String) {
            CongressMemberVoteRow.position(member.votePosition)
        }

        /// "D · Senate · VA": the party as a letter.
        var affiliation: String? { row.affiliation }

        /// "Senator Tim Kaine, Democrat, Virginia, Nay".
        var accessibilityLabel: String { row.accessibilityLabel }
    }

    /// Your representatives: the person's vote, then their members.
    struct RepresentativesPart: Equatable {
        /// The "You" row.
        let you: VoteChoice
        /// Their senators in roster order, then their House member (`CongressTabModel.representatives`), each on
        /// their own chamber's roll call by How Congress voted's rule (`YourMembersOnRollCalls`).
        let members: [MemberRow]
        /// "Add your address in Profile to see how your representatives voted." under the "You" row.
        let asksForAddress: Bool
    }

    /// One chamber as How Congress voted shows it (`BillOfficialVotesSection.ChamberEntry`), read for this block.
    enum ChamberRecord: Equatable {
        /// A recorded vote, this bill's or a companion's, with its roll call when the bill carries one (only the counts
        /// otherwise).
        case recorded(Bill.OfficialChamberVote?)
        /// Passed with no recorded vote, in How Congress voted's words, which say how and name a companion: "The Senate
        /// passed S. 1874 by unanimous consent, so there are no member votes."
        case passedWithoutRecordedVote(String)
        /// Not voted on yet, or voted down without a recorded vote.
        case noRecordedVote
        /// Not known: a recorded vote that no roll call holds yet, a companion not loaded, a passage known only from
        /// the President, or a full page of actions. The chamber gets no line.
        case unknown

        init(_ entry: BillOfficialVotesSection.ChamberEntry) {
            switch entry {
            case .rollCall(_, let vote):
                self = .recorded(vote)
            case .line(let line):
                switch line.kind {
                case .passedWithoutRecordedVote: self = .passedWithoutRecordedVote(line.text)
                case .failedWithoutRecordedVote, .notVotedYet: self = .noRecordedVote
                case .recordedVotePending, .notKnown: self = .unknown
                }
            }
        }
    }

    let latestAction: LatestAction?
    /// Nil while the person's profile or the members manifest has not loaded.
    let representatives: RepresentativesPart?
    /// "The Senate hasn't held a recorded vote on this bill.", House first; or "Congress hasn't held a recorded vote on
    /// this bill yet." for both.
    let chamberLines: [String]
    /// "You'll get notified when Congress acts on it.", or why this device won't be; nil when the bill is watched (the
    /// Watch row says it), while the vote is not saved yet (APPF-30), and on a bill of a Congress that has ended.
    let promise: String?
    /// The person's senators and House member, for the sheet that Contact your representatives opens. Empty, and then there
    /// is no link, while they are not known and while the members manifest carries nobody's website or phone number.
    let contacts: [CongressMemberManifestItem]

    /// - Parameters:
    ///   - companions: a companion group's other members, each with its loaded bill with details, or nil while it is
    ///     not loaded; empty for a bill in no group.
    ///   - block: why notifications can't reach this device for a bill the person follows
    ///     (`BillWatchNotificationBlock.make(…, isWatching: true, …)`: nothing asks for iOS's permission after a vote).
    ///   - isWatching: the bill, or a member of its group, is watched.
    ///   - isVoteSaved: the vote is not marked "Not saved yet" (APPF-30).
    ///   - now: when the page is drawn, which says the Congress in office.
    init(
        bill: Bill,
        vote: VoteChoice,
        representatives: Representatives,
        companions: [BillOfficialVotesSection.Companion] = [],
        block: BillWatchNotificationBlock?,
        isWatching: Bool,
        isVoteSaved: Bool,
        now: Date = CongressCalendar.now(),
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) {
        // One rule for an ended Congress, How Congress voted's (`YourMembersOnRollCalls`): it picks the seats, and it
        // drops the promise and the "yet" line.
        let seats = Self.seats(representatives, billCongress: BillOfficialVotesSection.congress(of: bill), now: now)
        let isFromEndedCongress = seats.isFromEndedCongress
        // Each chamber as How Congress voted shows it, House first.
        let records = BillOfficialVotesSection.entries(for: bill, companions: companions, now: now).map { entry in
            (entry.chamber, ChamberRecord(entry))
        }

        latestAction = Self.latestAction(for: bill, now: now, locale: locale, timeZone: timeZone)
        self.representatives = Self.representativesPart(
            representatives,
            vote: vote,
            seats: seats,
            records: Dictionary(records, uniquingKeysWith: { first, _ in first })
        )
        chamberLines = Self.chamberLines(records, isFromEndedCongress: isFromEndedCongress)
        promise = isWatching || !isVoteSaved || isFromEndedCongress ? nil : AfterVoteCopy.promise(blockedBy: block)
        contacts = Self.contacts(representatives)
    }

    private static func contacts(_ representatives: Representatives) -> [CongressMemberManifestItem] {
        guard case let .known(state, district, manifest) = representatives, manifest.carriesContacts else { return [] }
        return CongressTabModel.representatives(state: state, district: district, in: manifest)
    }

    // MARK: Latest action

    /// The page's LATEST ACTION (`BillCompanionMemberRow.latestAction(for:)`'s choice: the last action of the
    /// timeline, in Congress's words), with the short date; nil when no action has text.
    static func latestAction(for bill: Bill, now: Date, locale: Locale, timeZone: TimeZone) -> LatestAction? {
        guard let action = BillDisplayFormatting.timelineActions(bill.actions).last,
              let text = BillDisplayFormatting.timelineText(for: action) else { return nil }
        let raw = action.actionDate?.trimmedNonEmpty
        guard let raw, let date = FlexibleISO8601.parse(raw) else {
            return LatestAction(text: text, date: nil, spokenDate: nil)
        }
        // A calendar day ("2026-10-27") is read in UTC, so it never moves to the day before.
        let isCalendarDay = raw.count == 10 && !raw.contains("T")
        let zone = isCalendarDay ? TimeZone(secondsFromGMT: 0) ?? timeZone : timeZone
        let (printed, spoken) = DocketDate.monthDay(date, now: now, locale: locale, timeZone: zone, nowTimeZone: timeZone)
        return LatestAction(text: text, date: printed, spokenDate: spoken)
    }

    // MARK: Your representatives

    /// How Congress voted's tags for the person's members (`YourMembersOnRollCalls`), which also say whether the bill's
    /// Congress has ended (an unknown Congress counts as ended). With no members known, none are tagged.
    private static func seats(_ representatives: Representatives, billCongress: Int?, now: Date) -> YourMembersOnRollCalls {
        guard case let .known(state, district, manifest) = representatives else {
            return YourMembersOnRollCalls(state: "", district: "", manifest: [], billCongress: billCongress, now: now)
        }
        return YourMembersOnRollCalls(state: state, district: district, manifest: manifest, billCongress: billCongress, now: now)
    }

    private static func representativesPart(
        _ representatives: Representatives,
        vote: VoteChoice,
        seats: YourMembersOnRollCalls,
        records: [CongressChamber: ChamberRecord]
    ) -> RepresentativesPart? {
        switch representatives {
        case .notLoaded:
            return nil
        case .noAddress:
            return RepresentativesPart(you: vote, members: [], asksForAddress: true)
        case let .known(state, district, manifest):
            guard !state.uppercasedTrimmed.isEmpty else {
                return RepresentativesPart(you: vote, members: [], asksForAddress: true)
            }
            guard !manifest.isEmpty else { return nil }
            let members = Self.members(
                CongressTabModel.representatives(state: state, district: district, in: manifest),
                seats: seats,
                records: records
            )
            return RepresentativesPart(you: vote, members: members, asksForAddress: false)
        }
    }

    /// The person's members on this bill's roll calls, in the order of `representatives`
    /// (`CongressTabModel.representatives`): each on their own chamber's roll call, in the person's seat once the
    /// bill's Congress has ended (`seats`, the rule that tags them in How Congress voted). Each is named as How Congress
    /// voted names them (`RollCallMemberNames`): by the members manifest, but for a vote that may be their
    /// predecessor's. One missing from the roll call is left out.
    static func members(
        _ representatives: [CongressMemberManifestItem],
        seats: YourMembersOnRollCalls,
        records: [CongressChamber: ChamberRecord]
    ) -> [MemberRow] {
        representatives.compactMap { representative in
            let chamber: CongressChamber = representative.chamberNormalized == CongressChamber.senate.rawValue ? .senate : .house
            guard case .recorded(let rollCall)? = records[chamber], let rollCall else { return nil }
            let id = representative.id.uppercased()
            guard let row = rollCall.members.first(where: { $0.bioguideId.uppercased() == id }),
                  seats.role(of: row, in: chamber) != nil else { return nil }
            let date = rollCall.actionDate
            let name = RollCallMemberNames.manifestName(of: representative, onRollCallOf: date)
                ?? RollCallMemberNames(rollCall.members, date: date, manifest: [:]).name(of: row)
            return MemberRow(member: row, name: name, chamber: chamber)
        }
    }

    // MARK: Chambers

    /// The chambers a bill goes through: a simple resolution only its own, every other bill both. House first.
    static func chambers(of bills: [Bill]) -> [CongressChamber] {
        let chambers = Set(bills.flatMap { chambers(ofType: typeCode(of: $0)) })
        return [CongressChamber.house, .senate].filter(chambers.contains)
    }

    /// The chambers a measure of type `typeCode` goes through: "hres" the House, "sres" the Senate, any other (or none
    /// known) both. House first.
    static func chambers(ofType typeCode: String?) -> [CongressChamber] {
        switch typeCode {
        case "hres": return [.house]
        case "sres": return [.senate]
        default: return [.house, .senate]
        }
    }

    /// The bill's type code ("hres"): from its type and number or its guid (`Bill.billTypeCode`), else its type as
    /// the manifest writes it ("house-resolution" is "hres", `BillsStore.normalizedBillType`). Nil when neither says.
    static func typeCode(of bill: Bill) -> String? {
        bill.billTypeCode ?? BillsStore.normalizedBillType(bill.billType)
    }

    /// The bill carries a roll call for `chamber`, or its counts (How Congress voted's `CongressChamberTally`).
    static func hasRecordedVote(in chamber: CongressChamber, _ bill: Bill) -> Bool {
        CongressChamberTally.tallies(for: bill).contains { $0.chamber == chamber }
    }

    /// The actions show `chamber` passed the bill, read as `EndedCongress.actionsShowPassage` reads them: the chamber's
    /// passage code, or the bill reaching the President, which both chambers passed.
    static func actionsShowPassage(in chamber: CongressChamber, _ actions: [Bill.BillAction]) -> Bool {
        let code = passageCode(of: chamber)
        return actions.contains { action in
            let type = trimmed(action.type).lowercased()
            return trimmed(action.actionCode) == code || type == "president" || type == "veto"
        }
    }

    // MARK: How a chamber decided without a recorded vote

    /// How a chamber decided a measure without a recorded vote, as its passage or failure action words it.
    enum FloorMethod: Equatable {
        /// "by Unanimous Consent", or the House's "without objection".
        case unanimousConsent
        /// "by voice vote".
        case voiceVote
        /// The action does not say how.
        case unstated
    }

    /// What one bill's own roll calls and actions say of `chamber`. How Congress voted reads each bill of a companion
    /// group with it.
    enum ChamberEvidence: Equatable {
        case rollCall
        case recordedVotePending
        case passedWithoutRecordedVote(FloorMethod)
        /// The chamber passed the measure, known only from the measure reaching the President or a veto: its passage
        /// action, which says how, is not stored.
        case passageNotStored
        case failedWithoutRecordedVote(FloorMethod)
        case none
    }

    /// The first of these that holds: the bill's roll call (or counts) in `chamber`; its passage there, read from the
    /// passage action alone (`outcomeTexts`): a recorded vote no roll call here holds yet when those words name one,
    /// else how it passed without one, or not stored when only the President or a veto shows it; its failure there
    /// (codes 9000 and 18000), the same way; an action that mentions the chamber's recorded vote no roll call here holds
    /// yet; else nothing. So another action's recorded vote (on cloture, on the other chamber's amendment) never hides
    /// how the chamber passed the measure.
    static func evidence(of chamber: CongressChamber, on bill: Bill) -> ChamberEvidence {
        if hasRecordedVote(in: chamber, bill) { return .rollCall }
        let mentioned = mentionsRecordedVote(in: chamber, bill.actions)
        if actionsShowPassage(in: chamber, bill.actions) {
            let texts = outcomeTexts(code: passageCode(of: chamber), in: chamber, bill.actions)
            if texts.isEmpty { return mentioned ? .recordedVotePending : .passageNotStored }
            if namesRecordedVote(texts) { return .recordedVotePending }
            return .passedWithoutRecordedVote(floorMethod(in: chamber, texts))
        }
        let failure = outcomeTexts(code: failureCode(of: chamber), in: chamber, bill.actions)
        if !failure.isEmpty {
            if namesRecordedVote(failure) { return .recordedVotePending }
            return .failedWithoutRecordedVote(floorMethod(in: chamber, failure))
        }
        return mentioned ? .recordedVotePending : .none
    }

    /// The words of `chamber`'s newest action coded `code` (the Library of Congress's "Passed/agreed to in House: On
    /// passage Passed without objection."), and of the same day's action in which the chamber itself words it (the
    /// House's "On passage Passed without objection.", a House floor code; the Senate's, no code). Never another
    /// action, whatever it says: "Considered by unanimous consent.", "Measure laid before Senate by unanimous consent."
    /// or "Motion to reconsider laid on the table Agreed to without objection." the same day are not how the measure
    /// passed. Empty without the coded action.
    static func outcomeTexts(code: String, in chamber: CongressChamber, _ actions: [Bill.BillAction]) -> [String] {
        guard let index = actions.firstIndex(where: { trimmed($0.actionCode) == code }) else { return [] }
        let coded = actions[index]
        let text = trimmed(coded.text)
        let quoted = comparable(text.replacingOccurrences(of: outcomePrefixPattern, with: "", options: [.regularExpression, .caseInsensitive]))
        guard !quoted.isEmpty else { return [text] }
        let own = actions.indices.filter { other in
            let action = actions[other]
            let source = trimmed(action.actionCode)
            let isChambers = chamber == .house ? source.hasPrefix("H") : source.isEmpty
            return other != index && isChambers && action.actionDate == coded.actionDate
                && comparable(trimmed(action.text)).hasPrefix(quoted)
        }
        return [text] + own.map { trimmed(actions[$0].text) }
    }

    /// The method the words name: unanimous consent (or, in the House, "without objection"), else a voice vote, else
    /// `.unstated`.
    private static func floorMethod(in chamber: CongressChamber, _ texts: [String]) -> FloorMethod {
        let words = texts.joined(separator: " ")
        func says(_ pattern: String) -> Bool {
            words.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        if says(#"\bunanimous\s+consent\b"#) { return .unanimousConsent }
        if chamber == .house, says(#"\bwithout\s+objection\b"#) { return .unanimousConsent }
        if says(#"\bvoice\s+vote\b"#) { return .voiceVote }
        return .unstated
    }

    /// The Library of Congress's lead-in to the words it quotes: "Passed/agreed to in House: ", "Passed Senate: ",
    /// "Agreed to in Senate: ", "Failed of passage/not agreed to in House ".
    private static let outcomePrefixPattern =
        #"^(?:(?:passed/agreed to|agreed to|passed|failed of passage/not agreed to|failed of passage) in (?:the )?(?:house|senate)\s*:?|(?:passed|agreed to) (?:house|senate)\s*:)\s*"#

    /// Text compared as words: lower case, no parenthetical ("(text: CR H3767)"), single spaces, no closing full stop.
    private static func comparable(_ text: String) -> String {
        let bare = text.replacingOccurrences(of: #"\([^()]*\)"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .lowercased()
        return bare.hasSuffix(".") ? String(bare.dropLast()).trimmingCharacters(in: .whitespaces) : bare
    }

    // MARK: Recorded votes in the actions

    /// An action mentions a recorded vote in `chamber`, as the server's roll-call search reads action text. A House
    /// roll call ("(Roll no. 150)") and a Senate one ("Yea-Nay Vote. 51 - 43. Record Vote Number: 623.") name their
    /// chamber by their form, whatever else the text says: a House floor action often does not name the House.
    /// Other words for a recorded vote (yeas and nays, a recorded vote, a roll call) count for the chamber whose
    /// action it is, never for a chamber it only names: a House action ("H…" or "E…" code), including one about "the
    /// Senate amendments", is the House's; a Senate action (no code) the Senate's; the Library of Congress's passage and
    /// failure codes their chamber's; any other Library of Congress action each chamber it names. A committee's own vote
    /// ("Ordered to be Reported by the Yeas and Nays: 26 - 16.") is not its chamber's.
    static func mentionsRecordedVote(in chamber: CongressChamber, _ actions: [Bill.BillAction]) -> Bool {
        actions.contains { recordedVoteChambers(of: $0).contains(chamber) }
    }

    /// The chambers whose recorded vote `action` may mention: none when it mentions no recorded vote.
    static func recordedVoteChambers(of action: Bill.BillAction) -> Set<CongressChamber> {
        let text = trimmed(action.text)
        func matches(_ pattern: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        if matches(houseRollCallPattern) { return [.house] }
        if matches(senateRecordVotePattern) { return [.senate] }
        guard matches(recordedVotePattern), trimmed(action.type).lowercased() != "committee" else { return [] }
        let code = trimmed(action.actionCode)
        if code.isEmpty { return [.senate] }
        if code.hasPrefix("H") || code.hasPrefix("E") { return [.house] }
        if code == passageCode(of: .house) || code == failureCode(of: .house) { return [.house] }
        if code == passageCode(of: .senate) || code == failureCode(of: .senate) { return [.senate] }
        return Set([CongressChamber.house, .senate].filter { text.contains(CongressMemberLabel.chamberWord($0)) })
    }

    /// The words name a recorded vote in any form: a passage or failure that was not without one.
    private static func namesRecordedVote(_ texts: [String]) -> Bool {
        let words = texts.joined(separator: " ")
        return [houseRollCallPattern, senateRecordVotePattern, recordedVotePattern].contains { pattern in
            words.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// The House Clerk's roll call: "(Roll no. 150)".
    private static let houseRollCallPattern = #"\broll\s+no\.?\s*\d"#
    /// The Senate's: "by Yea-Nay Vote. 51 - 43. Record Vote Number: 623."
    private static let senateRecordVotePattern = #"\brecord\s+vote\s+(number|no\.?)\s*:?\s*\d|\byea[-\s]?nay\s+vote\b"#
    private static let recordedVotePattern = #"\byeas?\s+and\s+nays?\b|\broll\s*call\b|\brecord(ed)?\s+vote\b"#

    private static func passageCode(of chamber: CongressChamber) -> String {
        chamber == .house ? EndedCongress.housePassageCode : EndedCongress.senatePassageCode
    }

    private static func failureCode(of chamber: CongressChamber) -> String {
        chamber == .house ? EndedCongress.houseFailureCode : EndedCongress.senateFailureCode
    }

    // MARK: Lines

    /// One line per chamber with no recorded vote or a passage without one, House first; "Congress hasn't held a
    /// recorded vote on this bill yet." when both chambers have none, except on a bill of a Congress that has ended,
    /// which keeps the two lines (the page's ENDED stamp and note say the rest). A passage says how in How Congress
    /// voted's words (`AfterVoteCopy.passedWithoutRecordedVote`): "The Senate passed it by unanimous consent, so there
    /// are no member votes.", "agreed to it" for a resolution, "passed S. 1874" for a companion's.
    static func chamberLines(_ records: [(CongressChamber, ChamberRecord)], isFromEndedCongress: Bool) -> [String] {
        if records.count == 2, records.allSatisfy({ $0.1 == .noRecordedVote }), !isFromEndedCongress {
            return [AfterVoteCopy.noRecordedVoteYet]
        }
        return records.compactMap { chamber, record in
            switch record {
            case .noRecordedVote: return AfterVoteCopy.noRecordedVote(in: chamber)
            case .passedWithoutRecordedVote(let line): return line
            case .recorded, .unknown: return nil
            }
        }
    }

    private static func trimmed(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What happens next (UX-41 concept 1): right after a vote made on the page, between Results and Done. LATEST ACTION
/// as the page's ledgers set it; Your representatives, a subhead over the "You" row and the person's members, each a
/// name, the docket affiliation led by the party letter and the position; the chamber lines; the promise; and last a text
/// link that opens the offices of the person's members in a sheet (`ContactRepresentativesSheet`). Ink only, but for the
/// vote symbols and words in their colours: no party colour, no agree or disagree words. It fades in with the post-vote
/// block (nothing moves) and the promise with the not-saved strip's 0.2 s cross-fade; with Reduce Motion both appear at
/// once. No haptic.
///
/// VoiceOver reads the title (a header), the latest action, the subhead (a header), "You, Yea.", each member
/// ("Senator Tim Kaine, Democrat, Virginia, Nay"), then the lines and the link.
struct BillAfterVoteSection: View {
    let summary: AfterVoteSummary
    var showsRule = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsContacts = false

    static let youIdentifier = "bill.afterVote.you"
    static let contactIdentifier = "bill.afterVote.contact"

    var body: some View {
        RecordSection(AfterVoteCopy.title, showsRule: showsRule) {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
                if let latest = summary.latestAction {
                    latestActionRow(latest)
                }
                if let part = summary.representatives {
                    representatives(part)
                }
                if !summary.chamberLines.isEmpty {
                    VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
                        ForEach(summary.chamberLines, id: \.self) { line in
                            // A companion's number kept on one line, and read as How Congress voted reads it.
                            note(BillSlipContent.printedBillNumbers(in: line))
                                .accessibilityLabel(BillSlipContent.spokenBillNumbers(in: line))
                        }
                    }
                }
                if let promise = summary.promise {
                    note(promise)
                        .transition(reduceMotion ? .identity : .opacity)
                }
                if !summary.contacts.isEmpty {
                    contactLink
                }
            }
        }
        .transition(reduceMotion ? .identity : .opacity)
    }

    /// "Contact your representatives" (a project decision of 2026-12-22).
    private var contactLink: some View {
        Button {
            showsContacts = true
        } label: {
            Text(MemberContactCopy.representativesTitle)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(BillboardButtonStyle(kind: .textLink))
        .accessibilityIdentifier(Self.contactIdentifier)
        .sheet(isPresented: $showsContacts) {
            ContactRepresentativesSheet(members: summary.contacts)
        }
    }

    private func latestActionRow(_ latest: AfterVoteSummary.LatestAction) -> some View {
        LedgerRow(label: AfterVoteCopy.latestActionLabel, column: .inCongress, accessibilityLabel: latest.accessibilityLabel) {
            Text(latest.text)
                .textRole(.body)
                .foregroundStyle(BillboardColors.primaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let date = latest.date {
                Text(date)
                    .textRole(.caption)
                    .foregroundStyle(BillboardColors.dimText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func representatives(_ part: AfterVoteSummary.RepresentativesPart) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(AfterVoteCopy.representativesTitle)
                .textRole(.name)
                .foregroundStyle(BillboardColors.primaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, BillboardStyle.Space.xs)
            AfterVotePositionRow(
                name: AfterVoteCopy.you,
                affiliation: nil,
                choice: part.you,
                word: part.you.title,
                accessibilityLabel: AfterVoteCopy.youAccessibilityLabel(part.you)
            )
            .accessibilityIdentifier(Self.youIdentifier)
            ForEach(part.members) { row in
                HairlineRule()
                let position = row.position
                AfterVotePositionRow(
                    name: row.name,
                    affiliation: row.affiliation,
                    choice: position.choice,
                    word: position.word,
                    accessibilityLabel: row.accessibilityLabel
                )
            }
            if part.asksForAddress {
                note(AfterVoteCopy.addAddress)
                    .padding(.top, BillboardStyle.Space.s)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .textRole(.body)
            .foregroundStyle(BillboardColors.secondaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One row of Your representatives: a name, with a member's docket affiliation under it ("D · SENATE · VA", the party
/// as a letter), and the position at the trailing edge: "✓ Yea" or "✕ Nay" in the vote colour, the Abstain mark and
/// word, "Present" and "Not voting" as plain words in ink 2. At the accessibility sizes the position takes a line of
/// its own. One VoiceOver element.
private struct AfterVotePositionRow: View {
    let name: String
    let affiliation: String?
    let choice: VoteChoice?
    let word: String
    let accessibilityLabel: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
                    identity
                    position
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.s) {
                    identity
                    Spacer(minLength: BillboardStyle.Space.s)
                    position
                        .fixedSize()
                }
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .textRole(.body)
                .foregroundStyle(BillboardColors.primaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let affiliation {
                Text(CongressMemberLabel.docketText(affiliation))
                    .textRole(.docket)
                    .foregroundStyle(BillboardColors.dimText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var position: some View {
        HStack(spacing: 3) {
            if let choice {
                Image(systemName: choice.symbolName)
                    .accessibilityHidden(true)
            }
            Text(word)
        }
        .textRole(.subheadline)
        .foregroundStyle(choice?.color ?? BillboardColors.secondaryText)
    }
}
