import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// Where bills stand without an account: the rows that open it, the counts of the public index, the lists made from the
/// public files, and the noon on which a Congress ends, when the index and the phone's clock can disagree. No store of the
/// signed-in app is given to a screen here, so one that asked for it would stop the test.
@MainActor
final class BrowseStagesTests: XCTestCase {
    private typealias Fixture = PublicBillsFixture

    private static let entry = "Where bills stand"
    private static let table = UserAPIContractsV1.billStageTable
    private static let index = "v1/index.json"
    private static let recent = "v1/\(PublicBillsFixture.recentFile)"
    private static let congress119 = "v1/\(PublicBillsFixture.congress119File)"
    private static let congress120 = "v1/\(PublicBillsFixture.congress120File)"
    /// The 119th's file, written anew.
    private static let newerFile = "congress-119-aaaaaaaaaaaaaaaa.json"
    private static let bothCongresses = [(number: 120, file: PublicBillsFixture.congress120File), (number: 119, file: PublicBillsFixture.congress119File)]
    private static let tooMany = "A lot of people are reading right now. Try again in a minute."
    private static let offline = "Can't reach Billboard right now. Check your connection and try again."
    private static let closed = "Browsing is off right now. Please try again later."

    /// What the store's clock says, which decides when the index is read again.
    private var now = BillboardTestBundle.pinnedCongressDate

    override func tearDown() async throws {
        CongressCalendar.clock = { BillboardTestBundle.pinnedCongressDate }
    }

    // MARK: - Fixtures

    private func row(_ guid: String, _ title: String, _ stage: String?, on day: String = "2026-11-10", floor: String? = nil, _ more: [String: Any] = [:]) -> [String: Any] {
        var row = Fixture.row(guid, title: title, updatedAt: "2026-11-15T15:00:00.000Z", ["introducedDate": "2026-02-03"].merging(more) { $1 })
        row["stage"] = stage
        row["stageOn"] = stage.map { _ in day }
        row["lastFloorOn"] = floor
        return row
    }

    /// The 119th Congress: two bills in committee, one ready for a vote that is in the recent file too, and a pair of
    /// identical bills, one of which the Senate passed.
    private func server(_ index: Data? = nil) -> PublicBillsServer {
        let clinics = row("BILLS-119hr77", "Funds rural health clinics", "calendar", on: "2026-11-18")
        return PublicBillsServer([
            Self.index: .ok(index ?? Fixture.index(groups: [119: ["in_committee": 2, "waiting": 1, "passed_one": 1, "approved": 0, "rejected": 0]])),
            Self.recent: .ok(Fixture.file([clinics])),
            Self.congress119: .ok(Fixture.file([
                row("BILLS-119hr12", "Pays for safer rail bridges", "committee", on: "2026-03-02"),
                row("BILLS-119s88", "Requires a warning before a price goes up", "reported", on: "2026-10-01"),
                row("BILLS-119hr77", "Funds rural health clinics", "committee", on: "2026-04-01"),
                row("BILLS-119hr3", "Extends a bridge deadline", "committee", on: "2026-11-12"),
                row("BILLS-119s7", "Extends a bridge deadline", "passed_senate", on: "2026-06-04", floor: "2026-06-05", ["billStatus": "Passed", "passedSenateOn": "2026-06-04"])
            ], pairs: [["BILLS-119hr3", "BILLS-119s7"]])),
            "BILLS-119hr12": .ok(Fixture.bill("BILLS-119hr12", title: "Pays for safer rail bridges")),
            "BILLS-119hr77": .ok(Fixture.bill("BILLS-119hr77", title: "Funds rural health clinics"))
        ])
    }

    private func store(_ server: PublicBillsServer, savingIn directory: URL? = nil) -> BrowseStore {
        BrowseStore(service: server.service(savingIn: directory), ignoresSwitch: { false }, now: { self.now })
    }

    private func list(_ group: String, _ congress: Int = 119, ended: Bool = false) throws -> BrowseStageGroup {
        let entry = try XCTUnwrap(Self.table.groups(hasEnded: ended).first { $0.group == group }, group)
        return BrowseStageGroup(congress: congress, hasEnded: ended, group: entry)
    }

    /// The guids of a list, in order.
    private func guids(_ list: BrowseStageGroup, in store: BrowseStore) -> [String?] {
        guard let stages = store.stages(for: list) else { return [] }
        return (stages.groups[list.group.group] ?? []).map { stages.bills.bills[$0.position].guid }
    }

    private func counts(_ store: BrowseStore, _ congress: Int = 119) -> [String: Int]? {
        store.stageCongresses.first { $0.number == congress }?.counts
    }

    // MARK: - The counts

    /// The index has the counts, so they are there before any large file is asked for. A Congress it says has ended has the
    /// groups of one that has.
    func testTheCountsAreTheIndexsAndNeedNoLargeFile() async {
        let ended = ["ended": 18_500, "passed_one": 840, "approved": 690, "rejected": 30]
        let server = server(Fixture.index(congresses: Self.bothCongresses, ended: [119], groups: [120: ["in_committee": 2, "waiting": 0], 119: ended]))
        let store = store(server)
        XCTAssertTrue(store.stageCongresses.isEmpty, "not before the index is here")
        await store.load()
        XCTAssertEqual(store.stageCongresses.map(\.title), ["120th Congress", "119th Congress"])
        XCTAssertEqual(store.stageCongresses.map(\.hasEnded), [false, true])
        XCTAssertEqual(counts(store, 120), ["in_committee": 2, "waiting": 0])
        XCTAssertEqual(counts(store), ended)
        XCTAssertEqual(server.paths, [Self.index, Self.recent])
    }

    /// Without stages the server counts no bill. A group this version doesn't know is none.
    func testFilesWithoutStagesHaveNoCongresses() async {
        for groups in [["in_committee": 0, "waiting": 0], ["a_later_group": 7], [:]] {
            let store = store(server(Fixture.index(congresses: Self.bothCongresses, groups: [120: groups, 119: groups])))
            await store.load()
            XCTAssertNotNil(store.recent)
            XCTAssertTrue(store.stageCongresses.isEmpty, "\(groups)")
        }
        // One Congress can have them before the other.
        let store = store(server(Fixture.index(congresses: Self.bothCongresses, groups: [120: ["in_committee": 0]])))
        await store.load()
        XCTAssertEqual(store.stageCongresses.map(\.number), [119])
    }

    // MARK: - The lists

