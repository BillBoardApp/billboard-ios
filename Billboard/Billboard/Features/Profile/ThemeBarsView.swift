import SwiftUI

/// One profile on the theme bars, told apart by line style rather than hue (Civic Record spec 3.27).
struct ThemeChartDataset {
    enum Style: Equatable {
        /// `ink` at 8% inside a 1 pt `ink` edge: your own profile, or the member on a member page.
        case solid
        /// A 1.5 pt `ink2` dashed outline (4 on, 3 off), nothing inside: "You" beside a member.
        case dashed
    }

    let profile: CivicProfileResponse
    let label: String
    var style: Style = .solid
}

/// The bars' words (UX-40 L4, copy approved 2026-11-23): "theme", "votes" and, for a member, "votes and bills"; never
/// "axis", "lean" or "signal" (glossary 2.4.1).
enum ThemeBarsCopy {
    /// A theme without a score yet (spec D 2.4.2).
    static let notEnoughData = "Not enough data"

    /// Between a score and its count, and between Not enough data and the votes short: "You: ← 3/10 · 31 votes".
    static let figureSeparator = " · "

    /// How far a score is from the center: "3/10", and "0/10" at the center.
    private static func distance(_ score: CivicProfileThemeScore) -> String {
        "\(score.distance)/\(CivicProfileThemeScore.maximum)"
    }

    /// A score as it is shown, with an arrow on the side it points to: "← 3/10" toward the word on the left, "4/10 →"
    /// toward the word on the right, "0/10" at the center. Never a plus or a minus: neither side is better. The arrows are
    /// characters of the text, so they take its ink and size and are never mirrored, and a no-break space keeps each on its
    /// number's line. For the eye only: VoiceOver reads `spokenFigure`.
    static func figure(_ score: CivicProfileThemeScore) -> String {
        switch score.side {
        case .left: return "\u{2190}\u{00A0}\(distance(score))"
        case .right: return "\(distance(score))\u{00A0}\u{2192}"
        case nil: return distance(score)
        }
    }

    /// The same score as VoiceOver reads it, its side in the theme's own words: "3/10, toward Shared", "0/10, center".
    static func spokenFigure(_ axis: CivicProfileAxis, score: CivicProfileThemeScore) -> String {
        guard let side = score.side else { return "\(distance(score)), center" }
        return "\(distance(score)), toward \(axis.label(on: side))"
    }

    /// The score under a theme's bar, and under a theme in the scores table: "You: ← 3/10", "Member: 0/10".
    static func scoreText(subjectLabel: String, score: CivicProfileThemeScore) -> String {
        "\(subjectLabel): \(figure(score))"
    }

    /// Under your bar: "12 votes", "1 vote".
    static func votes(_ count: Int) -> String {
        count == 1 ? "1 vote" : "\(count) votes"
    }

    /// Under a member's bar: "9 votes and bills", "1 vote or bill".
    static func votesAndBills(_ count: Int) -> String {
        count == 1 ? "1 vote or bill" : "\(count) votes and bills"
    }

    /// The count line for a profile: votes for you, votes and bills for a member.
    static func count(_ count: Int, isMember: Bool) -> String {
        isMember ? votesAndBills(count) : votes(count)
    }

    /// What a theme without a score still has: "5 of 8 votes" (yours, when the server sends the count and the
    /// floor, and the count is under it); nil for a member, whose line is "Not enough data" alone.
    static func shortfall(count: Int?, floor: Int?, isMember: Bool) -> String? {
        guard !isMember, let count, let floor, count < floor else { return nil }
        return "\(count) of \(floor) vote\(floor == 1 ? "" : "s")"
    }

    /// The line under a theme without a score: "Not enough data · 5 of 8 votes", or "Not enough data".
    static func notEnoughDataLine(shortfall: String?) -> String {
        guard let shortfall else { return notEnoughData }
        return notEnoughData + figureSeparator + shortfall
    }

