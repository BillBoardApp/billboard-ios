import SwiftUI

// MARK: - Bill content sections of `BillDetail`
//
// The bill page is set as a document (Civic Record spec 4.28 to 4.34): front matter like a printed bill
// over a thin-thick double rule, then ruled sections (`RecordSection`) with no boxes. Every section takes
// `showsRule`, which the page turns off for the first section under the double rule (spec 3.5).

// MARK: - Front matter

/// The top of the bill page (spec 4.29), like a printed bill: the docket line (number, chamber and the
/// status stamp, a decided bill's included), the plain-language title, the official "To…" title in upright
/// New York, "In the news" with its reason, the last-updated time, a line for a bill on one of the House's weekly lists
/// (`HouseLists`, from the environment), and the double rule. For a companion
/// group (APPF-23) the docket line has every member's number and the group's status lead ("S. 456 PASSED"). A Passed
/// bill, or lead, that has passed only one chamber is stamped PASSED HOUSE or PASSED SENATE (UX-38). A vetoed bill,
/// or a group whose lead is vetoed, is stamped VETOED (project decision 2026-11-19). A bill whose Congress ended
/// without becoming law (REL-46) has the note under its titles, in the caption face in `ink3`, with how far a passed
/// bill got ("Passed the House only.") above it; a New or Updated one is stamped ENDED WITH THE 119TH CONGRESS.
struct BillFrontMatter: View {
    /// What the front matter shows, worked out from the bill so it can be drawn and tested without a store.
    struct Content: Equatable {
        /// The bill number, or a companion group's numbers, primary first; empty when unknown.
        var numbers: [String]
        var status: BillStatus
        /// The bill, or the group's status lead, is vetoed: the stamp reads VETOED unless the status is Finalized.
        var vetoed = false
        /// The Congress the bill (or the group's lead) ended with, when it has no outcome: the stamp reads ENDED WITH
        /// THE 119TH CONGRESS (REL-46).
        var endedCongress: Int?
        /// An older bill's Congress, "119th": the docket line prints it after the chamber (REL-46).
        var congressTag: String?
        /// The member whose status the group shows, when it is not the primary.
        var companionLead: String? = nil
        /// The one chamber that passed the bill (or the group's lead), when it is Passed and has passed only that one
        /// (`Bill.passedOneChamberOnly`, UX-38): the stamp reads PASSED HOUSE, or "S. 456 PASSED SENATE".
        var passedChamber: PassedChamber? = nil
        var title: String
        var officialTitle: String? = nil
        var isInTheNews = false
        /// Why the bill is in the news ("Featured in the news this week"), when the bill says.
        var newsReason: String? = nil
        /// When the bill's record was last stored (`Bill.storedAt`).
        var lastUpdated: Date? = nil
        /// "Passed the House only." over the ended note, for a passed bill from February 1 (`Bill.oneChamberLine(at:)`).
        var oneChamberLine: String?
        /// "The 119th Congress ended on January 3, 2027. This bill did not become law. To move forward it would have
        /// to be introduced again." (`Bill.endedNote(at:)`, REL-46).
        var endedNote: String?
        /// False when the bill (or the group's status lead) is New but was not introduced inside the history-window
        /// setting: the docket line then has no stamp (UX-29, approved 2026-11-23).
        var showsNewStamp = true

        init(
            numbers: [String],
            status: BillStatus,
            vetoed: Bool = false,
            endedCongress: Int? = nil,
            congressTag: String? = nil,
            companionLead: String? = nil,
            passedChamber: PassedChamber? = nil,
            title: String,
            officialTitle: String? = nil,
            isInTheNews: Bool = false,
            newsReason: String? = nil,
            lastUpdated: Date? = nil,
            oneChamberLine: String? = nil,
            endedNote: String? = nil,
            showsNewStamp: Bool = true
        ) {
            self.numbers = numbers
            self.status = status
            self.vetoed = vetoed
            self.endedCongress = endedCongress
            self.congressTag = congressTag
            self.companionLead = companionLead
            self.passedChamber = passedChamber
            self.title = title
            self.officialTitle = officialTitle
            self.isInTheNews = isInTheNews
            self.newsReason = newsReason
            self.lastUpdated = lastUpdated
            self.oneChamberLine = oneChamberLine
            self.endedNote = endedNote
            self.showsNewStamp = showsNewStamp
        }

        /// `now` decides whether the bill's Congress has ended (REL-46). The stamp, the ended note and the one-chamber
        /// line come from one bill: a group's status lead, else the page's bill. So a group whose Senate member became
        /// law reads S. 12 BECAME LAW with no "did not become law" note, and a group whose lead passed waits for
        /// February 1 as that bill would. `newWindow` is the history-window setting: NEW shows only on a bill (or a
        /// lead) introduced inside it, as on its slip (`DocketStampInputs`, UX-29).
        init(
            bill: Bill,
            companion: BillCompanionDisplay? = nil,
            newWindow: BillboardHistoryWindow = .default,
            now: Date = CongressCalendar.now()
        ) {
            let lead = companion?.statusLead
            let reason = bill.priorityReason?.trimmingCharacters(in: .whitespacesAndNewlines)
            let note = lead.map(\.endedNote) ?? bill.endedNote(at: now)
            let oneChamberLine = lead.map(\.oneChamberLine) ?? bill.oneChamberLine(at: now)
            let stamp = DocketStampInputs(bill: bill, lead: lead, newWindow: newWindow, now: now)
            self.init(
                numbers: companion?.numbers ?? bill.officialBillNumber.map { [$0] } ?? [],
                status: stamp.status,
                vetoed: stamp.vetoed,
                endedCongress: stamp.endedCongress,
                congressTag: bill.olderCongressTag(at: now),
                companionLead: stamp.companionLead,
                passedChamber: stamp.passedChamber,
                title: bill.title,
                officialTitle: bill.displayOfficialTitle,
                isInTheNews: bill.hasActivePriority,
                newsReason: bill.hasActivePriority && reason?.isEmpty == false ? reason : nil,
                lastUpdated: FlexibleISO8601.parse(bill.storedAt),
                oneChamberLine: note == nil ? nil : oneChamberLine,
                endedNote: note,
                showsNewStamp: stamp.showsNew
            )
        }

