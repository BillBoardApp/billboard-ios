import XCTest
@testable import Billboard

/// The bills of each Congress sorted into the groups of the shared stage table (`BillStageLists`), from plain bills:
/// which group a stage is in, before and after its Congress ends, how a pair of identical bills counts, and the order.
final class BillStageListsTests: XCTestCase {
    private typealias Facts = BillsManifestItem.Facts

    /// In the 120th Congress, after the 119th ended.
    private let now = Date(timeIntervalSince1970: 1_803_000_000) // 2027-02-18

    private func bill(
        _ guid: String,
        _ stage: String?,
        on stageOn: String? = nil,
        floor lastFloorOn: String? = nil,
        ceremonial: Bool = false,
        priority: Int? = nil
    ) -> Bill {
        BillsStore.placeholderBill(from: BillsManifestItem(
            guid: guid, congress: nil, billType: nil, billID: nil, updatedAt: "2027-02-16T20:00:00.000Z",
            subCategories: [], lifeAreas: [], sponsors: [], cosponsors: [], isPriority: priority != nil, priorityRank: priority,
            title: guid,
            facts: Facts(isCommemorative: ceremonial ? true : nil, stage: stage, stageOn: stageOn, lastFloorOn: lastFloorOn)
        ))
    }

    private func pair(_ house: String, _ senate: String) -> CompanionGroupIndex {
        CompanionGroupIndex(groups: [BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")])
    }

    /// The guids of each group with bills, in order.
    private func guids(_ bills: [Bill], companions: CompanionGroupIndex = .empty, congress: Int = 120) -> [String: [String]] {
        BillStageLists(bills, companions: companions, now: now).congresses.first { $0.number == congress }?
            .groups.filter { !$0.value.isEmpty }.mapValues { $0.compactMap { bills[$0.position].guid } } ?? [:]
    }

    // MARK: - The groups

    /// Every stage of the table lands in the group the table gives it: one while its Congress sits, and one, which can
    /// be another, once it has ended.
    func testEachStageIsInTheTablesGroup() throws {
        let table = UserAPIContractsV1.billStageTable
        XCTAssertEqual(table.stages.count, 12)
        for stage in table.stages {
            XCTAssertEqual(guids([bill("BILLS-120hr1", stage.stage)]), [stage.group: ["BILLS-120hr1"]])
            XCTAssertEqual(guids([bill("BILLS-119hr1", stage.stage)], congress: 119), [stage.endedGroup: ["BILLS-119hr1"]])
        }
        let lists = BillStageLists([bill("BILLS-120hr1", "law"), bill("BILLS-119hr1", "law")], companions: .empty, now: now)
        XCTAssertEqual(lists.congresses.map(\.number), [120, 119], "the newest first")
        XCTAssertEqual(lists.congresses.map(\.hasEnded), [false, true])
        XCTAssertEqual(Set(lists.congresses[0].counts.keys), Set(table.groups.map(\.group)), "the empty groups too")
        XCTAssertEqual(Set(lists.congresses[1].counts.keys), Set(table.endedGroups.map(\.group)))
        XCTAssertEqual(lists.congresses[0].counts, ["in_committee": 0, "waiting": 0, "passed_one": 0, "approved": 1, "rejected": 0])
    }

    /// The 119th Congress ends at noon in Washington on January 3, 2027, not at midnight.
    func testTheGroupsChangeWhenTheCongressEnds() throws {
        let bills = [bill("BILLS-119hr1", "calendar")]
        let noon = try XCTUnwrap(FlexibleISO8601.parse("2027-01-03T17:00:00Z"))
        for (time, hasEnded, group) in [(noon.addingTimeInterval(-1), false, "waiting"), (noon, true, "ended")] {
            let congress = try XCTUnwrap(BillStageLists(bills, companions: .empty, now: time).congresses.first)
            XCTAssertEqual(congress.hasEnded, hasEnded)
            XCTAssertEqual(congress.groups[group]?.map(\.position), [0])
        }
    }

    /// An old list, or a stage a later table adds: in no group, and no Congress of its own.
    func testABillWithoutAKnownStageIsInNoGroup() {
        let bills = [bill("BILLS-120hr1", nil), bill("BILLS-120hr2", "a_later_stage", on: "2027-02-01"), bill("BILLS-120hr3", "reported")]
        XCTAssertEqual(guids(bills), ["in_committee": ["BILLS-120hr3"]])
        XCTAssertTrue(BillStageLists(Array(bills.prefix(2)), companions: .empty, now: now).congresses.isEmpty)
        XCTAssertFalse(BillStageLists.knows(nil))
        XCTAssertFalse(BillStageLists.knows("a_later_stage"))
        XCTAssertTrue(UserAPIContractsV1.billStageTable.stages.allSatisfy { BillStageLists.knows($0.stage) })
    }

    /// The list has a stray bill of the 115th Congress.
    func testCongressesBeforeThe119thAreLeftOut() {
        let bills = [bill("BILLS-115hr1", "committee"), bill("BILLS-119hr1", "committee")]
        XCTAssertEqual(BillStageLists(bills, companions: .empty, now: now).congresses.map(\.number), [119])
    }

    // MARK: - Pairs of identical bills

    /// A pair counts once, in the group of the bill whose stage comes first in the table, on the House bill's card.
    func testAPairCountsOnceWhereItGotFurthest() {
        let bills = [bill("BILLS-120hr1", "committee", on: "2027-02-10"), bill("BILLS-120s2", "passed_senate", on: "2027-02-01")]
        XCTAssertEqual(guids(bills, companions: pair("BILLS-120hr1", "BILLS-120s2")), ["passed_one": ["BILLS-120hr1"]])
        XCTAssertEqual(guids(bills.reversed(), companions: pair("BILLS-120hr1", "BILLS-120s2")), ["passed_one": ["BILLS-120hr1"]])
        // The table puts a passage before a defeat.
        let split = [bill("BILLS-120hr1", "failed"), bill("BILLS-120s2", "passed_senate")]
        XCTAssertEqual(guids(split, companions: pair("BILLS-120hr1", "BILLS-120s2")), ["passed_one": ["BILLS-120hr1"]])
    }

    /// The days that place a pair are those of the bill it is there for; of two that got as far, the House bill's.
    func testAPairStandsByTheDaysOfTheBillThatGotFurthest() {
        let companions = pair("BILLS-120hr1", "BILLS-120s2")
        let other = bill("BILLS-120hr9", "passed_house", on: "2027-02-05")
        XCTAssertEqual(
            guids([bill("BILLS-120hr1", "committee", on: "2027-02-10"), bill("BILLS-120s2", "passed_senate", on: "2027-02-01"), other], companions: companions),
            ["passed_one": ["BILLS-120hr9", "BILLS-120hr1"]]
        )
        for bills in [
            [bill("BILLS-120hr1", "passed_house", on: "2027-02-01"), bill("BILLS-120s2", "passed_senate", on: "2027-02-10"), other],
            [bill("BILLS-120s2", "passed_house", on: "2027-02-10"), bill("BILLS-120hr1", "passed_house", on: "2027-02-01"), other]
        ] {
            XCTAssertEqual(guids(bills, companions: companions), ["passed_one": ["BILLS-120hr9", "BILLS-120hr1"]])
        }
    }

    /// One of the two can be missing from the list, or have no stage.
    func testAPairWithOneStageCountsOnce() {
        let companions = pair("BILLS-120hr1", "BILLS-120s2")
        XCTAssertEqual(guids([bill("BILLS-120s2", "law")], companions: companions), ["approved": ["BILLS-120s2"]])
        XCTAssertEqual(guids([bill("BILLS-120s2", "law"), bill("BILLS-120hr1", nil)], companions: companions), ["approved": ["BILLS-120hr1"]])
        XCTAssertEqual(guids([bill("BILLS-120s2", nil), bill("BILLS-120hr1", nil)], companions: companions), [:])
    }

    // MARK: - The order

    /// Newest first by the later of the two days, then the bills with no day; ceremonial resolutions after them all.
    func testNewestFirstWithCeremonialResolutionsLast() {
        let bills = [
            bill("BILLS-120hres5", "committee", on: "2027-02-14", ceremonial: true),
            bill("BILLS-120hr4", "committee"),
            bill("BILLS-120hr3", "committee", on: "2027-01-20", floor: "2027-02-12"),
            bill("BILLS-120hr2", "committee", on: "2027-02-11", floor: "2027-01-20"),
            bill("BILLS-120hr1", "committee", on: "2027-02-13"),
            bill("BILLS-120hr6", "committee", on: "soon", floor: "2027-02-10")
        ]
        let expected = ["BILLS-120hr1", "BILLS-120hr3", "BILLS-120hr2", "BILLS-120hr6", "BILLS-120hr4", "BILLS-120hres5"]
        XCTAssertEqual(guids(bills)["in_committee"], expected)
    }

    /// Bills of one day go by type and number, as on the website, whatever order the list has. It puts the bills in the
    /// news first, which must not show here.
    func testBillsOfOneDayGoByTypeAndNumber() {
        let types = ["hr", "s", "hjres", "sjres", "hconres", "sconres", "hres", "sres"]
        let bills = types.flatMap { type in [bill("BILLS-120\(type)2", "reported"), bill("BILLS-120\(type)10", "reported", priority: 1)] }
        let expected = types.flatMap { ["BILLS-120\($0)2", "BILLS-120\($0)10"] }
        for order in [bills, bills.reversed(), bills.shuffled()] {
            XCTAssertEqual(guids(order)["in_committee"], expected)
        }
    }

    /// Each bill carries the day it is sorted by. A pair's is of the bill that got furthest, though the House bill's card
    /// shows it.
    func testEachBillHasTheDayItIsSortedBy() throws {
        let bills = [
            bill("BILLS-120hr3", "committee", on: "2027-01-20", floor: "2027-02-12"),
            bill("BILLS-120hr4", "committee"),
            bill("BILLS-120hr1", "committee", on: "2027-02-10"),
            bill("BILLS-120s2", "passed_senate", on: "2027-02-01")
        ]
        let lists = BillStageLists(bills, companions: pair("BILLS-120hr1", "BILLS-120s2"), now: now)
        let groups = try XCTUnwrap(lists.congresses.first?.groups)
        XCTAssertEqual(groups["in_committee"], [.init(position: 0, latestStep: "2027-02-12"), .init(position: 1, latestStep: "")])
        XCTAssertEqual(groups["passed_one"], [.init(position: 2, latestStep: "2027-02-01")])
    }

    // MARK: - The server's own count

    /// The sample of the public bill files in the server's contracts: eleven bills, with a pair and a bill without a
    /// stage, and the counts the server gives for them.
    func testTheCountsAreTheServers() throws {
        let bills = [
            bill("BILLS-120hr9001", "passed_house", on: "2027-02-11", floor: "2027-02-11"),
            bill("BILLS-120hr9003", "law", on: "2027-02-14", floor: "2027-01-28"),
            bill("BILLS-120s9004", "calendar", on: "2027-02-12"),
            bill("BILLS-120s9005", "passed_both_differ", on: "2027-02-12", floor: "2027-02-12"),
            bill("BILLS-120hr9006", "failed", on: "2027-02-11", floor: "2027-02-11"),
            bill("BILLS-120sres9007", "adopted", on: "2027-02-10", floor: "2027-02-10"),
            bill("BILLS-120hres9008", "committee", on: "2027-02-09", ceremonial: true),
            bill("BILLS-120hjres9009", "vetoed", on: "2027-02-08", floor: "2027-01-26"),
            bill("BILLS-120s9002", "committee", on: "2027-01-19"),
            bill("BILLS-120hr9010", "reported", on: "2027-01-15"),
            bill("BILLS-120hr9011", nil)
        ]
        let lists = BillStageLists(bills, companions: pair("BILLS-120hr9001", "BILLS-120s9002"), now: now)
        XCTAssertEqual(lists.congresses.map(\.counts), [["in_committee": 2, "waiting": 2, "passed_one": 1, "approved": 2, "rejected": 2]])
        XCTAssertEqual(guids(bills, companions: pair("BILLS-120hr9001", "BILLS-120s9002")), [
            "in_committee": ["BILLS-120hr9010", "BILLS-120hres9008"],
            "waiting": ["BILLS-120s9004", "BILLS-120s9005"],
            "passed_one": ["BILLS-120hr9001"],
            "approved": ["BILLS-120hr9003", "BILLS-120sres9007"],
            "rejected": ["BILLS-120hr9006", "BILLS-120hjres9009"]
        ])
    }
}
