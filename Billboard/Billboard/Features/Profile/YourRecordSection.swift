import SwiftUI

/// "Weeks you voted" from a score (UX-41 concept 3, approved 2026-11-23): how many of the last 8 Eastern weeks (Sunday to Saturday)
/// had a vote, never a streak, so a missed week shows no break and says nothing. Pure, for tests. Nil when the score
/// has no weeks: a server before billboard-backend #43, a score cached before 1.3, or a malformed field (the contract
/// sends exactly 8 weeks).
struct WeeksVotedSummary: Equatable {
    /// One mark of the strip.
    struct Mark: Equatable {
        let weekStart: String
        /// The week has at least one vote: `ink`; else `rule2`.
        let voted: Bool
    }

    /// The weeks the strip covers, as the server sends them.
    static let weekCount = 8

    static let spanLabel = "Last 8 weeks"
    static let thisWeekLabel = "This week"

    /// Oldest first; the last is this week.
    let marks: [Mark]
    /// Weeks with a vote, 0 to 8.
    let weeksVoted: Int

    init?(score: CivicScore) {
        guard let weeks = score.recentVoteWeeks, weeks.count == Self.weekCount else { return nil }
        // `VoteWeek.count` is the week's vote tally, not a collection size.
        // swiftlint:disable:next empty_count
        marks = weeks.map { Mark(weekStart: $0.weekStart, voted: $0.count > 0) }
        weeksVoted = min(max(score.weeksVoted ?? 0, 0), Self.weekCount)
    }

    /// The week the strip's last mark stands for, labelled "This week".
    var thisWeek: Mark? { marks.last }

    /// The Ledger's answer: "6 of the last 8".
    var countText: String { "\(weeksVoted) of the last 8" }

    /// The strip as one VoiceOver element: "Voted in 6 of the last 8 weeks." (the same words for 1 week).
    var spokenSummary: String { "Voted in \(weeksVoted) of the last 8 weeks." }
}

/// The weeks as a strip of marks (UX-41 concept 3): one square-ended mark per Eastern week, oldest first, `ink` for a
/// week with a vote and `rule2` for one without, with "Last 8 weeks" under the first and "This week" under the last
/// in the docket face. The marks keep their height at every text size and share the row's width; at accessibility
/// sizes the two labels stack when they no longer fit on one line. One VoiceOver element: "Voted in 6 of the last 8
/// weeks." No colour but ink, no motion, and nothing for a missed week.
struct WeeksVotedStrip: View {
    let summary: WeeksVotedSummary

    static let markHeight: CGFloat = 20
    static let markGap: CGFloat = 6
    /// The strip stops widening on a wide screen, as the theme bars do.
    static let maximumWidth: CGFloat = 430

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
            HStack(spacing: Self.markGap) {
                ForEach(Array(summary.marks.enumerated()), id: \.offset) { _, mark in
                    Rectangle()
                        .fill(mark.voted ? BillboardColors.primaryText : BillboardColors.rule2)
                        .frame(maxWidth: .infinity)
                        .frame(height: Self.markHeight)
                }
            }
            .accessibilityHidden(true)

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.m) {
                    label(WeeksVotedSummary.spanLabel)
                    Spacer(minLength: 0)
                    label(WeeksVotedSummary.thisWeekLabel)
                }
                VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
                    label(WeeksVotedSummary.spanLabel)
                    label(WeeksVotedSummary.thisWeekLabel)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .accessibilityHidden(true)
        }
        .frame(maxWidth: Self.maximumWidth, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary.spokenSummary)
        .accessibilityIdentifier("record.weeks")
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .textRole(.docket)
            .foregroundStyle(BillboardColors.dimText)
            .fixedSize()
    }
}

/// The Civic Rank row at the foot of Your record: "Civic Rank" in the ledger's label column, the rank's name and the
/// chevron; it opens the Civic Rank sheet. VoiceOver: "Civic Rank, Steward", hint "Shows your civic rank details".
struct CivicRankRow: View {
    let rankTitle: String
    let action: () -> Void

    static let title = "Civic Rank"
    static let hint = "Shows your civic rank details"

    static func spokenLabel(rankTitle: String) -> String { "\(title), \(rankTitle)" }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: BillboardStyle.Space.s) {
                LedgerRow(label: Self.title) {
                    Text(rankTitle)
                        .textRole(.body)
                        .foregroundStyle(BillboardColors.primaryText)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                RowChevron()
            }
            .padding(.vertical, BillboardStyle.Space.s)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel(Self.spokenLabel(rankTitle: rankTitle))
        .accessibilityHint(Self.hint)
        .accessibilityIdentifier("record.civicRank")
    }
}

/// "Your record" (UX-41 concept 3; approved 2026-11-23: first on Profile, under the header), where the masthead's Civic Score and
/// streak chips went: a ledger with Bills voted and Weeks you voted ("6 of the last 8"), the weeks strip, and the
/// Civic Rank row, which opens the Civic Rank sheet. Without the week fields, only Bills voted and the Civic Rank row.
///
/// Until the score has loaded (UX-39 N11), the Civic Rank loading line, or COULDN'T LOAD with Try again when the read
/// failed and nothing is cached: never `CivicScore.empty`'s 0 or "Citizen". Drawn from plain values, for render tests.
struct YourRecordSection: View {
    let score: CivicScore
    var phase: CivicLoadPhase = .loaded
    let onOpenCivicRank: () -> Void
    var onRetry: () -> Void = {}

    static let title = "Your record"
    static let billsVotedLabel = "Bills voted"
    static let weeksVotedLabel = "Weeks you voted"

    /// The ledger: Bills voted, then Weeks you voted when the score has weeks.
    static func ledgerRows(_ score: CivicScore) -> [Ledger.Row] {
        var rows = [Ledger.Row(billsVotedLabel, "\(score.totalVotes)")]
        if let weeks = WeeksVotedSummary(score: score) {
            rows.append(Ledger.Row(weeksVotedLabel, weeks.countText))
        }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ProfileLayout.headToContent) {
            SectionHeader(Self.title)

            switch phase {
            case .loaded:
                VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
                    Ledger(rows: Self.ledgerRows(score), answerRole: .figure)
                    if let weeks = WeeksVotedSummary(score: score) {
                        WeeksVotedStrip(summary: weeks)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        HairlineRule()
                        CivicRankRow(rankTitle: score.rank.title, action: onOpenCivicRank)
                    }
                }
            case .loading:
                CongressLoadingLine(text: CivicRankSheetContent.loadingText)
                    .accessibilityIdentifier("record.loading")
            case .failed(let message):
                RecordNotice(
                    .couldNotLoad,
                    title: CivicRankSheetContent.failedTitle,
                    message: message,
                    action: .init(title: "Try again", accessibilityIdentifier: "record.retry", perform: onRetry)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // A container, so the rows and the controls inside keep their own ids.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.record")
    }
}
