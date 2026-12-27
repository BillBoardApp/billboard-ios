import SwiftUI

/// The member page's record (UX-39d), first under the front matter: How they voted, with the UX-18 "voted alike" line
/// at its head, then Their bills. Each row opens the bill. Only the member's public record and the user's own votes
/// are shown (INT-11).
///
/// While the first page loads, How they voted shows the loading line; when it fails, the COULDN'T LOAD notice with Try
/// again. Their bills shows once the record has loaded.
struct CongressMemberRecordSections: View {
    @ObservedObject var record: CongressMemberRecordModel
    /// The member's name, for the voted-alike line.
    let memberName: String
    /// How they voted is the first section under the front matter's double rule, so it draws no rule of its own.
    var showsRule = false

    /// Read only once the record has loaded (the rows' "You voted" and the voted-alike line): a page whose record never
    /// loads needs no vote store.
    @EnvironmentObject private var voteStore: BillVoteStore
    /// Read only for Their bills' rows: the day each bill was introduced, for NEW (UX-29), and the one chamber that
    /// passed it, for PASSED HOUSE (UX-38).
    @EnvironmentObject private var billsStore: BillsStore
    /// The history-window setting: a New bill's row shows NEW only when it was introduced inside it (UX-29).
    @Environment(\.billNewStampWindow) private var newStampWindow

    private typealias Copy = CongressMemberRecordCopy

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RecordSection(Copy.howTheyVotedTitle, showsRule: showsRule) {
                howTheyVoted
            }
            // A container, so the rows and buttons inside keep their own ids.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(Copy.votesIdentifier)