        /// The docket line's stamp (`StatusStamp.Kind.docket`): nil for a New bill introduced before the window.
        var stamp: StatusStamp.Kind? {
            .docket(
                status: status,
                vetoed: vetoed,
                endedCongress: endedCongress,
                companionLead: companionLead,
                passedChamber: passedChamber,
                showsNew: showsNewStamp
            )
        }

        /// The ended note's lines, the one-chamber line first; empty when the bill's Congress has not ended.
        var endedLines: [String] {
            guard let endedNote else { return [] }
            return [oneChamberLine, endedNote].compactMap { $0 }
        }

        /// The docket line's chamber: from the bill type for one bill, none for a group (its numbers say it).
        var chamber: CongressChamber? {
            numbers.count == 1 ? DocketLine.chamber(forBillNumber: numbers[0]) : nil
        }
    }

    let content: Content
    /// The guid of the bill, or of both of a pair: what the House's weekly lists name them by.
    var guids: [String] = []
    /// Called with where the title ends in the page's content (`pageSpace`), so the page can show its
    /// inline title once the bill's own title has scrolled under the bar.
    var onTitleBottom: ((CGFloat) -> Void)? = nil

    init(_ content: Content, guids: [String] = [], onTitleBottom: ((CGFloat) -> Void)? = nil) {
        self.content = content
        self.guids = guids
        self.onTitleBottom = onTitleBottom
    }

    init(
        bill: Bill,
        companion: BillCompanionDisplay? = nil,
        guids: [String] = [],
        newWindow: BillboardHistoryWindow = .default,
        onTitleBottom: ((CGFloat) -> Void)? = nil
    ) {
        self.content = Content(bill: bill, companion: companion, newWindow: newWindow)
        self.guids = guids
        self.onTitleBottom = onTitleBottom
    }

    /// The coordinate space of the bill page's scrolling content.
    static let pageSpace = "bill.page"
    static let numberIdentifier = "bill.detail.number"
    static let officialTitleIdentifier = "bill.detail.officialTitle"
    static let endedNoteIdentifier = "bill.detail.endedNote"
    static let houseListIdentifier = "bill.detail.houseList"

    /// "Last updated Oct 14, 2026 · 11:30 AM" (the docket role sets it in capitals).
    static func lastUpdatedText(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let day = DateFormatter()
        day.locale = locale
        day.timeZone = timeZone
        day.dateStyle = .medium
        day.timeStyle = .none
        let time = DateFormatter()
        time.locale = locale
        time.timeZone = timeZone
        time.dateStyle = .none
        time.timeStyle = .short
        // A no-break space keeps the "·" at the end of a line, never the start of the next.
        return "Last updated \(day.string(from: date))\u{00A0}· \(time.string(from: date))"
    }

    /// What VoiceOver reads for the date line: "Last updated October 14, 2026, 11:30 AM" (spec 1.7: a bare
    /// docket date says what it is).
    static func lastUpdatedSpoken(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let day = DateFormatter()
        day.locale = locale
        day.timeZone = timeZone
        day.dateStyle = .long
        day.timeStyle = .none
        let time = DateFormatter()
        time.locale = locale
        time.timeZone = timeZone
        time.dateStyle = .none
        time.timeStyle = .short
        return "Last updated \(day.string(from: date)), \(time.string(from: date))"
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.houseLists) private var houseLists

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !content.numbers.isEmpty {
                DocketLine(
                    numbers: content.numbers,
                    chamber: content.chamber,
                    status: content.status,
                    vetoed: content.vetoed,
                    endedCongress: content.endedCongress,
                    congressTag: content.congressTag,
                    companionLead: content.companionLead,
                    passedChamber: content.passedChamber,
                    showsNewStamp: content.showsNewStamp
                )
                .accessibilityIdentifier(Self.numberIdentifier)
                .padding(.bottom, 10)
            } else if let stamp = content.stamp {
                // No number to file it under: the stamp alone keeps the decided status on the page.
                StatusStamp(stamp)
                    .padding(.bottom, 10)
            }

            Text(content.title)
                .textRole(.billTitle)
                .foregroundStyle(BillboardColors.primaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.frame(in: .named(Self.pageSpace)).maxY
                } action: { bottom in
                    onTitleBottom?(bottom)
                }

            // `title` is a generated plain-language headline; the official title sits under it, upright
            // (these run 4 to 8 lines, and italics read worse at that length).
            if let officialTitle = content.officialTitle {
                Text(officialTitle)
                    .textRole(.officialTitle)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Official title: \(officialTitle)")
                    .accessibilityIdentifier(Self.officialTitleIdentifier)
                    .padding(.top, 10)
            }

            if content.isInTheNews {
                newsLine
                    .padding(.top, 14)
            }

            if !content.endedLines.isEmpty {
                endedNote
                    .padding(.top, 12)
            }

            if let lastUpdated = content.lastUpdated {
                Text(Self.lastUpdatedText(lastUpdated))
                    .textRole(.docket)
                    .foregroundStyle(BillboardColors.dimText)
                    .fixedSize(horizontal: false, vertical: true)
                    // Its own element, so the words are not set in the docket face's capitals.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Self.lastUpdatedSpoken(lastUpdated))
                    .padding(.top, 12)
            }

