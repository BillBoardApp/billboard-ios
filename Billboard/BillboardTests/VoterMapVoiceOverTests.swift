import SwiftUI
import XCTest
@testable import Billboard

/// The results map with VoiceOver: one adjustable element, whose swipes up and down go through the regions that have a
/// result, by name and never by votes, and end by saying how many have none to show. The map was one element with no
/// way to pick a region.
@MainActor
final class VoterMapVoiceOverTests: XCTestCase {
    private typealias Stop = VoterMapStops.Stop

    private func stat(_ id: String, yea: Int, nay: Int) -> VoterMapRegionStat {
        let votes = yea + nay
        return VoterMapRegionStat(
            id: id, label: id, yeaPct: votes > 0 ? Double(yea) * 100 / Double(votes) : nil, yea: yea, nay: nay, decisionVotes: votes
        )
    }

    /// Every stop from no selection, swiping up until nothing changes.
    private func everyStopUp(_ stops: VoterMapStops) -> [Stop] {
        var found: [Stop] = []
        var stop: Stop?
        while let next = stops.next(after: stop), next != stop {
            found.append(next)
            stop = next
        }
        return found
    }

    // MARK: - The stops

    /// By spoken name, whatever the votes and whatever order the rollups come in; states under the floor are one stop.
    func testStatesComeInNameOrderNeverByVotes() {
        // "WV" sorts before "WI" and "WY" by name, "AK" before "AZ", and neither by votes.
        let stats = [stat("WY", yea: 900, nay: 1), stat("AZ", yea: 5, nay: 0), stat("WV", yea: 3, nay: 40), stat("AK", yea: 6, nay: 6),
                     stat("OH", yea: 2, nay: 2), stat("TX", yea: 0, nay: 0)]
        let inOrder: [Stop] = [.region("AK"), .region("AZ"), .region("WV"), .region("WY"), .notShown]
        for order in [stats, stats.reversed(), stats.sorted { $0.yea > $1.yea }] {
            let stops = VoterMapStops(stats: order, minDecisionVotes: 5)
            XCTAssertEqual(everyStopUp(stops), inOrder)
            XCTAssertEqual(stops.notShownCount, 2)
        }
    }

    /// The 2nd district before the 10th.
    func testDistrictsComeInNumberOrder() {
        let stats = ["VA-10", "VA-02", "VA-11", "VA-01"].map { stat($0, yea: 5, nay: 5) }
        XCTAssertEqual(
            everyStopUp(VoterMapStops(stats: stats, minDecisionVotes: 5)),
            [.region("VA-01"), .region("VA-02"), .region("VA-10"), .region("VA-11")],
            "with none under the floor there is no last stop for them"
        )
    }

    /// A swipe down goes back the same way. Both ends stay where they are, and no selection leads to either end.
    func testSwipingDownGoesBackAndTheEndsHold() {
        let stops = VoterMapStops(stats: [stat("OH", yea: 9, nay: 0), stat("AK", yea: 0, nay: 9), stat("TX", yea: 1, nay: 1)], minDecisionVotes: 5)
        XCTAssertEqual(stops.next(after: nil), .region("AK"))
        XCTAssertEqual(stops.previous(before: nil), .notShown)
        XCTAssertEqual(stops.previous(before: .notShown), .region("OH"))
        XCTAssertEqual(stops.previous(before: .region("OH")), .region("AK"))
        XCTAssertEqual(stops.previous(before: .region("AK")), .region("AK"))
        XCTAssertEqual(stops.next(after: .notShown), .notShown)

        let all = VoterMapStops(stats: [stat("OH", yea: 9, nay: 0), stat("AK", yea: 0, nay: 9)], minDecisionVotes: 5)
        XCTAssertEqual(all.previous(before: nil), .region("OH"))
        XCTAssertEqual(all.next(after: .region("OH")), .region("OH"))
    }

    /// From a region that was tapped and has too few votes, a swipe goes to its neighbours in name order.
    func testFromATappedRegionWithTooFewVotes() {
        let stops = VoterMapStops(
            stats: [stat("AK", yea: 9, nay: 0), stat("OH", yea: 1, nay: 0), stat("TX", yea: 9, nay: 0)], minDecisionVotes: 5
        )
        XCTAssertEqual(stops.next(after: .region("OH")), .region("TX"))
        XCTAssertEqual(stops.previous(before: .region("OH")), .region("AK"))
    }

    /// No region has a result: one stop says so.
    func testWithNoResultsTheOnlyStopIsTheCount() {
        let stops = VoterMapStops(stats: [stat("OH", yea: 1, nay: 0), stat("AK", yea: 0, nay: 0)], minDecisionVotes: 5)
        XCTAssertEqual(everyStopUp(stops), [.notShown])
        XCTAssertEqual(stops.previous(before: .notShown), .notShown)
        XCTAssertNil(VoterMapStops(stats: [], minDecisionVotes: 5).next(after: nil))
        XCTAssertNil(VoterMapStops(stats: [], minDecisionVotes: 5).previous(before: nil))
    }

    func testTheWords() {
        XCTAssertEqual(VoteResultsFormatting.mapStatesHint, "Swipe up or down to hear each state.")
        XCTAssertEqual(VoteResultsFormatting.mapDistrictsHint, "Swipe up or down to hear each district.")
        XCTAssertEqual(VoteResultsFormatting.mapNotShownText(count: 48), "48 regions · Shown once more people vote")
        XCTAssertEqual(VoteResultsFormatting.mapNotShownText(count: 1), "1 region · Shown once more people vote")
    }

