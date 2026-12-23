import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// UX-40 L4: the Civic Profile's six diverging theme bars (Civic Record spec 3.27, approved sample of 2026-11-23,
/// decisions of the same day), with a title over each theme and the sides of four of them swapped (project decision of
/// 2026-12-21) and plainer end words on five (2026-12-22). Each theme's title, sides and scores, and that each end's
/// words say what the server scores there; the bars' geometry at the ends, at the middle and either side of it, and that
/// a bar, its score and its spoken direction agree; the approved words; what VoiceOver reads on Profile and on a member
/// page's Compare to you, as in the approved sample's transcript; and renders at the default text size, AX3 and AX5,
/// light and dark.
@MainActor
final class ThemeBarsTests: XCTestCase {
    private struct Variant {
        let scheme: ColorScheme
        let size: DynamicTypeSize

        var name: String {
            let sizeName: String
            switch size {
            case .large: sizeName = "default"
            case .accessibility3: sizeName = "AX3"
            case .accessibility5: sizeName = "AX5"
            default: sizeName = "\(size)"
            }
            return "\(scheme == .dark ? "dark" : "light")-\(sizeName)"
        }

        /// AX5 is drawn on the narrowest phone Billboard supports.
        var width: CGFloat {
            size == .accessibility5 ? 375 : 390
        }
    }

    private static let variants: [Variant] = [ColorScheme.light, .dark].flatMap { scheme in
        [DynamicTypeSize.large, .accessibility3, .accessibility5].map { Variant(scheme: scheme, size: $0) }
    }

    // MARK: - Fixtures (the approved sample's)

    private static func axes(_ values: [Double?]) -> [String: Double] {
        var axes: [String: Double] = [:]
        for (axis, value) in zip(CivicProfileAxis.allCases, values) {
            if let value { axes[axis.rawValue] = value }
        }
        return axes
    }

