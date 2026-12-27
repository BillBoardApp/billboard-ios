import SwiftUI

// The rows of the Updates tab (Civic Record spec 4.53): ruled rows on paper, not cards. Each is one
// VoiceOver element whose label carries the full text at every size; at accessibility sizes the line
// limits go, so titles and action text wrap in full (spec 2.5, 7.2). No other users' votes in any of
// them (INT-11): a Recent actions row shows only the reader's own vote.

/// The Updates list's measures (spec 2.8, 3.5): the 16 pt list gutter, 28 pt above each section head,
/// 12 pt from a head to what follows, 12 pt above and below a row's text.
enum UpdatesLayout {
    static let gutter = BillboardStyle.Space.l
    static let sectionSpacing = BillboardStyle.Space.xxl
    static let headToContent = BillboardStyle.Space.m
    static let rowVertical = BillboardStyle.Space.m
    /// Line limits at the default sizes (none at accessibility sizes).
    static let titleLines = 2
    static let textLines = 3
}

/// The date at the trailing edge of a Recent actions row: the action's day as Congress dates it ("2026-10-14", a
/// calendar day, read in UTC so it never moves to the day before). "Oct 14"; "Dec 30, 2025" when it is not this year;
/// in the reader's region, as the slips and the masthead above the rows write dates (`DocketDate`: "14 Oct" in the
/// UK).
struct UpdatesActionDate: Equatable {
    /// "Oct 14" (the `docket` role sets it in capitals).
    let printed: String
    /// "October 14".
    let spoken: String

    /// The date of `day`, or nil when it is not a date. A day with a time is read in `timeZone`.
    init?(day: String, now: Date = Date(), locale: Locale = .current, timeZone: TimeZone = .current) {
        guard let raw = day.trimmedNonEmpty, let date = FlexibleISO8601.parse(raw) else { return nil }
        let isCalendarDay = raw.count == 10 && !raw.contains("T")
        let zone = isCalendarDay ? (TimeZone(secondsFromGMT: 0) ?? .gmt) : timeZone
        self.init(date: date, timeZone: zone, now: now, nowTimeZone: timeZone, locale: locale)
    }

    init(date: Date, timeZone: TimeZone, now: Date = Date(), nowTimeZone: TimeZone = .current, locale: Locale = .current) {
        (printed, spoken) = DocketDate.monthDay(date, now: now, locale: locale, timeZone: timeZone, nowTimeZone: nowTimeZone)
    }
}

/// A Recent actions row (UX-35, spec 4.53): one bill the reader voted on or watches, as the server lists it. The
/// docket line (the number, an older bill's Congress, the outcome or ended stamp, and the action's date at the
/// trailing edge), the title (`name`, 2 lines), what happened (`body`, `ink2`, 3 lines), the caption with the
/// reader's vote, the day they voted and Watching, and, after a Yea or a Nay, the line saying how long before the
/// chamber's roll call they voted (UX-41 concept 2; both `caption`, `ink2`: no vote colour, the same for every
/// outcome; an Abstain row has no timing line, decided 2026-12-04), over a hairline. No line limits at accessibility
/// sizes. One VoiceOver element: "Rural Broadband Access Act. House bill 77. Passed. Presented to President, November
/// 19. You voted Yea on October 26. You voted 24 days before the House did." It opens the bill with the vote panel
/// (`NotificationsView`).
///
/// A Passed bill that has passed only one chamber is stamped PASSED HOUSE or PASSED SENATE, as everywhere a status
/// shows (`passedChamber`, UX-38, approved 2026-11-23): plain PASSED would read as finished, and a vote from the Bills
/// list brings such a bill here. When the row's action is that passage, the row says it twice, in the stamp and in
/// what happened: "House bill 77. Passed the House. Passed the House, November 19."
struct UpdatesBillRow: View {
    let item: RecentAction
    /// The vote the row shows (`RecentActionsStore.shown`): this device's, else the server's.
    var vote: VoteType?
    /// The vote the row shows is not saved as far as the list knows: its write is still out, it is marked not saved
    /// yet, or this device saved it after the list was read (`BillsStore.heldVoteIsUnsaved(forBillGUID:listLoadedAt:)`).
    /// The row then leaves out the day and the timing, which describe the server's saved vote as the list read it.
    var isVoteUnsaved = false
    /// Whether the row says Watching (`RecentActionsStore.shown`).
    var isWatched = false
    /// The one chamber that passed the row's bill when only one has (`BillsStore.oneChamberPassage`, which reads the
    /// row's own passage days first): a Passed bill's stamp then reads PASSED HOUSE or PASSED SENATE. Nil when not
    /// known.
    var passedChamber: PassedChamber? = nil
    /// Decides the older-Congress tag, the ended stamp (REL-46) and whether the date needs its year. The past-Congress
    /// rules' clock by default (`CongressCalendar.now()`), which the tests pin.
    var now: Date = CongressCalendar.now()

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The caption's word for a watched bill.
    static let watchingWord = "Watching"