    /// The theme as VoiceOver opens its element, its title and its end words in the order they are shown:
    /// "Responsibility: Shared to Individual."
    static func spokenTheme(_ axis: CivicProfileAxis) -> String {
        "\(axis.title): \(axis.leftLabel) to \(axis.rightLabel)."
    }

    /// One profile's part of a theme's element: "You: 3/10, toward Shared.", "You: 0/10, center." or "You: not enough
    /// data."
    static func spokenScore(_ axis: CivicProfileAxis, subjectLabel: String, score: CivicProfileThemeScore?) -> String {
        guard let score else { return "\(subjectLabel): \(notEnoughData.lowercased())." }
        return "\(subjectLabel): \(spokenFigure(axis, score: score))."
    }

    /// A theme on one profile, one VoiceOver element: "Responsibility: Shared to Individual. You: 3/10, toward
    /// Shared. 31 votes." Without a score: "Responsibility: Shared to Individual. Not enough data. 5 of 8 votes."
    static func spokenSingle(_ axis: CivicProfileAxis, dataset: ThemeChartDataset, count: String?, shortfall: String?) -> String {
        let theme = spokenTheme(axis)
        guard let score = dataset.profile.score(for: axis) else {
            guard let shortfall else { return "\(theme) \(notEnoughData)." }
            return "\(theme) \(notEnoughData). \(shortfall)."
        }
        let scoreLine = spokenScore(axis, subjectLabel: dataset.label, score: score)
        guard let count else { return "\(theme) \(scoreLine)" }
        return "\(theme) \(scoreLine) \(count)."
    }

    /// A theme in Compare to you, one VoiceOver element: "Responsibility: Shared to Individual. Jordan Ellis: 4/10,
    /// toward Shared. You: 3/10, toward Individual."
    static func spokenCompare(_ axis: CivicProfileAxis, datasets: [ThemeChartDataset]) -> String {
        let parts = datasets.map { dataset in
            spokenScore(axis, subjectLabel: dataset.label, score: dataset.profile.score(for: axis))
        }
        return ([spokenTheme(axis)] + parts).joined(separator: " ")
    }

    /// Under a theme in Compare to you when one profile has no score there, so a missing bar is not read as a score at
    /// the center: "You: Not enough data".
    static func missingInCompare(subjectLabel: String) -> String {
        "\(subjectLabel): \(notEnoughData)"
    }

    /// The lines under a theme in Compare to you: "You: Not enough data" for each profile without a score there
    /// when another has one, "Not enough data" when none has, and none when every profile has a score.
    static func missingLines(_ axis: CivicProfileAxis, datasets: [ThemeChartDataset]) -> [String] {
        let missing = datasets.filter { $0.profile.score(for: axis) == nil }
        guard missing.count < datasets.count else { return [notEnoughData] }
        return missing.map { missingInCompare(subjectLabel: $0.label) }
    }

    /// The legend's sample as VoiceOver reads it: "Jordan Ellis, solid bar", "You, dashed bar".
    static func spokenLegendSample(_ dataset: ThemeChartDataset) -> String {
        dataset.style == .solid ? "\(dataset.label), solid bar" : "\(dataset.label), dashed bar"
    }
}

/// What one theme's row says, worked out from its profiles: the marks on its track, the words under the track and
/// what VoiceOver reads. The row draws from it and the tests read it, since the row's one VoiceOver element keeps its
/// visible words out of the accessibility tree.
struct ThemeBarRowContent: Equatable {
    /// The words under the track.
    enum Figures: Equatable {
        /// One profile with a score: the score ("You: ← 3/10", `caption` semibold `ink`) and its count ("31 votes",
        /// `caption` `ink2`), nil when the server sent no count and the count line is hidden.
        case score(String, count: String?)
        /// Lines in `caption` `ink2`: "Not enough data · 5 of 8 votes" for one profile without a score, and in
        /// Compare to you `ThemeBarsCopy.missingLines` (often none).
        case notes([String])