            // "On the House's list for this week. The House may vote on it.", in the face of the ended note.
            if let houseLine = houseLists.line(for: guids) {
                Text(houseLine)
                    .textRole(.caption)
                    .foregroundStyle(BillboardColors.dimText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(Self.houseListIdentifier)
                    .padding(.top, BillboardStyle.Space.s)
            }

            DoubleRule()
                .padding(.top, BillboardStyle.Space.l)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, BillboardStyle.Space.xl)
        .padding(.top, BillboardStyle.Space.m)
    }

    /// The ended note (REL-46), with the one-chamber line above it, in the caption face in `ink3`: one VoiceOver
    /// element, "Passed the House only. The 119th Congress ended on January 3, 2027. …"
    private var endedNote: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
            ForEach(content.endedLines, id: \.self) { line in
                Text(line)
                    .textRole(.caption)
                    .foregroundStyle(BillboardColors.dimText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SpokenSentences.join(content.endedLines))
        .accessibilityIdentifier(Self.endedNoteIdentifier)
    }

    /// The "In the news" tag and its reason on one baseline; the reason goes under the tag at accessibility
    /// sizes. One VoiceOver element: "In the news. Featured in the news this week".
    @ViewBuilder
    private var newsLine: some View {
        let reason = content.newsReason.map { reason in
            Text(reason)
                .textRole(.body)
                .foregroundStyle(BillboardColors.secondaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
                    IndexTag(.inTheNews)
                    reason
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.s) {
                    IndexTag(.inTheNews)
                        .fixedSize()
                    reason
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([IndexTag.Kind.inTheNews.accessibilityLabel, content.newsReason].compactMap { $0 }.joined(separator: ". "))
    }
}

// MARK: - Sponsor

/// The sponsor (spec 4.30): a row with the member's monogram (or photo) and party disc, the name, the
/// letter-led affiliation and a chevron, linking to the member's page, when the sponsor is in the members
/// manifest. A sponsor it does not list is named from the bill's own sponsor details (REL-46 A3; project
/// decision of 2026-11-23) in the same row with no link and no chevron, and, once the members list can tell
/// (`sponsorLeftCongress`), "No longer in Congress." under the affiliation (approved 2026-11-23).
///
/// Read-only, for someone without an account, the sponsor always comes from the bill's own details: the row opens
/// nothing, and the members list a signed-in person left on the phone is never read.
struct BillSponsorSection: View {
    let bill: Bill
    var showsRule = true
    /// The members list has loaded, looks like a whole Congress and does not name the sponsor
    /// (`sponsorLeftCongress(_:in:)`): a sponsor from the bill's own details then says "No longer in Congress."
    var sponsorLeftCongress = false
    var isReadOnly = false

    static let title = "Sponsor"
    /// Under the affiliation of a sponsor named from the bill's own details, once the members list can tell they left
    /// Congress (approved 2026-11-23).
    static let leftCongressNote = "No longer in Congress."

    /// What the section shows.
    enum Shown {
        /// A sponsor the members manifest lists: the row opens their page.
        case member(BillSponsorRow.Content, manifest: CongressMemberManifestItem)
        /// A sponsor it does not list, from the bill's own sponsor details: the row opens nothing.
        case fromBill(BillSponsorRow.Content)
    }

    /// The sponsor and the manifest row the member page opens with, when both are known.
    private static func sponsor(for bill: Bill) -> (member: CongressMember, manifest: CongressMemberManifestItem)? {
        guard let sponsorID = bill.sponsorMemberID,
              let member = CongressService.congressMember(for: sponsorID),
              let manifest = CongressService.cachedMemberManifestItem(for: sponsorID) else { return nil }
        return (member, manifest)
    }

    /// The listed member when the members manifest has them, else the sponsor from the bill's own details, with
    /// "No longer in Congress." when `sponsorLeftCongress`. Nil when neither names a sponsor.
    /// Read-only, only the bill's own details are looked at.
    static func shown(for bill: Bill, sponsorLeftCongress: Bool = false, isReadOnly: Bool = false) -> Shown? {
        if !isReadOnly, let sponsor = sponsor(for: bill) {
            return .member(BillSponsorRow.Content(member: sponsor.member), manifest: sponsor.manifest)
        }
        return BillSponsorRow.Content(sponsorDetailOf: bill, leftCongress: sponsorLeftCongress).map(Shown.fromBill)
    }

    /// Whether the page shows the section (so it knows which section comes first under the double rule).
    static func isShown(for bill: Bill, isReadOnly: Bool = false) -> Bool {
        shown(for: bill, isReadOnly: isReadOnly) != nil
    }

    /// Whether the members list can say the bill's sponsor left Congress (approved 2026-11-23): it can tell who left
    /// (`CongressMembersManifestStore.canTellWhoLeft`: its last load got it, and it holds at least 400 voting House
    /// members and 90 senators, so a list not loaded yet or a part of a new Congress says nothing) and does not name
    /// them.
    static func sponsorLeftCongress(_ bill: Bill, in members: CongressMembersManifestStore) -> Bool {
        sponsorLeftCongress(bill, manifest: members.items, canTellWhoLeft: members.canTellWhoLeft)
    }

    static func sponsorLeftCongress(_ bill: Bill, manifest: [CongressMemberManifestItem], canTellWhoLeft: Bool) -> Bool {
        guard canTellWhoLeft, bill.sponsorDetail != nil, let sponsorID = bill.sponsorMemberID else { return false }
        return !lists(manifest, sponsorID)
    }

    /// Whether the members list on hand looks like a whole Congress (`CongressTabModel.rosterLooksComplete`) and does
    /// not name the bill's sponsor, so only the bill's own details can name them. A list kept from the cache counts
    /// too: this decides only whether a bill without the sponsor's details is fetched once more to look for them
    /// (`BillsStore.needsSponsorDetailRecheck`), not what the page says (`sponsorLeftCongress`).
    static func sponsorIsUnlisted(_ bill: Bill, in members: CongressMembersManifestStore) -> Bool {
        sponsorIsUnlisted(bill, manifest: members.items)
    }

    static func sponsorIsUnlisted(_ bill: Bill, manifest: [CongressMemberManifestItem]) -> Bool {
        guard let sponsorID = bill.sponsorMemberID, CongressTabModel.rosterLooksComplete(manifest) else { return false }
        return !lists(manifest, sponsorID)
    }

    /// Whether `manifest` names the member `memberID`.
    private static func lists(_ manifest: [CongressMemberManifestItem], _ memberID: UUID) -> Bool {
        manifest.contains { UUID.deterministic(from: $0.id) == memberID }
    }

    var body: some View {
        switch Self.shown(for: bill, sponsorLeftCongress: sponsorLeftCongress, isReadOnly: isReadOnly) {
        case let .member(row, manifest):
            RecordSection(Self.title, showsRule: showsRule) {
                NavigationLink {
                    CongressMemberProfileLoaderView(manifest: manifest)
                } label: {
                    BillSponsorRow(content: row)
                }
                .buttonStyle(RowButtonStyle())
                .accessibilityLabel(row.accessibilityLabel)
            }
        case let .fromBill(row):
            RecordSection(Self.title, showsRule: showsRule) {
                BillSponsorRow(content: row, isLinked: false)
            }
        case nil:
            EmptyView()
        }
    }
}

/// The sponsor's row is the member roll row every member list uses (`MemberRollRow`; project decision of
/// 2026-10-21, one member row everywhere): the 44 pt monogram (the photo when there is one) with the party
/// disc on a ring of the document, the name in the `name` role, "R · HOUSE · TX-7" in the docket face, and
/// a chevron, with no roll-sheet insets since it sits in a ruled section. At accessibility sizes it stacks
/// as every member row does: the monogram and the chevron on the first line, then the name and the
/// affiliation across the whole width. A sponsor from the bill's own details (`isLinked` false) has no
/// page to open, so no chevron.
struct BillSponsorRow: View {
    struct Content: Equatable {
        let name: String
        /// Nil for a sponsor from the bill's own details whose party is not D, R or I: no disc, no letter.
        let party: PoliticalParty?
        var chamber: CongressChamber? = nil
        var stateCode: String? = nil
        var district: String? = nil
        var photoURL: URL? = nil
        /// A line under the affiliation, said after the sponsor: "No longer in Congress." (approved 2026-11-23).
        var note: String? = nil

        init(
            name: String,
            party: PoliticalParty?,
            chamber: CongressChamber? = nil,
            stateCode: String? = nil,
            district: String? = nil,
            photoURL: URL? = nil,
            note: String? = nil
        ) {
            self.name = name
            self.party = party
            self.chamber = chamber
            self.stateCode = stateCode
            self.district = district
            self.photoURL = photoURL
            self.note = note
        }

        init(member: CongressMember) {
            self.init(
                name: member.name,
                party: member.party,
                chamber: CongressMemberLabel.chamber(named: member.chamber),
                stateCode: member.stateCode ?? member.state,
                district: member.district,
                photoURL: member.imageUrl
            )
        }

        /// The sponsor the bill's own details name (REL-46 A3), for one the members manifest does not list: the name,
        /// the party from its letter, the chamber (`sponsorChamber(title:bill:)`) and the seat, with no photo, so the
        /// row draws the initials. `leftCongress` adds "No longer in Congress." Nil when the bill has no details, or
        /// has details of another member than its sponsor (`sponsorMemberID`): a bill whose first sponsor changed keeps
        /// the details it held when a newer copy has none, and those name the earlier sponsor.
        init?(sponsorDetailOf bill: Bill, leftCongress: Bool = false) {
            guard let detail = bill.sponsorDetail, let sponsorID = bill.sponsorMemberID, detail.memberID == sponsorID,
                  let name = detail.name.trimmedNonEmpty else { return nil }
            let chamber = Self.sponsorChamber(title: detail.title, bill: bill)
            self.init(
                name: name,
                party: PoliticalParty.from(raw: detail.party),
                chamber: chamber,
                stateCode: detail.state,
                district: chamber == .senate ? nil : detail.district,
                note: leftCongress ? BillSponsorSection.leftCongressNote : nil
            )
        }

        /// The bill's sponsor: the member the members manifest lists, else the sponsor the bill's own details name
        /// (`init(sponsorDetailOf:)`, with no note). Nil when neither names one.
        static func sponsor(of bill: Bill) -> Content? {
            if let member = bill.sponsorMemberID.flatMap({ CongressService.congressMember(for: $0) }) {
                return Content(member: member)
            }
            return Content(sponsorDetailOf: bill)
        }

        /// The chamber of a sponsor from the bill's own details: from the title Congress.gov gives them on the bill
        /// (Sen is the Senate; Rep, Del and ResComm the House, so a delegate and a resident commissioner are said
        /// "Representative", as the members list's are), else from the bill's type (an H.R. or H.Res. has a House
        /// sponsor). A House sponsor with no district stays in the House: the seat is unknown, not the Senate's.
        static func sponsorChamber(title: String?, bill: Bill) -> CongressChamber? {
            switch title?.trimmedNonEmpty?.lowercased() {
            case "sen":
                return .senate
            case "rep", "del", "rescomm":
                return .house
            default:
                let typeCode = BillDisplayFormatting.billTypeCode(billType: bill.billType, billNumber: bill.billID, guid: bill.guid)
                switch typeCode?.first {
                case "h": return .house
                case "s": return .senate
                default: return nil
                }
            }
        }

        /// "R · House · TX-7".
        var affiliation: String? {
            CongressMemberLabel.affiliation(party: party, state: stateCode, district: district, chamber: chamber)
        }

        /// "Sponsor: Representative Jordan Ellis, Republican, Texas's 7th district", in the one spoken form
        /// (`CongressMemberLabel.spokenDescription`), then the note: "… Texas's 7th district. No longer in Congress."
        var accessibilityLabel: String {
            let sponsor = "\(BillSponsorSection.title): " + CongressMemberLabel.spokenDescription(
                name: name,
                party: party,
                state: stateCode,
                district: district,
                chamber: chamber
            )
            guard let note else { return sponsor }
            return SpokenSentences.join([sponsor, note])
        }
    }

    let content: Content
    /// The row opens the member's page: the chevron shows.
    var isLinked = true

    var body: some View {
        MemberRollRow(
            name: content.name,
            party: content.party,
            affiliation: content.affiliation,
            note: content.note,
            photoURL: content.photoURL,
            monogramSize: .roll,
            trailing: isLinked ? .chevron : .none,
            insets: EdgeInsets(),
            groundColor: BillboardColors.document,
            accessibilityLabel: content.accessibilityLabel
        )
    }
}

// MARK: - Why it matters, Breakdown, Summary

/// Why it matters (spec 4.31): why the bill matters, in plain language, in the `lead` role (New York 20), then the
/// AI note (UX-37: "Written with AI from the official text · Report a problem").
struct BillSoWhatSection: View {
    let bill: Bill
    var showsRule = true

    static let title = "Why it matters"

    static func isShown(for bill: Bill) -> Bool {
        !bill.soWhat.isEmpty
    }

    var body: some View {
        if Self.isShown(for: bill) {
            RecordSection(Self.title, showsRule: showsRule) {
                Text(bill.soWhat)
                    .textRole(.lead)
                    .foregroundStyle(BillboardColors.primaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                BillAINote(bill: ReportProblem.BillReference(bill: bill))
            }
        }
    }
}

/// The Bill Breakdown (spec 4.32) as a ledger: WHO, WHAT, HOW, WHEN, WHERE, WHY in the docket face, the
/// answers in New York, dotted rules between; only the fields with text. No symbols. Then the AI note for `aiNote`'s
/// bill (UX-37); the bill page always passes it.
struct BillBreakdownSection: View {
    let breakdown: BillBreakdown
    var showsRule = true
    var aiNote: ReportProblem.BillReference? = nil

    static let title = "Bill Breakdown"

    /// Only the fields with text (`BillDisplayFormatting.breakdownRows`): no row for a missing `why`.
    var rows: [Ledger.Row] {
        BillDisplayFormatting.breakdownRows(breakdown).map { Ledger.Row($0.label, $0.text) }
    }

    var body: some View {
        RecordSection(Self.title, showsRule: showsRule) {
            Ledger(rows: rows, column: .breakdown, answerRole: .prose)
            if let aiNote {
                BillAINote(bill: aiNote)
            }
        }
    }
}

/// The legacy summary, for bills without a breakdown (spec 4.32): one `prose` paragraph, written by the same AI
/// summarizer, then the AI note for `aiNote`'s bill (UX-37); the bill page always passes it.
struct BillSummarySection: View {
    let summary: String
    var showsRule = true
    var aiNote: ReportProblem.BillReference? = nil

    static let title = "Summary"

    var body: some View {
        RecordSection(Self.title, showsRule: showsRule) {
            Text(summary)
                .textRole(.prose)
                .foregroundStyle(BillboardColors.primaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let aiNote {
                BillAINote(bill: aiNote)
            }
        }
    }
}

// MARK: - Source, Committees, Actions

/// Source (spec 4.34): the text link "View on GovInfo.gov", in ink and underlined, at the end of the page.
struct BillLinkSection: View {
    let bill: Bill
    var showsRule = true

    static let title = "Source"
    static let linkTitle = "View on GovInfo.gov"

    private var billLinkURL: URL? {
        if let link = bill.link?.trimmingCharacters(in: .whitespacesAndNewlines), !link.isEmpty {
            return URL(string: link)
        }
        // Fallback (placeholder / older cached bills): derive from guid.
        let guid = bill.guid?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let guid, !guid.isEmpty else { return nil }
        return URL(string: "https://www.govinfo.gov/app/details/\(guid)")
    }

    var body: some View {
        if let billLinkURL {
            RecordSection(Self.title, showsRule: showsRule) {
                Link(destination: billLinkURL) {
                    HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.xs) {
                        Text(Self.linkTitle)
                        Image(systemName: "arrow.up.right")
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(BillboardButtonStyle(kind: .textLink))
                .accessibilityLabel(Self.linkTitle)
            }
        }
    }
}

/// The dates the docket prints for actions and committee activities.
enum BillDocketDate {
    /// A `yyyy-mm-dd` or ISO-8601 time, or nil.
    private static func parse(_ raw: String?) -> (date: Date, isDateOnly: Bool)? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty,
              let date = FlexibleISO8601.parse(trimmed) else { return nil }
        return (date, trimmed.count == 10 && !trimmed.contains("T"))
    }

    /// `date` from `template` (`DocketDate`). A calendar date without a time is parsed as UTC midnight: it is
    /// written in UTC so it does not move to the day before west of Greenwich (as
    /// `BillDisplayFormatting.displayDate`).
    private static func format(_ date: Date, template: String, isDateOnly: Bool, locale: Locale, timeZone: TimeZone) -> String {
        DocketDate.string(date, template: template, locale: locale, timeZone: isDateOnly ? TimeZone(secondsFromGMT: 0) ?? timeZone : timeZone)
    }

    private static func isThisYear(_ parsed: (date: Date, isDateOnly: Bool), now: Date, timeZone: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = parsed.isDateOnly ? TimeZone(secondsFromGMT: 0) ?? timeZone : timeZone
        return calendar.component(.year, from: parsed.date) == calendar.component(.year, from: now)
    }

    /// An action's date in the ledger's 56 pt label column (spec 3.6): "Feb 10" this year. In another year
    /// the year goes on a line of its own, "Feb 10" over "2025": "FEB 10, 2025" is too wide for the column
    /// and broke after its comma. The docket face sets it in capitals. Nil when there is no date.
    static func short(_ raw: String?, now: Date = Date(), locale: Locale = .current, timeZone: TimeZone = .current) -> String? {
        guard let parsed = parse(raw) else { return raw?.trimmedNonEmpty }
        let day = format(parsed.date, template: "MMMd", isDateOnly: parsed.isDateOnly, locale: locale, timeZone: timeZone)
        guard !isThisYear(parsed, now: now, timeZone: timeZone) else { return day }
        let year = format(parsed.date, template: "y", isDateOnly: parsed.isDateOnly, locale: locale, timeZone: timeZone)
        return "\(day)\n\(year)"
    }

    /// What VoiceOver reads for `short`: "Feb 10" this year, "Feb 10, 2025" in another. Nil when there is no
    /// date.
    static func shortSpoken(_ raw: String?, now: Date = Date(), locale: Locale = .current, timeZone: TimeZone = .current) -> String? {
        guard let parsed = parse(raw) else { return raw?.trimmedNonEmpty }
        let template = isThisYear(parsed, now: now, timeZone: timeZone) ? "MMMd" : "MMMdyyyy"
        return format(parsed.date, template: template, isDateOnly: parsed.isDateOnly, locale: locale, timeZone: timeZone)
    }

    /// A committee activity's date: "Oct 9, 2026". Nil when there is no date.
    static func full(_ raw: String?, locale: Locale = .current, timeZone: TimeZone = .current) -> String? {
        BillDisplayFormatting.displayDate(raw, locale: locale, timeZone: timeZone)
    }
}

/// The committees the bill went through (spec 4.34), as a ledger: HOUSE or SENATE in the label column,
/// the committee's name, and under it each thing it did with the date ("Referred to · OCT 9, 2026").
struct BillCommitteesSection: View {
    let bill: Bill
    var showsRule = true

    static let title = "Committees"

    /// One committee row: the label, the name and its activities, without repeats.
    struct Row: Equatable {
        let label: String
        let name: String
        let activities: [(name: String, date: String?)]

        static func == (lhs: Row, rhs: Row) -> Bool {
            lhs.label == rhs.label && lhs.name == rhs.name
                && lhs.activities.map(\.name) == rhs.activities.map(\.name)
                && lhs.activities.map(\.date) == rhs.activities.map(\.date)
        }

        /// "House: Energy and Commerce Committee. Referred to, Oct 9, 2026."
        var accessibilityLabel: String {
            let lines = [name] + activities.map { activity in
                [activity.name, activity.date].compactMap { $0 }.joined(separator: ", ")
            }
            return "\(label): " + SpokenSentences.join(lines)
        }
    }

    static func rows(for committees: [Bill.BillCommittee]) -> [Row] {
        committees.map { committee in
            let chamber = (committee.chamber ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (committee.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // Deduplicate activities by name (Reported By, Markup By, ...).
            var seen = Set<String>()
            let activities = (committee.activities ?? []).compactMap { activity -> (name: String, date: String?)? in
                let activityName = (activity.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !activityName.isEmpty, seen.insert(activityName.lowercased()).inserted else { return nil }
                return (activityName, BillDocketDate.full(activity.date))
            }
            return Row(
                label: chamber.isEmpty ? "Committee" : chamber,
                name: name.isEmpty ? "Committee" : name,
                activities: activities
            )
        }
    }

    var body: some View {
        let rows = Self.rows(for: bill.committees)
        if !rows.isEmpty {
            RecordSection(Self.title, showsRule: showsRule) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            DottedRule()
                        }
                        LedgerRow(label: row.label, column: .breakdown, accessibilityLabel: row.accessibilityLabel) {
                            Text(row.name)
                                .textRole(.body)
                                .foregroundStyle(BillboardColors.primaryText)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(Array(row.activities.enumerated()), id: \.offset) { _, activity in
                                BillCommitteeActivityLine(name: activity.name, date: activity.date)
                            }
                        }
                        .padding(.top, index == 0 ? 2 : 10)
                        .padding(.bottom, 10)
                    }
                }
            }
        }
    }
}

/// "Referred to · OCT 9, 2026": what the committee did in `caption`, the date in the docket face; the date
/// goes under the words when they do not fit on one line, without the "·", which never opens a line.
struct BillCommitteeActivityLine: View {
    let name: String
    let date: String?

    /// The date as it is set: after a "·" beside the words, alone on its line under them.
    static func dateText(_ date: String, besideName: Bool) -> String {
        besideName ? "· \(date)" : date
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                nameText.fixedSize()
                dateText(besideName: true).fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                nameText.fixedSize(horizontal: false, vertical: true)
                dateText(besideName: false).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var nameText: some View {
        Text(name)
            .textRole(.caption)
            .foregroundStyle(BillboardColors.secondaryText)
            .multilineTextAlignment(.leading)
    }

    @ViewBuilder
    private func dateText(besideName: Bool) -> some View {
        if let date {
            Text(Self.dateText(date, besideName: besideName))
                .textRole(.docket)
                .foregroundStyle(BillboardColors.dimText)
        }
    }
}

/// The bill's actions (spec 4.34), oldest first, as a ledger: the date in the label column ("FEB 10", with
/// the year under it in another year), the action's text, and its type under it in `caption`. No numbers:
/// the dates order it. Duplicates from several sources are left out; an action without text shows its type
/// instead, or is left out (`BillDisplayFormatting.timelineActions`).
struct BillActionsSection: View {
    let bill: Bill
    var showsRule = true

    static let title = "Actions"
    /// The label of an action with no date.
    static let undatedLabel = "No date"

    static func rows(for actions: [Bill.BillAction], now: Date = Date()) -> [Ledger.Row] {
        BillDisplayFormatting.timelineActions(actions).map { action in
            Ledger.Row(
                BillDocketDate.short(action.actionDate, now: now) ?? undatedLabel,
                BillDisplayFormatting.timelineText(for: action) ?? "",
                detail: BillDisplayFormatting.timelineTypeLabel(for: action),
                spokenLabel: BillDocketDate.shortSpoken(action.actionDate, now: now)
            )
        }
    }

    var body: some View {
        let rows = Self.rows(for: bill.actions)
        if !rows.isEmpty {
            RecordSection(Self.title, showsRule: showsRule) {
                Ledger(rows: rows, column: .dates)
            }
        }
    }
}

// MARK: - In Congress (APPF-23)

/// In Congress (spec 4.33): one block per member of a companion group, House bill first, each with its
/// docket line (number, chamber, status stamp), its official title, a ledger with its sponsor and latest
/// action, and the chamber tallies ("HOUSE VOTE · YEA 220 · NAY 210", official Congress data, not other
/// users' votes). Blocks are separated by hairlines. A member whose details are not loaded is fetched here
/// (its processed bill, as the weekly digest does); when that fails the block says "Details unavailable".
struct BillCompanionMembersSection: View {
    let group: BillCompanionGroup
    var showsRule = true

    static let title = "In Congress"

    @EnvironmentObject private var billsStore: BillsStore
    @EnvironmentObject private var congressManifestStore: CongressMembersManifestStore
    /// The history-window setting, for each member's NEW stamp (UX-29).
    @Environment(\.billNewStampWindow) private var newStampWindow
    @State private var failedMembers: Set<String> = []

    var body: some View {
        RecordSection(Self.title, showsRule: showsRule) {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
                ForEach(Array(group.memberGuids.enumerated()), id: \.element) { index, member in
                    if index > 0 {
                        HairlineRule()
                    }
                    BillCompanionMemberRow(
                        memberGuid: member,
                        bill: memberBill(member),
                        isHydrated: isHydrated(member),
                        isUnavailable: failedMembers.contains(member),
                        sponsor: memberBill(member).flatMap { BillCompanionMemberRow.sponsor(for: $0) },
                        newWindow: newStampWindow
                    )
                }
            }
        }
        .task(id: Self.loadTaskKey(for: group, in: billsStore)) {
            await loadMissingMembers()
        }
    }

    /// What restarts the members' load: the group, and which members' details are current. A member a
    /// newer manifest row marks stale while the screen is open (an "Updated" push for the Senate bill
    /// opens on the House primary) is fetched again; a fetch that succeeds changes the key once, and
    /// one that fails leaves it, so the load does not loop. (Storing a fetched member never drops
    /// another member from a full store, `upsertCompanionMemberBill`, so the key cannot flip back.)
    struct LoadTaskKey: Equatable {
        let memberGuids: [String]
        let isCurrent: [Bool]
    }

    static func loadTaskKey(for group: BillCompanionGroup, in billsStore: BillsStore) -> LoadTaskKey {
        LoadTaskKey(
            memberGuids: group.memberGuids,
            isCurrent: group.memberGuids.map { isCurrent($0, in: billsStore) }
        )
    }

    private static func isCurrent(_ member: String, in billsStore: BillsStore) -> Bool {
        billsStore.loadedBills(ofMember: member).first.map { billsStore.isBillDetailHydrated($0) } ?? false
    }

    /// The member's loaded bill: the one with its plain guid, else a legacy text-version bill of it.
    private func memberBill(_ member: String) -> Bill? {
        billsStore.loadedBills(ofMember: member).first
    }

    /// The member has details to show (stale ones included, while they are fetched again).
    private func isHydrated(_ member: String) -> Bool {
        memberBill(member).map { billsStore.hasBillDetails($0) } ?? false
    }

    private func isCurrent(_ member: String) -> Bool {
        Self.isCurrent(member, in: billsStore)
    }

    /// Loads each member whose details are missing or stale, one at a time; a member still without
    /// details afterwards shows "Details unavailable". A member whose details are current is fetched
    /// once more when they hold none of a sponsor the members list no longer names (REL-46 A3), or it is
    /// voted or watched and no loaded row lists it.
    @MainActor
    private func loadMissingMembers() async {
        for member in group.memberGuids where !isCurrent(member) || rechecksDetails(member) {
            guard !Task.isCancelled else { return }
            await loadMember(member)
            guard !Task.isCancelled else { return }
            if !isHydrated(member) {
                failedMembers.insert(member)
            }
        }
    }

    /// Whether the members list looks whole and does not name the sponsor of `bill`
    /// (`BillSponsorSection.sponsorIsUnlisted`).
    private func sponsorIsUnlisted(_ bill: Bill) -> Bool {
        BillSponsorSection.sponsorIsUnlisted(bill, in: congressManifestStore)
    }

    /// The member's loaded bill is fetched once more although its details are current (`BillsStore.needsDetailRecheck`).
    private func rechecksDetails(_ member: String) -> Bool {
        guard let bill = memberBill(member) else { return false }
        return billsStore.needsDetailRecheck(bill, sponsorIsUnlisted: sponsorIsUnlisted(bill))
    }

    /// Hydrates the member's loaded bill, or fetches and stores its processed bill.
    @MainActor
    private func loadMember(_ member: String) async {
        if let bill = memberBill(member) {
            _ = await billsStore.ensureHydrated(billID: bill.id, reportsError: false, sponsorIsUnlisted: sponsorIsUnlisted(bill))
            return
        }
        do {
            let processed = try await BillsService.getProcessedBill(guid: member)
            billsStore.upsertCompanionMemberBill(processed, of: group)
        } catch {
            #if DEBUG
            print("[BillCompanionMembersSection] Failed to load guid=\(member): \(APIErrorDebug.debugString(for: error))")
            #endif
        }
    }
}

/// One member of a companion group in the In Congress section, read by VoiceOver as one element.
struct BillCompanionMemberRow: View {
    let memberGuid: String
    let bill: Bill?
    /// The member's processed details are loaded.
    let isHydrated: Bool
    /// Loading the member's details failed.
    let isUnavailable: Bool
    /// The member bill's sponsor, from the members manifest or the bill's own details (`sponsor(for:)`).
    var sponsor: BillSponsorRow.Content? = nil
    /// The history-window setting: the member's NEW stamp shows only when it was introduced inside it (UX-29).
    var newWindow: BillboardHistoryWindow = .default
    /// Decides whether the member's Congress has ended and is older than the one in office (REL-46), and whether it
    /// was introduced inside `newWindow`.
    var now: Date = CongressCalendar.now()

    static let loadingText = "Loading details…"
    static let unavailableText = "Details unavailable"
    static let sponsorLabel = "Sponsor"
    static let latestActionLabel = "Latest action"

    /// The member bill's sponsor: from the members manifest, else from the bill's own details, as the Sponsor section
    /// names them (REL-46 A3; `BillSponsorRow.Content.sponsor(of:)`). Nil when neither names one.
    static func sponsor(for bill: Bill) -> BillSponsorRow.Content? {
        BillSponsorRow.Content.sponsor(of: bill)
    }

    private var number: String {
        CompanionGroupIndex.billNumber(forGUID: memberGuid)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
            DocketLine(
                number: number,
                status: bill?.billStatus,
                vetoed: bill?.isVetoed ?? false,
                endedCongress: bill?.endedCongress(at: now),
                congressTag: BillDisplayFormatting.olderCongressTag(
                    congress: bill?.congressNumber ?? BillDisplayFormatting.congress(fromGuid: memberGuid),
                    currentCongress: CongressCalendar.currentCongress(at: now)
                ),
                passedChamber: bill?.passedOneChamberOnly,
                showsNewStamp: bill?.isIntroduced(within: newWindow, now: now) ?? true
            )

            if let bill, isHydrated {
                details(for: bill)
            } else if isUnavailable {
                Text(Self.unavailableText)
                    .textRole(.caption)
                    .foregroundStyle(BillboardColors.dimText)
            } else {
                HStack(spacing: BillboardStyle.Space.s) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(BillboardColors.interactive)
                    Text(Self.loadingText)
                        .textRole(.caption)
                        .foregroundStyle(BillboardColors.dimText)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The line under the docket line: the official title in the reading face, or, for a bill without one,
    /// its plain-English title as a headline (`name`), since New York is for reading text only (spec 1.3).
    static func titleLine(for bill: Bill) -> (text: String, role: TextRole) {
        if let official = bill.officialTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !official.isEmpty {
            return (official, .officialTitle)
        }
        return (bill.title, .name)
    }

    /// LATEST ACTION: the bill's last action and its date, or nil when it has none with text.
    static func latestAction(for bill: Bill) -> Ledger.Row? {
        guard let action = BillDisplayFormatting.timelineActions(bill.actions).last,
              let text = BillDisplayFormatting.timelineText(for: action) else { return nil }
        return Ledger.Row(latestActionLabel, text, detail: BillDisplayFormatting.displayDate(action.actionDate))
    }

    @ViewBuilder
    private func details(for bill: Bill) -> some View {
        let title = Self.titleLine(for: bill)
        Text(title.text)
            .textRole(title.role)
            .foregroundStyle(title.role == .officialTitle ? BillboardColors.secondaryText : BillboardColors.primaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)

        let latest = Self.latestAction(for: bill)
        if sponsor != nil || latest != nil {
            // A ledger (spec 3.6, 4.33): the sponsor as the Sponsor section names them, the name over the
            // letter-led affiliation ("R · HOUSE · TX-7", spec 3.14, 4.30) and read as "Sponsor:
            // Representative Jordan Ellis, Republican, Texas's 7th district"; then the latest action and its
            // date.
            VStack(alignment: .leading, spacing: 0) {
                if let sponsor {
                    LedgerRow(label: Self.sponsorLabel, column: .inCongress, accessibilityLabel: sponsor.accessibilityLabel) {
                        answerText(sponsor.name)
                        if let affiliation = sponsor.affiliation {
                            Text(affiliation)
                                .textRole(.docket)
                                .foregroundStyle(BillboardColors.dimText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 2)
                    .padding(.bottom, 10)
                }
                if let latest {
                    if sponsor != nil {
                        DottedRule()
                    }
                    LedgerRow(label: latest.label, column: .inCongress, accessibilityLabel: latest.accessibilityLabel) {
                        answerText(latest.answer)
                        if let date = latest.detail {
                            Text(date)
                                .textRole(.caption)
                                .foregroundStyle(BillboardColors.dimText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, sponsor == nil ? 2 : 10)
                    .padding(.bottom, 10)
                }
            }
        }

        ForEach(Self.officialVoteLines(for: bill), id: \.self) { line in
            Text(line)
                .textRole(.docket)
                .foregroundStyle(BillboardColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func answerText(_ text: String) -> some View {
        Text(text)
            .textRole(.body)
            .foregroundStyle(BillboardColors.primaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// "House vote · Yea 220 · Nay 210", then the Senate's, for each chamber that voted (the docket face
    /// sets them in capitals).
    static func officialVoteLines(for bill: Bill) -> [String] {
        let chambers: [(String, Bill.OfficialChamberVote?, Int?, Int?)] = [
            ("House", bill.officialVotes?.house, bill.congressHouseYeaCount, bill.congressHouseNayCount),
            ("Senate", bill.officialVotes?.senate, bill.congressSenateYeaCount, bill.congressSenateNayCount)
        ]
        return chambers.compactMap { chamber, vote, fallbackYea, fallbackNay in
            if let vote {
                return "\(chamber) vote · Yea \(vote.yea) · Nay \(vote.nay)"
            }
            guard let fallbackYea, let fallbackNay else { return nil }
            return "\(chamber) vote · Yea \(fallbackYea) · Nay \(fallbackNay)"
        }
    }
}