    /// What happened when the action is on the companion the row does not show (UX-35, approved 2026-11-26): "S. 50:
    /// Failed in the Senate", read "Senate bill 50: Failed in the Senate".
    static func otherMemberAction(number: String, text: String) -> (printed: String, spoken: String) {
        ("\(number): \(text)", "\(SpokenForm.billNumber(number)): \(text)")
    }

    /// The caption: "You voted Yea", "You voted Nay" or "You abstained" (the ballot stamp's words), "Watching", or
    /// "You voted Yea · Watching", read "You voted Yea. Watching."; with the day of the vote when the row may print it
    /// (`voteDay`), "You voted Yea · Oct 3" or "You voted Yea · Oct 3 · Watching", read "You voted Yea on October 3.
    /// Watching." (UX-41, approved 2026-11-23 and 2026-11-26); "You abstained · Oct 3", read "You abstained on October
    /// 3." (that reading approved 2026-12-04). Nil with neither a vote nor a watch.
    static func caption(
        vote: VoteType?,
        isWatched: Bool,
        voteDay: VoteTimingFormatting.Line? = nil
    ) -> (printed: String, spoken: String)? {
        VoteTimingFormatting.caption(vote: vote, day: voteDay, isWatched: isWatched, watchingWord: watchingWord)
            .map { (printed: $0.printed, spoken: $0.spoken) }
    }

    /// The row's vote is the server's `yourVote`, saved, so the day and the timing the server sent describe it
    /// (`VoteTimingFormatting.describesServerVote`).
    private var describesServerVote: Bool {
        VoteTimingFormatting.describesServerVote(shown: vote, serverVote: item.yourVote, shownIsUnsaved: isVoteUnsaved)
    }

    /// The day the vote was last saved ("Oct 26"; the year when it is not this year in Eastern time), only for the
    /// server's saved vote; nil otherwise or when the server sent no day.
    var voteDay: VoteTimingFormatting.Line? {
        guard describesServerVote else { return nil }
        return VoteTimingFormatting.voteDay(item.votedOn, now: now)
    }

    /// "You voted 24 days before the House did.", only for the server's saved vote, a Yea or a Nay, and when the server
    /// sent the timing; nil otherwise. An Abstain row has none (`VoteTimingFormatting.timingLine`), so it is neither
    /// printed nor read.
    var timingLine: String? {
        guard describesServerVote, let vote, let timing = item.voteTiming else { return nil }
        return VoteTimingFormatting.timingLine(after: vote, chamber: timing.chamber, daysBefore: timing.daysBefore)
    }

    /// The docket line: the number, an older bill's Congress and only an outcome's stamp (Passed, or Passed House or
    /// Passed Senate for a bill that passed one chamber, Failed, Became law, Vetoed) or the ended stamp. New and
    /// Updated are not stamped: the row is news about the bill, not its state on the Bills list.
    var docketLine: DocketLine {
        let ended = item.endedCongress(at: now)
        let stamped = item.billStatus.flatMap { status in
            status.isDecided || item.vetoed || ended != nil ? status : nil
        }
        return DocketLine(
            number: item.officialNumber,
            status: stamped,
            vetoed: item.vetoed,
            endedCongress: ended,
            congressTag: item.olderCongressTag(at: now),
            passedChamber: passedChamber
        )
    }

    private var date: UpdatesActionDate? {
        UpdatesActionDate(day: item.action.date, now: now)
    }

    /// What happened, naming the other member when the action is on it.
    var actionText: (printed: String, spoken: String) {
        guard item.isOnOtherMember else { return (item.action.text, item.action.text) }
        return Self.otherMemberAction(number: item.action.officialNumber, text: item.action.text)
    }

    private var caption: (printed: String, spoken: String)? {
        Self.caption(vote: vote, isWatched: isWatched, voteDay: voteDay)
    }

    /// "Rural Broadband Access Act. House bill 77. Passed. Presented to President, November 19. You voted Yea on
    /// October 26. Watching. You voted 24 days before the House did."
    var accessibilityText: String {
        let action = actionText.spoken
        return SpokenSentences.join([
            item.title,
            docketLine.accessibilityText,
            date.map { "\(action), \($0.spoken)" } ?? action,
            caption?.spoken,
            timingLine
        ])
    }