        /// The words as they read on one line: "You: ← 3/10 · 31 votes", "Not enough data · 3 of 8 votes".
        var lines: [String] {
            switch self {
            case let .score(score, count):
                return [count.map { score + ThemeBarsCopy.figureSeparator + $0 } ?? score]
            case let .notes(notes):
                return notes
            }
        }
    }

    let axis: CivicProfileAxis
    /// One per profile, nil for a profile without a score on this theme.
    let marks: [ThemeBarTrack.Mark?]
    let figures: Figures
    let spokenText: String

    /// One profile with its score and count under the bar (`showsFigures`), or Compare to you, whose scores are in
    /// the table under the chart.
    init(axis: CivicProfileAxis, datasets: [ThemeChartDataset], showsFigures: Bool) {
        self.axis = axis
        marks = datasets.map { dataset in
            dataset.profile.score(for: axis).map { ThemeBarTrack.Mark(score: $0, style: dataset.style) }
        }
        guard showsFigures, let dataset = datasets.first else {
            figures = .notes(ThemeBarsCopy.missingLines(axis, datasets: datasets))
            spokenText = ThemeBarsCopy.spokenCompare(axis, datasets: datasets)
            return
        }
        let profile = dataset.profile
        let count = profile.themeCount(for: axis)
        let countText = count.map { ThemeBarsCopy.count($0, isMember: profile.isMemberProfile) }
        let shortfall = ThemeBarsCopy.shortfall(count: count, floor: profile.minThemeVotes, isMember: profile.isMemberProfile)
        if let score = profile.score(for: axis) {
            figures = .score(ThemeBarsCopy.scoreText(subjectLabel: dataset.label, score: score), count: countText)
        } else {
            figures = .notes([ThemeBarsCopy.notEnoughDataLine(shortfall: shortfall)])
        }
        spokenText = ThemeBarsCopy.spokenSingle(axis, dataset: dataset, count: countText, shortfall: shortfall)
    }
}

/// The Civic Profile's themes as six diverging bars (UX-40 L4; Civic Record spec 3.27). Each theme is one row in the
/// rubric's fixed order, never sorted by score: its title on a line of its own at the leading edge, in the `caption` size
/// semibold `ink` (project decision of 2026-12-21), its left-hand word and right-hand word in the `caption` role
/// (`ink2`), a track from one end to the other with a tick at the middle (a score of 0), and a bar from the middle toward
/// one of the words, as long as the score (project decision of 2026-12-24), in ink on both sides (no vote, party or other
/// hues). One profile shows its score and count under the bar, an arrow by the score pointing the way the bar goes ("You:
/// ← 3/10 · 31 votes"); a theme without a score has a dashed track and "Not enough data · 5 of 8 votes". Two profiles
/// (Compare to you) draw two thin bars per theme, the first solid and the second a dashed outline, and leave the scores
/// to the table under the chart.
///
/// At accessibility sizes the end words stack over the track (left-hand word first, right-hand word under it at
/// the trailing edge). The title and the words wrap, and nothing shrinks or truncates. VoiceOver reads one element per
/// theme with the direction in words.
struct ThemeBarsView: View {
    private let datasets: [ThemeChartDataset]
    private let showsFigures: Bool

    /// One profile, its score and count under each bar ("You: ← 3/10 · 31 votes", "Member: 4/10 → · 24 votes and bills").
    init(profile: CivicProfileResponse, scoreSubjectLabel: String = "You") {
        self.datasets = [ThemeChartDataset(profile: profile, label: scoreSubjectLabel, style: .solid)]
        self.showsFigures = true
    }

    /// Two profiles told apart by line style, the scores in the table under the chart.
    init(datasets: [ThemeChartDataset]) {
        self.datasets = datasets
        self.showsFigures = false
    }

    static let rowSpacing: CGFloat = BillboardStyle.Space.xl

