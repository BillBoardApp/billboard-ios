import Foundation
import SwiftUI

enum CongressMemberCivicProfileCardMode: Equatable {
    case profile(CivicProfileResponse)
    case loading
    case unavailable
}

/// The member page's Civic Profile section (Civic Record spec 3.27, 4.59): a ruled document section with the title
/// and the ink info button, then the member's six theme bars in ink and the AI note (UX-37). "Compare to you" draws
/// your bars dashed beside the member's solid ones, a legend by line style and the scores by theme; "Details" shows
/// the data behind the chart. A member without enough votes and bills shows the locked state with a square-ended
/// progress bar. No pie or lock symbols, no glow border, no hues.
struct CongressMemberCivicProfileCard: View {
    @EnvironmentObject private var civicProfileStore: CivicProfileStore

    let mode: CongressMemberCivicProfileCardMode
    /// The member's name, for the legend ("Tim Kaine" beside the solid bar).
    var memberName: String = "Member"

    @State private var isShowingInfo = false
    @State private var isShowingComparison = false
    @State private var isShowingDetails = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static let title = "Civic Profile"

    /// The member as the solid bars and you as the dashed ones (spec 3.27).
    static func comparisonDatasets(member: CivicProfileResponse, user: CivicProfileResponse, memberName: String) -> [ThemeChartDataset] {
        [
            ThemeChartDataset(profile: member, label: memberName, style: .solid),
            ThemeChartDataset(profile: user, label: "You", style: .dashed)
        ]
    }