    var body: some View {
        let isAX = dynamicTypeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                docketRow(isAX: isAX)

                UpdatesRowTitle(text: item.title, lineLimit: isAX ? nil : UpdatesLayout.titleLines)
                    .padding(.top, BillboardStyle.Space.s)

                if let action = actionText.printed.trimmedNonEmpty {
                    UpdatesRowText(text: action, lineLimit: isAX ? nil : UpdatesLayout.textLines)
                        .padding(.top, 5)
                }
                if let caption {
                    UpdatesRowCaption(text: caption.printed)
                        .padding(.top, 6)
                }
                if let timingLine {
                    UpdatesRowCaption(text: timingLine)
                        .padding(.top, 2)
                }
            }
            .padding(.vertical, UpdatesLayout.rowVertical)
            HairlineRule()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    /// The docket line with the date at its trailing edge; at accessibility sizes the date goes under it.
    @ViewBuilder
    private func docketRow(isAX: Bool) -> some View {
        let dateText = date.map {
            Text($0.printed)
                .textRole(.docket)
                .foregroundStyle(BillboardColors.dimText)
        }
        if isAX {
            VStack(alignment: .leading, spacing: 6) {
                docketLine
                dateText?.fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.s) {
                docketLine
                dateText?.fixedSize()
            }
        }
    }
}

/// A row's title: `name`, `ink`.
private struct UpdatesRowTitle: View {
    let text: String
    let lineLimit: Int?

    var body: some View {
        Text(text)
            .textRole(.name)
            .foregroundStyle(BillboardColors.primaryText)
            .multilineTextAlignment(.leading)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A row's action text: `body`, `ink2`.
private struct UpdatesRowText: View {
    let text: String
    let lineLimit: Int?

    var body: some View {
        Text(text)
            .textRole(.body)
            .foregroundStyle(BillboardColors.secondaryText)
            .multilineTextAlignment(.leading)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A row's caption (the reader's vote, its day and Watching) and its timing line: `caption`, `ink2`, never a vote
/// colour.
private struct UpdatesRowCaption: View {
    let text: String

    var body: some View {
        Text(text)
            .textRole(.caption)
            .foregroundStyle(BillboardColors.secondaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The hint under Recent actions (spec 4.49): `caption`, `ink2`.
struct UpdatesSectionHint: View {
    let text: String

    var body: some View {
        Text(text)
            .textRole(.caption)
            .foregroundStyle(BillboardColors.secondaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The push-permission primer (spec 4.50): a ruled block, not a card. The title (`name`), what Billboard
/// can send as a plain list between dotted rules (no check glyphs), where to choose, then the primary
/// "Turn on notifications" and the text button "Not now" (stacked at accessibility sizes). It asks iOS
/// only when the person opts in.
struct UpdatesPushPrimer: View {
    let onEnable: () -> Void
    let onNotNow: () -> Void

    static let title = "Get notified about bills that matter to you"
    static let benefits = [
        "New bills on topics you follow",
        "Changes to bills you voted on",
        "Actions in Congress on bills you watch",
        "Bills that pass or fail",
        "Your Weekly Brief"
    ]

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HairlineRule()
            VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
                Text(Self.title)
                    .textRole(.name)
                    .foregroundStyle(BillboardColors.primaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 0) {
                    Text("Billboard can send you notifications about:")
                        .textRole(.body)
                        .foregroundStyle(BillboardColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, BillboardStyle.Space.s)
                    ForEach(Array(Self.benefits.enumerated()), id: \.offset) { index, benefit in
                        if index > 0 {
                            DottedRule()
                        }
                        Text(benefit)
                            .textRole(.body)
                            .foregroundStyle(BillboardColors.primaryText)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, BillboardStyle.Space.s)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                Text("Choose which ones you get in Profile at any time.")
                    .textRole(.caption)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
                        enableButton(fullWidth: true)
                        notNowButton
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: BillboardStyle.Space.m) {
                            enableButton(fullWidth: false)
                            notNowButton
                        }
                        VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
                            enableButton(fullWidth: true)
                            notNowButton
                        }
                    }
                }
            }
            .padding(.top, BillboardStyle.Space.l)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A container, so the buttons inside keep their own ids.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("updates.pushPrimer")
    }

    private func enableButton(fullWidth: Bool) -> some View {
        Button("Turn on notifications", action: onEnable)
            .buttonStyle(BillboardButtonStyle(kind: .primary, fullWidth: fullWidth))
            .accessibilityIdentifier("updates.pushPrimer.enable")
    }

    private var notNowButton: some View {
        Button("Not now", action: onNotNow)
            .buttonStyle(BillboardButtonStyle(kind: .textButton))
            .accessibilityIdentifier("updates.pushPrimer.notNow")
    }
}
