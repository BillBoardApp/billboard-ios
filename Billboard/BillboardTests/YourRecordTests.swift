import CoreGraphics
import Darwin
import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// Your record on Profile, counted in weeks (UX-41 concept 3, approved 2026-11-23): the score's week fields and how
/// they decode, the weeks strip, the section's states (never a false 0 or "Citizen", UX-39 N11), and the frozen
/// streak copy. Renders are attached to the result bundle for review, in light and dark at the default size and AX5.
/// No network, no credentials, no baselines.
@MainActor
final class YourRecordTests: XCTestCase {
    // MARK: - Fixtures

    /// billboard-backend contracts/fixtures/openapi/CivicScore.valid.json (main a0a9384), as sent by GET /civic-score.
    private static let contractSample = #"""
        {
          "civicScore": 1475,
          "totalVotes": 103,
          "currentStreak": 3,
          "longestStreak": 7,
          "lastVotedAt": "2026-10-31T01:12:40.512Z",
          "recentVoteDays": [
            {"date": "2026-10-01", "count": 0}, {"date": "2026-10-02", "count": 0}, {"date": "2026-10-03", "count": 0},
            {"date": "2026-10-04", "count": 0}, {"date": "2026-10-05", "count": 0}, {"date": "2026-10-06", "count": 0},
            {"date": "2026-10-07", "count": 0}, {"date": "2026-10-08", "count": 0}, {"date": "2026-10-09", "count": 0},
            {"date": "2026-10-10", "count": 0}, {"date": "2026-10-11", "count": 0}, {"date": "2026-10-12", "count": 0},
            {"date": "2026-10-13", "count": 0}, {"date": "2026-10-14", "count": 0}, {"date": "2026-10-15", "count": 0},
            {"date": "2026-10-16", "count": 0}, {"date": "2026-10-17", "count": 0}, {"date": "2026-10-18", "count": 0},
            {"date": "2026-10-19", "count": 0}, {"date": "2026-10-20", "count": 0}, {"date": "2026-10-21", "count": 0},
            {"date": "2026-10-22", "count": 0}, {"date": "2026-10-23", "count": 0}, {"date": "2026-10-24", "count": 0},
            {"date": "2026-10-25", "count": 0}, {"date": "2026-10-26", "count": 0}, {"date": "2026-10-27", "count": 0},
            {"date": "2026-10-28", "count": 1}, {"date": "2026-10-29", "count": 2}, {"date": "2026-10-30", "count": 1}
          ],
          "voteScore": 1040,
          "streakBonus": 35,
          "honorBonus": 400,
          "coverageAreaCount": 4,
          "rank": {"id": "delegate", "title": "Stalwart", "minScore": 1000, "approxVotesRequired": 100},
          "nextRank": {"id": "steward", "title": "Steward", "minScore": 4000, "approxVotesRequired": 400},
          "scoreToNextRank": 2525,
          "honors": [
            {"id": "first-voice", "title": "First Voice", "description": "Cast your first vote.", "bonusScore": 25, "category": "participation"},
            {"id": "steady", "title": "Steady", "description": "Reach a 3-day voting streak.", "bonusScore": 25, "category": "consistency"},
            {"id": "on-record", "title": "On Record", "description": "Reach 25 lifetime votes.", "bonusScore": 50, "category": "participation"},
            {"id": "steady-hand", "title": "Steady Hand", "description": "Reach a 7-day voting streak.", "bonusScore": 50, "category": "consistency"},
            {"id": "broad-view", "title": "Broad View", "description": "Vote across 3 issue areas.", "bonusScore": 50, "category": "breadth"},
            {"id": "civic-compass", "title": "Civic Compass", "description": "Unlock your Civic Profile.", "bonusScore": 100, "category": "unlock"},
            {"id": "public-record", "title": "Public Record", "description": "Reach 100 lifetime votes.", "bonusScore": 100, "category": "participation"}
          ],
          "recentVoteWeeks": [
            {"weekStart": "2026-09-06", "count": 12}, {"weekStart": "2026-09-13", "count": 30},
            {"weekStart": "2026-09-20", "count": 0}, {"weekStart": "2026-09-27", "count": 5},
            {"weekStart": "2026-10-04", "count": 0}, {"weekStart": "2026-10-11", "count": 0},
            {"weekStart": "2026-10-18", "count": 0}, {"weekStart": "2026-10-25", "count": 4}
          ],
          "weeksVotedRecent": 4
        }
        """#

    /// The sample as a JSON object, to take fields out or break them.
    private func sampleObject() throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(Self.contractSample.utf8)) as? [String: Any])
    }

    private func decode(_ object: [String: Any]) throws -> CivicScore {
        try JSONDecoder.usingDefaultKeys().decode(CivicScore.self, from: try JSONSerialization.data(withJSONObject: object))
    }

    private func isolatedDefaults() throws -> UserDefaults {
        let suiteName = "YourRecordTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suiteName) }
        return defaults
    }

    /// Eight Sundays, 2026-10-04 to 2026-11-22, with `counts` oldest first.
    private static func weeks(_ counts: [Int]) -> [VoteWeek] {
        let sundays = ["2026-10-04", "2026-10-11", "2026-10-18", "2026-10-25", "2026-11-01", "2026-11-08", "2026-11-15", "2026-11-22"]
        return zip(sundays, counts).map { VoteWeek(weekStart: $0.0, count: $0.1) }
    }

    private func score(weeks: [VoteWeek]?, weeksVotedRecent: Int? = nil, rank: String = "Steward", streakBonus: Int = 30) -> CivicScore {
        CivicScore(
            civicScore: 340,
            totalVotes: 52,
            currentStreak: 4,
            longestStreak: 9,
            lastVotedAt: nil,
            recentVoteDays: nil,
            voteScore: 260,
            streakBonus: streakBonus,
            honorBonus: 50,
            coverageAreaCount: 4,
            rank: CivicRank(id: rank.lowercased(), title: rank, minScore: 250, approxVotesRequired: 40),
            nextRank: CivicRank(id: "advocate", title: "Advocate", minScore: 500, approxVotesRequired: 80),
            scoreToNextRank: 160,
            honors: [],
            recentVoteWeeks: weeks,
            weeksVotedRecent: weeksVotedRecent
        )
    }

    /// Six of the eight weeks with a vote, this week among them.
    private var sixOfEight: CivicScore {
        score(weeks: Self.weeks([3, 0, 1, 4, 0, 2, 5, 1]), weeksVotedRecent: 6)
    }

    // MARK: - Decoding (tolerant: a week field never fails the score)

    func testTheContractSampleDecodesWithItsWeeks() throws {
        let decoded = try JSONDecoder.usingDefaultKeys().decode(CivicScore.self, from: Data(Self.contractSample.utf8))
        XCTAssertEqual(decoded.civicScore, 1475)
        XCTAssertEqual(decoded.totalVotes, 103)
        XCTAssertEqual(decoded.streakBonus, 35)
        XCTAssertEqual(decoded.rank.title, "Stalwart")
        XCTAssertEqual(decoded.recentVoteWeeks?.map(\.weekStart), [
            "2026-09-06", "2026-09-13", "2026-09-20", "2026-09-27", "2026-10-04", "2026-10-11", "2026-10-18", "2026-10-25"
        ])
        XCTAssertEqual(decoded.recentVoteWeeks?.map(\.count), [12, 30, 0, 5, 0, 0, 0, 4])
        XCTAssertEqual(decoded.weeksVotedRecent, 4)
        XCTAssertEqual(decoded.weeksVoted, 4)

        let summary = try XCTUnwrap(WeeksVotedSummary(score: decoded))
        XCTAssertEqual(summary.marks.map(\.voted), [true, true, false, true, false, false, false, true])
        XCTAssertEqual(summary.thisWeek?.weekStart, "2026-10-25", "this week is the last entry")
        XCTAssertEqual(summary.countText, "4 of the last 8")
        XCTAssertEqual(summary.spokenSummary, "Voted in 4 of the last 8 weeks.")
    }

    func testTheSampleWithoutTheWeeksDecodesWithNone() throws {
        var object = try sampleObject()
        object["recentVoteWeeks"] = nil
        object["weeksVotedRecent"] = nil
        let decoded = try decode(object)
        XCTAssertEqual(decoded.civicScore, 1475)
        XCTAssertEqual(decoded.honors.count, 7)
        XCTAssertNil(decoded.recentVoteWeeks)
        XCTAssertNil(decoded.weeksVotedRecent)
        XCTAssertNil(decoded.weeksVoted)
        XCTAssertNil(WeeksVotedSummary(score: decoded))
    }

    /// A malformed week field is left out; the score and its other fields still decode.
    func testAMalformedWeekFieldNeverFailsTheScore() throws {
        let broken: [(String, String, Any)] = [
            ("weeks as a string", "recentVoteWeeks", "soon"),
            ("a week without its Sunday", "recentVoteWeeks", [["count": 2]]),
            ("a non-number count", "recentVoteWeeks", [["weekStart": "2026-10-25", "count": "two"]]),
            ("null weeks", "recentVoteWeeks", NSNull()),
            ("a fractional count of weeks", "weeksVotedRecent", 4.5),
            ("weeks voted as a string", "weeksVotedRecent", "four")
        ]
        for (name, key, value) in broken {
            var object = try sampleObject()
            object[key] = value
            let decoded = try decode(object)
            XCTAssertEqual(decoded.civicScore, 1475, name)
            XCTAssertEqual(decoded.totalVotes, 103, name)
            XCTAssertEqual(decoded.rank.title, "Stalwart", name)
            if key == "recentVoteWeeks" {
                XCTAssertNil(decoded.recentVoteWeeks, name)
                XCTAssertEqual(decoded.weeksVotedRecent, 4, "the other week field stays: \(name)")
                XCTAssertNil(WeeksVotedSummary(score: decoded), "no strip without the weeks: \(name)")
            } else {
                XCTAssertNil(decoded.weeksVotedRecent, name)
                XCTAssertEqual(decoded.weeksVoted, 4, "counted from the weeks: \(name)")
                XCTAssertEqual(WeeksVotedSummary(score: decoded)?.countText, "4 of the last 8", name)
            }
        }
        // A required day-era field still fails, as before 1.3.
        var object = try sampleObject()
        object["civicScore"] = nil
        XCTAssertThrowsError(try decode(object))
    }

    /// A score cached by 1.2 (no week fields) still restores, as the user's real score, and a score cached by 1.3
    /// keeps its weeks across a launch.
    func testACachedScoreFromBeforeTheWeeksStillDecodes() async throws {
        let defaults = try isolatedDefaults()
        var object = try sampleObject()
        object["recentVoteWeeks"] = nil
        object["weeksVotedRecent"] = nil
        defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: ScopedStorageKey.make(base: "billboard.civicScore.latest.v2", scope: "user-1"))

        let restored = CivicScoreStore(scope: "user-1", userDefaults: defaults, service: FakeCivicService())
        XCTAssertEqual(restored.phase, .loaded)
        XCTAssertEqual(restored.score.totalVotes, 103)
        XCTAssertNil(restored.score.recentVoteWeeks)

        let service = FakeCivicService()
        service.scoreResult = .success(try JSONDecoder.usingDefaultKeys().decode(CivicScore.self, from: Data(Self.contractSample.utf8)))
        await CivicScoreStore(scope: "user-1", userDefaults: defaults, service: service).refresh()
        let relaunched = CivicScoreStore(scope: "user-1", userDefaults: defaults, service: FakeCivicService())
        XCTAssertEqual(relaunched.phase, .loaded)
        XCTAssertEqual(relaunched.score.recentVoteWeeks?.count, 8)
        XCTAssertEqual(relaunched.score.weeksVotedRecent, 4)
    }

    // MARK: - Weeks voted

    func testWeeksVotedFallsBackToCountingTheWeeks() throws {
        let weeks = Self.weeks([0, 1, 0, 0, 9, 0, 0, 0])
        XCTAssertEqual(score(weeks: weeks).weeksVoted, 2, "counted: a week with any vote counts once")
        XCTAssertEqual(score(weeks: weeks, weeksVotedRecent: 3).weeksVoted, 3, "the server's count first")
        XCTAssertNil(score(weeks: nil).weeksVoted)
        XCTAssertEqual(try XCTUnwrap(WeeksVotedSummary(score: score(weeks: weeks))).countText, "2 of the last 8")
        // A count outside 0 to 8 stays inside the strip.
        XCTAssertEqual(try XCTUnwrap(WeeksVotedSummary(score: score(weeks: weeks, weeksVotedRecent: 12))).weeksVoted, 8)
        XCTAssertEqual(try XCTUnwrap(WeeksVotedSummary(score: score(weeks: weeks, weeksVotedRecent: -1))).weeksVoted, 0)
    }

    /// The strip's marks follow the counts, oldest first; any vote fills a week (one vote and nine alike); the last
    /// entry is "This week". The contract sends exactly 8 weeks: 7 or 9 is read as malformed and shows no strip.
    func testTheStripMarksEachWeekByItsCountWithThisWeekLast() throws {
        let summary = try XCTUnwrap(WeeksVotedSummary(score: score(weeks: Self.weeks([0, 1, 0, 0, 9, 0, 0, 2]))))
        XCTAssertEqual(summary.marks.map(\.voted), [false, true, false, false, true, false, false, true])
        XCTAssertEqual(summary.marks.first?.weekStart, "2026-10-04")
        XCTAssertEqual(summary.thisWeek?.weekStart, "2026-11-22")
        XCTAssertEqual(WeeksVotedSummary.spanLabel, "Last 8 weeks")
        XCTAssertEqual(WeeksVotedSummary.thisWeekLabel, "This week")

        let seven = Array(Self.weeks([1, 1, 1, 1, 1, 1, 1, 1]).prefix(7))
        XCTAssertNil(WeeksVotedSummary(score: score(weeks: seven)))
        XCTAssertNil(WeeksVotedSummary(score: score(weeks: Self.weeks([1, 1, 1, 1, 1, 1, 1, 1]) + [VoteWeek(weekStart: "2026-11-29", count: 1)])))
        XCTAssertNil(WeeksVotedSummary(score: score(weeks: [])))
    }

    /// VoiceOver hears the strip as one sentence, with the same words for one week voted as for several, and for none.
    func testTheStripIsReadAsOneSentenceInTheSingularAndPlural() throws {
        func spoken(_ counts: [Int]) throws -> (String, String) {
            let summary = try XCTUnwrap(WeeksVotedSummary(score: score(weeks: Self.weeks(counts))))
            return (summary.spokenSummary, summary.countText)
        }
        XCTAssertEqual(try spoken([0, 0, 0, 0, 0, 0, 0, 1]).0, "Voted in 1 of the last 8 weeks.")
        XCTAssertEqual(try spoken([0, 0, 0, 0, 0, 0, 0, 1]).1, "1 of the last 8")
        XCTAssertEqual(try spoken([3, 0, 1, 4, 0, 2, 5, 1]).0, "Voted in 6 of the last 8 weeks.")
        XCTAssertEqual(try spoken([3, 0, 1, 4, 0, 2, 5, 1]).1, "6 of the last 8")
        XCTAssertEqual(try spoken([0, 0, 0, 0, 0, 0, 0, 0]).0, "Voted in 0 of the last 8 weeks.")

        let host = AccessibilityTreeText.Host(
            WeeksVotedStrip(summary: try XCTUnwrap(WeeksVotedSummary(score: sixOfEight))).padding(16),
            size: CGSize(width: 390, height: 200)
        )
        defer { host.close() }
        XCTAssertEqual(host.strings(), ["Voted in 6 of the last 8 weeks."], "one element; the labels are for the eye")
        XCTAssertEqual(host.identifier(of: "Voted in 6 of the last 8 weeks."), "record.weeks")
    }

    /// Ink for a week with a vote, `rule2` for one without, on paper, in both appearances.
    func testTheStripInksWeeksWithAVoteAndRulesTheOthers() throws {
        let summary = try XCTUnwrap(WeeksVotedSummary(score: score(weeks: Self.weeks([3, 0, 1, 4, 0, 2, 5, 1]))))
        for variant in [Self.light, Self.dark] {
            let image = try render(WeeksVotedStrip(summary: summary).padding(16).background(BillboardColors.background), variant: variant)
            attach(image, name: "record-strip-\(variant.name)")
            // Marks are (358 - 7 x 6) / 8 = 39.5 pt wide, from x 16, 20 pt tall from y 16.
            func centre(_ index: Int) -> Int { Int(16 + Double(index) * 45.5 + 19.75) }
            let ink = BillboardPalette.primaryText.resolved(dark: variant.isDark)
            let rule = composite(BillboardPalette.rule2.resolved(dark: variant.isDark), over: BillboardPalette.background.resolved(dark: variant.isDark))
            for (index, voted) in summary.marks.map(\.voted).enumerated() {
                assertColor(try pixel(of: image, x: centre(index), y: 26), voted ? ink : rule, "week \(index + 1) \(variant.name)")
            }
            XCTAssertFalse(try contains(image, BillboardPalette.brandTeal.resolved(dark: variant.isDark)), "no teal \(variant.name)")
        }
    }

    // MARK: - The section (Profile, first under the header)

    func testYourRecordRendersInLightDarkAndAX5() throws {
        for variant in Self.renderVariants {
            let image = try render(screen(YourRecordSection(score: sixOfEight, onOpenCivicRank: {})), variant: variant)
            attach(image, name: "record-\(variant.name)")
            XCTAssertFalse(try contains(image, BillboardPalette.brandTeal.resolved(dark: variant.isDark)), "no teal \(variant.name)")
            XCTAssertFalse(try contains(image, BillboardPalette.statusPassed.resolved(dark: variant.isDark)), "no green \(variant.name)")
        }

        var opened = 0
        let host = AccessibilityTreeText.Host(YourRecordSection(score: sixOfEight, onOpenCivicRank: { opened += 1 }).padding(16), size: CGSize(width: 390, height: 600))
        defer { host.close() }
        let labels = host.elements().map(\.label)
        XCTAssertEqual(labels, [
            "Your record",
            "Bills voted: 52",
            "Weeks you voted: 6 of the last 8",
            "Voted in 6 of the last 8 weeks.",
            "Civic Rank, Steward"
        ])
        XCTAssertEqual(host.hint(of: "Civic Rank, Steward"), "Shows your civic rank details")
        XCTAssertTrue(host.traits(of: "Your record")?.contains(.header) == true)
        XCTAssertTrue(host.traits(of: "Civic Rank, Steward")?.contains(.button) == true)
        XCTAssertTrue(host.activate("Civic Rank, Steward"))
        XCTAssertEqual(opened, 1, "the row opens the Civic Rank sheet")
    }

    /// At AX5 on a 375 pt phone the ledger stacks its labels, the strip keeps its marks across the width, and its
    /// two labels stack when they no longer share a line; nothing is cut.
    func testYourRecordFitsAnAX5Phone() throws {
        for scheme in [ColorScheme.light, .dark] {
            let variant = Variant(scheme: scheme, size: .accessibility5)
            let image = try render(screen(YourRecordSection(score: sixOfEight, onOpenCivicRank: {})), variant: variant, width: 375)
            attach(image, name: "record-375-\(variant.name)")
            XCTAssertEqual(image.width, 375)
        }
        let host = AccessibilityTreeText.Host(
            YourRecordSection(score: sixOfEight, onOpenCivicRank: {}).padding(16).environment(\.dynamicTypeSize, .accessibility5),
            size: CGSize(width: 375, height: 1400)
        )
        defer { host.close() }
        let strip = try XCTUnwrap(host.frame(of: "Voted in 6 of the last 8 weeks."))
        XCTAssertLessThanOrEqual(strip.maxX, 375 - 16 + 0.5, "the strip stays inside the gutter")
        let row = try XCTUnwrap(host.frame(of: "Civic Rank, Steward"))
        XCTAssertLessThanOrEqual(row.maxX, 375 - 16 + 0.5)
        XCTAssertGreaterThanOrEqual(row.height, 44, "a 44 pt target")
    }

    /// Without the week fields (a server before #43, or a score cached before 1.3): Bills voted and the Civic Rank row
    /// only, no weeks line and no strip.
    func testWithoutTheWeeksYourRecordShowsBillsVotedAndTheCivicRank() throws {
        let record = YourRecordSection(score: score(weeks: nil), onOpenCivicRank: {})
        for variant in [Self.light, Self.dark] {
            attach(try render(screen(record), variant: variant), name: "record-no-weeks-\(variant.name)")
        }
        let host = AccessibilityTreeText.Host(record.padding(16), size: CGSize(width: 390, height: 600))
        defer { host.close() }
        XCTAssertEqual(host.elements().map(\.label), ["Your record", "Bills voted: 52", "Civic Rank, Steward"])
    }

    /// While the first read runs (UX-39 N11): the Civic Rank loading line, never `CivicScore.empty`'s 0 or "Citizen".
    func testYourRecordWhileLoadingShowsNoFalseZeroOrCitizen() throws {
        let record = YourRecordSection(score: .empty, phase: .loading, onOpenCivicRank: {})
        for variant in Self.renderVariants {
            attach(try render(screen(record), variant: variant), name: "record-loading-\(variant.name)")
        }
        let host = AccessibilityTreeText.Host(record.padding(16), size: CGSize(width: 390, height: 600))
        defer { host.close() }
        let text = host.text()
        XCTAssertTrue(text.contains(CivicRankSheetContent.loadingText), text)
        XCTAssertEqual(host.identifier(of: CivicRankSheetContent.loadingText), "record.loading")
        for falseState in ["Citizen", "0", "Bills voted", "Weeks you voted", "Voted in", "Civic Rank,"] {
            XCTAssertFalse(text.contains(falseState), "\(falseState): \(text)")
        }
    }

    /// When the first read failed and nothing is cached: the Civic Rank failed notice with Try again, which reads the
    /// score again; no 0 and no "Citizen".
    func testYourRecordAfterAFailureShowsTheCivicRankNoticeWithTryAgain() throws {
        let message = "We couldn't load your Civic Rank right now. Try again in a moment."
        var retries = 0
        let record = YourRecordSection(score: .empty, phase: .failed(message), onOpenCivicRank: {}, onRetry: { retries += 1 })
        for variant in Self.renderVariants {
            let image = try render(screen(record), variant: variant)
            attach(image, name: "record-failed-\(variant.name)")
            XCTAssertTrue(try contains(image, BillboardPalette.danger.resolved(dark: variant.isDark)), "the COULDN'T LOAD stamp \(variant.name)")
        }
        let host = AccessibilityTreeText.Host(record.padding(16), size: CGSize(width: 390, height: 800))
        defer { host.close() }
        let text = host.text()
        XCTAssertTrue(text.contains("Couldn't load. \(CivicRankSheetContent.failedTitle). \(message)"), text)
        for falseState in ["Citizen", "Bills voted", "Weeks you voted", "Civic Rank,"] {
            XCTAssertFalse(text.contains(falseState), "\(falseState): \(text)")
        }
        XCTAssertEqual(host.identifier(of: "Try again"), "record.retry")
        XCTAssertTrue(host.activate("Try again"))
        XCTAssertEqual(retries, 1)
    }

    /// The store drives the section: loading, then the real score once the read ends; a store with a cached score
    /// shows it at once.
    func testTheStoresPhaseDrivesYourRecord() async throws {
        let service = FakeCivicService()
        service.scoreResult = .success(sixOfEight)
        let store = CivicScoreStore(scope: "record-phase", userDefaults: try isolatedDefaults(), service: service)
        XCTAssertEqual(store.phase, .loading)
        XCTAssertFalse(AccessibilityTreeText.text(of: YourRecordSection(score: store.score, phase: store.phase, onOpenCivicRank: {})).contains("Bills voted"))
        await store.refresh()
        let text = AccessibilityTreeText.text(of: YourRecordSection(score: store.score, phase: store.phase, onOpenCivicRank: {}))
        XCTAssertTrue(text.contains("Bills voted: 52"), text)
        XCTAssertTrue(text.contains("Voted in 6 of the last 8 weeks."), text)
    }

    /// A missed week changes nothing (UX-41 concept 3): this week without a vote is a `rule2` mark like any other, with
    /// no line, badge or word about it.
    func testAMissedWeekSaysNothing() throws {
        let missed = score(weeks: Self.weeks([3, 0, 1, 4, 0, 2, 5, 0]))
        let host = AccessibilityTreeText.Host(YourRecordSection(score: missed, onOpenCivicRank: {}).padding(16), size: CGSize(width: 390, height: 600))
        defer { host.close() }
        XCTAssertEqual(host.elements().map(\.label), [
            "Your record",
            "Bills voted: 52",
            "Weeks you voted: 5 of the last 8",
            "Voted in 5 of the last 8 weeks.",
            "Civic Rank, Steward"
        ])
        let text = host.text()
        for word in ["miss", "streak", "break", "broke", "keep", "don't", "lose", "lost"] {
            XCTAssertFalse(text.localizedCaseInsensitiveContains(word), "\(word): \(text)")
        }
    }

    // MARK: - The frozen day-streak bonus (approved 2026-11-23)

    /// No copy in the app says the score grows through "your best streak" any more: not How it works, not the
    /// figures, and not any string compiled into the app (searched in the app's own binaries, with a sentence that
    /// must be there as the control).
    func testNoCopySaysYourBestStreak() throws {
        let copy = CivicRankSheetContent.howItWorks
            + CivicRankSummary(score: sixOfEight).figures.map(\.label)
            + CivicRankSummary(score: sixOfEight).breakdown.map(\.label)
            + YourRecordSection.ledgerRows(sixOfEight).map(\.label)
        for text in copy {
            XCTAssertFalse(text.localizedCaseInsensitiveContains("your best streak"), text)
        }

        let bundle = Bundle.main.bundleURL
        let binaries = try FileManager.default.contentsOfDirectory(at: bundle, includingPropertiesForKeys: [.isRegularFileKey])
            .filter { $0.lastPathComponent.hasPrefix("Billboard") }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        XCTAssertFalse(binaries.isEmpty, "the app's binaries in \(bundle.lastPathComponent)")
        var foundControl = false
        for file in binaries {
            let data = try Data(contentsOf: file, options: .alwaysMapped)
            if Self.binary(data, holds: "Weeks you voted counts the weeks, Sunday to Saturday Eastern time") { foundControl = true }
            for retired in ["your best streak", "Your best streak"] {
                XCTAssertFalse(Self.binary(data, holds: retired), "\(retired) in \(file.lastPathComponent)")
            }
        }
        XCTAssertTrue(foundControl, "the control sentence is in the app's binaries, so the search can find copy")
    }

    /// Whether `data` holds `text`'s UTF-8 bytes.
    private static func binary(_ data: Data, holds text: String) -> Bool {
        let needle = Array(text.utf8)
        return data.withUnsafeBytes { haystack in
            needle.withUnsafeBytes { pattern in
                guard let base = haystack.baseAddress, let patternBase = pattern.baseAddress else { return false }
                return memmem(base, haystack.count, patternBase, pattern.count) != nil
            }
        }
    }

    // MARK: - Rendering

    private struct Variant {
        let scheme: ColorScheme
        let size: DynamicTypeSize

        var isDark: Bool { scheme == .dark }
        var name: String { "\(isDark ? "dark" : "light")-\(size == .large ? "default" : size == .accessibility5 ? "AX5" : "\(size)")" }
    }

    private static let light = Variant(scheme: .light, size: .large)
    private static let dark = Variant(scheme: .dark, size: .large)
    private static let renderVariants = [light, dark, Variant(scheme: .light, size: .accessibility5), Variant(scheme: .dark, size: .accessibility5)]

    private func screen<Content: View>(_ content: Content) -> some View {
        content
            .padding(16)
            .background(BillboardColors.background)
    }

    private func render<Content: View>(_ view: Content, variant: Variant, width: CGFloat = 390) throws -> CGImage {
        let renderer = ImageRenderer(
            content: view
                .frame(width: width)
                .environment(\.colorScheme, variant.scheme)
                .environment(\.dynamicTypeSize, variant.size)
        )
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        return try XCTUnwrap(renderer.cgImage, "render failed for \(variant.name)")
    }

    private func attach(_ image: CGImage, name: String) {
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// `top` (with its alpha) over the opaque `ground`, as drawn.
    private func composite(_ top: BillboardColorToken.RGBA, over ground: BillboardColorToken.RGBA) -> BillboardColorToken.RGBA {
        let mixed = BillboardColorMath.composite(top.rgb, alpha: top.alpha, over: ground.rgb)
        return BillboardColorToken.RGBA(red: mixed.red, green: mixed.green, blue: mixed.blue, alpha: 1)
    }

    private func assertColor(_ actual: BillboardColorToken.RGBA, _ expected: BillboardColorToken.RGBA, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let close = abs(actual.red - expected.red) <= 0.03 && abs(actual.green - expected.green) <= 0.03 && abs(actual.blue - expected.blue) <= 0.03
        XCTAssertTrue(close, "\(message): got \(actual), expected \(expected)", file: file, line: line)
    }

    /// One pixel of `image` in sRGB, row 0 at the top.
    private func pixel(of image: CGImage, x: Int, y: Int) throws -> BillboardColorToken.RGBA {
        let bytes = try rgba(of: image)
        let index = (y * image.width + x) * 4
        return BillboardColorToken.RGBA(red: Double(bytes[index]) / 255, green: Double(bytes[index + 1]) / 255, blue: Double(bytes[index + 2]) / 255, alpha: 1)
    }

    /// Whether any opaque pixel of `image` is within 3% of `color` on every channel.
    private func contains(_ image: CGImage, _ color: BillboardColorToken.RGBA) throws -> Bool {
        let bytes = try rgba(of: image)
        let target = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
        let limit = Int((0.03 * 255).rounded())
        for index in stride(from: 0, to: bytes.count, by: 4) where bytes[index + 3] == 255 {
            if (0..<3).allSatisfy({ abs(Int(bytes[index + $0]) - target[$0]) <= limit }) { return true }
        }
        return false
    }

    /// The image's pixels as sRGB bytes, row 0 at the top.
    private func rgba(of image: CGImage) throws -> [UInt8] {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        XCTAssertTrue(drawn, "bitmap context")
        return bytes
    }
}
