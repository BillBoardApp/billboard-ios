import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// UX-40 L4: the Civic Profile's six diverging theme bars (Civic Record spec 3.27, approved sample of 2026-11-23,
/// decisions of the same day), with a title over each theme and the sides of four of them swapped (project decision of
/// 2026-12-21), plainer end words on five (2026-12-22) and scores that are a distance from the center with an arrow toward
/// one of the words (2026-12-24). Each theme's title and sides, and that each end's words say what the server scores
/// there; every distance from 0 to 10 on both sides, and the steps between them; that a bar, its score, the arrow and
/// what VoiceOver says agree; where the bars are drawn, on a narrow track too; that an arrow stays on its number's line
/// and is never mirrored; what VoiceOver reads on Profile and on a member page's Compare to you; how the scores table
/// fits a narrow phone and large text; and renders at the default text size, AX3 and AX5, light and dark.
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

    /// 47 votes; every theme past the 8-vote floor. The values are the wire's; the scores shown are 3, 3, 4, 1, 1, 6. The
    /// fourth theme's sides are swapped and the fifth's are not: 0.56 and 0.45 are both a 1 and a short bar to the left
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

    /// 29 votes, scores 2, 0, 2, 2, 8: Who decides is at the center, Foreign policy has only the floor's 8 votes and a
    /// long bar (8/10), and Personal data has 3 votes, short of the floor, so no score.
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

    /// A fictional member: 33 votes, 3 sponsored and 4 cosponsored bills; scores 4, 2, 2, 1, 3, 6 and the votes and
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

    /// A member short of votes and bills: a locked card with no chart, and two themes with enough data (5 and 3).
    private static let lockedMember = locked(axes([0.75, 0.375, nil, nil, nil, nil]))

    /// A member short of votes and bills with these scores, each theme that has one with enough data.
    private static func locked(_ axes: [String: Double]) -> CivicProfileResponse {
        let coverage = Dictionary(uniqueKeysWithValues: CivicProfileAxis.allCases.map { axis in
            (axis.rawValue, CivicProfileAxisCoverage(evidenceCount: 4, weightedEvidence: 4, isReady: axes[axis.rawValue] != nil))
        })
        return CivicProfileResponse(
            axes: axes,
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
                axesWithSufficientSignal: axes.count,
                axisCoverage: coverage,
                readinessReasons: [],
                latestEvidenceAt: nil
            )
        )
    }

    private static func profile(_ axis: CivicProfileAxis, _ value: Double) -> CivicProfileResponse {
        CivicProfileResponse(axes: [axis.rawValue: value], votesUsed: 30, totalVotesWithProfile: 30, minVotesRequired: 25, isReady: true)
    }

    /// A profile with one theme at a place between its words as they are shown: 0 at the left one, 1 at the right one.
    private static func profile(_ theme: Theme, at position: Double) -> CivicProfileResponse {
        profile(theme.axis, theme.isSwapped ? 1 - position : position)
    }

    /// The wire's values for every theme at the same place between its words as they are shown.
    private static func axes(at position: Double) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: themes.map { ($0.axis.rawValue, $0.isSwapped ? 1 - position : position) })
    }

    /// A profile at a place between the last theme's words, with "← 4/10" on every other theme.
    private static func lastTheme(at position: Double) -> CivicProfileResponse {
        locked(axes(at: 0.3).merging([CivicProfileAxis.privacyVsSecurity.rawValue: position]) { $1 })
    }

    /// A score as it is shown at a distance from the center, and as VoiceOver reads it: "← 3/10" and "3/10, toward Shared".
    private static func words(_ theme: Theme, distance: Int, onRight: Bool) -> (shown: String, spoken: String) {
        guard distance > 0 else { return ("0/10", "0/10, center") }
        return (
            unbroken(onRight ? "\(distance)/10 →" : "← \(distance)/10"),
            "\(distance)/10, toward \(onRight ? theme.right : theme.left)"
        )
    }

    /// A score's words as the app writes them: a no-break space between an arrow and its number.
    private static func unbroken(_ text: String) -> String {
        text.replacingOccurrences(of: "← ", with: "←\u{00A0}").replacingOccurrences(of: " →", with: "\u{00A0}→")
    }

    private static func unbroken(_ rows: [[String]]) -> [[String]] {
        rows.map { $0.map(unbroken) }
    }

    /// The bar's room on a 202 pt drawing: 100 pt either side of the middle, which is at 101.
    private static let trackWidth: CGFloat = 202

    // MARK: - Titles and sides (project decision of 2026-12-21)

    /// A theme as the app shows it and as the server scores it, written out here rather than read from the model.
    private struct Theme {
        let axis: CivicProfileAxis
        let title: String
        /// The words as shown.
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
            let directions = [0, 0.5, 1].map { ThemeBarsCopy.spokenFigure(theme.axis, score: CivicProfileThemeScore(position: $0)) }
            for text in [theme.axis.explanation, theme.axis.endWords] + directions {
                for banned in ["left", "right", "liberal", "conservative"] {
                    XCTAssertNil(text.range(of: "\\b\(banned)\\b", options: [.regularExpression, .caseInsensitive]), "\"\(text)\" says \(banned)")
                }
            }
        }
        XCTAssertEqual(CivicProfileAxis.allCases.map(\.explanation), [
            "Responsibility: Shared or Individual",
            "Who decides: Federal, or State or local",
            "Business rules: More rules or Fewer rules",
            "Institutions: Change or Keep as is",
            "Foreign policy: Less involved or More involved",
            "Personal data: Keep it private or Share it for safety"
        ])
    }

    /// The words of 2026-12-22 on the ends the server scores. It scores what a bill does on each theme from -1 to 1
    /// (billboard-backend, `billSummarizer/prompts.ts`), counts a Nay the other way, and sends the average as 0 to 1. The
    /// rule for each end is copied here beside its words, so new words cannot land on the wrong side. Both ends are a 10.
    func testEachEndsWordsSayWhatTheServerScoresThere() {
        let ends: [(axis: CivicProfileAxis, wire: Double, rule: String, words: String)] = [
            (.individualVsCommunity, 0, "widens personal choice or removes a shared duty", "Individual"),
            (.individualVsCommunity, 1, "creates or widens shared programs or duties", "Shared"),
            (.localVsFederal, 0, "moves decisions or money to states, cities or tribes", "State or local"),
            (.localVsFederal, 1, "moves decisions to federal agencies or sets one national rule", "Federal"),
            (.freeMarketVsRegulated, 0, "removes rules, fees or limits on businesses", "Fewer rules"),
            (.freeMarketVsRegulated, 1, "adds rules, limits or oversight on businesses", "More rules"),
            (.traditionalVsProgressive, 0, "keeps or restores existing institutions and practices", "Keep as is"),
            (.traditionalVsProgressive, 1, "changes or modernizes institutions and practices", "Change"),
            (.interventionistVsRestrained, 0, "limits U.S. military or foreign involvement", "Less involved"),
            (.interventionistVsRestrained, 1, "increases U.S. involvement abroad", "More involved"),
            (.privacyVsSecurity, 0, "strengthens personal privacy or limits data collection", "Keep it private"),
            (.privacyVsSecurity, 1, "expands monitoring, screening or data sharing for safety", "Share it for safety")
        ]
        XCTAssertEqual(ends.map(\.axis), CivicProfileAxis.allCases.flatMap { [$0, $0] }, "both ends of every theme")
        for end in ends {
            let profile = Self.profile(end.axis, end.wire)
            XCTAssertEqual(profile.score(for: end.axis)?.distance, 10, "\(end.axis.title): \(end.rule)")
            XCTAssertEqual(
                ThemeBarsCopy.spokenSingle(end.axis, dataset: ThemeChartDataset(profile: profile, label: "You"), count: nil, shortfall: nil),
                "\(end.axis.title): \(end.axis.leftLabel) to \(end.axis.rightLabel). You: 10/10, toward \(end.words).",
                end.rule
            )
        }
    }

    /// Each theme's score for wire values at the ends, on both sides and at the center: the same distance either way round,
    /// toward the word the wire value stands for. A value past the ends counts as the end, and a theme the server left out
    /// has no position and no score, not a 0.
    func testEachThemesScoreForAWireValue() throws {
        let cases: [(wire: Double, distance: Int)] = [
            (-0.4, 10), (0, 10), (0.2, 6), (0.45, 1), (0.499, 0), (0.5, 0), (0.501, 0), (0.55, 1), (0.8, 6), (1, 10), (1.4, 10)
        ]
        for theme in Self.themes {
            for (wire, distance) in cases {
                let profile = Self.profile(theme.axis, wire)
                XCTAssertEqual(profile.wireValue(for: theme.axis), wire, "\(theme.title): as sent")
                let position = try XCTUnwrap(profile.position(for: theme.axis))
                XCTAssertEqual(position, theme.isSwapped ? 1 - wire : wire, accuracy: 0.000_001, "\(theme.title) at \(wire)")
                let score = try XCTUnwrap(profile.score(for: theme.axis))
                XCTAssertEqual(score.distance, distance, "\(theme.title) at \(wire)")
                let word = wire > 0.5 ? theme.atOne : theme.atZero
                XCTAssertEqual(score.side.map(theme.axis.label), distance == 0 ? nil : word, "\(theme.title) at \(wire)")
            }
            XCTAssertNil(CivicProfileResponse.empty.position(for: theme.axis), theme.title)
            XCTAssertNil(CivicProfileResponse.empty.score(for: theme.axis), theme.title)
        }
    }

    // MARK: - Scores from the center (project decision of 2026-12-24)

    /// Every position in steps of a ten-thousandth, against the rule worked out in whole numbers: the distance is the
    /// nearest tenth of the way from the center to a word, a position exactly between two going to the farther one, and the
    /// side is the position's own, with none at 0. The two sides are mirror images.
    func testEveryPositionsDistanceAndSide() {
        var seen: Set<Int> = []
        for step in 0...10_000 {
            let score = CivicProfileThemeScore(position: Double(step) / 10_000)
            let fromCenter = abs(step - 5_000)
            let distance = (fromCenter + 250) / 500
            guard score.distance == distance else {
                return XCTFail("\(Double(step) / 10_000) is \(score.distance), not \(distance)")
            }
            let side: CivicProfileThemeScore.Side? = distance == 0 ? nil : (step > 5_000 ? .right : .left)
            guard score.side == side else {
                return XCTFail("\(Double(step) / 10_000) is on \(String(describing: score.side))")
            }
            seen.insert(step > 5_000 ? distance : -distance)
        }
        XCTAssertEqual(seen, Set(-10...10), "every distance from 0 to 10 on both sides")
    }

    /// Just before the step from one distance to the next, on it and just past it, on both sides.
    func testAScoreStepsHalfwayBetweenTwoDistances() {
        for distance in 0..<10 {
            let step = (Double(distance) + 0.5) / 20
            for (offset, expected) in [(step - 0.000_01, distance), (step, distance + 1), (step + 0.000_01, distance + 1)] {
                let left = CivicProfileThemeScore(position: 0.5 - offset)
                let right = CivicProfileThemeScore(position: 0.5 + offset)
                XCTAssertEqual(left.distance, expected, "\(offset) to the left")
                XCTAssertEqual(right.distance, expected, "\(offset) to the right")
                XCTAssertEqual(left.side, expected == 0 ? nil : .left, "\(offset)")
                XCTAssertEqual(right.side, expected == 0 ? nil : .right, "\(offset)")
            }
        }
        for position in [0, -0.4, -10] {
            XCTAssertEqual(CivicProfileThemeScore(position: position), CivicProfileThemeScore(position: 0.01), "10 on the left")
        }
        for position in [1, 1.4, 10] {
            XCTAssertEqual(CivicProfileThemeScore(position: position), CivicProfileThemeScore(position: 0.99), "10 on the right")
        }
    }

    /// For all six themes, at every distance on both sides and at places either side of each: the score under the bar and
    /// VoiceOver say the same number, and the arrow, the word VoiceOver names and the bar are all on the same side, the bar
    /// from the middle for exactly that many tenths of its half of the track. At 0 there is no arrow and no bar, and
    /// VoiceOver says center. A theme turned round in one of these and not in another, or turned twice, fails here.
    func testTheBarTheScoreAndVoiceOverAgree() throws {
        let size = CGSize(width: Self.trackWidth, height: ThemeBarTrack.height(profileCount: 1))
        for theme in Self.themes {
            for distance in 0...10 {
                for side in [-1.0, 1.0] {
                    for nudge in [-0.02, 0, 0.02] {
                        let position = 0.5 + side * Double(distance) / 20 + nudge
                        let context = "\(theme.title) at \(position)"
                        let row = try XCTUnwrap(ThemeBarsView(profile: Self.profile(theme, at: position)).rows.first { $0.axis == theme.axis })
                        let bar = try XCTUnwrap(ThemeBarTrack.barRects(for: row.marks, in: size).first)
                        let opening = "\(theme.title): \(theme.left) to \(theme.right)."
                        guard distance > 0 else {
                            XCTAssertNil(bar, "\(context): no bar at the center")
                            XCTAssertEqual(row.figures.lines, ["You: 0/10"], context)
                            XCTAssertEqual(row.spokenText, "\(opening) You: 0/10, center.", context)
                            continue
                        }
                        let word = side > 0 ? theme.right : theme.left
                        let shown = side > 0 ? "You: \(distance)/10 →" : "You: ← \(distance)/10"
                        XCTAssertEqual(row.figures.lines, [Self.unbroken(shown)], context)
                        XCTAssertEqual(row.spokenText, "\(opening) You: \(distance)/10, toward \(word).", context)
                        let drawn = try XCTUnwrap(bar, context)
                        XCTAssertEqual(side > 0 ? drawn.minX : drawn.maxX, 101, accuracy: 0.000_1, "\(context): from the middle")
                        XCTAssertEqual(side > 0 ? drawn.maxX : drawn.minX, 101 + side * 10 * CGFloat(distance), accuracy: 0.000_1, "\(context): toward \(word)")
                    }
                }
            }
        }
    }

    /// The bar's length is the score shown and nothing else: places that show the same score have the same bar, a longer
    /// bar is always a higher score, and the number of votes changes neither.
    func testEqualScoresHaveEqualBarsWhateverTheVotes() throws {
        func bar(at position: Double, votes: Int? = nil) throws -> CGRect? {
            let axis = CivicProfileAxis.privacyVsSecurity
            let profile = CivicProfileResponse(
                axes: [axis.rawValue: position],
                votesUsed: 30,
                totalVotesWithProfile: 30,
                minVotesRequired: 25,
                isReady: true,
                themeVotes: votes.map { [axis.rawValue: $0] }
            )
            let row = try XCTUnwrap(ThemeBarsView(profile: profile).rows.last)
            return try XCTUnwrap(ThemeBarTrack.barRects(for: row.marks, in: CGSize(width: 341, height: 20)).first)
        }
        let four = try XCTUnwrap(try bar(at: 0.7))
        for position in [0.675, 0.68, 0.7134, 0.7249] {
            XCTAssertEqual(try bar(at: position), four, "\(position) is a 4 too")
        }
        for votes in [1, 8, 31, 100] {
            XCTAssertEqual(try bar(at: 0.7, votes: votes), four, "\(votes) votes")
        }
        let widths = try (1...10).map { try XCTUnwrap(try bar(at: 0.5 + Double($0) / 20)).width }
        for (index, width) in widths.enumerated() {
            XCTAssertEqual(width, widths[0] * CGFloat(index + 1), accuracy: 0.000_1, "\(index + 1)/10 is \(index + 1) times 1/10")
            let mirrored = try XCTUnwrap(try bar(at: 0.5 - Double(index + 1) / 20))
            XCTAssertEqual(mirrored.width, width, accuracy: 0.000_1, "\(index + 1)/10 is as long on the left")
        }
        XCTAssertEqual(widths[9], 341 / 2 - ThemeBarTrack.endInset, accuracy: 0.000_1, "10/10 fills its half")
    }

    /// In Compare to you a member and you are shown the same way round: with the same wire value on a theme, the two
    /// bars run over the same stretch of the track and the scores and directions are the same, as on the chart of one and
    /// in the table; with values on either side of the center, the bars are on either side too.
    func testAMemberAndYouAgreeInCompare() throws {
        let size = CGSize(width: Self.trackWidth, height: ThemeBarTrack.height(profileCount: 2))
        func compareRow(_ theme: Theme, member: Double, you: Double) throws -> ThemeBarRowContent {
            let datasets = CongressMemberCivicProfileCard.comparisonDatasets(
                member: Self.profile(theme.axis, member),
                user: Self.profile(theme.axis, you),
                memberName: Self.memberName
            )
            return try XCTUnwrap(ThemeBarsView(datasets: datasets).rows.first { $0.axis == theme.axis })
        }
        for theme in Self.themes {
            for (wire, distance) in [(0.2, 6), (0.45, 1), (0.5, 0), (0.55, 1), (0.8, 6)] {
                let row = try compareRow(theme, member: wire, you: wire)
                let profile = Self.profile(theme.axis, wire)
                let alone = try XCTUnwrap(ThemeBarsView(profile: profile).rows.first { $0.axis == theme.axis })
                let score = try XCTUnwrap(alone.marks.first ?? nil).score
                XCTAssertEqual(row.marks, [ThemeBarTrack.Mark(score: score, style: .solid), ThemeBarTrack.Mark(score: score, style: .dashed)], theme.title)
                let bars = ThemeBarTrack.barRects(for: row.marks, in: size)
                XCTAssertEqual(bars[0]?.minX, bars[1]?.minX, "\(theme.title) at \(wire)")
                XCTAssertEqual(bars[0]?.maxX, bars[1]?.maxX, "\(theme.title) at \(wire)")

                let direction = distance == 0 ? "center" : "toward \(wire > 0.5 ? theme.atOne : theme.atZero)"
                XCTAssertEqual(
                    row.spokenText,
                    "\(theme.title): \(theme.left) to \(theme.right). Jordan Ellis: \(distance)/10, \(direction). You: \(distance)/10, \(direction)."
                )
                XCTAssertEqual(
                    CivicProfileScoresRowContent(axis: theme.axis, member: score, user: nil).spokenText,
                    "\(theme.title): \(theme.left) to \(theme.right). Member: \(distance)/10, \(direction). You: not enough data."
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

    /// In Scores by theme, for all six themes at every distance on both sides, each profile's score in its column, on its
    /// line under the theme and in VoiceOver is the same number on the same side, and the member's comes before yours. You
    /// are always at another score than the member, so two scores that changed places fail here.
    func testTheScoresTableShowsWhatVoiceOverSays() {
        for distance in 0...10 {
            for onRight in [false, true] {
                let offset = Double(distance) / 20
                let member = CivicProfileResponse(axes: Self.axes(at: onRight ? 0.5 + offset : 0.5 - offset), votesUsed: 30, totalVotesWithProfile: 30, minVotesRequired: 25, isReady: true)
                let you = CivicProfileResponse(axes: Self.axes(at: onRight ? offset : 1 - offset), votesUsed: 30, totalVotesWithProfile: 30, minVotesRequired: 25, isReady: true)
                let rows = CivicProfileComparisonSummary(memberProfile: member, userProfile: you).rows
                XCTAssertEqual(rows.map(\.axis), Self.themes.map(\.axis))
                for (theme, row) in zip(Self.themes, rows) {
                    let members = Self.words(theme, distance: distance, onRight: onRight)
                    let yours = Self.words(theme, distance: 10 - distance, onRight: !onRight)
                    XCTAssertEqual(row.entries.map(\.column), [members.shown, yours.shown], theme.title)
                    XCTAssertEqual(row.entries.map(\.line), ["Member: \(members.shown)", "You: \(yours.shown)"], theme.title)
                    XCTAssertEqual(
                        row.spokenText,
                        "\(theme.title): \(theme.left) to \(theme.right). Member: \(members.spoken). You: \(yours.spoken).",
                        theme.title
                    )
                }
            }
        }

        XCTAssertEqual(CivicProfileScoresRowContent.labels, ["Member", "You"], "the heads, in the order of the columns")
        let rows = CivicProfileComparisonSummary(memberProfile: Self.member, userProfile: Self.youFewVotes).rows
        XCTAssertEqual(rows.map { $0.entries.map(\.column) }, Self.unbroken([
            ["← 4/10", "← 2/10"], ["2/10 →", "0/10"], ["← 2/10", "← 2/10"], ["← 1/10", "2/10 →"], ["← 3/10", "8/10 →"], ["6/10 →", "–"]
        ]))
        XCTAssertEqual(rows.last?.entries.map(\.line), [Self.unbroken("Member: 6/10 →"), "You: Not enough data"])
        XCTAssertEqual(rows.last?.spokenText, "Personal data: Keep it private to Share it for safety. Member: 6/10, toward Share it for safety. You: not enough data.")
    }

    /// The same for Details, whose rows show one score: the figure and what VoiceOver reads for it, for all six themes at
    /// every distance on both sides.
    func testDetailsShowsWhatVoiceOverSays() {
        for distance in 0...10 {
            for onRight in [false, true] {
                let offset = Double(distance) / 20
                let rows = CivicProfileSignalDetails(profile: Self.locked(Self.axes(at: onRight ? 0.5 + offset : 0.5 - offset))).rows
                XCTAssertEqual(rows.map(\.label), Self.themes.map(\.title))
                for (theme, row) in zip(Self.themes, rows) {
                    let words = Self.words(theme, distance: distance, onRight: onRight)
                    XCTAssertEqual(row.figure, words.shown, theme.title)
                    XCTAssertEqual(row.spokenFigure, words.spoken, theme.title)
                    XCTAssertFalse(row.isDim, theme.title)
                }
            }
        }
    }

    /// The scores are drawn as their rows say, each in its own column. Turning one profile's score on the last theme round,
    /// the same number on the other side of the center, changes the picture in that profile's column and nowhere else; so
    /// does another number on the same side. What is drawn there starts and ends where "← 4/10" or "4/10 →" does, so the
    /// arrow is there too. In Details, the same at the trailing edge.
    func testEachScoreIsDrawnInItsOwnColumn() throws {
        let variant = Variant(scheme: .light, size: .large)
        let width: CGFloat = 342
        func table(_ member: Double, _ you: Double) throws -> CGImage {
            let table = CivicProfileComparisonSummary(memberProfile: Self.lastTheme(at: member), userProfile: Self.lastTheme(at: you))
            return try render(table.background(BillboardColors.document), variant: variant, width: width)
        }
        func details(_ position: Double) throws -> CGImage {
            try render(CivicProfileSignalDetails(profile: Self.lastTheme(at: position)).background(BillboardColors.document), variant: variant, width: width)
        }
        let column = CivicProfileComparisonSummary.columnWidth
        let yours = width - column
        let members = yours - CivicProfileComparisonSummary.columnGap - column
        let base = try table(0.3, 0.3)
        XCTAssertNil(try changedArea(base, try table(0.3, 0.3)), "the same scores are the same picture")
        for (position, words) in [(0.7, "4/10 →"), (0.2, "← 6/10")] {
            for (name, before, after, start) in [
                ("Member", base, try table(position, 0.3), members),
                ("You", base, try table(0.3, position), yours),
                ("Details", try details(0.3), try details(position), yours)
            ] {
                let changed = try XCTUnwrap(try changedArea(before, after), "\(name): \(words)")
                XCTAssertGreaterThanOrEqual(changed.minX, start, "\(name): \(words)")
                XCTAssertLessThanOrEqual(changed.maxX, start + column, "\(name): \(words)")
                let place = CGRect(x: start, y: changed.minY, width: column, height: changed.height)
                for (image, words) in [(before, "← 4/10"), (after, words)] {
                    let figure = Text(Self.unbroken(words)).textRole(.figure).foregroundStyle(BillboardColors.primaryText)
                        .frame(width: column, alignment: .trailing)
                    try assertInk(of: image, in: place, isThatOf: figure, variant: variant, "\(name): \(words)")
                }
            }
        }
    }

    /// The same under a theme, where there are no columns: turning one profile's score on the last theme round changes that
    /// profile's line and nothing else, the member's line above yours, and each line is "Member: ← 4/10" with its arrow.
    func testEachScoreIsDrawnOnItsOwnLineUnderATheme() throws {
        let variant = Variant(scheme: .light, size: .accessibility3)
        func table(_ member: Double, _ you: Double) throws -> CGImage {
            let table = CivicProfileComparisonSummary(memberProfile: Self.lastTheme(at: member), userProfile: Self.lastTheme(at: you))
            return try render(table.background(BillboardColors.document), variant: variant)
        }
        let base = try table(0.3, 0.3)
        let line = height(of: ThemeSemiboldCaption(text: "You"), width: variant.width, size: variant.size)
        for (position, words) in [(0.7, "4/10 →"), (0.2, "← 6/10")] {
            var lines: [CGRect] = []
            for (name, after) in [("Member", try table(position, 0.3)), ("You", try table(0.3, position))] {
                let changed = try XCTUnwrap(try changedArea(base, after), "\(name): \(words)")
                XCTAssertLessThanOrEqual(changed.height, line, "\(name): \(words), one line alone")
                lines.append(changed)
                let place = CGRect(x: 0, y: changed.minY, width: variant.width, height: changed.height)
                for (image, words) in [(base, "\(name): ← 4/10"), (after, "\(name): \(words)")] {
                    let score = ThemeSemiboldCaption(text: Self.unbroken(words)).frame(maxWidth: .infinity, alignment: .leading)
                    try assertInk(of: image, in: place, isThatOf: score, variant: variant, words)
                }
            }
            XCTAssertLessThan(lines[0].maxY, lines[1].minY, "the member's line is above yours: \(words)")
        }
    }

    /// Under a theme a line without a score is quieter than a score, as under a bar: "You: Not enough data" is in `caption`
    /// `ink2`, and a score above it in semibold `ink`. Light and dark, at AX3 and AX5.
    func testAMissingScoreUnderAThemeIsQuieterThanAScore() throws {
        for variant in Self.variants where variant.size.isAccessibilitySize {
            let isDark = variant.scheme == .dark
            func lastLine(_ user: CivicProfileResponse) throws -> CGImage {
                let table = CivicProfileComparisonSummary(memberProfile: Self.member, userProfile: user)
                let image = try render(table.background(BillboardColors.document), variant: variant)
                // The last row's padding, and most of the last line above it.
                let line = Int(2 * (10 + 0.8 * height(of: Text("You").textRole(.caption), width: variant.width, size: variant.size)))
                return try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: image.height - line, width: image.width, height: line)))
            }
            let missing = try strongestInk(of: try lastLine(Self.youFewVotes), against: BillboardPalette.document.resolved(dark: isDark))
            let score = try strongestInk(of: try lastLine(Self.you), against: BillboardPalette.document.resolved(dark: isDark))
            for (ink, token, name) in [(missing, BillboardPalette.secondaryText, "Not enough data"), (score, BillboardPalette.primaryText, "a score")] {
                let expected = token.resolved(dark: isDark)
                XCTAssertEqual(ink.red, expected.red, accuracy: 0.02, "\(name), \(variant.name)")
                XCTAssertEqual(ink.green, expected.green, accuracy: 0.02, "\(name), \(variant.name)")
                XCTAssertEqual(ink.blue, expected.blue, accuracy: 0.02, "\(name), \(variant.name)")
            }
        }
    }

    /// Details on a locked member's card, which has no chart, lists each theme by its title and end words with its
    /// score, whose side VoiceOver names as in the chart, or Not enough data.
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
            "Responsibility: Shared to Individual. 5/10, toward Shared",
            "Who decides: Federal to State or local. 3/10, toward State or local",
            "Business rules: More rules to Fewer rules. Not enough data",
            "Institutions: Change to Keep as is. Not enough data",
            "Foreign policy: Less involved to More involved. Not enough data",
            "Personal data: Keep it private to Share it for safety. Not enough data"
        ])
        XCTAssertEqual(
            CivicProfileSignalDetails(profile: Self.lockedMember).rows.map(\.figure),
            [Self.unbroken("← 5/10"), Self.unbroken("3/10 →")] + Array(repeating: "Not enough data", count: 4),
            "the same scores as shown"
        )
    }

    /// The rows of Details draw a theme's end words on a line under its title, so the arrows of a locked member's scores,
    /// which have no chart, point at a word. VoiceOver reads a row by a label of its own, so a missing
    /// caption would not show in what is spoken. Each row on the card is as tall as a `FigureRow` with the end words as
    /// its note, which is a line taller than one without, at the default size, AX3 and AX5. All three are VoiceOver's
    /// frames, which leave out a row's padding.
    func testDetailsDrawsTheEndWordsUnderEachTitle() throws {
        for variant in Self.variants where variant.scheme == .light {
            let size = variant.size
            // The rows are read first and their host closed, since closing a reference row's host turns the
            // accessibility tree off.
            let rows = try detailsRowFrames(variant)
            let figures = CivicProfileSignalDetails(profile: Self.lockedMember).rows.map(\.figure)
            for (theme, (row, status)) in zip(Self.themes, zip(rows, figures)) {
                let context = "\(theme.title), \(variant.name)"
                let endWords = "\(theme.left) / \(theme.right)"
                let bare = try frameHeight(of: FigureRow(label: theme.title, figure: status), width: row.width, size: size)
                let noted = try frameHeight(of: FigureRow(label: theme.title, note: endWords, figure: status), width: row.width, size: size)
                let caption = height(of: Text(endWords).textRole(.caption), width: row.width, size: size)
                XCTAssertGreaterThanOrEqual(noted, bare + caption - 1, "\(context): a note has a line of its own")
                XCTAssertEqual(row.height, noted, accuracy: 1, "\(context): the end words are drawn (\(bare) pt without them)")
            }
        }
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
        return try CivicProfileSignalDetails(profile: Self.lockedMember).rows.map { row in
            let spoken = "\(try XCTUnwrap(row.spokenLabel)) \(try XCTUnwrap(row.spokenFigure))"
            return try XCTUnwrap(host.frame(of: spoken), "\(spoken), \(variant.name): \(host.text())")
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
    /// least as tall as the title and the end words together, and at accessibility sizes a line for each score under them.
    func testCompareDrawsTheEndWordsUnderEachTitle() throws {
        let table = CivicProfileComparisonSummary(memberProfile: Self.member, userProfile: Self.youFewVotes)
        for variant in Self.variants where variant.scheme == .light {
            let size = variant.size
            let host = AccessibilityTreeText.Host(
                table.environment(\.dynamicTypeSize, size),
                size: CGSize(width: variant.width, height: 4000)
            )
            defer { host.close() }
            for (theme, content) in zip(Self.themes, table.rows) {
                let context = "\(theme.title), \(variant.name)"
                let row = try XCTUnwrap(host.frame(of: content.spokenText), "\(context): \(host.text())")
                var lines = height(of: Text(theme.title).textRole(.body), width: variant.width, size: size)
                lines += height(of: Text("\(theme.left) / \(theme.right)").textRole(.caption), width: variant.width, size: size)
                if size.isAccessibilitySize {
                    for entry in content.entries {
                        lines += lineHeight(of: entry, width: variant.width, size: size)
                    }
                }
                XCTAssertGreaterThanOrEqual(row.height, lines - 1, "\(context): the end words and the scores are drawn")
            }
        }
    }

    /// The table's columns hold the longest score with its arrow on one line, and the themes' room beside them the longest
    /// word of a title, at every size that can show columns. At the default size the scores are in columns on every phone,
    /// a 320 pt one (Display Zoom) too; at the largest size before the accessibility ones a 375 pt phone has no room for
    /// both, so they go under the theme, a line for each profile. The table is never wider than its page.
    func testTheScoresTableUsesColumnsOnlyWhereTheyFit() throws {
        for size in [DynamicTypeSize.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge] {
            func width(_ text: String, _ role: TextRole) -> CGFloat {
                self.size(of: Text(text).textRole(role).fixedSize(), width: 1000, size: size).width
            }
            // Both widths follow the `callout` curve, as the `figure` and `body` roles do.
            let scale = TextRole.body.scaledSize(for: size) / TextRole.body.size
            let column = CivicProfileComparisonSummary.columnWidth * scale
            for position in [0.0, 1] {
                let score = ThemeBarsCopy.figure(CivicProfileThemeScore(position: position))
                XCTAssertLessThanOrEqual(width(score, .figure), column, "\(score) at \(size)")
            }
            XCTAssertLessThanOrEqual(width("Member", .label), column, "the column head at \(size)")
            for word in Self.themes.flatMap({ $0.title.split(separator: " ").map(String.init) }) {
                XCTAssertLessThanOrEqual(width(word, .body), CivicProfileComparisonSummary.minimumThemeWidth * scale, "\(word) at \(size)")
            }
        }

        // A member at one end of every theme and you at the other, so each row has its longest scores.
        let atZero = CivicProfileResponse(axes: Self.axes(Array(repeating: 0, count: 6)), votesUsed: 30, totalVotesWithProfile: 30, minVotesRequired: 25, isReady: true)
        let atOne = CivicProfileResponse(axes: Self.axes(Array(repeating: 1, count: 6)), votesUsed: 30, totalVotesWithProfile: 30, minVotesRequired: 25, isReady: true)
        let table = CivicProfileComparisonSummary(memberProfile: atZero, userProfile: atOne)
        let page: CGFloat = 2 * BillboardStyle.Space.xl
        let cases: [(phone: CGFloat, size: DynamicTypeSize, hasColumns: Bool)] = [
            (390, .large, true), (375, .large, true), (320, .large, true), (430, .xxxLarge, true), (375, .xxxLarge, false), (320, .xxxLarge, false),
            (375, .accessibility5, false), (320, .accessibility5, false)
        ]
        for item in cases {
            let column = item.phone - page
            let context = "\(Int(item.phone)) pt, \(item.size)"
            let host = AccessibilityTreeText.Host(
                table.environment(\.dynamicTypeSize, item.size),
                size: CGSize(width: column, height: 4000)
            )
            defer { host.close() }
            for (theme, content) in zip(Self.themes, table.rows) {
                let row = try XCTUnwrap(host.frame(of: content.spokenText), "\(context): \(host.text())")
                XCTAssertLessThanOrEqual(row.width, column + 0.5, "\(context), \(theme.title): no wider than the page")
                var stacked = height(of: Text(theme.title).textRole(.body), width: column, size: item.size)
                stacked += height(of: Text("\(theme.left) / \(theme.right)").textRole(.caption), width: column, size: item.size)
                for entry in content.entries {
                    stacked += lineHeight(of: entry, width: column, size: item.size)
                }
                if item.hasColumns {
                    XCTAssertLessThan(row.height, stacked, "\(context), \(theme.title): in columns")
                } else {
                    XCTAssertGreaterThanOrEqual(row.height, stacked - 1, "\(context), \(theme.title): under the theme")
                }
            }
            let variant = Variant(scheme: .light, size: item.size)
            let page = table.padding(BillboardStyle.Space.xl).background(BillboardColors.document)
            attach(try render(page, variant: variant, width: item.phone), name: "theme-scores-table-\(Int(item.phone))-\(variant.name)")
        }
    }

    // MARK: - Geometry

    /// A mark at a place between the words, 0 at the left one and 1 at the right one.
    private func mark(_ position: Double, _ style: ThemeChartDataset.Style = .solid) -> ThemeBarTrack.Mark {
        ThemeBarTrack.Mark(score: CivicProfileThemeScore(position: position), style: style)
    }

    /// The bars as drawn: one profile's 12 pt bar centred on the track, two profiles' 7 pt bars either side of it.
    /// A profile without a score draws no bar, and so does a score of 0; a theme where no profile has a score has a dashed
    /// track.
    func testWhereTheBarsAreDrawn() throws {
        let size = CGSize(width: Self.trackWidth, height: ThemeBarTrack.height(profileCount: 1))
        XCTAssertEqual(size.height, 20, "a 12 pt bar and the middle tick's 4 pt above and below")

        let bar = try XCTUnwrap(ThemeBarTrack.barRects(for: [mark(0.75)], in: size).first ?? nil)
        XCTAssertEqual(bar.minX, 101, accuracy: 0.000_1, "from the middle")
        XCTAssertEqual(bar.maxX, 151, accuracy: 0.000_1, "5/10 is half of the right half")
        XCTAssertEqual(bar.height, ThemeBarTrack.barHeight)
        XCTAssertEqual(bar.midY, size.height / 2, accuracy: 0.000_1, "centred on the track")

        let left = try XCTUnwrap(ThemeBarTrack.barRects(for: [mark(0.25)], in: size).first ?? nil)
        XCTAssertEqual(left.minX, 51, accuracy: 0.000_1, "5/10 toward the left word is a bar to the left, as long")
        XCTAssertEqual(left.maxX, 101, accuracy: 0.000_1)

        for (position, minX, maxX) in [(0, 1, 101), (1, 101, 201)] as [(Double, CGFloat, CGFloat)] {
            let whole = try XCTUnwrap(ThemeBarTrack.barRects(for: [mark(position)], in: size).first ?? nil)
            XCTAssertEqual(whole.minX, minX, accuracy: 0.000_1, "10/10 fills its half")
            XCTAssertEqual(whole.maxX, maxX, accuracy: 0.000_1, "10/10 fills its half")
        }

        for position in [0.476, 0.5, 0.524] {
            XCTAssertEqual(ThemeBarTrack.barRects(for: [mark(position)], in: size), [nil], "\(position) is a 0: no bar")
            XCTAssertFalse(ThemeBarTrack(marks: [mark(position)]).isEmpty, "0 is a score: a solid track")
        }
        XCTAssertEqual(ThemeBarTrack.barRects(for: [nil], in: size), [nil], "no bar without a score")
        XCTAssertTrue(ThemeBarTrack(marks: [nil]).isEmpty, "a dashed track without a score")
        XCTAssertTrue(ThemeBarTrack(marks: [nil, nil]).isEmpty)

        let compareSize = CGSize(width: Self.trackWidth, height: ThemeBarTrack.height(profileCount: 2))
        XCTAssertEqual(compareSize.height, 25, "two 7 pt bars, the 3 pt gap and the overhang")
        let compare = ThemeBarTrack.barRects(for: [mark(0.75), mark(0.45, .dashed)], in: compareSize)
        let memberBar = try XCTUnwrap(compare[0])
        let yourBar = try XCTUnwrap(compare[1])
        XCTAssertEqual(memberBar.height, ThemeBarTrack.thinBarHeight)
        XCTAssertEqual(yourBar.height, ThemeBarTrack.thinBarHeight)
        XCTAssertEqual(memberBar.maxY + ThemeBarTrack.barGap, yourBar.minY, accuracy: 0.000_1, "the first above the track, the second under it")
        XCTAssertEqual(memberBar.width, 50, accuracy: 0.000_1, "5/10, as long as in the chart of one")
        XCTAssertEqual(yourBar.maxX, 101, accuracy: 0.000_1)
        XCTAssertEqual(yourBar.width, 10, accuracy: 0.000_1, "1/10")

        let oneMissing = ThemeBarTrack.barRects(for: [mark(0.75), nil], in: compareSize)
        XCTAssertNotNil(oneMissing[0])
        XCTAssertNil(oneMissing[1], "no bar for the profile without a score")
        XCTAssertFalse(ThemeBarTrack(marks: [mark(0.75), nil]).isEmpty)
        let oneAtCenter = ThemeBarTrack.barRects(for: [mark(0.5), mark(0.75, .dashed)], in: compareSize)
        XCTAssertNil(oneAtCenter[0], "no bar at the center")
        XCTAssertEqual(oneAtCenter[1]?.minY, yourBar.minY, "yours stays under the track")
    }

    /// On a narrow track a bar is still exactly its tenths, never widened, and a 1/10 shows past the middle tick on the
    /// narrowest chart a phone draws. A drawing with no room between its ends has no bars.
    func testTheBarsOnANarrowTrack() throws {
        for width in [42, 100, 240] as [CGFloat] {
            let size = CGSize(width: width, height: 20)
            let half = width / 2 - ThemeBarTrack.endInset
            for distance in 1...10 {
                for side in [-1.0, 1.0] {
                    let bar = try XCTUnwrap(ThemeBarTrack.barRects(for: [mark(0.5 + side * Double(distance) / 20)], in: size).first ?? nil)
                    XCTAssertEqual(bar.width, half * CGFloat(distance) / 10, accuracy: 0.000_1, "\(distance)/10 on \(width) pt")
                    XCTAssertEqual(side > 0 ? bar.minX : bar.maxX, width / 2, accuracy: 0.000_1, "from the middle")
                    XCTAssertGreaterThanOrEqual(bar.minX, ThemeBarTrack.endInset - 0.000_1)
                    XCTAssertLessThanOrEqual(bar.maxX, width - ThemeBarTrack.endInset + 0.000_1)
                }
            }
        }
        // A 320 pt phone less the member page's gutters.
        let narrowest = CGSize(width: 320 - 2 * BillboardStyle.Space.xl, height: 20)
        let one = try XCTUnwrap(ThemeBarTrack.barRects(for: [mark(0.55, .dashed)], in: narrowest).first ?? nil)
        XCTAssertGreaterThan(one.width, 2 * (ThemeBarTrack.middleTickWidth / 2 + ThemeBarTrack.dashedLineWidth), "1/10 shows past the tick")
        for width in [0, 1, 2] as [CGFloat] {
            XCTAssertEqual(ThemeBarTrack.barRects(for: [mark(1), mark(0, .dashed)], in: CGSize(width: width, height: 25)), [nil, nil], "\(width) pt")
        }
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

        let score = { CivicProfileThemeScore(position: $0) }
        XCTAssertEqual(ThemeBarsCopy.scoreText(subjectLabel: "You", score: score(0.35)), "You: \u{2190}\u{00A0}3/10")
        XCTAssertEqual(ThemeBarsCopy.scoreText(subjectLabel: "Member", score: score(1)), "Member: 10/10\u{00A0}\u{2192}")
        XCTAssertEqual(ThemeBarsCopy.scoreText(subjectLabel: "You", score: score(0.5)), "You: 0/10")
        XCTAssertEqual(ThemeBarsCopy.spokenScore(.individualVsCommunity, subjectLabel: "You", score: score(0.35)), "You: 3/10, toward Shared.")
        XCTAssertEqual(ThemeBarsCopy.spokenScore(.individualVsCommunity, subjectLabel: "You", score: score(0.5)), "You: 0/10, center.")
        XCTAssertEqual(ThemeBarsCopy.spokenScore(.individualVsCommunity, subjectLabel: "You", score: nil), "You: not enough data.")
        // No plus or minus on either side, the direction in words only for VoiceOver, and the arrow never read out.
        for position in [0, 0.3, 0.5, 0.7, 1] {
            let shown = ThemeBarsCopy.scoreText(subjectLabel: "You", score: score(position))
            XCTAssertNil(shown.rangeOfCharacter(from: CharacterSet(charactersIn: "+-\u{2212}\u{2013}")), shown)
            XCTAssertFalse(shown.contains("toward"), shown)
            for axis in CivicProfileAxis.allCases {
                let spoken = ThemeBarsCopy.spokenScore(axis, subjectLabel: "You", score: score(position))
                XCTAssertNil(spoken.rangeOfCharacter(from: CharacterSet(charactersIn: "+-\u{2212}\u{2013}\u{2190}\u{2192}")), spoken)
                XCTAssertFalse(spoken.contains("arrow"), spoken)
            }
        }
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

    // MARK: - VoiceOver (the approved sample's voiceover.txt, with the titles and sides of 2026-12-21, the words of
    // 2026-12-22 and the scores of 2026-12-24)

    /// "Profile: Your Civic Profile" in the approved sample.
    private static let spokenProfile = [
        "Your Civic Profile",
        "About the civic profile chart",
        "Based on 47 votes",
        "Responsibility: Shared to Individual. You: 3/10, toward Shared. 31 votes.",
        "Who decides: Federal to State or local. You: 3/10, toward State or local. 18 votes.",
        "Business rules: More rules to Fewer rules. You: 4/10, toward More rules. 26 votes.",
        "Institutions: Change to Keep as is. You: 1/10, toward Change. 22 votes.",
        "Foreign policy: Less involved to More involved. You: 1/10, toward Less involved. 11 votes.",
        "Personal data: Keep it private to Share it for safety. You: 6/10, toward Keep it private. 9 votes.",
        "Theme scores come from AI ratings of each bill."
    ]

    /// "Member page: Compare to you" in the approved sample.
    private static let spokenCompare = [
        "Civic Profile",
        "About the civic profile chart",
        "Based on 33 votes, 3 sponsored and 4 cosponsored bills",
        "Responsibility: Shared to Individual. Jordan Ellis: 4/10, toward Shared. You: 3/10, toward Shared.",
        "Who decides: Federal to State or local. Jordan Ellis: 2/10, toward State or local. You: 3/10, toward State or local.",
        "Business rules: More rules to Fewer rules. Jordan Ellis: 2/10, toward More rules. You: 4/10, toward More rules.",
        "Institutions: Change to Keep as is. Jordan Ellis: 1/10, toward Change. You: 1/10, toward Change.",
        "Foreign policy: Less involved to More involved. Jordan Ellis: 3/10, toward Less involved. You: 1/10, toward Less involved.",
        "Personal data: Keep it private to Share it for safety. Jordan Ellis: 6/10, toward Share it for safety. You: 6/10, toward Keep it private.",
        "Jordan Ellis, solid bar",
        "You, dashed bar",
        "Your chart is based on 47 bill votes.",
        "Scores by theme",
        "Responsibility: Shared to Individual. Member: 4/10, toward Shared. You: 3/10, toward Shared.",
        "Who decides: Federal to State or local. Member: 2/10, toward State or local. You: 3/10, toward State or local.",
        "Business rules: More rules to Fewer rules. Member: 2/10, toward More rules. You: 4/10, toward More rules.",
        "Institutions: Change to Keep as is. Member: 1/10, toward Change. You: 1/10, toward Change.",
        "Foreign policy: Less involved to More involved. Member: 3/10, toward Less involved. You: 1/10, toward Less involved.",
        "Personal data: Keep it private to Share it for safety. Member: 6/10, toward Share it for safety. You: 6/10, toward Keep it private.",
        "Theme scores come from AI ratings of each bill.",
        "Details",
        "Member only"
    ]

    /// "Profile: a theme with very few votes" in the approved sample.
    private static let spokenFewVotes = [
        "Your Civic Profile",
        "About the civic profile chart",
        "Based on 29 votes",
        "Responsibility: Shared to Individual. You: 2/10, toward Shared. 19 votes.",
        "Who decides: Federal to State or local. You: 0/10, center. 14 votes.",
        "Business rules: More rules to Fewer rules. You: 2/10, toward More rules. 17 votes.",
        "Institutions: Change to Keep as is. You: 2/10, toward Keep as is. 12 votes.",
        "Foreign policy: Less involved to More involved. You: 8/10, toward More involved. 8 votes.",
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
        XCTAssertEqual(ThemeBarsView(profile: Self.you).rows.map(\.figures.lines), Self.unbroken([
            ["You: ← 3/10 · 31 votes"],
            ["You: 3/10 → · 18 votes"],
            ["You: ← 4/10 · 26 votes"],
            ["You: ← 1/10 · 22 votes"],
            ["You: ← 1/10 · 11 votes"],
            ["You: ← 6/10 · 9 votes"]
        ]))
        XCTAssertEqual(ThemeBarsView(profile: Self.you).rows.first?.figures, .score(Self.unbroken("You: ← 3/10"), count: "31 votes"))

        let few = ThemeBarsView(profile: Self.youFewVotes).rows
        XCTAssertEqual(few.map(\.figures.lines), Self.unbroken([
            ["You: ← 2/10 · 19 votes"],
            ["You: 0/10 · 14 votes"],
            ["You: ← 2/10 · 17 votes"],
            ["You: 2/10 → · 12 votes"],
            ["You: 8/10 → · 8 votes"],
            ["Not enough data · 3 of 8 votes"]
        ]))
        XCTAssertEqual(few.last?.marks, [nil], "no bar without a score")

        let member = ThemeBarsView(profile: Self.member, scoreSubjectLabel: "Member").rows
        XCTAssertEqual(member.map(\.figures.lines), Self.unbroken([
            ["Member: ← 4/10 · 24 votes and bills"],
            ["Member: 2/10 → · 15 votes and bills"],
            ["Member: ← 2/10 · 21 votes and bills"],
            ["Member: ← 1/10 · 17 votes and bills"],
            ["Member: ← 3/10 · 9 votes and bills"],
            ["Member: 6/10 → · 12 votes and bills"]
        ]))
        XCTAssertEqual(member.first?.spokenText, "Responsibility: Shared to Individual. Member: 4/10, toward Shared. 24 votes and bills.")
    }

    /// From a server without the counts the rows show no count line and VoiceOver reads no count, and a theme
    /// without a score says only "Not enough data"; the scores are unchanged.
    func testWithoutCountsTheCountLineIsHidden() {
        let rows = ThemeBarsView(profile: Self.youWithoutCounts).rows
        XCTAssertEqual(rows.map(\.figures.lines), Self.unbroken([
            ["You: ← 3/10"],
            ["You: 3/10 →"],
            ["You: ← 4/10"],
            ["You: ← 1/10"],
            ["You: ← 1/10"],
            ["Not enough data"]
        ]))
        XCTAssertEqual(rows.first?.figures, .score(Self.unbroken("You: ← 3/10"), count: nil), "no count line")

        let host = AccessibilityTreeText.Host(ThemeBarsView(profile: Self.youWithoutCounts).padding(16), size: CGSize(width: 390, height: 1400))
        let spoken = host.elements().map(\.label).filter { !$0.isEmpty }
        let strings = host.strings()
        host.close()
        XCTAssertEqual(spoken, [
            "Responsibility: Shared to Individual. You: 3/10, toward Shared.",
            "Who decides: Federal to State or local. You: 3/10, toward State or local.",
            "Business rules: More rules to Fewer rules. You: 4/10, toward More rules.",
            "Institutions: Change to Keep as is. You: 1/10, toward Change.",
            "Foreign policy: Less involved to More involved. You: 1/10, toward Less involved.",
            "Personal data: Keep it private to Share it for safety. Not enough data."
        ])
        XCTAssertFalse(strings.contains { $0.contains("vote") }, "\(strings)")
    }

    /// In Compare to you, a theme where only one profile has a score says which one has none, in the row's words
    /// and to VoiceOver, so its missing bar is not read as a 0; a theme where neither has one says Not enough
    /// data; and a theme where both have one shows no words, the scores being in the table.
    func testCompareSaysWhichProfileHasNoScore() throws {
        let datasets = CongressMemberCivicProfileCard.comparisonDatasets(member: Self.member, user: Self.youWithoutCounts, memberName: Self.memberName)
        XCTAssertEqual(
            ThemeBarsCopy.spokenCompare(.privacyVsSecurity, datasets: datasets),
            "Personal data: Keep it private to Share it for safety. Jordan Ellis: 6/10, toward Share it for safety. You: not enough data."
        )
        let rows = ThemeBarsView(datasets: datasets).rows
        XCTAssertEqual(rows.map(\.figures.lines), [[], [], [], [], [], ["You: Not enough data"]])
        XCTAssertEqual(rows.last?.marks, [mark(0.82), nil], "only the member's bar")
        let text = AccessibilityTreeText.text(of: ThemeBarsView(datasets: datasets).padding(16), size: CGSize(width: 390, height: 1400))
        XCTAssertTrue(text.contains("Personal data: Keep it private to Share it for safety. Jordan Ellis: 6/10, toward Share it for safety. You: not enough data."), text)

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

    /// An arrow never leaves its number. In a column with room for "Member: 10/10" and no more, a label breaks after
    /// "Member:", with the score and its arrow whole on the next line; written with plain spaces the same labels break at
    /// the arrow. A score with its arrow fits on one line of a 320 pt phone up to AX5.
    func testAnArrowStaysOnItsNumbersLine() throws {
        func lines(_ text: String, width: CGFloat, size: DynamicTypeSize) throws -> [UInt8] {
            let label = ThemeSemiboldCaption(text: text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BillboardColors.document)
            return try rgbaBytes(of: try render(label, variant: Variant(scheme: .light, size: size), width: width))
        }
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            let column = self.size(of: ThemeSemiboldCaption(text: "Member: 10/10").fixedSize(), width: 2000, size: size).width.rounded(.up) + 1
            for (position, whole, broken) in [(0.0, "Member:\n← 10/10", "Member: ←\n10/10"), (1.0, "Member:\n10/10 →", "Member: 10/10\n→")] {
                let score = CivicProfileThemeScore(position: position)
                let label = ThemeBarsCopy.scoreText(subjectLabel: "Member", score: score)
                XCTAssertEqual(try lines(label, width: column, size: size), try lines(Self.unbroken(whole), width: column, size: size), "\(label) at \(size)")
                let plain = label.replacingOccurrences(of: "\u{00A0}", with: " ")
                XCTAssertEqual(try lines(plain, width: column, size: size), try lines(broken, width: column, size: size), "\(plain) at \(size): with plain spaces")
                let alone = self.size(of: ThemeSemiboldCaption(text: ThemeBarsCopy.figure(score)).fixedSize(), width: 2000, size: size)
                XCTAssertLessThanOrEqual(alone.width, 320 - 2 * BillboardStyle.Space.xl, "\(label) at \(size): the score on one line")
            }
        }
    }

    /// The arrows are characters that no layout turns round (Unicode's Bidi_Mirrored is false for both), so they always
    /// point the way the bar goes.
    func testTheArrowsAreNeverMirrored() throws {
        for (position, arrow) in [(0.35, "\u{2190}"), (0.65, "\u{2192}")] {
            let arrows = ThemeBarsCopy.figure(CivicProfileThemeScore(position: position)).unicodeScalars.filter { !"0123456789/\u{00A0}".unicodeScalars.contains($0) }
            XCTAssertEqual(arrows.map(String.init), [arrow])
            XCTAssertFalse(try XCTUnwrap(arrows.first).properties.isBidiMirrored, arrow)
        }
    }

    /// One profile (yours, and a member's with its votes and bills), one theme short of votes, and Compare to you
    /// with its legend and its scores table, light and dark, at the default size, AX3 and AX5 (on a 375 pt phone).
    func testTheBarsRenderInEveryVariant() throws {
        let compare = CongressMemberCivicProfileCard.comparisonDatasets(member: Self.member, user: Self.youFewVotes, memberName: Self.memberName)
        let samples: [(name: String, view: AnyView)] = [
            ("you", AnyView(ThemeBarsView(profile: Self.you, scoreSubjectLabel: "You"))),
            ("member", AnyView(ThemeBarsView(profile: Self.member, scoreSubjectLabel: "Member"))),
            ("few-votes", AnyView(ThemeBarsView(profile: Self.youFewVotes, scoreSubjectLabel: "You"))),
            ("compare", AnyView(VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
                ThemeBarsView(datasets: compare)
                ThemeBarsLegend(datasets: compare)
                CivicProfileComparisonSummary(memberProfile: Self.member, userProfile: Self.youFewVotes)
            })),
            ("details", AnyView(CivicProfileSignalDetails(profile: Self.lockedMember)))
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

    private func render<Content: View>(_ view: Content, variant: Variant, width: CGFloat? = nil) throws -> CGImage {
        let width = width ?? variant.width
        let renderer = ImageRenderer(
            content: view
                .frame(width: width)
                .environment(\.colorScheme, variant.scheme)
                .environment(\.dynamicTypeSize, variant.size)
        )
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        return try XCTUnwrap(renderer.cgImage, "render failed for \(variant.name)")
    }

    /// The height of a view at a width and a text size, laid out as on a page.
    private func height<Content: View>(of view: Content, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        self.size(of: view, width: width, size: size).height
    }

    /// The size of a view at a width and a text size, laid out as on a page.
    private func size<Content: View>(of view: Content, width: CGFloat, size: DynamicTypeSize) -> CGSize {
        let controller = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        controller.safeAreaRegions = []
        return controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    /// The height of a profile's line under a theme in the scores table.
    private func lineHeight(of entry: CivicProfileScoresRowContent.Entry, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        entry.score == nil
            ? height(of: Text(entry.line).textRole(.caption), width: width, size: size)
            : height(of: ThemeSemiboldCaption(text: entry.line), width: width, size: size)
    }

    /// The part, in points, where two pictures of one size differ; nil when they are the same.
    private func changedArea(_ one: CGImage, _ other: CGImage) throws -> CGRect? {
        XCTAssertEqual([one.width, one.height], [other.width, other.height], "pictures of one size")
        let first = try rgbaBytes(of: one)
        let second = try rgbaBytes(of: other)
        guard first.count == second.count else { return nil }
        let pixels = first.indices.filter { first[$0] != second[$0] }.map { $0 / 4 }
        guard let top = pixels.first, let bottom = pixels.last else { return nil }
        let columns = pixels.map { $0 % one.width }
        guard let left = columns.min(), let right = columns.max() else { return nil }
        let rows = (top / one.width)...(bottom / one.width)
        return CGRect(x: left, y: rows.lowerBound, width: right + 1 - left, height: rows.count)
            .applying(CGAffineTransform(scaleX: 0.5, y: 0.5))
    }

    /// Checks that the ink in one place of a picture starts and ends, side to side, where a view's own ink does when it is
    /// drawn as wide as that place.
    private func assertInk<Content: View>(
        of image: CGImage, in place: CGRect, isThatOf view: Content, variant: Variant, _ message: String, line: UInt = #line
    ) throws {
        let alone = try render(view.background(BillboardColors.document), variant: variant, width: place.width)
        // A point more above and below, so that the corner the ground is read from is blank.
        let pixels = place.insetBy(dx: 0, dy: -1).applying(CGAffineTransform(scaleX: 2, y: 2))
        let part = try XCTUnwrap(image.cropping(to: pixels), message, line: line)
        let drawn = try XCTUnwrap(try inkEdges(of: part, rows: 0..<part.height), message, line: line)
        let expected = try XCTUnwrap(try inkEdges(of: alone, rows: 0..<alone.height), message, line: line)
        // Pixels at 2x: within 1 pt at both ends.
        XCTAssertEqual(Double(drawn.left), Double(expected.left), accuracy: 2, "\(message): where it starts", line: line)
        XCTAssertEqual(Double(drawn.right), Double(expected.right), accuracy: 2, "\(message): where it ends", line: line)
    }

    /// The colour in a picture that stands out most from its ground.
    private func strongestInk(of image: CGImage, against ground: BillboardColorToken.RGBA) throws -> BillboardColorToken.RGBA {
        let bytes = try rgbaBytes(of: image)
        let colours = stride(from: 0, to: bytes.count, by: 4).map { start in
            BillboardColorToken.RGBA(red: Double(bytes[start]) / 255, green: Double(bytes[start + 1]) / 255, blue: Double(bytes[start + 2]) / 255)
        }
        func contrast(_ colour: BillboardColorToken.RGBA) -> Double {
            abs(colour.red - ground.red) + abs(colour.green - ground.green) + abs(colour.blue - ground.blue)
        }
        return try XCTUnwrap(colours.max { contrast($0) < contrast($1) })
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