    var body: some View {
        RecordSection(nil) {
            HStack(alignment: .center, spacing: BillboardStyle.Space.s) {
                Text(Self.title)
                    .textRole(.heading)
                    .foregroundStyle(BillboardColors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                CivicProfileInfoButton(isShowingInfo: $isShowingInfo)
            }

            ZStack(alignment: .top) {
                VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
                    switch mode {
                    case .loading:
                        CongressLoadingLine(text: "Loading official vote history…")
                    case .unavailable:
                        Text("Official votes aren't available right now.")
                            .textRole(.body)
                            .foregroundStyle(BillboardColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    case .profile(let profile):
                        profileContent(profile: profile)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(isShowingInfo ? 0 : 1)
                .modifier(AccessibilityHiddenWhile(isHidden: isShowingInfo))

                if isShowingInfo {
                    CivicProfileInfoOverlay {
                        isShowingInfo = false
                    }
                    .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isShowingInfo)
        // A container, so the controls inside keep their own ids.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("member.civicProfile.card")
        // Reads your profile once for Compare to you, when the member's chart shows and no read has loaded it
        // or is running. Keyed on the member's chart alone: a key that included the store's state became true
        // again each time a failed read ended, so the card started another read at once, a loop of requests
        // for as long as the reads failed (offline, a timeout, a 5xx). A failed read shows "Couldn't load your
        // civic profile to compare"; the next visit to a member page reads again.
        .task(id: showsMemberChart) {
            guard showsMemberChart, !civicProfileStore.hasRefreshedOnce, !civicProfileStore.isLoading else { return }
            await civicProfileStore.refresh()
        }
    }

    /// The member's chart shows, so Compare to you may need your profile.
    private var showsMemberChart: Bool {
        guard case .profile(let profile) = mode else { return false }
        return profile.isReady
    }

    private func comparisonState(for memberProfile: CivicProfileResponse) -> ComparisonState {
        guard memberProfile.isReady else { return .hidden }

        if civicProfileStore.isLoading {
            return .loading
        }

        if civicProfileStore.profile.isReady {
            return .ready(civicProfileStore.profile)
        }

        if !civicProfileStore.hasRefreshedOnce {
            return civicProfileStore.lastError == nil ? .loading : .error
        }

        return .locked(votesRemaining: civicProfileStore.profile.votesRemaining)
    }

    @ViewBuilder
    private func profileContent(profile: CivicProfileResponse) -> some View {
        if profile.isReady {
            let comparisonState = comparisonState(for: profile)

            // In `caption` as written, not the docket's capitals: it is a sentence (UX-39h, approved 2026-11-23).
            Text(CongressMemberCivicProfileCopy.evidenceSummary(profile))
                .textRole(.caption)
                .foregroundStyle(BillboardColors.dimText)
                .fixedSize(horizontal: false, vertical: true)

            if isShowingComparison, case .ready(let userProfile) = comparisonState {
                CongressMemberCivicProfileComparison(memberProfile: profile, userProfile: userProfile, memberName: memberName)
            } else {
                ThemeBarsView(profile: profile, scoreSubjectLabel: "Member")
                    .frame(maxWidth: 430)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            // Under the chart, alone or compared with yours (UX-37).
            CivicProfileAINote()

            buttons(showsCompare: comparisonState.isReady)

            if isShowingDetails {
                CivicProfileSignalDetails(profile: profile)
            }

            switch comparisonState {
            case .hidden, .ready:
                EmptyView()
            case .loading:
                CongressLoadingLine(text: "Loading your civic profile for comparison…")
                    .accessibilityIdentifier("member.civicProfile.comparison.loading")
            case .locked(let votesRemaining):
                Text("Vote on \(votesRemaining) more bill\(votesRemaining == 1 ? "" : "s") to compare yourself to this member.")
                    .textRole(.body)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("member.civicProfile.comparison.locked")
            case .error:
                CivicProfileErrorLine(text: "Couldn't load your civic profile to compare. Try again later.")
                    .accessibilityIdentifier("member.civicProfile.comparison.error")
            }
        } else {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
                Text(CongressMemberCivicProfileCopy.lockedHeadline(profile))
                    .textRole(.body)
                    .foregroundStyle(BillboardColors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(CongressMemberCivicProfileCopy.basisNote)
                    .textRole(.caption)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(CongressMemberCivicProfileCopy.lockedRemainingText(profile))
                    .textRole(.caption)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
                    CivicProfileProgressBar(
                        progress: profile.weightedEvidenceRequirement > 0
                            ? profile.weightedEvidenceUsed / profile.weightedEvidenceRequirement
                            : 0
                    )
                    Text(CongressMemberCivicProfileCopy.progressText(profile))
                        .textRole(.docket)
                        .foregroundStyle(BillboardColors.dimText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                buttons(showsCompare: false)

                if isShowingDetails {
                    CivicProfileSignalDetails(profile: profile)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // A container, so the controls inside keep their own ids.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("member.civicProfile.memberLocked")
        }
    }

    /// Details and Compare to you: secondary capsules side by side, or one under the other at
    /// accessibility sizes.
    @ViewBuilder
    private func buttons(showsCompare: Bool) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
                detailToggleButton(fullWidth: true)
                if showsCompare { compareButton(fullWidth: true) }
            }
        } else {
            HStack(spacing: 10) {
                detailToggleButton(fullWidth: false)
                if showsCompare { compareButton(fullWidth: false) }
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func compareButton(fullWidth: Bool) -> some View {
        Button(isShowingComparison ? "Member only" : "Compare to you") {
            withAnimation(.easeInOut(duration: 0.2)) {
                isShowingComparison.toggle()
            }
        }
        .buttonStyle(BillboardButtonStyle(kind: .secondary, fullWidth: fullWidth))
        .accessibilityIdentifier("member.civicProfile.compare")
        .accessibilityValue(isShowingComparison ? "member_only" : "compare_to_you")
    }

    private func detailToggleButton(fullWidth: Bool) -> some View {
        Button(isShowingDetails ? "Hide details" : "Details") {
            withAnimation(.easeInOut(duration: 0.2)) {
                isShowingDetails.toggle()
            }
        }
        .buttonStyle(BillboardButtonStyle(kind: .secondary, fullWidth: fullWidth))
        .accessibilityIdentifier("member.civicProfile.details")
        .accessibilityValue(isShowingDetails ? "shown" : "hidden")
    }
}

/// Compare to you on the member page (spec 3.27): the member's bars solid and yours dashed on one chart, the legend
/// by line style, what your chart is based on ("Your chart is based on 47 bill votes.", or "Your chart is based on
/// your last 100 bill votes." when your count is capped, as Profile says) and the scores by theme.
struct CongressMemberCivicProfileComparison: View {
    let memberProfile: CivicProfileResponse
    let userProfile: CivicProfileResponse
    let memberName: String

    var body: some View {
        let datasets = CongressMemberCivicProfileCard.comparisonDatasets(member: memberProfile, user: userProfile, memberName: memberName)
        VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
            ThemeBarsView(datasets: datasets)
                .frame(maxWidth: 430)
                .frame(maxWidth: .infinity, alignment: .center)

            ThemeBarsLegend(datasets: datasets)

            Text(CongressMemberCivicProfileCopy.yourChartBasis(userProfile))
                .textRole(.caption)
                .foregroundStyle(BillboardColors.dimText)
                .fixedSize(horizontal: false, vertical: true)

            CivicProfileComparisonSummary(memberProfile: memberProfile, userProfile: userProfile)
        }
        // A container, so the controls inside keep their own ids.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("member.civicProfile.comparison")
    }
}

/// Hides a view from VoiceOver while `isHidden` and adds nothing otherwise. `.accessibilityHidden(false)`
/// is not neutral: it shows again what a view inside hid, so a chart's hidden drawing became an empty
/// VoiceOver stop between the themes.
private struct AccessibilityHiddenWhile: ViewModifier {
    let isHidden: Bool

    func body(content: Content) -> some View {
        if isHidden {
            content.accessibilityHidden(true)
        } else {
            content
        }
    }
}

private enum ComparisonState {
    case hidden
    case loading
    case ready(CivicProfileResponse)
    case locked(votesRemaining: Int)
    case error

    /// Your chart has loaded, so Compare to you can show it.
    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

/// An error in the Civic Profile section (spec 2.10): `exclamationmark.circle` in `danger` and the words.
private struct CivicProfileErrorLine: View {
    let text: String

    @ScaledMetric(relativeTo: .callout) private var glyphSize: CGFloat = 16

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.s) {
            Image(systemName: "exclamationmark.circle")
                .font(TextRole.Face.text.font(size: glyphSize, weight: .semibold))
                .foregroundStyle(BillboardColors.danger)
                .accessibilityHidden(true)
            Text(text)
                .textRole(.body)
                .foregroundStyle(BillboardColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The locked chart's progress (spec 3.27): a 6 pt square-ended bar, `controlOn` on `well`. Decoration:
/// the figures line under it says how far along it is.
struct CivicProfileProgressBar: View {
    /// 0 to 1.
    let progress: Double

    static let height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(BillboardColors.secondaryBackground)
                Rectangle()
                    .fill(BillboardColors.controlOn)
                    .frame(width: proxy.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }
}

/// The chart's legend in Compare to you (spec 3.27): a 16 pt sample of each profile's bar, solid or dashed as the
/// bars draw it, and its name in `caption` `ink2`, centred. VoiceOver reads "Jordan Ellis, solid bar" and "You,
/// dashed bar".
struct ThemeBarsLegend: View {
    let datasets: [ThemeChartDataset]

    static let sampleWidth: CGFloat = 16

    var body: some View {
        HStack(spacing: 18) {
            ForEach(Array(datasets.enumerated()), id: \.offset) { _, dataset in
                HStack(spacing: 6) {
                    BarSample(style: dataset.style)
                        .frame(width: Self.sampleWidth, height: ThemeBarTrack.thinBarHeight)
                    Text(dataset.label)
                        .textRole(.caption)
                        .foregroundStyle(BillboardColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ThemeBarsCopy.spokenLegendSample(dataset))
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    /// A bar in a style, as `ThemeBarTrack` draws it in Compare to you.
    private struct BarSample: View {
        let style: ThemeChartDataset.Style

        var body: some View {
            Canvas { context, size in
                ThemeBarTrack.drawBar(CGRect(origin: .zero, size: size), style: style, in: context)
            }
        }
    }
}

/// "Data behind this chart": how much data there is and each theme's status, as ruled rows on the document (no
/// box): the theme's title with its end words under it, since a locked member's scores have no chart, and its score with
/// the arrow that points to one of them. The member's votes and bills are the page's own sections now, How they voted
/// and Their bills (UX-39d).
struct CivicProfileSignalDetails: View {
    let profile: CivicProfileResponse

    /// Each theme's row, in the rubric's fixed order: its score as it is shown and as VoiceOver reads it.
    var rows: [FigureRow] {
        CivicProfileAxis.allCases.map { axis in
            let score = profile.score(for: axis)
            let coverage = profile.coverage(for: axis)
            return FigureRow(
                label: axis.title,
                note: axis.endWords,
                figure: CongressMemberCivicProfileCopy.themeStatus(score: score, coverage: coverage),
                isDim: coverage?.isReady != true,
                spokenLabel: ThemeBarsCopy.spokenTheme(axis),
                spokenFigure: CongressMemberCivicProfileCopy.spokenThemeStatus(axis, score: score, coverage: coverage)
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
            HairlineRule()

            VStack(alignment: .leading, spacing: 4) {
                Text("Data behind this chart")
                    .textRole(.label)
                    .foregroundStyle(BillboardColors.dimText)
                    .accessibilityAddTraits(.isHeader)

                Text(CongressMemberCivicProfileCopy.readinessText(profile))
                    .textRole(.body)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 {
                        DottedRule()
                    }
                    row
                }
            }

        }
        // A container, so the controls inside keep their own ids.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("member.civicProfile.details.panel")
    }
}

/// What one theme's row in the scores table says: each profile's score as it is shown and what VoiceOver reads. The row
/// draws from it and the tests read it, as with `ThemeBarRowContent`.
struct CivicProfileScoresRowContent: Equatable {
    /// One profile's score, in its column or on its line under the theme.
    struct Entry: Equatable {
        let label: String
        /// Nil without enough data.
        let score: CivicProfileThemeScore?

        /// In a column: "← 3/10", or a dash without a score.
        var column: String {
            score.map { ThemeBarsCopy.figure($0) } ?? "–"
        }

        /// Under the theme, when there are no columns: "Member: ← 4/10", "You: Not enough data".
        var line: String {
            score.map { ThemeBarsCopy.scoreText(subjectLabel: label, score: $0) }
                ?? ThemeBarsCopy.missingInCompare(subjectLabel: label)
        }
    }

    /// The column heads, in the order of the columns and of each row's `entries`.
    static let labels = ["Member", "You"]

    let axis: CivicProfileAxis
    let entries: [Entry]

    init(axis: CivicProfileAxis, member: CivicProfileThemeScore?, user: CivicProfileThemeScore?) {
        self.axis = axis
        entries = zip(Self.labels, [member, user]).map { Entry(label: $0, score: $1) }
    }

    /// The row as VoiceOver reads it, in the words of the chart: "Responsibility: Shared to Individual. Member: 4/10,
    /// toward Shared. You: 3/10, toward Individual."
    var spokenText: String {
        ([ThemeBarsCopy.spokenTheme(axis)] + entries.map { ThemeBarsCopy.spokenScore(axis, subjectLabel: $0.label, score: $0.score) })
            .joined(separator: " ")
    }
}

/// The "Scores by theme" table's head (spec 3.27): the title and the MEMBER and YOU column heads in the
/// `label` role, `ink3`. Without columns the column heads go (each row says them) and the title wraps, never
/// truncates (spec 2.5, 7.2).
struct CivicProfileScoresHead: View {
    /// Nil when the scores go under each theme, not in columns.
    let columnWidth: CGFloat?

    static let title = "Scores by theme"

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: CivicProfileComparisonSummary.columnGap) {
            Text(Self.title)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if let columnWidth {
                ForEach(CivicProfileScoresRowContent.labels, id: \.self) { label in
                    Text(label)
                        .frame(width: columnWidth, alignment: .trailing)
                        .accessibilityHidden(true)
                }
            }
        }
        .textRole(.label)
        .foregroundStyle(BillboardColors.dimText)
    }
}

/// "Scores by theme" beside your chart (spec 3.27): column heads MEMBER and YOU in the `label` role,
/// then one row per theme, its title in `body` with its end words under it in `caption` `ink2` (project decision of
/// 2026-12-21) and the scores in the `figure` face, each with the arrow that points to one of those words ("← 3/10";
/// project decision of 2026-12-24), right-aligned, dotted rules between rows. A theme without enough data shows a dash,
/// and VoiceOver says "not enough data". At accessibility sizes, and wherever the columns would leave too little room for
/// the themes' titles (a narrow phone at a large text size), the scores go under the theme, a line for each profile in the
/// style of the line under a bar.
struct CivicProfileComparisonSummary: View {
    let memberProfile: CivicProfileResponse
    let userProfile: CivicProfileResponse

    /// A score's column at the default text size: the longest score, "← 10/10", on one line.
    static let columnWidth: CGFloat = 70
    /// Between the columns, so that a "→" in one and a "←" in the next stand apart.
    static let columnGap: CGFloat = BillboardStyle.Space.l
    /// The least room for the themes beside the columns, at the default text size: "Responsibility" on one line.
    static let minimumThemeWidth: CGFloat = 104

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    // Both on the curve of the text they hold (`figure` and `body` follow `callout`).
    @ScaledMetric(relativeTo: .callout) private var columnWidth = Self.columnWidth
    @ScaledMetric(relativeTo: .callout) private var minimumThemeWidth = Self.minimumThemeWidth

    /// Each theme's row, in the rubric's fixed order.
    var rows: [CivicProfileScoresRowContent] {
        CivicProfileAxis.allCases.map { axis in
            CivicProfileScoresRowContent(axis: axis, member: memberProfile.score(for: axis), user: userProfile.score(for: axis))
        }
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            table(hasColumns: false)
        } else {
            let width = minimumThemeWidth + 2 * (columnWidth + Self.columnGap)
            ViewThatFits(in: .horizontal) {
                table(hasColumns: true)
                    .frame(minWidth: width, idealWidth: width, maxWidth: .infinity)
                table(hasColumns: false)
            }
        }
    }

    private func table(hasColumns: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CivicProfileScoresHead(columnWidth: hasColumns ? columnWidth : nil)
                .padding(.bottom, BillboardStyle.Space.s)

            HeavyRule(width: 1.5)

            ForEach(Array(rows.enumerated()), id: \.element.axis) { index, content in
                if index > 0 {
                    DottedRule()
                }
                row(content, hasColumns: hasColumns)
                    .padding(.vertical, 10)
            }
        }
    }

    private func row(_ content: CivicProfileScoresRowContent, hasColumns: Bool) -> some View {
        Group {
            if hasColumns {
                HStack(alignment: .firstTextBaseline, spacing: Self.columnGap) {
                    theme(content.axis)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(content.entries, id: \.label) { entry in
                        Text(entry.column)
                            .textRole(.figure)
                            .foregroundStyle(entry.score == nil ? BillboardColors.dimText : BillboardColors.primaryText)
                            .frame(width: columnWidth, alignment: .trailing)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    theme(content.axis)
                    ForEach(content.entries, id: \.label) { entry in
                        line(entry)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.spokenText)
    }

    /// The theme's title and, under it, its end words.
    private func theme(_ axis: CivicProfileAxis) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(axis.title)
                .textRole(.body)
                .foregroundStyle(BillboardColors.primaryText)
            Text(axis.endWords)
                .textRole(.caption)
                .foregroundStyle(BillboardColors.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A profile's line under the theme, a score in semibold `ink` and Not enough data in `ink2`, as under a bar.
    @ViewBuilder
    private func line(_ entry: CivicProfileScoresRowContent.Entry) -> some View {
        if entry.score == nil {
            Text(entry.line)
                .textRole(.caption)
                .foregroundStyle(BillboardColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            ThemeSemiboldCaption(text: entry.line)
        }
    }
}

/// The member civic profile card's copy (spec D 2.4.2, glossary 2.4.1): "theme" for an axis,
/// "votes and bills" for evidence, and no weights, so a reader never sees "signal" or "weighted
/// evidence".
enum CongressMemberCivicProfileCopy {
    /// Shown when the chart is locked: "Based on official votes (counted most) and the bills
    /// they sponsor or cosponsor."
    static let basisNote = "Based on official votes (counted most) and the bills they sponsor or cosponsor."

    /// "This chart appears once the member has enough votes and bills on 3 themes."
    static func lockedHeadline(_ profile: CivicProfileResponse) -> String {
        let themes = max(profile.axesRequirement, 3)
        return "This chart appears once the member has enough votes and bills on \(themes) themes."
    }

    /// "Based on 12 votes, 3 sponsored and 4 cosponsored bills".
    static func evidenceSummary(_ profile: CivicProfileResponse) -> String {
        let sponsored = profile.sponsoredBillsUsed ?? 0
        let cosponsored = profile.cosponsoredBillsUsed ?? 0
        return "Based on \(profile.votesUsed) votes, \(sponsored) sponsored and \(cosponsored) cosponsored bills"
    }

    /// Under your chart in Compare to you: "Your chart is based on 47 bill votes.", or "Your chart is based on your
    /// last 100 bill votes." when your count is capped, by the same test as Profile's "Based on your last 100 votes"
    /// (`CivicProfileCopy.isCapped`).
    static func yourChartBasis(_ profile: CivicProfileResponse) -> String {
        if CivicProfileCopy.isCapped(profile) {
            return "Your chart is based on your last \(profile.votesUsed) bill votes."
        }
        return "Your chart is based on \(profile.votesUsed) bill vote\(profile.votesUsed == 1 ? "" : "s")."
    }

    /// "Needs more votes or bills on 2 more themes." or "Needs more votes or bills."
    static func lockedRemainingText(_ profile: CivicProfileResponse) -> String {
        let themesRemaining = max(0, profile.axesRequirement - profile.axesWithSufficientSignal)
        if themesRemaining > 0 {
            return "Needs more votes or bills on \(themesRemaining) more \(themesRemaining == 1 ? "theme" : "themes")."
        }
        return "Needs more votes or bills."
    }

    /// Under the progress bar: "12 of 25 needed".
    static func progressText(_ profile: CivicProfileResponse) -> String {
        "\(formatNumber(profile.weightedEvidenceUsed)) of \(formatNumber(profile.weightedEvidenceRequirement)) needed"
    }

    /// The first line of "Data behind this chart".
    static func readinessText(_ profile: CivicProfileResponse) -> String {
        guard let diagnostics = profile.diagnostics else {
            return "\(profile.evidenceUsed) of \(profile.evidenceRequirement) votes and bills available."
        }
        let used = formatNumber(diagnostics.weightedEvidenceUsed)
        let required = formatNumber(diagnostics.minWeightedEvidenceRequired)
        return "\(used) of \(required) needed · \(diagnostics.axesWithSufficientSignal) of \(diagnostics.minAxesRequired) themes ready"
    }

    /// A theme's status: its score ("← 3/10"), "Enough data" when ready without a score, or "Not enough data".
    static func themeStatus(score: CivicProfileThemeScore?, coverage: CivicProfileAxisCoverage?) -> String {
        guard let coverage, coverage.isReady else { return notEnoughData }
        return score.map { ThemeBarsCopy.figure($0) } ?? "Enough data"
    }

    /// The same status as VoiceOver reads it, a score with its side in words: "3/10, toward Shared".
    static func spokenThemeStatus(_ axis: CivicProfileAxis, score: CivicProfileThemeScore?, coverage: CivicProfileAxisCoverage?) -> String {
        guard let score, coverage?.isReady == true else { return themeStatus(score: score, coverage: coverage) }
        return ThemeBarsCopy.spokenFigure(axis, score: score)
    }

    static let notEnoughData = "Not enough data"

    /// Whole numbers without decimals, otherwise one decimal.
    static func formatNumber(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.000_001 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.1f", value)
    }
}

#Preview {
    CongressMemberCivicProfileCard(
        mode: .profile(
            CivicProfileResponse(
                axes: [
                    "individualVsCommunity": 0.7,
                    "localVsFederal": 0.4,
                    "freeMarketVsRegulated": 0.6,
                    "traditionalVsProgressive": 0.5,
                    "interventionistVsRestrained": 0.3,
                    "privacyVsSecurity": 0.8
                ],
                votesUsed: 33,
                totalVotesWithProfile: 50,
                minVotesRequired: 25,
                isReady: true
            )
        )
    )
    .padding()
    .environmentObject(CivicProfileStore())
}