    private static func counts(_ values: [Int]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: zip(CivicProfileAxis.allCases.map(\.rawValue), values))
    }

    /// 47 votes; every theme past the 8-vote floor. The values are the wire's; the scores shown are 4, 7, 4, 5, 5, 3. The
    /// fourth theme's sides are swapped and the fifth's are not: 0.56 and 0.45 are both a 5 and a short bar to the left
    /// of the middle.
    private static let you = CivicProfileResponse(
        axes: axes([0.66, 0.37, 0.71, 0.56, 0.45, 0.21]),
        votesUsed: 47,
        totalVotesWithProfile: 47,
        minVotesRequired: 25,
        isReady: true,
        themesReady: 6,
        minThemesRequired: 3,
        minThemeVotes: 8,
        themeVotes: counts([31, 18, 26, 22, 11, 9])
    )

    /// 29 votes, scores 4, 6, 5, 6, 9: Foreign policy has only the floor's 8 votes and a long bar (9/10), and Personal
    /// data has 3 votes, short of the floor, so no score.
    private static let youFewVotes = CivicProfileResponse(
        axes: axes([0.62, 0.48, 0.58, 0.41, 0.92, nil]),
        votesUsed: 29,
        totalVotesWithProfile: 29,
        minVotesRequired: 25,
        isReady: true,
        themesReady: 5,
        minThemesRequired: 3,
        minThemeVotes: 8,
        themeVotes: counts([19, 14, 17, 12, 8, 3])
    )

    /// A server without `themeVotes` (before it, or after a rollback): the same scores, no count line.
    private static let youWithoutCounts = CivicProfileResponse(
        axes: axes([0.66, 0.37, 0.71, 0.56, 0.45, nil]),
        votesUsed: 47,
        totalVotesWithProfile: 47,
        minVotesRequired: 25,
        isReady: true
    )

    private static let memberName = "Jordan Ellis"

    /// A fictional member: 33 votes, 3 sponsored and 4 cosponsored bills; scores 4, 6, 4, 5, 4, 8 and the votes and
    /// bills behind each theme.
    private static let member: CivicProfileResponse = {
        let evidence = [24, 15, 21, 17, 9, 12]
        let coverage = Dictionary(uniqueKeysWithValues: zip(CivicProfileAxis.allCases.map(\.rawValue), evidence).map { key, count in
            (key, CivicProfileAxisCoverage(evidenceCount: count, weightedEvidence: Double(count) * 0.8, isReady: true))
        })
        let diagnostics = CivicProfileDiagnostics(
            rollingWindow: 100,
            evidenceWeights: CivicProfileEvidenceWeights(voteYea: 1, voteNay: 1, sponsor: 0.5, cosponsor: 0.25),
            weightedEvidenceUsed: 35.5,
            totalWeightedEvidenceWithProfile: 52,
            minWeightedEvidenceRequired: 25,
            minAxisWeightedEvidenceRequired: 6,
            minAxesRequired: 3,
            axesWithSufficientSignal: 6,
            axisCoverage: coverage,
            readinessReasons: [],
            latestEvidenceAt: "2026-11-18T15:00:00Z"
        )
        return CivicProfileResponse(
            axes: axes([0.7, 0.4, 0.62, 0.56, 0.34, 0.82]),
            votesUsed: 33,
            totalVotesWithProfile: 50,
            sponsoredBillsUsed: 3,
            cosponsoredBillsUsed: 4,
            totalEvidenceUsed: 40,
            totalEvidenceWithProfile: 57,
            minEvidenceRequired: 25,
            minVotesRequired: 25,
            isReady: true,
            diagnostics: diagnostics
        )
    }()

    /// A member short of votes and bills: a locked card with no chart, and two themes with enough data (3 and 7).
    private static let lockedMember: CivicProfileResponse = {
        let ready: Set<CivicProfileAxis> = [.individualVsCommunity, .localVsFederal]
        let coverage = Dictionary(uniqueKeysWithValues: CivicProfileAxis.allCases.map { axis in
            (axis.rawValue, CivicProfileAxisCoverage(evidenceCount: 4, weightedEvidence: 4, isReady: ready.contains(axis)))
        })
        return CivicProfileResponse(
            axes: axes([0.75, 0.375, nil, nil, nil, nil]),
            votesUsed: 9,
            totalVotesWithProfile: 12,
            sponsoredBillsUsed: 4,
            cosponsoredBillsUsed: 7,
            minVotesRequired: 25,
            isReady: false,
            diagnostics: CivicProfileDiagnostics(
                rollingWindow: 100,
                evidenceWeights: CivicProfileEvidenceWeights(voteYea: 1, voteNay: 1, sponsor: 0.5, cosponsor: 0.25),
                weightedEvidenceUsed: 12,
                totalWeightedEvidenceWithProfile: 12,
                minWeightedEvidenceRequired: 25,
                minAxisWeightedEvidenceRequired: 6,
                minAxesRequired: 3,
                axesWithSufficientSignal: 2,
                axisCoverage: coverage,
                readinessReasons: [],
                latestEvidenceAt: nil
            )
        )
    }()

    private static func profile(_ axis: CivicProfileAxis, _ value: Double) -> CivicProfileResponse {
        CivicProfileResponse(axes: [axis.rawValue: value], votesUsed: 30, totalVotesWithProfile: 30, minVotesRequired: 25, isReady: true)
    }

    // MARK: - Titles and sides (project decision of 2026-12-21)

    /// A theme as the app shows it and as the server scores it, written out here rather than read from the model.
    private struct Theme {
        let axis: CivicProfileAxis
        let title: String
        /// The words as shown: a score of 1 and a score of 10.
        let left: String
        let right: String
        /// The words a wire value of 0 and of 1 stand for. Swapping a theme's sides must not change them.
        let atZero: String
        let atOne: String

        var isSwapped: Bool {
            left == atOne
        }
    }

    private static let themes = [
        Theme(axis: .individualVsCommunity, title: "Responsibility", left: "Shared", right: "Individual", atZero: "Individual", atOne: "Shared"),
        Theme(axis: .localVsFederal, title: "Who decides", left: "Federal", right: "State or local", atZero: "State or local", atOne: "Federal"),
        Theme(axis: .freeMarketVsRegulated, title: "Business rules", left: "More rules", right: "Fewer rules", atZero: "Fewer rules", atOne: "More rules"),
        Theme(axis: .traditionalVsProgressive, title: "Institutions", left: "Change", right: "Keep as is", atZero: "Keep as is", atOne: "Change"),
        Theme(axis: .interventionistVsRestrained, title: "Foreign policy", left: "Less involved", right: "More involved", atZero: "Less involved", atOne: "More involved"),
        Theme(axis: .privacyVsSecurity, title: "Personal data", left: "Keep it private", right: "Share it for safety", atZero: "Keep it private", atOne: "Share it for safety")
    ]

    /// Each theme's title and end words, in the rubric's order, and its line in the chart explanation.
    func testEachThemesTitleAndSides() {
        XCTAssertEqual(CivicProfileAxis.allCases, Self.themes.map(\.axis), "the order is unchanged")
        XCTAssertEqual(Self.themes.filter(\.isSwapped).count, 4)
        for theme in Self.themes {
            XCTAssertEqual(theme.axis.title, theme.title)
            XCTAssertEqual(theme.axis.leftLabel, theme.left, theme.title)
            XCTAssertEqual(theme.axis.rightLabel, theme.right, theme.title)
            XCTAssertEqual(theme.axis.endWords, "\(theme.left) / \(theme.right)")
            XCTAssertEqual(ThemeBarsCopy.spokenTheme(theme.axis), "\(theme.title): \(theme.left) to \(theme.right).")
            // The words say what a theme is about, never a side of politics.
            for text in [theme.axis.explanation, theme.axis.endWords, ThemeBarsCopy.direction(theme.axis, position: 0), ThemeBarsCopy.direction(theme.axis, position: 1)] {
                for banned in ["left", "right", "liberal", "conservative"] {
                    XCTAssertNil(text.range(of: "\\b\(banned)\\b", options: [.regularExpression, .caseInsensitive]), "\"\(text)\" says \(banned)")
                }
            }
        }
        XCTAssertEqual(CivicProfileAxis.allCases.map(\.explanation), [
            "Responsibility: Shared (1) to Individual (10)",
            "Who decides: Federal (1) to State or local (10)",
            "Business rules: More rules (1) to Fewer rules (10)",
            "Institutions: Change (1) to Keep as is (10)",
            "Foreign policy: Less involved (1) to More involved (10)",
            "Personal data: Keep it private (1) to Share it for safety (10)"
        ])
    }

    /// The words of 2026-12-22 on the ends the server scores. It scores what a bill does on each theme from -1 to 1
    /// (billboard-backend, `billSummarizer/prompts.ts`), counts a Nay the other way, and sends the average as 0 to 1. The
    /// rule for each end is copied here beside its words, so new words cannot land on the wrong side, and the score at
    /// each end is the one it had before the words changed.
    func testEachEndsWordsSayWhatTheServerScoresThere() {
        let ends: [(axis: CivicProfileAxis, wire: Double, rule: String, words: String, score: Int)] = [
            (.individualVsCommunity, 0, "widens personal choice or removes a shared duty", "Individual", 10),
            (.individualVsCommunity, 1, "creates or widens shared programs or duties", "Shared", 1),
            (.localVsFederal, 0, "moves decisions or money to states, cities or tribes", "State or local", 10),
            (.localVsFederal, 1, "moves decisions to federal agencies or sets one national rule", "Federal", 1),
            (.freeMarketVsRegulated, 0, "removes rules, fees or limits on businesses", "Fewer rules", 10),
            (.freeMarketVsRegulated, 1, "adds rules, limits or oversight on businesses", "More rules", 1),
            (.traditionalVsProgressive, 0, "keeps or restores existing institutions and practices", "Keep as is", 10),
            (.traditionalVsProgressive, 1, "changes or modernizes institutions and practices", "Change", 1),
            (.interventionistVsRestrained, 0, "limits U.S. military or foreign involvement", "Less involved", 1),
            (.interventionistVsRestrained, 1, "increases U.S. involvement abroad", "More involved", 10),
            (.privacyVsSecurity, 0, "strengthens personal privacy or limits data collection", "Keep it private", 1),
            (.privacyVsSecurity, 1, "expands monitoring, screening or data sharing for safety", "Share it for safety", 10)
        ]
        XCTAssertEqual(ends.map(\.axis), CivicProfileAxis.allCases.flatMap { [$0, $0] }, "both ends of every theme")
        for end in ends {
            let profile = Self.profile(end.axis, end.wire)
            XCTAssertEqual(profile.displayScoreIfAvailable(for: end.axis), end.score, "\(end.axis.title): \(end.rule)")
            XCTAssertEqual(end.score == 1 ? end.axis.leftLabel : end.axis.rightLabel, end.words, "\(end.axis.title): \(end.rule)")
            XCTAssertEqual(
                ThemeBarsCopy.spokenSingle(end.axis, dataset: ThemeChartDataset(profile: profile, label: "You"), count: nil, shortfall: nil),
                "\(end.axis.title): \(end.axis.leftLabel) to \(end.axis.rightLabel). You: \(end.score)/10, toward \(end.words).",
                end.rule
            )
        }
    }

    /// Each theme's score for wire values at the ends, on both sides, either side of halfway and exactly halfway, which
    /// is a 5 whichever way round the theme is shown. A value past the ends is clamped, and a theme the server left out
    /// has no position and no score.
    func testEachThemesScoreForAWireValue() throws {
        let wireValues = [-0.4, 0, 0.2, 0.499, 0.5, 0.501, 0.8, 1, 1.4]
        for theme in Self.themes {
            let scores = theme.isSwapped ? [10, 10, 8, 6, 5, 5, 3, 1, 1] : [1, 1, 3, 5, 5, 6, 8, 10, 10]
            for (wire, score) in zip(wireValues, scores) {
                let profile = Self.profile(theme.axis, wire)
                XCTAssertEqual(profile.wireValue(for: theme.axis), wire, "\(theme.title): as sent")
                let position = try XCTUnwrap(profile.position(for: theme.axis))
                XCTAssertEqual(position, theme.isSwapped ? 1 - wire : wire, accuracy: 0.000_001, "\(theme.title) at \(wire)")
                XCTAssertEqual(profile.displayScoreIfAvailable(for: theme.axis), score, "\(theme.title) at \(wire)")
                XCTAssertEqual(profile.displayScore(for: theme.axis), score, "\(theme.title) at \(wire)")
            }
            XCTAssertNil(CivicProfileResponse.empty.position(for: theme.axis), theme.title)
            XCTAssertNil(CivicProfileResponse.empty.displayScoreIfAvailable(for: theme.axis), theme.title)
        }
    }

    /// For all six themes the bar is drawn on the side of the word the wire value stands for, VoiceOver says that word,
    /// and the score is on the same side of 5. Exactly halfway there is no bar, "in the middle" and a 5. A theme turned
    /// round in one of these and not in another, or turned twice, fails here.
    func testTheBarTheScoreAndTheDirectionAgree() throws {
        let size = CGSize(width: 202, height: ThemeBarTrack.height(profileCount: 1))
        for theme in Self.themes {
            for wire in [0, 0.2, 0.45, 0.496, 0.504, 0.55, 0.8, 1] {
                let profile = Self.profile(theme.axis, wire)
                let row = try XCTUnwrap(ThemeBarsView(profile: profile).rows.first { $0.axis == theme.axis })
                let bar = try XCTUnwrap(ThemeBarTrack.barRects(for: row.marks, in: size).first ?? nil, "\(theme.title) at \(wire)")
                let score = try XCTUnwrap(profile.displayScoreIfAvailable(for: theme.axis))
                let word = wire > 0.5 ? theme.atOne : theme.atZero
                let isOnTheRight = bar.midX > size.width / 2
                XCTAssertEqual(isOnTheRight ? theme.right : theme.left, word, "\(theme.title) at \(wire): the bar's side")
                XCTAssertEqual(score > 5, isOnTheRight, "\(theme.title) at \(wire): \(score)/10")
                XCTAssertEqual(
                    row.spokenText,
                    "\(theme.title): \(theme.left) to \(theme.right). You: \(score)/10, toward \(word).",
                    "\(theme.title) at \(wire)"
                )
            }
            let halfway = try XCTUnwrap(ThemeBarsView(profile: Self.profile(theme.axis, 0.5)).rows.first { $0.axis == theme.axis })
            XCTAssertEqual(ThemeBarTrack.barRects(for: halfway.marks, in: size), [nil], "\(theme.title): no bar at halfway")
            XCTAssertEqual(halfway.spokenText, "\(theme.title): \(theme.left) to \(theme.right). You: 5/10, in the middle.")
        }
    }

    /// In Compare to you a member and you are shown the same way round: with the same wire value on a theme, the two
    /// bars run over the same stretch of the track and the scores and directions are the same, as on the chart of one;
    /// with values on either side of halfway, the bars are on either side too.
    func testAMemberAndYouAgreeInCompare() throws {
        let size = CGSize(width: 202, height: ThemeBarTrack.height(profileCount: 2))
        func compareRow(_ theme: Theme, member: Double, you: Double) throws -> ThemeBarRowContent {
            let datasets = CongressMemberCivicProfileCard.comparisonDatasets(
                member: Self.profile(theme.axis, member),
                user: Self.profile(theme.axis, you),
                memberName: Self.memberName
            )
            return try XCTUnwrap(ThemeBarsView(datasets: datasets).rows.first { $0.axis == theme.axis })
        }
        for theme in Self.themes {
            for wire in [0.2, 0.45, 0.5, 0.55, 0.8] {
                let row = try compareRow(theme, member: wire, you: wire)
                let alone = try XCTUnwrap(ThemeBarsView(profile: Self.profile(theme.axis, wire)).rows.first { $0.axis == theme.axis })
                let position = try XCTUnwrap(alone.marks.first ?? nil).position
                XCTAssertEqual(row.marks, [ThemeBarTrack.Mark(position: position, style: .solid), ThemeBarTrack.Mark(position: position, style: .dashed)], theme.title)
                let bars = ThemeBarTrack.barRects(for: row.marks, in: size)
                XCTAssertEqual(bars[0]?.minX, bars[1]?.minX, "\(theme.title) at \(wire)")
                XCTAssertEqual(bars[0]?.maxX, bars[1]?.maxX, "\(theme.title) at \(wire)")

                let score = try XCTUnwrap(Self.profile(theme.axis, wire).displayScoreIfAvailable(for: theme.axis))
                let direction = wire == 0.5 ? "in the middle" : "toward \(wire > 0.5 ? theme.atOne : theme.atZero)"
                XCTAssertEqual(
                    row.spokenText,
                    "\(theme.title): \(theme.left) to \(theme.right). Jordan Ellis: \(score)/10, \(direction). You: \(score)/10, \(direction)."
                )
                XCTAssertEqual(
                    CivicProfileComparisonSummary.spokenRow(theme.axis, member: score, user: nil),
                    "\(theme.title): \(theme.left) to \(theme.right). Member \(score), You not enough data"
                )
            }

            let apart = try compareRow(theme, member: 0.2, you: 0.8)
            let bars = ThemeBarTrack.barRects(for: apart.marks, in: size)
            let memberBar = try XCTUnwrap(bars[0])
            let yourBar = try XCTUnwrap(bars[1])
            XCTAssertEqual(memberBar.midX > size.width / 2, theme.isSwapped, "\(theme.title): the member's side")
            XCTAssertEqual(yourBar.midX > size.width / 2, !theme.isSwapped, "\(theme.title): your side")
        }
    }

    /// Details on a locked member's card, which has no chart, lists each theme by its title and end words with its
    /// score, turned the same way as the chart, or Not enough data.
    func testALockedMembersDetailsNameTheThemesAndTheirSides() {
        let host = AccessibilityTreeText.Host(
            ScrollView {
                CongressMemberCivicProfileCard(mode: .profile(Self.lockedMember), memberName: Self.memberName)
                    .environmentObject(CivicProfileStore(service: FakeCivicService()))
            },
            size: CGSize(width: 390, height: 2000),
            settle: 0.3
        )
        defer { host.close() }
        XCTAssertTrue(host.activate("Details", settle: 1), "tapped Details")
        let rows = host.elements().map(\.label).filter { label in Self.themes.contains { label.hasPrefix($0.title) } }
        XCTAssertEqual(rows, [
            "Responsibility: Shared to Individual. 3/10",
            "Who decides: Federal to State or local. 7/10",
            "Business rules: More rules to Fewer rules. Not enough data",
            "Institutions: Change to Keep as is. Not enough data",
            "Foreign policy: Less involved to More involved. Not enough data",
            "Personal data: Keep it private to Share it for safety. Not enough data"
        ])
    }

    /// The rows of Details draw a theme's end words on a line under its title, so a locked member's scores, which have
    /// no chart, have a direction for sighted readers too. VoiceOver reads a row by a label of its own, so a missing
    /// caption would not show in what is spoken. Each row on the card is as tall as a `FigureRow` with the end words as
    /// its note, which is a line taller than one without, at the default size, AX3 and AX5. All three are VoiceOver's
    /// frames, which leave out a row's padding.
    func testDetailsDrawsTheEndWordsUnderEachTitle() throws {
        for variant in Self.variants where variant.scheme == .light {
            let size = variant.size
            // The rows are read first and their host closed, since closing a reference row's host turns the
            // accessibility tree off.
            let rows = try detailsRowFrames(variant)
            for (theme, row) in zip(Self.themes, rows) {
                let context = "\(theme.title), \(variant.name)"
                let status = detailsStatus(theme.axis)
                let endWords = "\(theme.left) / \(theme.right)"
                let bare = try frameHeight(of: FigureRow(label: theme.title, figure: status), width: row.width, size: size)
                let noted = try frameHeight(of: FigureRow(label: theme.title, note: endWords, figure: status), width: row.width, size: size)
                let caption = height(of: Text(endWords).textRole(.caption), width: row.width, size: size)
                XCTAssertGreaterThanOrEqual(noted, bare + caption - 1, "\(context): a note has a line of its own")
                XCTAssertEqual(row.height, noted, accuracy: 1, "\(context): the end words are drawn (\(bare) pt without them)")
            }
        }
    }

    /// What Details says of a theme on the locked member's card: "3/10" or "Not enough data".
    private func detailsStatus(_ axis: CivicProfileAxis) -> String {
        CongressMemberCivicProfileCopy.themeStatus(
            score: Self.lockedMember.displayScoreIfAvailable(for: axis),
            coverage: Self.lockedMember.coverage(for: axis)
        )
    }

    /// VoiceOver's frame of each theme's row in Details on the locked member's card, in the order of `themes`.
    private func detailsRowFrames(_ variant: Variant) throws -> [CGRect] {
        let host = AccessibilityTreeText.Host(
            ScrollView {
                CongressMemberCivicProfileCard(mode: .profile(Self.lockedMember), memberName: Self.memberName)
                    .environmentObject(CivicProfileStore(service: FakeCivicService()))
            }
            .environment(\.dynamicTypeSize, variant.size),
            size: CGSize(width: variant.width, height: 4000),
            settle: 0.3
        )
        defer { host.close() }
        XCTAssertTrue(host.activate("Details", settle: 1), "\(variant.name): tapped Details")
        return try Self.themes.map { theme in
            try XCTUnwrap(
                host.frame(of: "\(ThemeBarsCopy.spokenTheme(theme.axis)) \(detailsStatus(theme.axis))"),
                "\(theme.title), \(variant.name): \(host.text())"
            )
        }
    }

    /// The height of VoiceOver's frame of a row on its own at a width and a text size.
    private func frameHeight(of row: FigureRow, width: CGFloat, size: DynamicTypeSize) throws -> CGFloat {
        let host = AccessibilityTreeText.Host(
            row.environment(\.dynamicTypeSize, size),
            size: CGSize(width: width, height: 1000)
        )
        defer { host.close() }
        return try XCTUnwrap(host.frame(of: "\(row.label): \(row.figure)"), host.text()).height
    }

    /// The rows of the Compare table draw a theme's end words under its title too, for the same reason: each row is at
    /// least as tall as the title and the end words together, and at accessibility sizes the scores under them.
    func testCompareDrawsTheEndWordsUnderEachTitle() throws {
        for variant in Self.variants where variant.scheme == .light {
            let size = variant.size
            let host = AccessibilityTreeText.Host(
                CivicProfileComparisonSummary(memberProfile: Self.member, userProfile: Self.youFewVotes)
                    .environment(\.dynamicTypeSize, size),
                size: CGSize(width: variant.width, height: 4000)
            )
            defer { host.close() }
            for theme in Self.themes {
                let context = "\(theme.title), \(variant.name)"
                let member = Self.member.displayScoreIfAvailable(for: theme.axis)
                let you = Self.youFewVotes.displayScoreIfAvailable(for: theme.axis)
                let row = try XCTUnwrap(
                    host.frame(of: CivicProfileComparisonSummary.spokenRow(theme.axis, member: member, user: you)),
                    "\(context): \(host.text())"
                )
                var lines = height(of: Text(theme.title).textRole(.body), width: variant.width, size: size)
                lines += height(of: Text("\(theme.left) / \(theme.right)").textRole(.caption), width: variant.width, size: size)
                if size.isAccessibilitySize {
                    let scores = CivicProfileComparisonSummary.accessibilitySizeScores(member: member, user: you)
                    lines += height(of: Text(scores).textRole(.figure), width: variant.width, size: size)
                }
                XCTAssertGreaterThanOrEqual(row.height, lines - 1, "\(context): the end words are drawn")
            }
        }
    }

    // MARK: - Geometry

    /// A position's place on the track and its bar, from the middle to the position either way, at the ends, either side
    /// of the middle where a 5 starts and a 6 ends (0.389 and 0.611), and at exactly halfway, where there is no bar.
    /// Positions outside 0 to 1 are clamped to the ends.
    func testABarRunsFromTheMiddleToThePosition() {
        // The bands named above: a 5 from 0.389 up to halfway, a 6 from just above halfway up to 0.611. Personal data is
        // shown the wire's way round, so its value is its position.
        for (value, score) in [(0.3888, 4), (0.389, 5), (0.5, 5), (0.5001, 6), (0.611, 6), (0.6112, 7)] {
            XCTAssertEqual(Self.profile(.privacyVsSecurity, value).displayScoreIfAvailable(for: .privacyVsSecurity), score, "\(value)")
        }

        let cases: [(position: Double, x: CGFloat, left: CGFloat, right: CGFloat)] = [
            (0, 0, 0, 50),
            (0.389, 38.9, 38.9, 50),
            (0.5, 50, 50, 50),
            (0.611, 61.1, 50, 61.1),
            (1, 100, 50, 100),
            (-0.4, 0, 0, 50),
            (1.4, 100, 50, 100)
        ]
        for item in cases {
            XCTAssertEqual(ThemeBarTrack.x(for: item.position, minX: 0, maxX: 100), item.x, accuracy: 0.000_1, "x at \(item.position)")
            let edges = ThemeBarTrack.barEdges(position: item.position, minX: 0, maxX: 100)
            XCTAssertEqual(edges.left, item.left, accuracy: 0.000_1, "left edge at \(item.position)")
            XCTAssertEqual(edges.right, item.right, accuracy: 0.000_1, "right edge at \(item.position)")
        }
        // The track can start past 0.
        XCTAssertEqual(ThemeBarTrack.x(for: 0.25, minX: 1, maxX: 201), 51, accuracy: 0.000_1)
        XCTAssertEqual(ThemeBarTrack.barEdges(position: 0.25, minX: 1, maxX: 201).right, 101, accuracy: 0.000_1, "the middle")
    }

    /// The bars as drawn: one profile's 12 pt bar centred on the track, two profiles' 7 pt bars either side of it.
    /// A profile without a score draws no bar, and so does a score at exactly halfway; a theme where no profile has
    /// a score has a dashed track.
    func testWhereTheBarsAreDrawn() throws {
        let size = CGSize(width: 202, height: ThemeBarTrack.height(profileCount: 1))
        XCTAssertEqual(size.height, 20, "a 12 pt bar and the middle tick's 4 pt above and below")

        let single = ThemeBarTrack.barRects(for: [ThemeBarTrack.Mark(position: 0.75, style: .solid)], in: size)
        let bar = try XCTUnwrap(single.first ?? nil)
        XCTAssertEqual(bar.minX, 101, accuracy: 0.000_1, "from the middle")
        XCTAssertEqual(bar.maxX, 151, accuracy: 0.000_1, "to three quarters of the track")
        XCTAssertEqual(bar.height, ThemeBarTrack.barHeight)
        XCTAssertEqual(bar.midY, size.height / 2, accuracy: 0.000_1, "centred on the track")

        let left = try XCTUnwrap(ThemeBarTrack.barRects(for: [ThemeBarTrack.Mark(position: 0.25, style: .solid)], in: size).first ?? nil)
        XCTAssertEqual(left.minX, 51, accuracy: 0.000_1, "a score below halfway is a bar to the left")
        XCTAssertEqual(left.maxX, 101, accuracy: 0.000_1)

        XCTAssertEqual(ThemeBarTrack.barRects(for: [ThemeBarTrack.Mark(position: 0.5, style: .solid)], in: size), [nil], "no bar at exactly halfway")
        XCTAssertEqual(ThemeBarTrack.barRects(for: [ThemeBarTrack.Mark(position: 0.500_000_1, style: .solid)], in: size), [nil], "nor within rounding of it")

        // Just off halfway a bar is still drawn, at least 4 pt wide on its side, so it shows past the 2 pt middle
        // tick drawn over it, with room for the dashed outline.
        XCTAssertGreaterThan(ThemeBarTrack.minimumBarWidth, ThemeBarTrack.middleTickWidth / 2 + ThemeBarTrack.dashedLineWidth)
        let justRight = try XCTUnwrap(ThemeBarTrack.barRects(for: [ThemeBarTrack.Mark(position: 0.504, style: .solid)], in: size).first ?? nil)
        XCTAssertEqual(justRight.minX, 101, accuracy: 0.000_1, "from the middle")
        XCTAssertEqual(justRight.width, ThemeBarTrack.minimumBarWidth, accuracy: 0.000_1, "0.8 pt widened to the minimum")
        let justLeft = try XCTUnwrap(ThemeBarTrack.barRects(for: [ThemeBarTrack.Mark(position: 0.496, style: .solid)], in: size).first ?? nil)
        XCTAssertEqual(justLeft.maxX, 101, accuracy: 0.000_1, "to the middle")
        XCTAssertEqual(justLeft.width, ThemeBarTrack.minimumBarWidth, accuracy: 0.000_1)
        XCTAssertEqual(ThemeBarTrack.barRects(for: [nil], in: size), [nil], "no bar without a score")
        XCTAssertTrue(ThemeBarTrack(marks: [nil]).isEmpty, "a dashed track without a score")
        XCTAssertTrue(ThemeBarTrack(marks: [nil, nil]).isEmpty)
        XCTAssertFalse(ThemeBarTrack(marks: [ThemeBarTrack.Mark(position: 0.5, style: .solid)]).isEmpty, "halfway is a score: a solid track")

        let compareSize = CGSize(width: 202, height: ThemeBarTrack.height(profileCount: 2))
        XCTAssertEqual(compareSize.height, 25, "two 7 pt bars, the 3 pt gap and the overhang")
        let compare = ThemeBarTrack.barRects(
            for: [ThemeBarTrack.Mark(position: 0.75, style: .solid), ThemeBarTrack.Mark(position: 0.25, style: .dashed)],
            in: compareSize
        )
        let memberBar = try XCTUnwrap(compare[0])
        let yourBar = try XCTUnwrap(compare[1])
        XCTAssertEqual(memberBar.height, ThemeBarTrack.thinBarHeight)
        XCTAssertEqual(yourBar.height, ThemeBarTrack.thinBarHeight)
        XCTAssertEqual(memberBar.maxY + ThemeBarTrack.barGap, yourBar.minY, accuracy: 0.000_1, "the first above the track, the second under it")
        XCTAssertEqual(yourBar.maxX, 101, accuracy: 0.000_1)

        let nearMiddle = ThemeBarTrack.barRects(
            for: [ThemeBarTrack.Mark(position: 0.75, style: .solid), ThemeBarTrack.Mark(position: 0.504, style: .dashed)],
            in: compareSize
        )
        let yourShortBar = try XCTUnwrap(nearMiddle[1])
        XCTAssertEqual(yourShortBar.minX, 101, accuracy: 0.000_1, "your 6 just off halfway is to the right")
        XCTAssertEqual(yourShortBar.width, ThemeBarTrack.minimumBarWidth, accuracy: 0.000_1, "and shows past the tick")

        let oneMissing = ThemeBarTrack.barRects(for: [ThemeBarTrack.Mark(position: 0.75, style: .solid), nil], in: compareSize)
        XCTAssertNotNil(oneMissing[0])
        XCTAssertNil(oneMissing[1], "no bar for the profile without a score")
        XCTAssertFalse(ThemeBarTrack(marks: [ThemeBarTrack.Mark(position: 0.75, style: .solid), nil]).isEmpty)
    }

    // MARK: - Words (approved 2026-11-23)

    func testTheApprovedWords() {
        XCTAssertEqual(ThemeBarsCopy.votes(12), "12 votes")
        XCTAssertEqual(ThemeBarsCopy.votes(1), "1 vote")
        XCTAssertEqual(ThemeBarsCopy.votes(0), "0 votes")
        XCTAssertEqual(ThemeBarsCopy.votesAndBills(9), "9 votes and bills")
        XCTAssertEqual(ThemeBarsCopy.votesAndBills(1), "1 vote or bill")
        XCTAssertEqual(ThemeBarsCopy.count(12, isMember: false), "12 votes")
        XCTAssertEqual(ThemeBarsCopy.count(9, isMember: true), "9 votes and bills")

        XCTAssertEqual(ThemeBarsCopy.scoreText(subjectLabel: "You", score: 7), "You: 7/10")
        XCTAssertEqual(ThemeBarsCopy.scoreText(subjectLabel: "Member", score: 7), "Member: 7/10")
        XCTAssertEqual(ThemeBarsCopy.notEnoughData, "Not enough data")

        let shortfall = ThemeBarsCopy.shortfall(count: 5, floor: 8, isMember: false)
        XCTAssertEqual(shortfall, "5 of 8 votes")
        XCTAssertEqual(ThemeBarsCopy.notEnoughDataLine(shortfall: shortfall), "Not enough data · 5 of 8 votes")
        XCTAssertEqual(ThemeBarsCopy.notEnoughDataLine(shortfall: nil), "Not enough data")
        XCTAssertNil(ThemeBarsCopy.shortfall(count: 5, floor: 8, isMember: true), "a member's line is Not enough data alone")
        XCTAssertNil(ThemeBarsCopy.shortfall(count: nil, floor: 8, isMember: false), "no count from the server")
        XCTAssertNil(ThemeBarsCopy.shortfall(count: 5, floor: nil, isMember: false), "no floor from the server")
        XCTAssertNil(ThemeBarsCopy.shortfall(count: 9, floor: 8, isMember: false), "never more than the floor")
        XCTAssertEqual(ThemeBarsCopy.shortfall(count: 0, floor: 1, isMember: false), "0 of 1 vote")

        XCTAssertEqual(ThemeBarsCopy.missingInCompare(subjectLabel: "You"), "You: Not enough data")
        XCTAssertEqual(ThemeBarsCopy.spokenLegendSample(ThemeChartDataset(profile: .empty, label: Self.memberName, style: .solid)), "Jordan Ellis, solid bar")
        XCTAssertEqual(ThemeBarsCopy.spokenLegendSample(ThemeChartDataset(profile: .empty, label: "You", style: .dashed)), "You, dashed bar")

        for text in [ThemeBarsCopy.votes(2), ThemeBarsCopy.votesAndBills(2), ThemeBarsCopy.notEnoughDataLine(shortfall: shortfall)] {
            for banned in ["axis", "axes", "lean", "signal", "spoke"] {
                XCTAssertNil(text.range(of: "\\b\(banned)\\b", options: [.regularExpression, .caseInsensitive]), "\"\(text)\" uses \(banned)")
            }
        }
    }

    /// The direction is said only to VoiceOver (approved 2026-11-23) and comes from the position, as the bar is drawn:
    /// exactly halfway is "in the middle", and a displayed 5 just under halfway is toward the left-hand word.
    func testTheDirectionInWords() {
        XCTAssertEqual(ThemeBarsCopy.direction(.individualVsCommunity, position: 0.66), "toward Individual")
        XCTAssertEqual(ThemeBarsCopy.direction(.individualVsCommunity, position: 0.2), "toward Shared")
        XCTAssertEqual(ThemeBarsCopy.direction(.individualVsCommunity, position: 0.5), "in the middle")
        XCTAssertEqual(ThemeBarsCopy.direction(.individualVsCommunity, position: 0.500_000_1), "in the middle", "as the bar: none")
        XCTAssertEqual(ThemeBarsCopy.direction(.individualVsCommunity, position: 0.504), "toward Individual", "as the bar: a short one")

        for value in [0.389, 0.45, 0.499] {
            let fiveBelow = Self.profile(.interventionistVsRestrained, value)
            XCTAssertEqual(fiveBelow.displayScoreIfAvailable(for: .interventionistVsRestrained), 5, "\(value) shows as 5")
            XCTAssertEqual(
                ThemeBarsCopy.spokenSingle(.interventionistVsRestrained, dataset: ThemeChartDataset(profile: fiveBelow, label: "You"), count: nil, shortfall: nil),
                "Foreign policy: Less involved to More involved. You: 5/10, toward Less involved.",
                "\(value)"
            )
        }
        XCTAssertEqual(
            ThemeBarsCopy.spokenSingle(.individualVsCommunity, dataset: ThemeChartDataset(profile: Self.profile(.individualVsCommunity, 0.5), label: "You"), count: "12 votes", shortfall: nil),
            "Responsibility: Shared to Individual. You: 5/10, in the middle. 12 votes."
        )
        XCTAssertEqual(
            ThemeBarsCopy.spokenSingle(.individualVsCommunity, dataset: ThemeChartDataset(profile: Self.profile(.individualVsCommunity, 0.389), label: "You"), count: nil, shortfall: nil),
            "Responsibility: Shared to Individual. You: 6/10, toward Individual."
        )
    }

    // MARK: - VoiceOver (the approved sample's voiceover.txt, with the titles and sides of 2026-12-21 and the words of
    // 2026-12-22)

    /// "Profile: Your Civic Profile" in the approved sample.
    private static let spokenProfile = [
        "Your Civic Profile",
        "About the civic profile chart",
        "Based on 47 votes",
        "Responsibility: Shared to Individual. You: 4/10, toward Shared. 31 votes.",
        "Who decides: Federal to State or local. You: 7/10, toward State or local. 18 votes.",
        "Business rules: More rules to Fewer rules. You: 4/10, toward More rules. 26 votes.",
        "Institutions: Change to Keep as is. You: 5/10, toward Change. 22 votes.",
        "Foreign policy: Less involved to More involved. You: 5/10, toward Less involved. 11 votes.",
        "Personal data: Keep it private to Share it for safety. You: 3/10, toward Keep it private. 9 votes.",
        "Theme scores come from AI ratings of each bill."
    ]

    /// "Member page: Compare to you" in the approved sample.
    private static let spokenCompare = [
        "Civic Profile",
        "About the civic profile chart",
        "Based on 33 votes, 3 sponsored and 4 cosponsored bills",
        "Responsibility: Shared to Individual. Jordan Ellis: 4/10, toward Shared. You: 4/10, toward Shared.",
        "Who decides: Federal to State or local. Jordan Ellis: 6/10, toward State or local. You: 7/10, toward State or local.",
        "Business rules: More rules to Fewer rules. Jordan Ellis: 4/10, toward More rules. You: 4/10, toward More rules.",
        "Institutions: Change to Keep as is. Jordan Ellis: 5/10, toward Change. You: 5/10, toward Change.",
        "Foreign policy: Less involved to More involved. Jordan Ellis: 4/10, toward Less involved. You: 5/10, toward Less involved.",
        "Personal data: Keep it private to Share it for safety. Jordan Ellis: 8/10, toward Share it for safety. You: 3/10, toward Keep it private.",
        "Jordan Ellis, solid bar",
        "You, dashed bar",
        "Your chart is based on 47 bill votes.",
        "Scores by theme",
        "Responsibility: Shared to Individual. Member 4, You 4",
        "Who decides: Federal to State or local. Member 6, You 7",
        "Business rules: More rules to Fewer rules. Member 4, You 4",
        "Institutions: Change to Keep as is. Member 5, You 5",
        "Foreign policy: Less involved to More involved. Member 4, You 5",
        "Personal data: Keep it private to Share it for safety. Member 8, You 3",
        "Theme scores come from AI ratings of each bill.",
        "Details",
        "Member only"
    ]

    /// "Profile: a theme with very few votes" in the approved sample.
    private static let spokenFewVotes = [
        "Your Civic Profile",
        "About the civic profile chart",
        "Based on 29 votes",
        "Responsibility: Shared to Individual. You: 4/10, toward Shared. 19 votes.",
        "Who decides: Federal to State or local. You: 6/10, toward State or local. 14 votes.",
        "Business rules: More rules to Fewer rules. You: 5/10, toward More rules. 17 votes.",
        "Institutions: Change to Keep as is. You: 6/10, toward Keep as is. 12 votes.",
        "Foreign policy: Less involved to More involved. You: 9/10, toward More involved. 8 votes.",
        "Personal data: Keep it private to Share it for safety. Not enough data. 3 of 8 votes.",
        "Theme scores come from AI ratings of each bill.",
        "Some themes need more votes before they get a score."
    ]

    /// Each theme's words on their own, from the copy functions.
    func testTheSpokenThemesMatchTheApprovedSample() {
        let you = ThemeChartDataset(profile: Self.you, label: "You")
        let few = ThemeChartDataset(profile: Self.youFewVotes, label: "You")
        let profileLines = CivicProfileAxis.allCases.map { axis in
            ThemeBarsCopy.spokenSingle(axis, dataset: you, count: Self.you.themeCount(for: axis).map(ThemeBarsCopy.votes), shortfall: nil)
        }
        XCTAssertEqual(profileLines, Array(Self.spokenProfile[3...8]))

        let fewLines = CivicProfileAxis.allCases.map { axis in
            ThemeBarsCopy.spokenSingle(
                axis,
                dataset: few,
                count: Self.youFewVotes.themeCount(for: axis).map(ThemeBarsCopy.votes),
                shortfall: ThemeBarsCopy.shortfall(count: Self.youFewVotes.themeCount(for: axis), floor: 8, isMember: false)
            )
        }
        XCTAssertEqual(fewLines, Array(Self.spokenFewVotes[3...8]))

        let datasets = CongressMemberCivicProfileCard.comparisonDatasets(member: Self.member, user: Self.you, memberName: Self.memberName)
        let compareLines = CivicProfileAxis.allCases.map { ThemeBarsCopy.spokenCompare($0, datasets: datasets) }
        XCTAssertEqual(compareLines, Array(Self.spokenCompare[3...8]))
    }

    /// What VoiceOver reads on Profile, in order, is the approved sample's transcript, with one theme short of votes
    /// too.
    func testProfileReadsAsTheApprovedSample() {
        for (profile, expected) in [(Self.you, Self.spokenProfile), (Self.youFewVotes, Self.spokenFewVotes)] {
            let host = AccessibilityTreeText.Host(
                CivicProfileCard(profile: profile, isLoading: false).padding(16),
                size: CGSize(width: 390, height: 2000),
                settle: 0.2
            )
            let spoken = host.elements().map(\.label).filter { !$0.isEmpty }
            host.close()
            XCTAssertEqual(spoken, expected)
        }
    }

    /// What VoiceOver reads on a member page after Compare to you, in order, is the approved sample's transcript.
    func testCompareToYouReadsAsTheApprovedSample() async throws {
        let service = FakeCivicService()
        service.profileResult = .success(Self.you)
        let store = CivicProfileStore(service: service)
        await store.refresh()
        XCTAssertTrue(store.profile.isReady, "your profile is loaded for Compare to you")

        let host = AccessibilityTreeText.Host(
            ScrollView {
                CongressMemberCivicProfileCard(mode: .profile(Self.member), memberName: Self.memberName)
                    .environmentObject(store)
            },
            size: CGSize(width: 390, height: 3000),
            settle: 0.3
        )
        defer { host.close() }
        XCTAssertTrue(host.activate("Compare to you", settle: 1), "tapped Compare to you")
        XCTAssertEqual(host.elements().map(\.label).filter { !$0.isEmpty }, Self.spokenCompare)
    }

    /// What each row shows under its bar on Profile and on a member page, as in the approved sample: the score and
    /// its count, and for a theme short of votes how far short it is. VoiceOver reads each row as one element, so
    /// these words come from the rows the view draws, not from the accessibility tree.
    func testTheRowsShowTheScoreAndCount() {
        XCTAssertEqual(ThemeBarsView(profile: Self.you).rows.map(\.figures.lines), [
            ["You: 4/10 · 31 votes"],
            ["You: 7/10 · 18 votes"],
            ["You: 4/10 · 26 votes"],
            ["You: 5/10 · 22 votes"],
            ["You: 5/10 · 11 votes"],
            ["You: 3/10 · 9 votes"]
        ])
        XCTAssertEqual(ThemeBarsView(profile: Self.you).rows.first?.figures, .score("You: 4/10", count: "31 votes"))

        let few = ThemeBarsView(profile: Self.youFewVotes).rows
        XCTAssertEqual(few.map(\.figures.lines), [
            ["You: 4/10 · 19 votes"],
            ["You: 6/10 · 14 votes"],
            ["You: 5/10 · 17 votes"],
            ["You: 6/10 · 12 votes"],
            ["You: 9/10 · 8 votes"],
            ["Not enough data · 3 of 8 votes"]
        ])
        XCTAssertEqual(few.last?.marks, [nil], "no bar without a score")

        let member = ThemeBarsView(profile: Self.member, scoreSubjectLabel: "Member").rows
        XCTAssertEqual(member.map(\.figures.lines), [
            ["Member: 4/10 · 24 votes and bills"],
            ["Member: 6/10 · 15 votes and bills"],
            ["Member: 4/10 · 21 votes and bills"],
            ["Member: 5/10 · 17 votes and bills"],
            ["Member: 4/10 · 9 votes and bills"],
            ["Member: 8/10 · 12 votes and bills"]
        ])
        XCTAssertEqual(member.first?.spokenText, "Responsibility: Shared to Individual. Member: 4/10, toward Shared. 24 votes and bills.")
    }

    /// From a server without the counts the rows show no count line and VoiceOver reads no count, and a theme
    /// without a score says only "Not enough data"; the scores are unchanged.
    func testWithoutCountsTheCountLineIsHidden() {
        let rows = ThemeBarsView(profile: Self.youWithoutCounts).rows
        XCTAssertEqual(rows.map(\.figures.lines), [["You: 4/10"], ["You: 7/10"], ["You: 4/10"], ["You: 5/10"], ["You: 5/10"], ["Not enough data"]])
        XCTAssertEqual(rows.first?.figures, .score("You: 4/10", count: nil), "no count line")

        let host = AccessibilityTreeText.Host(ThemeBarsView(profile: Self.youWithoutCounts).padding(16), size: CGSize(width: 390, height: 1400))
        let spoken = host.elements().map(\.label).filter { !$0.isEmpty }
        let strings = host.strings()
        host.close()
        XCTAssertEqual(spoken, [
            "Responsibility: Shared to Individual. You: 4/10, toward Shared.",
            "Who decides: Federal to State or local. You: 7/10, toward State or local.",
            "Business rules: More rules to Fewer rules. You: 4/10, toward More rules.",
            "Institutions: Change to Keep as is. You: 5/10, toward Change.",
            "Foreign policy: Less involved to More involved. You: 5/10, toward Less involved.",
            "Personal data: Keep it private to Share it for safety. Not enough data."
        ])
        XCTAssertFalse(strings.contains { $0.contains("vote") }, "\(strings)")
    }

    /// In Compare to you, a theme where only one profile has a score says which one has none, in the row's words
    /// and to VoiceOver, so its missing bar is not read as the middle; a theme where neither has one says Not enough
    /// data; and a theme where both have one shows no words, the scores being in the table.
    func testCompareSaysWhichProfileHasNoScore() throws {
        let datasets = CongressMemberCivicProfileCard.comparisonDatasets(member: Self.member, user: Self.youWithoutCounts, memberName: Self.memberName)
        XCTAssertEqual(
            ThemeBarsCopy.spokenCompare(.privacyVsSecurity, datasets: datasets),
            "Personal data: Keep it private to Share it for safety. Jordan Ellis: 8/10, toward Share it for safety. You: not enough data."
        )
        let rows = ThemeBarsView(datasets: datasets).rows
        XCTAssertEqual(rows.map(\.figures.lines), [[], [], [], [], [], ["You: Not enough data"]])
        XCTAssertEqual(rows.last?.marks, [ThemeBarTrack.Mark(position: 0.82, style: .solid), nil], "only the member's bar")
        let text = AccessibilityTreeText.text(of: ThemeBarsView(datasets: datasets).padding(16), size: CGSize(width: 390, height: 1400))
        XCTAssertTrue(text.contains("Personal data: Keep it private to Share it for safety. Jordan Ellis: 8/10, toward Share it for safety. You: not enough data."), text)

        let neither = CongressMemberCivicProfileCard.comparisonDatasets(
            member: Self.profile(.individualVsCommunity, 0.7),
            user: Self.youWithoutCounts,
            memberName: Self.memberName
        )
        let privacy = try XCTUnwrap(ThemeBarsView(datasets: neither).rows.last)
        XCTAssertEqual(privacy.figures.lines, ["Not enough data"])
        XCTAssertEqual(privacy.marks, [nil, nil], "no bar, and a dashed track")
        XCTAssertEqual(privacy.spokenText, "Personal data: Keep it private to Share it for safety. Jordan Ellis: not enough data. You: not enough data.")
        XCTAssertEqual(ThemeBarsCopy.missingLines(.individualVsCommunity, datasets: neither), [], "both have a score")
        XCTAssertEqual(ThemeBarsCopy.missingLines(.localVsFederal, datasets: neither), ["Jordan Ellis: Not enough data"])
    }

    // MARK: - Renders

    /// Each theme's title has a line of its own above the end words, at the leading edge, in the `caption` size
    /// semibold, at the default size, the largest size before the accessibility ones, AX3 and AX5: the first line of the
    /// chart is as wide as "Responsibility" on its own, whole and not shrunk, with nothing else on it.
    func testTheTitleHasItsOwnLineAboveTheEndWords() throws {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            let variant = Variant(scheme: .light, size: size)
            let font = TextRole.Face.text.font(size: TextRole.caption.scaledSize(for: size), weight: .semibold)
            let title = try render(
                Text("Responsibility").font(font).foregroundStyle(BillboardColors.primaryText).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BillboardColors.document),
                variant: variant
            )
            let chart = try render(ThemeBarsView(profile: Self.you).background(BillboardColors.document), variant: variant)
            let alone = try XCTUnwrap(try inkEdges(of: title, rows: 0..<title.height), variant.name)
            let firstLine = try XCTUnwrap(try inkEdges(of: chart, rows: 0..<title.height), variant.name)
            // Pixels at 2x: within 1 pt at both ends.
            XCTAssertEqual(Double(firstLine.left), Double(alone.left), accuracy: 2, "\(variant.name): at the leading edge")
            XCTAssertEqual(Double(firstLine.right), Double(alone.right), accuracy: 2, "\(variant.name): the whole title and nothing after it")
        }
    }

    /// One profile (yours, and a member's with its votes and bills), one theme short of votes, and Compare to you
    /// with its legend, light and dark, at the default size, AX3 and AX5 (on a 375 pt phone).
    func testTheBarsRenderInEveryVariant() throws {
        let compare = CongressMemberCivicProfileCard.comparisonDatasets(member: Self.member, user: Self.youFewVotes, memberName: Self.memberName)
        let samples: [(name: String, view: AnyView)] = [
            ("you", AnyView(ThemeBarsView(profile: Self.you, scoreSubjectLabel: "You"))),
            ("member", AnyView(ThemeBarsView(profile: Self.member, scoreSubjectLabel: "Member"))),
            ("few-votes", AnyView(ThemeBarsView(profile: Self.youFewVotes, scoreSubjectLabel: "You"))),
            ("compare", AnyView(VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
                ThemeBarsView(datasets: compare)
                ThemeBarsLegend(datasets: compare)
            }))
        ]
        for variant in Self.variants {
            var heights: [String: Int] = [:]
            for sample in samples {
                let image = try render(sample.view.padding(16).background(BillboardColors.document), variant: variant)
                attach(image, name: "theme-bars-\(sample.name)-\(variant.name)")
                heights[sample.name] = image.height
                // Six rows, each with its words, track and figures: well over 6 x 44 pt at 2x.
                XCTAssertGreaterThan(image.height, 6 * 44 * 2, "\(sample.name) \(variant.name)")
                XCTAssertFalse(try isOneColour(image), "\(sample.name) \(variant.name) has content")
            }
            if variant.size == .accessibility5, let atAX5 = heights["you"] {
                let atDefault = try render(samples[0].view.padding(16), variant: Variant(scheme: variant.scheme, size: .large))
                XCTAssertGreaterThan(atAX5, atDefault.height, "nothing shrinks at AX5: the rows grow")
            }
        }
    }

    // MARK: - Helpers

    private func render<Content: View>(_ view: Content, variant: Variant) throws -> CGImage {
        let renderer = ImageRenderer(
            content: view
                .frame(width: variant.width)
                .environment(\.colorScheme, variant.scheme)
                .environment(\.dynamicTypeSize, variant.size)
        )
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(width: variant.width, height: nil)
        return try XCTUnwrap(renderer.cgImage, "render failed for \(variant.name)")
    }

    /// The height of a view at a width and a text size, laid out as on a page.
    private func height<Content: View>(of view: Content, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        let controller = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        controller.safeAreaRegions = []
        return controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    private func attach(_ image: CGImage, name: String) {
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = name
        attachment.lifetime = .deleteOnSuccess
        add(attachment)
    }

    /// Whether every pixel is the same colour (a failed drawing is one colour).
    private func isOneColour(_ image: CGImage) throws -> Bool {
        let bytes = try rgbaBytes(of: image)
        guard bytes.count >= 4 else { return true }
        let first = Array(bytes[0..<4])
        return !stride(from: 4, to: bytes.count, by: 4).contains { Array(bytes[$0..<($0 + 4)]) != first }
    }

    /// The first and last columns with ink in some rows of an image, in pixels, against the ground in its top right
    /// corner; nil when the rows are blank.
    private func inkEdges(of image: CGImage, rows: Range<Int>) throws -> (left: Int, right: Int)? {
        let bytes = try rgbaBytes(of: image)
        let width = image.width
        func brightness(_ x: Int, _ y: Int) -> Int {
            let start = (y * width + x) * 4
            return bytes[start..<(start + 3)].reduce(0) { $0 + Int($1) }
        }
        let ground = brightness(width - 1, 0)
        let inked = (0..<width).filter { x in rows.contains { y in abs(brightness(x, y) - ground) > 150 } }
        guard let left = inked.first, let right = inked.last else { return nil }
        return (left, right)
    }

    /// An image's pixels, four bytes each (red, green, blue, alpha), the top row first.
    private func rgbaBytes(of image: CGImage) throws -> [UInt8] {
        let width = image.width
        let height = image.height
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        XCTAssertTrue(drawn, "bitmap context")
        return bytes
    }
}