    /// A public row's stage and its two days are on the bill, as a signed-in row's are.
    func testABillKeepsItsStageAndDays() throws {
        let file = try JSONDecoder().decode(PublicBillsService.Bills.self, from: Fixture.file([row("BILLS-119hr1", "A bill", "passed_house", on: "2026-06-04", floor: "2026-06-05")]))
        let facts = try XCTUnwrap(BrowseBills([file]).bills.first?.manifestFacts)
        XCTAssertEqual([facts.stage, facts.stageOn, facts.lastFloorOn], ["passed_house", "2026-06-04", "2026-06-05"])
    }

    /// Opening a list downloads its own Congress's file and no other, once for all its groups. The recent file's bill
    /// counts, not the older one of the Congress's file, and a pair is there once.
    func testAListIsItsCongresssFileUnderTheRecentOne() async throws {
        let server = server(Fixture.index(congresses: Self.bothCongresses))
        let store = store(server)
        await store.load()
        server.forgetRequests()
        let committee = try list("in_committee")
        let coverage = await store.loadStages(for: committee)
        XCTAssertEqual(coverage, .everyBill)
        XCTAssertEqual(server.paths, [Self.recent, Self.congress119])
        XCTAssertEqual(guids(committee, in: store), ["BILLS-119s88", "BILLS-119hr12"])
        XCTAssertEqual(guids(try list("waiting"), in: store), ["BILLS-119hr77"])
        XCTAssertEqual(guids(try list("passed_one"), in: store), ["BILLS-119hr3"])
        XCTAssertEqual(guids(try list("in_committee", 120), in: store), [], "nothing of another Congress")

        server.forgetRequests()
        let again = await store.loadStages(for: try list("waiting"))
        XCTAssertEqual(again, .everyBill)
        XCTAssertEqual(server.paths, [])
    }

    /// The pair's card has both numbers, the status of the bill that got further and the day that bill's stage gives.
    func testAPairsCardShowsTheLatestStepOfTheBillThatGotFurthest() async throws {
        let store = store(server())
        let passed = try list("passed_one")
        _ = await store.loadStages(for: passed)
        let stages = try XCTUnwrap(store.stages(for: passed))
        let place = try XCTUnwrap(stages.groups["passed_one"]?.first)
        let card = BrowseStageGroupScreen.content(of: stages.bills.bills[place.position], in: stages, latestStep: place.latestStep)
        XCTAssertEqual(card.numbers, ["H.R. 3", "S. 7"])
        XCTAssertEqual(card.passedChamber, .senate)
        XCTAssertEqual(card.latestStep, "2026-06-05")
        XCTAssertEqual(card.tags, [.identicalBills])
    }

    /// The sample files of the server's contracts, whose index counts the bills of its file: the lists hold as many.
    func testTheListsAreAsLongAsTheServerCounts() async throws {
        let bills: [(String, String?)] = [
            ("BILLS-120hr9001", "passed_house"), ("BILLS-120hr9003", "law"), ("BILLS-120s9004", "calendar"),
            ("BILLS-120s9005", "passed_both_differ"), ("BILLS-120hr9006", "failed"), ("BILLS-120sres9007", "adopted"),
            ("BILLS-120hres9008", "committee"), ("BILLS-120hjres9009", "vetoed"), ("BILLS-120s9002", "committee"),
            ("BILLS-120hr9010", "reported"), ("BILLS-120hr9011", nil)
        ]
        let sample = ["in_committee": 2, "waiting": 2, "passed_one": 1, "approved": 2, "rejected": 2]
        let server = server(Fixture.index(congresses: [(120, Fixture.congress120File)], groups: [120: sample]))
        server[Self.congress120] = .ok(Fixture.file(bills.map { row($0.0, $0.0, $0.1) }, pairs: [["BILLS-120hr9001", "BILLS-120s9002"]]))
        let store = store(server)
        let list = try list("in_committee", 120)
        _ = await store.loadStages(for: list)
        XCTAssertEqual(store.stages(for: list)?.counts, sample)
        XCTAssertEqual(counts(store, 120), sample)
    }

    /// The server counts every time, and writes a Congress's file at most every 6 hours, so the two can be a bill apart.
    /// The list counts what it holds, and its row says the same from then on. A newer index has the newer count.
    func testARowTakesOverTheCountOfItsList() async throws {
        let server = server(Fixture.index(congresses: Self.bothCongresses, groups: [119: ["in_committee": 3, "waiting": 1], 120: ["in_committee": 9]]))
        let store = store(server)
        await store.load()
        XCTAssertEqual(counts(store)?["in_committee"], 3)
        let committee = try list("in_committee")
        _ = await store.loadStages(for: committee)
        XCTAssertEqual(guids(committee, in: store).count, 2)
        XCTAssertEqual(counts(store)?["in_committee"], 2)
        XCTAssertEqual(counts(store, 120), ["in_committee": 9], "the Congress nobody opened a list of")

        server[Self.index] = .ok(Fixture.index(recent: Fixture.newerRecentFile, groups: [119: ["in_committee": 4, "waiting": 1]]))
        server["v1/\(Fixture.newerRecentFile)"] = .ok(Fixture.file([row("BILLS-119hr90", "Opens a park", "committee"), row("BILLS-119hr91", "Opens a school", "committee")]))
        now += 6 * 60
        await store.loadIfNeeded()
        XCTAssertEqual(counts(store)?["in_committee"], 4)
        XCTAssertEqual(guids(committee, in: store).count, 2, "the open list stays as it is")
        _ = await store.loadStages(for: committee)
        // H.R. 77 is in committee again: it is no longer in the recent file.
        XCTAssertEqual(guids(committee, in: store).count, 5)
        XCTAssertEqual(counts(store)?["in_committee"], 5)
    }

    /// The server counts every time, but a Congress's file can be from before its bills had stages, for up to 6 hours. The list
    /// then didn't load: it doesn't say that there are none, nor shows the recent file's few as if they were all, and the
    /// rows keep the index's counts.
    func testAFileFromBeforeTheStagesIsNoList() async throws {
        let counted = ["in_committee": 9_000, "waiting": 300]
        for recentStage in ["calendar", nil] {
            let server = server(Fixture.index(groups: [119: counted]))
            server[Self.recent] = .ok(Fixture.file([row("BILLS-119hr77", "Funds rural health clinics", recentStage)]))
            server[Self.congress119] = .ok(Fixture.file([row("BILLS-119hr12", "Pays for safer rail bridges", nil), row("BILLS-119hr77", "Funds rural health clinics", nil)]))
            let store = store(server)
            for group in ["in_committee", "waiting"] {
                let list = try list(group)
                let coverage = await store.loadStages(for: list)
                XCTAssertEqual(coverage, .failed(message: "We couldn't load every bill right now. Try again in a moment."), group)
                XCTAssertNil(store.stages(for: list))
                XCTAssertEqual(counts(store), counted)
            }
            // Try again finds the newer file once the index names it.
            server[Self.index] = .ok(Fixture.index(congresses: [(119, Self.newerFile)], groups: [119: ["in_committee": 2, "waiting": 1]]))
            server["v1/\(Self.newerFile)"] = self.server()[Self.congress119]
            let retried = await store.loadStages(for: try list("in_committee"), isRetry: true)
            XCTAssertEqual(retried, .everyBill)
            XCTAssertEqual(guids(try list("in_committee"), in: store).count, 2)
        }
    }