            if record.phase == .loaded {
                RecordSection(Copy.theirBillsTitle) {
                    theirBills
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(Copy.billsIdentifier)
            }
        }
        // The user's own votes on the record's bills, once its pages stop coming (and for a page Show more adds).
        .task(id: record.yourVotesTrigger) {
            guard record.needsYourVotes else { return }
            await record.readYourVotes(voteStore: voteStore)
        }
    }

    // MARK: - How they voted

    @ViewBuilder
    private var howTheyVoted: some View {
        switch record.phase {
        case .loading:
            CongressLoadingLine(text: Copy.loading)
        case .failed:
            couldNotLoad(identifier: Copy.retryIdentifier) {
                Task { await record.retry() }
            }
        case .loaded:
            if record.record.votes.isEmpty {
                emptyLine(Copy.noVotes)
            } else {
                Text(Copy.howTheyVotedCaption)
                    .textRole(.caption)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if let alike = record.votedAlike(voteStore: voteStore) {
                    Text(Copy.votedAlike(memberName: memberName, alike: alike.alike, shared: alike.shared))
                        .textRole(.body)
                        .foregroundStyle(BillboardColors.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(Copy.votedAlikeIdentifier)
                }

                voteRows
                moreVotes
            }
        }
    }

    private var voteRows: some View {
        let now = CongressCalendar.now()
        let currentCongress = CongressCalendar.currentCongress(at: now)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(record.shownVotes.enumerated()), id: \.element.id) { index, vote in
                if index > 0 {
                    HairlineRule()
                }
                let row = CongressMemberRecordVoteRow(
                    vote: vote,
                    yourVote: record.yourVote(on: vote.guid, voteStore: voteStore),
                    congressTag: BillDisplayFormatting.olderCongressTag(congress: vote.congress, currentCongress: currentCongress)
                )
                NavigationLink {
                    Self.billDestination(guid: vote.guid)
                } label: {
                    row
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RowButtonStyle())
                .accessibilityLabel(row.accessibilityLabel)
                .accessibilityIdentifier(Copy.voteRowIdentifier(index))
            }
        }
    }

    /// Show more, the loading line while Show more's page is read, or COULDN'T LOAD when that read failed.
    @ViewBuilder
    private var moreVotes: some View {
        if record.isWaitingForVotes, record.isReadingPages {
            CongressLoadingLine(text: Copy.loading)
        } else if record.isWaitingForVotes, record.pageFailed {
            couldNotLoad(identifier: Copy.moreRetryIdentifier) {
                Task { await record.readMoreIfNeeded() }
            }
        } else if record.hasMoreVotes {
            showMoreButton(identifier: Copy.moreVotesIdentifier) {
                Task { await record.showMoreVotes() }
            }
        }
    }

    // MARK: - Their bills

    @ViewBuilder
    private var theirBills: some View {
        if record.record.sponsoredBills.isEmpty {
            emptyLine(Copy.noBills)
        } else {
            let now = CongressCalendar.now()
            let groups = CongressMemberRecordModel.billGroups(record.shownBills)
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
                    if let congress = group.congress {
                        Text(Copy.sponsoredSubhead(congress: congress))
                            .textRole(.caption)
                            .foregroundStyle(BillboardColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(group.bills.enumerated()), id: \.element.id) { index, bill in
                            if index > 0 {
                                HairlineRule()
                            }
                            let row = CongressMemberRecordBillRow(
                                bill: bill,
                                now: now,
                                showsNewStamp: BillsManifestItem.Facts.isIntroduced(
                                    billsStore.introducedDate(forGUID: bill.guid),
                                    within: newStampWindow,
                                    now: now
                                ),
                                passedChamber: billsStore.oneChamberPassage(
                                    forGUID: bill.guid,
                                    typeCode: bill.typeCode,
                                    passedHouseOn: bill.passedHouseOn,
                                    passedSenateOn: bill.passedSenateOn
                                )
                            )
                            NavigationLink {
                                Self.billDestination(guid: bill.guid)
                            } label: {
                                row
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(RowButtonStyle())
                            .accessibilityLabel(row.accessibilityLabel)
                            .accessibilityIdentifier(Copy.billRowIdentifier(bill.guid))
                        }
                    }
                }
            }
            if record.hasMoreBills {
                showMoreButton(identifier: Copy.moreBillsIdentifier) {
                    record.showMoreBills()
                }
            }
        }
    }

    // MARK: - Parts

    /// The bill a row opens: by its guid, so the page fetches a bill the Bills tab has not loaded (APPF-26).
    static func billDestination(guid: String) -> BillDetail {
        let link = CongressMemberRecordLink(guid: guid)
        return BillDetail(billID: link.billID, linkGUID: link.guid)
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text)
            .textRole(.body)
            .foregroundStyle(BillboardColors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func couldNotLoad(identifier: String, retry: @escaping () -> Void) -> some View {
        RecordNotice(
            .couldNotLoad,
            title: Copy.couldNotLoadTitle,
            message: Copy.couldNotLoadMessage,
            action: .init(title: Copy.tryAgain, accessibilityIdentifier: identifier, perform: retry)
        )
    }

    private func showMoreButton(identifier: String, action: @escaping () -> Void) -> some View {
        Button(Copy.showMore, action: action)
            .buttonStyle(BillboardButtonStyle(kind: .textButton))
            .accessibilityIdentifier(identifier)
    }
}

/// Where a record row leads: the bill page for the bill's plain guid, under the id the Bills tab gives that guid.
struct CongressMemberRecordLink: Equatable {
    let guid: String

    var billID: UUID { UUID.deterministic(from: guid) }
}

/// A How they voted row (UX-39d): the docket line with the bill number, an older bill's Congress and the roll call's
/// day exactly as Congress records it ("H.R. 1285 · 2026-03-04"); the title; what the roll call was on; "You voted
/// Nay" when the user has a vote; and the member's position in How Congress voted's words, "✓ Yea" and "✕ Nay" in the
/// vote colour with the symbol, "Present" and "Not voting" in ink 2, with no judging word. At accessibility sizes the
/// position goes under the rest.
///
/// One VoiceOver element: "House bill 1285, Funds grants for rural broadband. They voted Yea. You voted Nay."
struct CongressMemberRecordVoteRow: View {
    let vote: MemberRecordVote
    /// The user's vote on the bill, Abstain included; nil without one.
    let yourVote: VoteType?
    /// "119th" for a bill of an earlier Congress than the one in office (REL-46).
    var congressTag: String? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let noBreakSpace = "\u{00A0}"

    var accessibilityLabel: String {
        CongressMemberRecordCopy.spokenVoteRow(
            number: vote.number,
            congressTag: congressTag,
            title: vote.title,
            position: vote.position,
            yourVote: yourVote
        )
    }

