import XCTest
@testable import Billboard

@MainActor
final class VoterMapJoinTests: XCTestCase {
    func testCanonicalDistrictRegionIDWithFullCode() {
        XCTAssertEqual(
            VoterMapStyling.canonicalDistrictRegionID(stateCode: "CA", rawDistrict: "CA-12"),
            "CA-12"
        )
    }

    func testCanonicalDistrictRegionIDWithNumericOnly() {
        XCTAssertEqual(
            VoterMapStyling.canonicalDistrictRegionID(stateCode: "CA", rawDistrict: "12"),
            "CA-12"
        )
    }

    func testCanonicalDistrictRegionIDWithCompactStatePrefix() {
        XCTAssertEqual(
            VoterMapStyling.canonicalDistrictRegionID(stateCode: "CA", rawDistrict: "CA12"),
            "CA-12"
        )
    }

    func testCanonicalDistrictRegionIDWithAtLargeTokens() {
        XCTAssertEqual(
            VoterMapStyling.canonicalDistrictRegionID(stateCode: "AK", rawDistrict: "AL"),
            "AK-AL"
        )
        XCTAssertEqual(
            VoterMapStyling.canonicalDistrictRegionID(stateCode: "AK", rawDistrict: "00"),
            "AK-AL"
        )
        XCTAssertEqual(
            VoterMapStyling.canonicalDistrictRegionID(stateCode: "AK", rawDistrict: "At-Large"),
            "AK-AL"
        )
    }

    func testCanonicalDistrictRegionIDRejectsInvalidInput() {
        XCTAssertNil(VoterMapStyling.canonicalDistrictRegionID(stateCode: "C", rawDistrict: "12"))
        XCTAssertNil(VoterMapStyling.canonicalDistrictRegionID(stateCode: "CA", rawDistrict: ""))
        XCTAssertNil(VoterMapStyling.canonicalDistrictRegionID(stateCode: "CA", rawDistrict: "unknown"))
    }

    // MARK: - Region names in the selection card (spec D 2.2)

    func testSelectionNamesAStateInFullAndADistrictByItsNumber() {
        XCTAssertEqual(VoteResultsFormatting.regionDisplayName(id: "CA", label: "CA"), "California")
        XCTAssertEqual(VoteResultsFormatting.regionDisplayName(id: "CA-12", label: "CA-12"), "CA-12")
        XCTAssertEqual(VoteResultsFormatting.regionDisplayName(id: "CA-02", label: "CA-02"), "CA-2")
        XCTAssertEqual(VoteResultsFormatting.regionDisplayName(id: "AK-AL", label: "AK-AL"), "AK at-large")
    }

    func testARollupJoinsItsCanonicalRegionAndKeepsItsCounts() throws {
        let data = Data(#"{"votes":11,"yea":5,"nay":4,"abstain":2,"decisionVotes":9,"yeaPct":55.6}"#.utf8)
        let totals = try JSONDecoder.convertingFromSnakeCase().decode(BillStatsService.VoteTotals.self, from: data)
        let id = try XCTUnwrap(VoterMapStyling.canonicalDistrictRegionID(stateCode: "VA", rawDistrict: "11"))
        let stat = VoterMapRegionStat(id: id, label: id, totals: totals)
        XCTAssertEqual(stat.id, "VA-11")
        XCTAssertEqual(stat.abstainVotes, 2)
        XCTAssertEqual(
            VoteResultsFormatting.mapSelectionText(
                name: VoteResultsFormatting.regionDisplayName(id: stat.id, label: stat.label),
                yeaPct: stat.yeaPct,
                yea: stat.yea,
                nay: stat.nay,
                decisionVotes: stat.decisionVotes,
                floor: 5
            ),
            "VA-11 · 56% Yea · 44% Nay · 9 verified votes"
        )
    }

    // MARK: - The 120th Congress maps (REL-46 A7)

    /// On each redrawn state's 120th Congress map, every district a rollup or the user's address can name ("7",
    /// "07", "TX-07", "TX7") joins exactly one region, and every region is joined by its district, so each
    /// district's verified votes land on the map and the user's own district is outlined.
    func testEveryDistrictOfThe120thCongressMapsJoinsItsRegion() async throws {
        let loader = VoterMapGeometryLoader()
        for (state, seats) in VoterMapGeometryLoaderTests.redrawnDistrictCounts.sorted(by: { $0.key < $1.key }) {
            let geometry = try await loader.districtGeometry(stateCode: state, congress: 120)
            let regionIDs = Set(geometry.features.map(\.id))
            XCTAssertEqual(regionIDs.count, seats, state)

            var joined: Set<String> = []
            for district in 1...seats {
                let raws = [String(district), String(format: "%02d", district), String(format: "%@-%02d", state, district), "\(state)\(district)"]
                let ids = Set(raws.compactMap { VoterMapStyling.canonicalDistrictRegionID(stateCode: state, rawDistrict: $0) })
                XCTAssertEqual(ids.count, 1, "\(state) \(district): \(ids)")
                let id = try XCTUnwrap(ids.first, "\(state) \(district)")
                XCTAssertTrue(regionIDs.contains(id), "\(state) \(district): \(id) is a region of the 120th Congress map")
                joined.insert(id)
            }
            XCTAssertEqual(joined, regionIDs, "\(state): every region is some district's")
            let pastTheLastSeat = try XCTUnwrap(VoterMapStyling.canonicalDistrictRegionID(stateCode: state, rawDistrict: String(seats + 1)))
            XCTAssertFalse(regionIDs.contains(pastTheLastSeat), "\(state): no region past the last seat")
        }
    }
}