    /// Two loads can run at once, such as when someone comes back to the app during the first. The one that began first
    /// ends last here, and doesn't take the newer bills away.
    func testASlowOlderLoadDoesNotReplaceANewerOne() async throws {
        for hasEnded in [false, true] {
            let server = server()
            let store = store(server)
            let older = PublicBillsServer.HeldReply()
            server[Self.congress119] = .held(older)
            let committee = try list("in_committee")
            let first = Task { await store.loadStages(for: committee) }
            while !server.paths.contains(Self.congress119) { await Task.yield() }

            server[Self.index] = .ok(Fixture.index(congresses: [(119, Self.newerFile)], ended: hasEnded ? [119] : []))
            server["v1/\(Self.newerFile)"] = .ok(Fixture.file([row("BILLS-119hr90", "Opens a park", "committee")]))
            now += 6 * 60
            let newer = try list(hasEnded ? "ended" : "in_committee", ended: hasEnded)
            let second = await store.loadStages(for: newer)
            XCTAssertEqual(second, .everyBill)
            let whole = hasEnded ? ["BILLS-119hr77", "BILLS-119hr90"] : ["BILLS-119hr90"]
            XCTAssertEqual(guids(newer, in: store), whole)

            older.answer(try XCTUnwrap(self.server()[Self.congress119]))
            _ = await first.value
            XCTAssertEqual(guids(newer, in: store), whole, "ended: \(hasEnded)")
        }
    }

    /// The bill page's stamp needs the day a bill was introduced, which only its row says: a bill opened from a list has
    /// one, also when it is not in the recent file.
    func testABillOpenedFromAListHasTheFactsOfItsRow() async throws {
        let store = store(server())
        _ = await store.loadStages(for: try list("in_committee"))
        guard case .ready(let content) = await store.bill("BILLS-119hr12") else { return XCTFail("the bill opens") }
        XCTAssertEqual(content.bill.manifestFacts?.introducedDate, "2026-02-03")
    }

    // MARK: - When it doesn't load

    func testEachFailureOfAListHasItsWords() async throws {
        for (reply, words) in [
            (.status(429), Self.tooMany),
            (.failure(URLError(.notConnectedToInternet)), Self.offline),
            (.status(503), "We couldn't load every bill right now. Try again in a moment.")
        ] as [(PublicBillsServer.Reply, String)] {
            for path in [Self.index, Self.congress119] {
                let server = server()
                server[path] = reply
                let store = store(server)
                let committee = try list("in_committee")
                let failed = await store.loadStages(for: committee)
                XCTAssertEqual(failed, .failed(message: path == Self.index ? words.replacingOccurrences(of: "every bill", with: "the bills") : words), path)
                XCTAssertNil(store.stages(for: committee))

                // Try again reads the index first, however new it is: it may name another file by now.
                server[path] = self.server()[path]
                server.forgetRequests()
                let retried = await store.loadStages(for: committee, isRetry: true)
                XCTAssertEqual(retried, .everyBill)
                XCTAssertEqual(server.paths.first, Self.index)
                XCTAssertEqual(guids(committee, in: store).count, 2)
            }
        }
    }

    /// With browsing off, or the list left before it came, there is nothing to say.
    func testAListThatIsSwitchedOffOrLeftIsNoFailure() async throws {
        let server = server()
        let store = store(server)
        let committee = try list("in_committee")
        _ = await store.loadStages(for: committee)
        server[Self.index] = .ok(Fixture.index(browseEnabled: false))
        let off = await store.loadStages(for: committee, isRetry: true)
        XCTAssertNil(off)
        XCTAssertTrue(store.isClosed)
        XCTAssertNil(store.stages(for: committee))
        XCTAssertTrue(store.stageCongresses.isEmpty)

        server[Self.index] = self.server()[Self.index]
        server[Self.congress119] = .failure(URLError(.cancelled))
        let left = await store.loadStages(for: committee, isRetry: true)
        XCTAssertNil(left)
    }

    /// With no connection the lists come from the files saved last, as the list of Browse does.
    func testASavedListOpensWithoutAConnection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let server = server()
        let committee = try list("in_committee")
        _ = await store(server, savingIn: directory).loadStages(for: committee)
        for path in [Self.index, Self.recent, Self.congress119] { server[path] = .failure(URLError(.notConnectedToInternet)) }