    /// The roll call's day as printed: the record's `votedOn`, unchanged.
    static func printedDay(_ vote: MemberRecordVote) -> String {
        vote.votedOn
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
                    details
                    HStack(alignment: .center, spacing: BillboardStyle.Space.s) {
                        positionLabel
                        Spacer(minLength: BillboardStyle.Space.s)
                        RowChevron()
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.s) {
                    details
                        .frame(maxWidth: .infinity, alignment: .leading)
                    positionLabel
                        .fixedSize()
                    RowChevron()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
            docketText
            if let title = vote.title {
                Text(title)
                    .textRole(.body)
                    .foregroundStyle(BillboardColors.primaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionText = vote.actionText {
                Text(actionText)
                    .textRole(.caption)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let yourVote {
                Text(CongressMemberRecordCopy.yourVote(yourVote))
                    .textRole(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(BillboardColors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// "H.R. 1285 · 2026-03-04", or "H.R. 1285 · 119TH · 2026-03-04" for an older bill: the number in ink 2 semibold,
    /// the rest in ink 3, one line of type that never breaks inside the number or the day.
    private var docketText: some View {
        let number = Text(vote.number.replacingOccurrences(of: " ", with: Self.noBreakSpace))
            .fontWeight(.semibold)
            .foregroundStyle(BillboardColors.secondaryText)
        let trailing = [congressTag?.trimmedNonEmpty, Self.printedDay(vote)]
            .compactMap { $0 }
            .map { "\(Self.noBreakSpace)· \($0)" }
            .joined()
        let rest = Text(trailing).foregroundStyle(BillboardColors.dimText)
        return Text("\(number)\(rest)")
            .textRole(.docket)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// "✓ Yea", "✕ Nay" in the vote colour with the vote's symbol (`VoteChoice.symbolName`); "Present", "Not voting"
    /// in ink 2, as How Congress voted shows them (`CongressMemberVoteRow.position`).
    private var positionLabel: some View {
        let position = CongressMemberVoteRow.position(vote.position)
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

/// A Their bills row (UX-39d): the docket line with the number, the chamber and the status stamp from the bills
/// manifest (VETOED for a standing veto, ENDED WITH THE 119TH CONGRESS for a New or Updated bill of an ended Congress),
/// then the title, and the chevron. One VoiceOver element: "House bill 12, Extends a school meals program. New." A New
/// bill shows NEW only when it was introduced inside the history-window setting, as on its slip and page (UX-29,
/// approved 2026-11-23); otherwise the row has no stamp and reads "House bill 12, Extends a school meals program." A
/// Passed bill that has passed only one chamber is stamped PASSED HOUSE or PASSED SENATE, as on its slip and page, and
/// reads "House bill 12, Extends a school meals program. Passed the House." (UX-38, approved 2026-11-23).
struct CongressMemberRecordBillRow: View {
    let bill: MemberRecordBill
    var now: Date = CongressCalendar.now()
    /// The bill was introduced inside the history-window setting (`BillsStore.introducedDate(forGUID:)`): only then
    /// may a New bill show NEW. False when the day is not known.
    var showsNewStamp = false
    /// The one chamber that passed the bill when only one has (`BillsStore.oneChamberPassage`, which reads the
    /// bill's own passage days first): a Passed bill's stamp then reads PASSED HOUSE or PASSED SENATE. Nil when not
    /// known.
    var passedChamber: PassedChamber? = nil

    private var stampKind: StatusStamp.Kind? {
        bill.status.flatMap {
            StatusStamp.Kind.docket(
                status: $0,
                vetoed: bill.vetoed,
                endedCongress: bill.endedCongress(at: now),
                passedChamber: passedChamber,
                showsNew: showsNewStamp
            )
        }
    }

    var accessibilityLabel: String {
        CongressMemberRecordCopy.spokenBillRow(number: bill.number, title: bill.title, stamp: stampKind?.spokenWord)
    }

    var body: some View {
        HStack(alignment: .center, spacing: BillboardStyle.Space.s) {
            VStack(alignment: .leading, spacing: 6) {
                DocketLine(
                    number: bill.number,
                    status: bill.status,
                    vetoed: bill.vetoed,
                    endedCongress: bill.endedCongress(at: now),
                    passedChamber: passedChamber,
                    showsNewStamp: showsNewStamp
                )
                if let title = bill.title {
                    Text(title)
                        .textRole(.body)
                        .foregroundStyle(BillboardColors.primaryText)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            RowChevron()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// The member page record's copy (UX-39d, approved on 2026-11-23; the per-Congress subhead and the Present and
/// Not voting VoiceOver lines approved on 2026-11-26). Glossary terms: "votes and bills", "in Billboard". No judging
/// word for a position.
enum CongressMemberRecordCopy {
    static let howTheyVotedTitle = "How they voted"
    static let howTheyVotedCaption = "Their latest roll-call vote on each bill in Billboard, newest first."
    static let noVotes = "No roll-call votes on bills in Billboard yet."
    static let theirBillsTitle = "Their bills"
    static let noBills = "No sponsored bills in Billboard yet."
    static let couldNotLoadTitle = "Couldn't load their votes and bills"
    static let couldNotLoadMessage = "Check your connection and try again."
    static let tryAgain = "Try again"
    static let showMore = "Show more"
    /// The loading line under How they voted. Not in the list approved on 2026-11-23: awaiting the maintainers' approval.
    static let loading = "Loading their votes and bills…"

    /// Their bills' subhead, one per Congress, newest first: "Bills they sponsored in the 120th Congress, in
    /// Billboard." It replaces the 119th-only line approved on 2026-11-23, which stops being true once the list spans two Congresses.
    static func sponsoredSubhead(congress: Int) -> String {
        "Bills they sponsored in the \(SpokenForm.ordinal(congress)) Congress, in Billboard."
    }

    /// The UX-18 line: "You and Jordan Ellis voted alike on 4 of 6 bills."
    static func votedAlike(memberName: String, alike: Int, shared: Int) -> String {
        "You and \(memberName) voted alike on \(alike) of \(shared) bills."
    }

    /// "You voted Yea", "You voted Nay", "You abstained".
    static func yourVote(_ vote: VoteType) -> String {
        VoteChoice(vote).confirmationMessage
    }

    /// The member's position for VoiceOver: "They voted Yea", "They voted Nay", "They voted Present", "Not voting".
    static func spokenPosition(_ raw: String) -> String {
        let word = CongressMemberVoteRow.position(raw).word
        return word == "Not voting" ? word : "They voted \(word)"
    }

    /// A How they voted row for VoiceOver: "House bill 1285, Funds grants for rural broadband. They voted Yea. You
    /// voted Nay." An older bill's number names its Congress ("House bill 1285, 119th Congress, ..."); without a title,
    /// "House bill 900. Not voting."
    static func spokenVoteRow(number: String, congressTag: String?, title: String?, position: String, yourVote: VoteType?) -> String {
        let spokenNumber = SpokenForm.withCongress(SpokenForm.billNumber(number), congressTag: congressTag)
        let head = title.map { "\(spokenNumber), \($0)" } ?? spokenNumber
        var sentences = [head, spokenPosition(position)]
        if let yourVote { sentences.append(Self.yourVote(yourVote)) }
        return SpokenSentences.join(sentences)
    }

    /// A Their bills row for VoiceOver: "House bill 12, Extends a school meals program. New."
    static func spokenBillRow(number: String, title: String?, stamp: String?) -> String {
        let spokenNumber = SpokenForm.billNumber(number)
        let head = title.map { "\(spokenNumber), \($0)" } ?? spokenNumber
        return SpokenSentences.join([head, stamp])
    }

    static let votesIdentifier = "member.record.votes"
    static let billsIdentifier = "member.record.bills"
    static let retryIdentifier = "member.record.retry"
    static let moreRetryIdentifier = "member.record.votes.retry"
    static let moreVotesIdentifier = "member.record.votes.more"
    static let moreBillsIdentifier = "member.record.bills.more"
    static let votedAlikeIdentifier = "member.record.votedAlike"

    static func voteRowIdentifier(_ index: Int) -> String { "member.record.vote.\(index)" }
    static func billRowIdentifier(_ guid: String) -> String { "member.record.bill.\(guid)" }
}