    // MARK: - The map in Results

    private static let states = "Map of verified voters by state"
    private static let districts = "Map of verified voters by district"

    private func totals(_ yea: Int, _ nay: Int) -> String {
        VoteResultsFormattingTests.totals(yea: yea, nay: nay, abstain: 0, yeaPct: Double(yea) * 100 / Double(yea + nay))
    }

    private func host(_ stats: BillStatsService.BillStats) -> AccessibilityTreeText.Host {
        AccessibilityTreeText.Host(
            BillStatsHeatMapSection(billStats: stats, isLoadingStats: false, userStateCode: "VA", userDistrictValue: "11", congress: 119)
                .padding(20),
            size: CGSize(width: 390, height: 900)
        )
    }

    private func statsOfThreeStates() throws -> BillStatsService.BillStats {
        try VoteResultsFormattingTests.stats(
            byState: ["VA": totals(5, 4), "OH": totals(20, 60), "AK": totals(3, 1)],
            byDistrict: ["VA-11": ("VA", "VA-11", totals(4, 2)), "VA-02": ("VA", "2", totals(1, 4)), "VA-08": ("VA", "VA-08", totals(1, 1))]
        )
    }

    /// Goes to the map of Virginia's districts, as a tap on "VA" does.
    private func showDistricts(_ host: AccessibilityTreeText.Host) throws {
        XCTAssertTrue(host.run(until: { host.traits(of: Self.states) != nil }), "the bundled map loads")
        let picker = try XCTUnwrap(segmentedControl(in: host.window))
        picker.selectedSegmentIndex = 1
        picker.sendActions(for: .valueChanged)
        XCTAssertTrue(host.run(until: { host.traits(of: Self.districts) != nil }), host.text())
        host.run(0.3)
    }

    /// What VoiceOver reads on the national map, swipe by swipe. Alaska's 4 votes are never read as a number.
    func testVoiceOverHearsEachStateWithAResult() throws {
        let host = try host(statsOfThreeStates())
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.traits(of: Self.states) != nil }), "the bundled map loads")
        XCTAssertEqual(host.traits(of: Self.states)?.contains(.adjustable), true)
        XCTAssertEqual(host.hint(of: Self.states), "Swipe up or down to hear each state.")
        XCTAssertEqual(host.value(of: Self.states), "No region selected")

        var heard: [String?] = []
        for _ in 0..<4 {
            XCTAssertTrue(host.adjust(Self.states, up: true))
            heard.append(host.value(of: Self.states))
        }
        XCTAssertEqual(heard, [
            "Ohio · 25% Yea · 75% Nay · 80 verified votes",
            "Virginia · 56% Yea · 44% Nay · 9 verified votes",
            "49 regions · Shown once more people vote",
            "49 regions · Shown once more people vote"
        ])
        XCTAssertFalse(host.text().contains("Selected region"), "the last stop selects none: \(host.text())")

        XCTAssertTrue(host.adjust(Self.states, up: false))
        XCTAssertEqual(host.value(of: Self.states), "Virginia · 56% Yea · 44% Nay · 9 verified votes")
        XCTAssertEqual(
            host.value(ofIdentifier: "bill.results.mapSelection"), host.value(of: Self.states), "the card under the map says the same, as after a tap"
        )
    }

    /// The same in the person's state, by district.
    func testVoiceOverHearsEachDistrictWithAResult() throws {
        let host = try host(statsOfThreeStates())
        defer { host.close() }
        try showDistricts(host)
        XCTAssertEqual(host.hint(of: Self.districts), "Swipe up or down to hear each district.")

        var heard: [String?] = []
        for _ in 0..<3 {
            XCTAssertTrue(host.adjust(Self.districts, up: true))
            heard.append(host.value(of: Self.districts))
        }
        XCTAssertEqual(heard, [
            "Virginia's 2nd district · 20% Yea · 80% Nay · 5 verified votes",
            "Virginia's 11th district · 67% Yea · 33% Nay · 6 verified votes",
            "9 regions · Shown once more people vote"
        ])
    }

    /// The server leaves out a district with 5 votes or more when showing it would give away a smaller one's: of
    /// Virginia's 13 votes in districts of 6, 5 and 2, it sends only the 6. The app can't tell the 5 from the 2, so the
    /// last stop says of neither that it has fewer than 5.
    func testTheLastStopIsTrueOfADistrictWithheldForAnother() throws {
        let host = try host(VoteResultsFormattingTests.stats(
            byState: ["VA": totals(7, 6)], byDistrict: ["VA-11": ("VA", "VA-11", totals(4, 2))]
        ))
        defer { host.close() }
        try showDistricts(host)

        XCTAssertTrue(host.adjust(Self.districts, up: false))
        XCTAssertEqual(host.value(of: Self.districts), "10 regions · Shown once more people vote")
    }

    private func segmentedControl(in view: UIView) -> UISegmentedControl? {
        if let control = view as? UISegmentedControl { return control }
        return view.subviews.lazy.compactMap { self.segmentedControl(in: $0) }.first
    }
}