        let store = store(server, savingIn: directory)
        let coverage = await store.loadStages(for: committee)
        XCTAssertEqual(coverage, .everyBill)
        XCTAssertEqual(guids(committee, in: store).count, 2)
        XCTAssertEqual(store.problem, Self.offline, "the screen under the list says so")
    }

    // MARK: - The noon a Congress ends

    /// The index decides which words apply, whatever the phone's clock says, and the lists and the stamps on their cards go
    /// by the same answer. The two disagree for up to half an hour after noon on January 3, and as long as a clock is wrong.
    func testTheIndexDecidesWhetherACongressHasEnded() async throws {
        let noon = CongressCalendar.endTime(ofCongress: 119)
        for (clock, hasEnded) in [(noon.addingTimeInterval(20 * 60), false), (noon.addingTimeInterval(-20 * 60), true), (noon, true), (noon.addingTimeInterval(-1), false)] {
            CongressCalendar.clock = { clock }
            let groups = hasEnded ? ["ended": 3, "passed_one": 1] : ["in_committee": 2, "waiting": 1, "passed_one": 1]
            let store = store(server(Fixture.index(ended: hasEnded ? [119] : [], groups: [119: groups])))
            await store.load()
            XCTAssertEqual(store.stageCongresses.map(\.hasEnded), [hasEnded])
            let list = try list(hasEnded ? "ended" : "in_committee", ended: hasEnded)
            _ = await store.loadStages(for: list)
            XCTAssertEqual(guids(list, in: store), hasEnded ? ["BILLS-119hr77", "BILLS-119s88", "BILLS-119hr12"] : ["BILLS-119s88", "BILLS-119hr12"])
            // The row and the list agree, group by group.
            XCTAssertEqual(counts(store)?.filter { $0.value > 0 }, groups)
            let stages = try XCTUnwrap(store.stages(for: list))
            for place in try XCTUnwrap(stages.groups[list.group.group]) {
                let card = BrowseStageGroupScreen.content(of: stages.bills.bills[place.position], in: stages, latestStep: place.latestStep)
                XCTAssertEqual(card.endedCongress, hasEnded ? 119 : nil, "\(card.numbers), \(clock)")
                XCTAssertEqual(card.congressTag, hasEnded ? "119th" : nil)
            }
        }
    }

    /// The index can move on between the tap and the list: it still opens as the group that was tapped, in its words and with
    /// its bills. The rows have the new groups by then. For someone who comes back to it, it goes by the index.
    func testAListKeepsTheGroupThatWasTapped() async throws {
        let server = server()
        let store = store(server)
        await store.load()
        let waiting = try list("waiting")

        server[Self.index] = .ok(Fixture.index(ended: [119], groups: [119: ["ended": 3, "passed_one": 1]]))
        now += 6 * 60
        let coverage = await store.loadStages(for: waiting)
        XCTAssertEqual(coverage, .everyBill)
        XCTAssertEqual(guids(waiting, in: store), ["BILLS-119hr77"])
        XCTAssertEqual(store.stageCongresses.map(\.hasEnded), [true])
        XCTAssertEqual(counts(store), ["ended": 3, "passed_one": 1])

        // The same list later has the ended Congress's bills, though the files are the same.
        let ended = try list("ended", ended: true)
        XCTAssertEqual(store.current(waiting), ended)
        _ = await store.loadStages(for: waiting, isBack: true)
        XCTAssertEqual(guids(ended, in: store).count, 3)
        XCTAssertNil(store.stages(for: waiting))
    }

    /// The table moves all the bills of a group to one group when the Congress ends, so an open list has one to go to.
    func testEachGroupsBillsGoToOneGroupAtTheEnd() throws {
        for stage in Self.table.stages {
            XCTAssertEqual(try list(stage.group).onceEnded, try list(stage.endedGroup, ended: true), stage.stage)
        }
        for group in Self.table.endedGroups { XCTAssertNil(try list(group.group, ended: true).onceEnded) }
    }

    func testTheNearestTimeOnTheRightSideOfTheEnd() {
        let noon = CongressCalendar.endTime(ofCongress: 119)
        let (before, after) = (noon.addingTimeInterval(-3600), noon.addingTimeInterval(3600))
        XCTAssertEqual(CongressCalendar.time(near: before, whenCongress: 119, hasEnded: false), before)
        XCTAssertEqual(CongressCalendar.time(near: before, whenCongress: 119, hasEnded: true), noon)
        XCTAssertEqual(CongressCalendar.time(near: after, whenCongress: 119, hasEnded: false), noon.addingTimeInterval(-1))
        XCTAssertEqual(CongressCalendar.time(near: after, whenCongress: 119, hasEnded: true), after)
    }

    // MARK: - The rows that open it

    private func host(_ view: some View, height: CGFloat = 1600) -> AccessibilityTreeText.Host {
        AccessibilityTreeText.Host(NavigationStack { view }, size: CGSize(width: 390, height: height), settle: 0.3)
    }

    /// What `work` gives, while the run loop turns, as in `BrowseScreensTests`.
    @discardableResult
    private func wait<Value>(_ work: @escaping @MainActor () async -> Value) throws -> Value {
        var result: Value?
        Task { result = await work() }
        let deadline = Date().addingTimeInterval(30)
        while result == nil, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        return try XCTUnwrap(result, "the work did not end")
    }

    /// Under Browse's Search capsule, and on its Search screen while nothing is typed. Not while the files have no stages,
    /// and not while browsing is off.
    func testTheRowsWaitForFilesWithStages() throws {
        let cases: [(name: String, index: Data, isOffered: Bool)] = [
            ("stages", Fixture.index(), true),
            ("no stages", Fixture.index(groups: [119: ["in_committee": 0]]), false),
            ("off", Fixture.index(browseEnabled: false), false)
        ]
        for (name, index, isOffered) in cases {
            let store = store(server(index))
            try wait { await store.load() }
            for (screen, identifier) in [(AnyView(BrowseBillsView(store: store)), "browse.billStages"), (AnyView(BrowseSearchView(store: store)), "browse.search.billStages")] {
                let host = host(screen)
                defer { host.close() }
                XCTAssertEqual(host.identifier(of: Self.entry), isOffered ? identifier : nil, "\(name): \(host.text())")
                guard isOffered else { continue }
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(host.frame(of: Self.entry)).height, 44)
                XCTAssertEqual(host.traits(of: Self.entry)?.contains(.button), true)
            }
            let search = host(BrowseSearchView(store: store, searchText: "bridge"))
            defer { search.close() }
            search.run(0.5)
            XCTAssertNil(search.identifier(of: Self.entry), "a search is typed")
        }
        let store = store(server())
        try wait { await store.load() }
        let browse = host(BrowseBillsView(store: store))
        defer { browse.close() }
        let order = browse.elements().map(\.identifier).filter { $0.hasPrefix("browse.") }
        XCTAssertEqual(order, ["browse.listDate", "browse.searchEntry", "browse.billStages"])
    }

    // MARK: - From the row to a bill and back

    private struct Phone {
        let host: AccessibilityTreeText.Host
        let waitingBill: PendingAppDeepLink
        let directory: URL
        /// How many screens are on the stack, Sign in included.
        @MainActor var stack: Int { host.navigationController?.viewControllers.count ?? 0 }
    }

    /// The signed-out app on the phone's screen, in Browse.
    private func phone(_ store: BrowseStore, path: [SignedOutRoute] = [.browse]) throws -> Phone {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("browse-stages-\(UUID().uuidString)", isDirectory: true)
        let suite = directory.lastPathComponent
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let waitingBill = PendingAppDeepLink(directory: directory, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let auth = AuthManager(appAttest: FakeAppAttestManager())
        auth.cancelSignIn()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = AccessibilityTreeText.Host(
            SignedOutView(store: store, path: path, phoneAgeMark: PhoneAgeMarkStore(directory: nil), waitingBill: waitingBill)
                .environmentObject(auth)
                .environmentObject(UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())),
            size: CGSize(width: 390, height: 1600),
            settle: 0.5,
            scene: scene
        )
        return Phone(host: host, waitingBill: waitingBill, directory: directory)
    }

    private func tap(_ identifier: String, on phone: Phone, line: UInt = #line) {
        let host = phone.host
        XCTAssertTrue(host.run(untilSettled: { host.identifiers().contains(identifier) }), "\(identifier): \(host.text())", line: line)
        XCTAssertTrue(host.activate(identifier: identifier, settle: 0.3), identifier, line: line)
    }

    private func goBack(on phone: Phone, to words: String, line: UInt = #line) throws {
        try XCTUnwrap(phone.host.navigationController).popViewController(animated: true)
        XCTAssertTrue(phone.host.run(untilSettled: { phone.host.strings().contains(words) }), "\(words): \(phone.host.text())", line: line)
    }

    private static func label(_ title: String, _ count: String, _ meaning: String) -> String { "\(title), \(count). \(meaning)" }

    private static let committeeRow = label("In committee", "2 bills", "With a committee, or not yet lined up for a vote.")

    /// Browse, the groups, a list, a bill, and back through each of them. The large file is asked for when the list opens,
    /// and nothing at all of the signed-in API for any of it.
    func testFromBrowseToABillAndBack() throws {
        let signedInAPI = RecordingTransport()
        try APIClient.$current.withValue(signedInAPI.client) {
            let server = server()
            let phone = try phone(store(server))
            let host = phone.host
            defer { host.close() }
            for route in [SignedOutRoute.billStages, .billStageGroup(try list("in_committee"))] {
                XCTAssertTrue(route.isReading, "going back to it forgets a bill that waits for an account")
            }
            tap("browse.billStages", on: phone)
            XCTAssertTrue(host.run(untilSettled: { host.strings().contains(Self.committeeRow) }), host.text())
            XCTAssertEqual(host.value(ofIdentifier: "billStages.congress"), "119th Congress")
            let controls = host.elements().filter { $0.identifier.hasPrefix("billStages.") }
            XCTAssertEqual(controls.map(\.identifier), ["billStages.congress"] + Self.table.groups.map { "billStages.group.\($0.group)" })
            for control in controls { XCTAssertGreaterThanOrEqual(control.frame.height, 44, control.identifier) }
            XCTAssertEqual(server.paths, [Self.index, Self.recent])

            tap("billStages.group.in_committee", on: phone)
            XCTAssertTrue(host.run(untilSettled: { host.strings().contains("In committee, 2 bills") }), host.text())
            XCTAssertEqual(server.paths, [Self.index, Self.recent, Self.recent, Self.congress119])
            XCTAssertTrue(host.strings().contains("With a committee, or not yet lined up for a vote."), host.text())
            let cards = host.strings().filter { $0.contains("Latest step") }
            XCTAssertEqual(cards, [
                "Requires a warning before a price goes up. Senate bill 88. Latest step October 1.",
                "Pays for safer rail bridges. House bill 12. Latest step March 2."
            ])
            XCTAssertFalse(host.text().contains("Last updated"), host.text())

            XCTAssertTrue(host.activate(try XCTUnwrap(cards.last)))
            XCTAssertTrue(host.run(untilSettled: { host.strings().contains("Why it matters") }), host.text())
            XCTAssertEqual(phone.stack, 5)
            try goBack(on: phone, to: "In committee, 2 bills")
            try goBack(on: phone, to: Self.committeeRow)
            try goBack(on: phone, to: "Search bills")
            XCTAssertEqual(phone.stack, 2)
            XCTAssertEqual(server.paths, [Self.index, Self.recent, Self.recent, Self.congress119, "BILLS-119hr12"], "the way back asks for nothing")
        }
        let asked = signedInAPI.requests.flatMap { [$0.path] + ($0.queryParameters ?? [:]).values }
        XCTAssertFalse(asked.contains { $0.contains("BILLS-119hr12") }, "\(asked)")
    }

    /// A shared link opens its bill over an open list, and Back leads to the list. Nothing of either is kept.
    func testALinkOpensItsBillOverAList() throws {
        let store = store(server())
        try wait { await store.load() }
        let phone = try phone(store, path: [.browse, .billStages, .billStageGroup(try list("in_committee"))])
        let host = phone.host
        defer { host.close() }
        XCTAssertTrue(host.run(untilSettled: { host.strings().contains("In committee, 2 bills") }), host.text())
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: phone.directory.path)) ?? [], [])

        phone.waitingBill.save("BILLS-119hr77", waitingFor: .browse)
        NotificationCenter.default.post(name: .billboardDidReceiveBillDeepLink, object: nil)
        XCTAssertTrue(host.run(untilSettled: { phone.stack == 5 && host.strings().contains("Why it matters") }), host.text())
        XCTAssertTrue(host.text().contains("Funds rural health clinics"), host.text())
        XCTAssertNil(phone.waitingBill.consume(), "the link is forgotten")
        try goBack(on: phone, to: "In committee, 2 bills")
    }

    /// Opening Search brings the keyboard up. Coming back from Where bills stand doesn't, when it was put away before.
    func testSearchBringsTheKeyboardUpOnce() throws {
        let phone = try phone(store(server()), path: [.browse, .search])
        let host = phone.host
        defer { host.close() }
        func field(in view: UIView) -> UISearchTextField? {
            (view as? UISearchTextField) ?? view.subviews.lazy.compactMap { field(in: $0) }.first
        }
        func isTyping() -> Bool { field(in: host.window)?.isFirstResponder == true }
        XCTAssertTrue(host.run(untilSettled: { isTyping() }), "opening Search")
        field(in: host.window)?.resignFirstResponder()
        XCTAssertTrue(host.run(until: { !isTyping() }))
        tap("browse.search.billStages", on: phone)
        XCTAssertTrue(host.run(untilSettled: { host.strings().contains(Self.committeeRow) }), host.text())
        try goBack(on: phone, to: Self.entry)
        host.run(0.6)
        XCTAssertNotNil(field(in: host.window), "precondition: on Search again")
        XCTAssertFalse(isTyping())
    }

    /// The Congress ends while someone reads a list. It keeps its words and bills under their eyes, the rows under it have the
    /// ended Congress's groups, and the screen stays on that Congress though the next one has bills now.
    func testACongressThatEndsWithItsListOpen() throws {
        let server = server()
        let store = store(server)
        let phone = try phone(store)
        let host = phone.host
        defer { host.close() }
        tap("browse.billStages", on: phone)
        tap("billStages.group.waiting", on: phone)
        XCTAssertTrue(host.run(untilSettled: { host.strings().contains("Waiting for a vote, 1 bill") }), host.text())

        CongressCalendar.clock = { CongressCalendar.endTime(ofCongress: 119).addingTimeInterval(60) }
        server[Self.index] = .ok(Fixture.index(
            congresses: Self.bothCongresses, ended: [119], groups: [120: ["in_committee": 5], 119: ["ended": 3, "passed_one": 1]]
        ))
        now += 6 * 60
        try wait { await store.loadIfNeeded() }
        host.run(0.3)
        XCTAssertTrue(host.strings().contains("Waiting for a vote, 1 bill"), host.text())
        XCTAssertFalse(host.text().localizedCaseInsensitiveContains("ended"), host.text())

        let ended = Self.table.endedGroups[0]
        try goBack(on: phone, to: Self.label(ended.title, "3 bills", ended.meaning))
        XCTAssertEqual(host.value(ofIdentifier: "billStages.congress"), "119th Congress")
        XCTAssertFalse(host.identifiers().contains("billStages.group.waiting"))
        tap("billStages.group.ended", on: phone)
        XCTAssertTrue(host.run(untilSettled: { host.strings().contains("Ended without passing, 3 bills") }), host.text())
        XCTAssertTrue(host.text().contains("Ended with the 119th Congress"), host.text())
    }

    /// Someone leaves the app with a list open, and the Congress ends. When they come back the list goes by the new index:
    /// the group its bills are in now, in that group's words, with the stamps of an ended Congress.
    func testAListGoesByTheIndexWhenSomeoneComesBackToTheApp() throws {
        let ended = Self.table.endedGroups[0]
        for group in ["in_committee", "waiting"] {
            let server = server()
            let store = store(server)
            let phase = Phase()
            try wait { await store.load() }
            let tapped = try list(group)
            let host = host(InPhase(phase: phase, screen: AnyView(BrowseStageGroupScreen(list: tapped, store: store))))
            defer { host.close() }
            XCTAssertTrue(host.run(until: { host.strings().contains { $0.hasPrefix("\(tapped.group.title), ") } }), host.text())

            phase.phase = .background
            host.run(0.2)
            let reply = PublicBillsServer.HeldReply()
            server[Self.index] = .ok(Fixture.index(congresses: [(119, Self.newerFile)], ended: [119], groups: [119: ["ended": 3, "passed_one": 1]]))
            server["v1/\(Self.newerFile)"] = .held(reply)
            CongressCalendar.clock = { CongressCalendar.endTime(ofCongress: 119).addingTimeInterval(8 * 3600) }
            now += 9 * 3600
            phase.phase = .active
            XCTAssertTrue(host.run(until: { host.strings().contains(ended.title) && host.strings().contains(BillStagesScreen.loadingText) }), host.text())
            XCTAssertFalse(host.text().contains("No bills here yet."), host.text())
            reply.answer(try XCTUnwrap(self.server()[Self.congress119]))
            XCTAssertTrue(host.run(until: { host.strings().contains("\(ended.title), 3 bills") }), host.text())
            XCTAssertTrue(host.strings().contains(ended.meaning), host.text())
            XCTAssertFalse(host.text().contains(tapped.group.meaning), host.text())
            XCTAssertEqual(host.strings().filter { $0.contains("Latest step") && $0.contains("Ended with the 119th Congress") }.count, 3, host.text())
            XCTAssertEqual(server.paths.filter { $0 == "v1/\(Self.newerFile)" }.count, 1)
        }
    }

    /// The same when the Congress ends with a bill open over the list: the list goes by the index on the way back to it, and
    /// the groups under it agree.
    func testAListGoesByTheIndexOnTheWayBackFromABill() throws {
        let server = server()
        let store = store(server)
        let phone = try phone(store)
        let host = phone.host
        defer { host.close() }
        tap("browse.billStages", on: phone)
        tap("billStages.group.in_committee", on: phone)
        XCTAssertTrue(host.run(untilSettled: { host.strings().contains("In committee, 2 bills") }), host.text())
        XCTAssertTrue(host.activate(try XCTUnwrap(host.strings().first { $0.hasPrefix("Pays for safer rail bridges. ") })))
        XCTAssertTrue(host.run(untilSettled: { phone.stack == 5 && host.strings().contains("Why it matters") }), host.text())

        CongressCalendar.clock = { CongressCalendar.endTime(ofCongress: 119).addingTimeInterval(60) }
        server[Self.index] = .ok(Fixture.index(ended: [119], groups: [119: ["ended": 3, "passed_one": 1]]))
        now += 6 * 60
        let ended = Self.table.endedGroups[0]
        try goBack(on: phone, to: "\(ended.title), 3 bills")
        XCTAssertEqual(phone.stack, 4)
        try goBack(on: phone, to: Self.label(ended.title, "3 bills", ended.meaning))
    }

    /// The Congress someone sees is the newest one until they pick one or open a list: the copy of the index saved last can
    /// be from before the new Congress had bills.
    func testTheScreenFollowsTheNewestCongress() throws {
        let server = server()
        let store = store(server)
        try wait { await store.load() }
        let host = host(BrowseStagesScreen(store: store))
        defer { host.close() }
        XCTAssertEqual(host.value(ofIdentifier: "billStages.congress"), "119th Congress")
        server[Self.index] = .ok(Fixture.index(congresses: Self.bothCongresses, ended: [119], groups: [120: ["in_committee": 5], 119: ["ended": 3]]))
        try wait { await store.load() }
        XCTAssertTrue(host.run(until: { host.value(ofIdentifier: "billStages.congress") == "120th Congress" }), host.text())
    }

    // MARK: - A list's states

    /// A list whose bills are not here never says that there are none, however its last load ended.
    func testAListWithoutItsBillsDoesNotSayThatThereAreNone() throws {
        let server = server()
        let store = store(server)
        let host = host(BrowseStageGroupScreen(list: try list("waiting"), store: store))
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.strings().contains("Waiting for a vote, 1 bill") }), host.text())
        server[Self.index] = .ok(Fixture.index(ended: [119]))
        now += 6 * 60
        let ended = try list("ended", ended: true)
        try wait { await store.loadStages(for: ended) }
        host.run(0.3)
        XCTAssertFalse(host.text().contains("No bills here yet."), host.text())
    }

    /// While the file downloads the list says so, with no count and without saying that there are none.
    func testAListSaysThatItIsLoading() throws {
        let server = server()
        let reply = PublicBillsServer.HeldReply()
        server[Self.congress119] = .held(reply)
        let host = host(BrowseStageGroupScreen(list: try list("approved"), store: store(server)))
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.strings().contains(BillStagesScreen.loadingText) }), host.text())
        XCTAssertTrue(host.strings().contains("Approved"), "no count yet: \(host.text())")
        XCTAssertFalse(host.text().contains("No bills here yet."), host.text())
        reply.answer(try XCTUnwrap(self.server()[Self.congress119]))
        XCTAssertTrue(host.run(until: { host.strings().contains("Nothing yet. No bills here yet.") }), host.text())
        XCTAssertFalse(host.strings().contains(BillStagesScreen.loadingText))
    }

    /// Too many requests, no connection and browsing switched off, each in the words Browse has for it, on a list and on the
    /// groups. Try again works from both.
    func testEachStateSaysItsWords() throws {
        for (path, reply, words) in [
            (Self.congress119, .status(429), Self.tooMany),
            (Self.congress119, .failure(URLError(.notConnectedToInternet)), Self.offline),
            (Self.index, .ok(Fixture.index(browseEnabled: false)), Self.closed)
        ] as [(String, PublicBillsServer.Reply, String)] {
            let server = server()
            server[path] = reply
            let host = host(BrowseStageGroupScreen(list: try list("in_committee"), store: store(server)))
            defer { host.close() }
            XCTAssertTrue(host.run(until: { host.text().contains(words) }), host.text())
            XCTAssertFalse(host.strings().contains("In committee, 2 bills"))
            server[path] = self.server()[path]
            XCTAssertTrue(host.activate("Try again"), host.text())
            XCTAssertTrue(host.run(until: { host.strings().contains("In committee, 2 bills") }), host.text())
            XCTAssertFalse(host.text().contains(words))
        }
        for (reply, words) in [(.status(429), Self.tooMany), (.ok(Fixture.index(browseEnabled: false)), Self.closed)] as [(PublicBillsServer.Reply, String)] {
            let server = server()
            let store = store(server)
            try wait { await store.load() }
            server[Self.index] = reply
            now += 6 * 60
            let host = host(BrowseStagesScreen(store: store))
            defer { host.close() }
            XCTAssertTrue(host.run(until: { host.text().contains(words) }), host.text())
            XCTAssertEqual(host.strings().contains(Self.committeeRow), words == Self.tooMany, "the counts from before stay, but not while browsing is off")
            server[Self.index] = self.server()[Self.index]
            XCTAssertTrue(host.activate("Try again"), host.text())
            XCTAssertTrue(host.run(until: { host.strings().contains(Self.committeeRow) && !host.text().contains(words) }), host.text())
        }
    }

    /// What a screen sees when the app goes to the background and comes back.
    private final class Phase: ObservableObject {
        @Published var phase = ScenePhase.active
    }

    private struct InPhase: View {
        @ObservedObject var phase: Phase
        let screen: AnyView
        var body: some View { screen.environment(\.scenePhase, phase.phase) }
    }

    /// Back in the app after a while, an open list and the groups read the index again, and the list its newer bills.
    func testComingBackToTheAppBringsTheNewerBills() throws {
        let committee = try list("in_committee")
        let newer = Self.label("In committee", "4 bills", "With a committee, or not yet lined up for a vote.")
        for isList in [true, false] {
            let server = server()
            let store = store(server)
            let phase = Phase()
            try wait { await store.load() }
            let screen = isList ? AnyView(BrowseStageGroupScreen(list: committee, store: store)) : AnyView(BrowseStagesScreen(store: store))
            let host = host(InPhase(phase: phase, screen: screen))
            defer { host.close() }
            XCTAssertTrue(host.run(until: { host.strings().contains(isList ? "In committee, 2 bills" : Self.committeeRow) }), host.text())

            phase.phase = .background
            host.run(0.2)
            server[Self.index] = .ok(Fixture.index(recent: Fixture.newerRecentFile, groups: [119: ["in_committee": 4]]))
            server["v1/\(Fixture.newerRecentFile)"] = .ok(Fixture.file([row("BILLS-119hr90", "Opens a park", "committee")]))
            now += 60 * 60
            phase.phase = .active
            XCTAssertTrue(host.run(until: { host.strings().contains(isList ? "In committee, 4 bills" : newer) }), host.text())
        }
    }

    /// Browsing goes off with a list open and is on again later: the list says that it is loading, not that it has no
    /// bills. When the files lose their stages instead, the groups go, and the screen says that there is nothing yet.
    func testAnOpenScreenFollowsTheIndex() throws {
        let server = server()
        let store = store(server)
        let phase = Phase()
        func comeBack(_ host: AccessibilityTreeText.Host, to index: Data) {
            phase.phase = .background
            host.run(0.2)
            server[Self.index] = .ok(index)
            now += 60 * 60
            phase.phase = .active
        }
        let list = host(InPhase(phase: phase, screen: AnyView(BrowseStageGroupScreen(list: try list("in_committee"), store: store))))
        defer { list.close() }
        XCTAssertTrue(list.run(until: { list.strings().contains("In committee, 2 bills") }), list.text())
        comeBack(list, to: Fixture.index(browseEnabled: false))
        XCTAssertTrue(list.run(until: { list.text().contains(Self.closed) }), list.text())

        let reply = PublicBillsServer.HeldReply()
        server[Self.congress119] = .held(reply)
        comeBack(list, to: Fixture.index())
        XCTAssertTrue(list.run(until: { !list.text().contains(Self.closed) }), list.text())
        XCTAssertTrue(list.strings().contains(BillStagesScreen.loadingText), list.text())
        XCTAssertFalse(list.text().contains("No bills here yet."), list.text())
        reply.answer(try XCTUnwrap(self.server()[Self.congress119]))
        XCTAssertTrue(list.run(until: { list.strings().contains("In committee, 2 bills") }), list.text())

        let groups = host(InPhase(phase: phase, screen: AnyView(BrowseStagesScreen(store: store))))
        defer { groups.close() }
        XCTAssertTrue(groups.strings().contains(Self.committeeRow), groups.text())
        comeBack(groups, to: Fixture.index(groups: [119: ["in_committee": 0]]))
        XCTAssertTrue(groups.run(until: { groups.text().contains("Nothing here yet") }), groups.text())
        XCTAssertFalse(groups.identifiers().contains("billStages.congress"))
    }

    // MARK: - Many bills

    /// 61 bills show 50 at a time, the newest step first and the ceremonial one last.
    func testAListShowsFiftyAtATime() throws {
        let many: [[String: Any]] = (1...61).map { (number: Int) -> [String: Any] in
            let day = String(format: "2026-%02d-%02d", 1 + number / 28, 1 + number % 28)
            let more: [String: Any] = number == 61 ? ["isCommemorative": true] : [:]
            return row("BILLS-119hr\(number)", "Committee bill \(number)", "committee", on: day, more)
        }
        let server = server()
        server[Self.congress119] = .ok(Fixture.file(many))
        server[Self.recent] = .ok(Fixture.file([]))
        let host = host(BrowseStageGroupScreen(list: try list("in_committee"), store: store(server)), height: 14_000)
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.strings().contains("In committee, 61 bills") }), host.text())
        func listed() -> [Int] {
            host.strings().compactMap { text in
                text.range(of: #"^Committee bill \d+"#, options: .regularExpression).flatMap { Int(text[$0].split(separator: " ").last ?? "") }
            }
        }
        let expected = Array((1...60).reversed()) + [61]
        XCTAssertEqual(listed(), Array(expected.prefix(50)))
        XCTAssertTrue(host.activate("Show 11 more", settle: 0.5), host.text())
        XCTAssertTrue(host.run(until: { listed().count == 61 }), "\(listed().count)")
        XCTAssertEqual(listed(), expected)
        XCTAssertFalse(host.identifiers().contains("billStages.showMore"))
    }

    /// Reading, laying over and sorting 20,000 bills happens off the main actor, and showing a page of them takes no time.
    func testTwentyThousandBillsLeaveTheMainThreadFree() async throws {
        let stages = Self.table.stages.map(\.stage)
        let many: [[String: Any]] = (1...20_000).map { (number: Int) -> [String: Any] in
            let type = number % 3 == 0 ? "s" : "hr"
            let stage = number % 9 == 0 ? stages[number % 12] : "committee"
            let day = String(format: "2026-%02d-%02d", 1 + number % 12, 1 + number % 28)
            return row("BILLS-119\(type)\(number)", "Bill \(number)", stage, on: day)
        }
        let pairs: [[String]] = (1...400).map { (number: Int) -> [String] in
            ["BILLS-119hr\(number * 6 + 1)", "BILLS-119s\(number * 6 + 3)"]
        }
        let server = server()
        server[Self.congress119] = .ok(Fixture.file(many, pairs: pairs))
        let committee = try list("in_committee")
        let clock = ContinuousClock()
        var store = store(server)
        var times: [(longest: Duration, total: Duration)] = []
        // Work on the main thread shows every time. Something else on a busy machine can hold it up once, so there are 3 tries.
        repeat {
            store = self.store(server)
            await store.load()
            var isLoaded = false
            let loading = Task { [store] in
                _ = await store.loadStages(for: committee)
                isLoaded = true
            }
            let start = clock.now
            var last = start
            var longest = Duration.zero
            while !isLoaded {
                await Task.yield()
                let now = clock.now
                longest = max(longest, now - last)
                last = now
            }
            await loading.value
            times.append((longest, clock.now - start))
            XCTAssertEqual(counts(store)?.values.reduce(0, +), 20_000 - 400, "each pair once, and H.R. 77, which is in both files")
            // Against the same machine's time for the whole: a slow machine is slow at both. Reading, preparing and sorting the
            // bills each take longer than a twentieth of it.
        } while times.allSatisfy({ $0.longest * 20 >= $0.total }) && times.count < 3

        let page = clock.measure {
            guard let stages = store.stages(for: committee) else { return XCTFail("loaded") }
            for place in (stages.groups["in_committee"] ?? []).prefix(50) {
                _ = BrowseStageGroupScreen.content(of: stages.bills.bills[place.position], in: stages, latestStep: place.latestStep)
            }
        }
        let note = XCTAttachment(string: "longest the main actor waited, and the whole load: \(times), a page of a list \(page)")
        note.name = "browse-stages-20000-bills"
        note.lifetime = .keepAlways
        add(note)
        XCTAssertTrue(times.contains { $0.longest * 20 < $0.total }, "\(times)")
        XCTAssertLessThan(page, .milliseconds(100))
    }

    // MARK: - Drawings

    /// Every new or changed screen in light and dark, at the default and the largest text size, for review.
    func testRenders() throws {
        func loaded(_ change: (PublicBillsServer) -> Void = { _ in }) throws -> BrowseStore {
            let server = server(Fixture.index(congresses: Self.bothCongresses, ended: [119], groups: [
                120: ["in_committee": 4_212, "waiting": 96, "passed_one": 118, "approved": 41, "rejected": 0],
                119: ["ended": 18_500, "passed_one": 840, "approved": 690, "rejected": 30]
            ], lastCheckedAt: "2027-02-18T01:40:00.000Z"))
            server[Self.recent] = .ok(Fixture.file([
                row("BILLS-120hr2", "Expands rural health clinics and pays for new ambulances", "reported", on: "2027-02-14", ["introducedDate": "2027-01-06"]),
                row("BILLS-120hr3", "Repairs bridges on farm roads", "committee", on: "2027-02-10", ["introducedDate": "2027-01-07"]),
                row("BILLS-120s4", "Repairs bridges on farm roads", "committee", on: "2027-02-10", ["introducedDate": "2027-01-07"]),
                row("BILLS-120hres9", "Supports naming a week in April for libraries", "committee", on: "2027-02-16", ["introducedDate": "2027-02-01", "isCommemorative": true])
            ], pairs: [["BILLS-120hr3", "BILLS-120s4"]]))
            server[Self.congress120] = .ok(Fixture.file([]))
            change(server)
            let store = store(server)
            try wait { await store.load() }
            return store
        }
        CongressCalendar.clock = { Date(timeIntervalSince1970: 1_803_000_000) }
        let unopened = try loaded()
        let open = try loaded()
        let committee = try list("in_committee", 120)
        try wait { await open.loadStages(for: committee) }
        let ended = try list("ended", ended: true)
        try wait { await open.loadStages(for: ended) }
        let busy = try loaded { $0[Self.congress120] = .status(429) }
        let closed = try loaded { $0[Self.index] = .ok(Fixture.index(browseEnabled: false)) }
        let slow = try loaded { $0[Self.congress120] = .held(PublicBillsServer.HeldReply()) }
        let screens: [(name: String, view: AnyView, height: (normal: CGFloat, largest: CGFloat))] = [
            ("browse", AnyView(BrowseBillsView(store: unopened)), (900, 2700)),
            ("search", AnyView(BrowseSearchView(store: open)), (500, 1100)),
            ("screen", AnyView(BrowseStagesScreen(store: unopened)), (700, 2200)),
            ("screen-closed", AnyView(BrowseStagesScreen(store: closed)), (500, 1100)),
            ("list", AnyView(BrowseStageGroupScreen(list: committee, store: open)), (740, 2700)),
            ("ended-list", AnyView(BrowseStageGroupScreen(list: ended, store: open)), (900, 2700)),
            ("empty-list", AnyView(BrowseStageGroupScreen(list: try list("approved", 120), store: open)), (500, 1000)),
            ("list-loading", AnyView(BrowseStageGroupScreen(list: committee, store: slow)), (400, 900)),
            ("list-too-many-requests", AnyView(BrowseStageGroupScreen(list: committee, store: busy)), (600, 1800)),
            ("list-closed", AnyView(BrowseStageGroupScreen(list: committee, store: closed)), (500, 1100))
        ]
        for (name, view, height) in screens {
            for (style, styleName) in [(UIUserInterfaceStyle.light, "light"), (.dark, "dark")] {
                for (size, sizeName, tall) in [(DynamicTypeSize.large, "default", height.normal), (.accessibility5, "AX5", height.largest)] {
                    let image = try HostedRender.image(
                        NavigationStack { view }.environment(\.dynamicTypeSize, size), width: 390, height: tall, style: style, scale: 2, settle: 0.6
                    )
                    let attachment = XCTAttachment(image: UIImage(cgImage: image))
                    attachment.name = "stages-in-browse-\(name)-\(styleName)-\(sizeName)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
    }
}