    /// Each theme's row, in the rubric's fixed order.
    var rows: [ThemeBarRowContent] {
        CivicProfileAxis.allCases.map { ThemeBarRowContent(axis: $0, datasets: datasets, showsFigures: showsFigures) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            ForEach(rows, id: \.axis) { content in
                ThemeBarRow(content: content)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One theme: its title, the end words, the track and the words under it, all from its `ThemeBarRowContent`.
private struct ThemeBarRow: View {
    let content: ThemeBarRowContent

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var axis: CivicProfileAxis {
        content.axis
    }

    var body: some View {
        VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .center, spacing: 6) {
            ThemeSemiboldCaption(text: axis.title)
                .frame(maxWidth: .infinity, alignment: .leading)
            endWords
            ThemeBarTrack(marks: content.marks)
            figures
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.spokenText)
    }

    // MARK: End words

    @ViewBuilder
    private var endWords: some View {
        if dynamicTypeSize.isAccessibilitySize {
            stackedEndWords
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    captionText(axis.leftLabel, color: BillboardColors.secondaryText)
                        .fixedSize()
                    Spacer(minLength: BillboardStyle.Space.m)
                    captionText(axis.rightLabel, color: BillboardColors.secondaryText)
                        .fixedSize()
                }
                stackedEndWords
            }
        }
    }

    private var stackedEndWords: some View {
        VStack(spacing: 2) {
            captionText(axis.leftLabel, color: BillboardColors.secondaryText, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            captionText(axis.rightLabel, color: BillboardColors.secondaryText, alignment: .trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    // MARK: Under the track

    @ViewBuilder
    private var figures: some View {
        switch content.figures {
        case let .score(score, count):
            scoreAndCount(score, count: count)
        case let .notes(notes):
            ForEach(notes, id: \.self) { note in
                captionText(note, color: BillboardColors.secondaryText)
            }
        }
    }

    /// One profile's score and count: on one line ("You: ← 3/10 · 31 votes"), or the count under the score when they
    /// do not fit and at accessibility sizes.
    @ViewBuilder
    private func scoreAndCount(_ score: String, count: String?) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                ThemeSemiboldCaption(text: score)
                if let count {
                    captionText(count, color: BillboardColors.secondaryText)
                }
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    ThemeSemiboldCaption(text: score)
                        .fixedSize()
                    if let count {
                        captionText(ThemeBarsCopy.figureSeparator + count, color: BillboardColors.secondaryText)
                            .fixedSize()
                    }
                }
                VStack(alignment: .center, spacing: 2) {
                    ThemeSemiboldCaption(text: score)
                    if let count {
                        captionText(count, color: BillboardColors.secondaryText)
                    }
                }
            }
        }
    }

    /// A `caption` line, centred (leading at accessibility sizes) unless `alignment` says otherwise.
    private func captionText(_ text: String, color: Color, alignment: TextAlignment? = nil) -> some View {
        Text(text)
            .textRole(.caption)
            .foregroundStyle(color)
            .multilineTextAlignment(alignment ?? (dynamicTypeSize.isAccessibilitySize ? .leading : .center))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A theme's title over its track, and a score with its label ("You: ← 3/10") under a track or under a theme in the
/// scores table: the `caption` size, semibold `ink`. It wraps between words and never shrinks.
struct ThemeSemiboldCaption: View {
    let text: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Text(text)
            .font(TextRole.Face.text.font(size: TextRole.caption.scaledSize(for: dynamicTypeSize), weight: .semibold))
            .foregroundStyle(BillboardColors.primaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The drawing of one theme, decoration only (its row says everything in words): a 1 pt `rule` track from end to
/// end with short end ticks, each profile's bar from the middle toward its word, and the middle tick on top, 2 pt
/// `ruleHeavy` standing 4 pt past the bars as on the Yea / Nay bar (`MajorityTick`). A bar fills as many tenths of its
/// half of the track as its score, so the same score is always the same length, whatever the count; 0 has no bar, only
/// the tick. One profile: a 12 pt bar, `ink` at 8% inside a 1 pt `ink` edge. Two: 7 pt bars either side of the track, the
/// first that solid bar, the second a 1.5 pt `ink2` dashed outline (4 on, 3 off) with nothing inside. No profile with a
/// score: the track is dashed in `rule2` and the middle tick is `rule2` too.
struct ThemeBarTrack: View {
    struct Mark: Equatable {
        /// The score shown by the bar (`CivicProfileResponse.score(for:)`), so the two are never apart.
        let score: CivicProfileThemeScore
        let style: ThemeChartDataset.Style
    }

    /// One per profile, nil for a profile without a score on this theme.
    let marks: [Mark?]

    static let barHeight: CGFloat = 12
    static let thinBarHeight: CGFloat = 7
    static let barGap: CGFloat = 3
    static let overhang: CGFloat = 4
    static let middleTickWidth: CGFloat = 2
    /// Room at each end for the end ticks' strokes.
    static let endInset: CGFloat = 1
    /// The solid bar's fill: `ink` at 8%.
    static let solidFillOpacity = 0.08
    /// The dashed bar's outline: 1.5 pt, 4 on and 3 off.
    static let dashedLineWidth: CGFloat = 1.5
    static let dash: [CGFloat] = [4, 3]
    /// The track's dashes when no profile has a score on the theme.
    static let emptyTrackDash: [CGFloat] = [3, 3]

    /// No profile has a score on this theme: no bar, and the track is dashed.
    var isEmpty: Bool {
        marks.allSatisfy { $0 == nil }
    }

    /// The height of the bars: one 12 pt bar, or two 7 pt bars and the gap between them.
    static func barsHeight(profileCount: Int) -> CGFloat {
        profileCount > 1 ? 2 * thinBarHeight + barGap : barHeight
    }

    /// The drawing's height: the bars and the middle tick's overhang above and below them.
    static func height(profileCount: Int) -> CGFloat {
        barsHeight(profileCount: profileCount) + 2 * overhang
    }

    /// Each profile's bar in a drawing of `size`, in the order of `marks`: from the middle, as many tenths of that half of
    /// the track as the score, toward the score's word. Nil for a profile without a score, and for a score of 0. One
    /// profile's bar is centred on the track; two profiles' thin bars sit either side of it, the first above.
    static func barRects(for marks: [Mark?], in size: CGSize) -> [CGRect?] {
        let halfTrack = size.width / 2 - endInset
        let midX = size.width / 2
        let midY = size.height / 2
        let isCompare = marks.count > 1
        return marks.enumerated().map { index, mark in
            guard halfTrack > 0, let score = mark?.score, let side = score.side else { return nil }
            let width = halfTrack * CGFloat(score.distance) / CGFloat(CivicProfileThemeScore.maximum)
            let height = isCompare ? thinBarHeight : barHeight
            let top: CGFloat
            if isCompare {
                top = index == 0 ? midY - barGap / 2 - height : midY + barGap / 2
            } else {
                top = midY - height / 2
            }
            return CGRect(x: side == .right ? midX : midX - width, y: top, width: width, height: height)
        }
    }

    /// Draws one bar in its style: the solid one filled with an `ink` edge, the dashed one an `ink2` outline. The
    /// legend's samples are drawn the same way.
    static func drawBar(_ rect: CGRect, style: ThemeChartDataset.Style, in context: GraphicsContext) {
        switch style {
        case .solid:
            context.fill(Path(rect), with: .color(BillboardColors.primaryText.opacity(solidFillOpacity)))
            context.stroke(Path(rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(BillboardColors.primaryText), lineWidth: 1)
        case .dashed:
            let inset = dashedLineWidth / 2
            context.stroke(
                Path(rect.insetBy(dx: inset, dy: inset)),
                with: .color(BillboardColors.secondaryText),
                style: StrokeStyle(lineWidth: dashedLineWidth, dash: dash)
            )
        }
    }

    var body: some View {
        Canvas { context, size in
            let minX = Self.endInset
            let maxX = size.width - Self.endInset
            let midY = size.height / 2
            guard maxX > minX else { return }
            let barsHeight = Self.barsHeight(profileCount: marks.count)
            let hasNoScore = isEmpty

            var track = Path()
            track.move(to: CGPoint(x: minX, y: midY))
            track.addLine(to: CGPoint(x: maxX, y: midY))
            if hasNoScore {
                context.stroke(track, with: .color(BillboardColors.rule2), style: StrokeStyle(lineWidth: 1, dash: Self.emptyTrackDash))
            } else {
                context.stroke(track, with: .color(BillboardColors.separator), lineWidth: 1)
            }

            for endX in [minX, maxX] {
                var tick = Path()
                tick.move(to: CGPoint(x: endX, y: midY - barsHeight / 2))
                tick.addLine(to: CGPoint(x: endX, y: midY + barsHeight / 2))
                context.stroke(tick, with: .color(hasNoScore ? BillboardColors.rule2 : BillboardColors.separator), lineWidth: 1)
            }

            for (mark, rect) in zip(marks, Self.barRects(for: marks, in: size)) {
                guard let mark, let rect else { continue }
                Self.drawBar(rect, style: mark.style, in: context)
            }

            let middle = (minX + maxX) / 2
            let tick = CGRect(x: middle - Self.middleTickWidth / 2, y: 0, width: Self.middleTickWidth, height: size.height)
            context.fill(Path(tick), with: .color(hasNoScore ? BillboardColors.rule2 : BillboardColors.ruleHeavy))
        }
        .frame(height: Self.height(profileCount: marks.count))
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

#Preview("One profile") {
    ThemeBarsView(
        profile: CivicProfileResponse(
            axes: [
                "individualVsCommunity": 0.66,
                "localVsFederal": 0.37,
                "freeMarketVsRegulated": 0.71,
                "traditionalVsProgressive": 0.56,
                "interventionistVsRestrained": 0.45
            ],
            votesUsed: 47,
            totalVotesWithProfile: 47,
            minVotesRequired: 25,
            isReady: true,
            minThemeVotes: 8,
            themeVotes: [
                "individualVsCommunity": 31,
                "localVsFederal": 18,
                "freeMarketVsRegulated": 26,
                "traditionalVsProgressive": 22,
                "interventionistVsRestrained": 11,
                "privacyVsSecurity": 5
            ]
        )
    )
    .frame(width: 358)
    .padding()
}

#Preview("Compare to you") {
    ThemeBarsView(
        datasets: [
            ThemeChartDataset(
                profile: CivicProfileResponse(
                    axes: [
                        "individualVsCommunity": 0.70,
                        "localVsFederal": 0.40,
                        "freeMarketVsRegulated": 0.62,
                        "traditionalVsProgressive": 0.56,
                        "interventionistVsRestrained": 0.34,
                        "privacyVsSecurity": 0.82
                    ],
                    votesUsed: 33,
                    totalVotesWithProfile: 50,
                    minVotesRequired: 25,
                    isReady: true
                ),
                label: "Jordan Ellis",
                style: .solid
            ),
            ThemeChartDataset(
                profile: CivicProfileResponse(
                    axes: [
                        "individualVsCommunity": 0.66,
                        "localVsFederal": 0.37,
                        "freeMarketVsRegulated": 0.71,
                        "traditionalVsProgressive": 0.56,
                        "interventionistVsRestrained": 0.45
                    ],
                    votesUsed: 47,
                    totalVotesWithProfile: 47,
                    minVotesRequired: 25,
                    isReady: true
                ),
                label: "You",
                style: .dashed
            )
        ]
    )
    .frame(width: 358)
    .padding()
}
