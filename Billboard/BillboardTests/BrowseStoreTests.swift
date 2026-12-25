import XCTest
@testable import Billboard

/// What reading without an account loads and when (`BrowseStore`), against made-up public files (`PublicBillsServer`).
/// Every test also checks that nothing went to the signed-in API.
@MainActor
final class BrowseStoreTests: XCTestCase {
    private typealias Fixture = PublicBillsFixture

    private let index = "v1/index.json"
    private let recent = "v1/\(PublicBillsFixture.recentFile)"
    private let congress119 = "v1/\(PublicBillsFixture.congress119File)"
    private let congress120 = "v1/\(PublicBillsFixture.congress120File)"

    /// 2026-11-20T17:00:00Z, 20 minutes after the index's "last checked".
    private var now = BillboardTestBundle.pinnedCongressDate
    private let signedInAPI = RecordingTransport()

    private func row(_ guid: String, _ title: String, _ updatedAt: String, _ more: [String: Any] = [:]) -> [String: Any] {
        Fixture.row(guid, title: title, updatedAt: "\(updatedAt)T10:00:00.000Z", more)
    }

    private func server() -> PublicBillsServer {
        PublicBillsServer([
            index: .ok(Fixture.index()),
            recent: .ok(Fixture.file([
                row("BILLS-119hr5", "Changes a school lunch rule", "2026-11-19", ["introducedDate": "2026-11-17"]),
                row("BILLS-119s7", "Extends a bridge deadline", "2026-11-18"),
                row("BILLS-119hr1", "Funds rural clinics", "2026-11-17", ["billStatus": "Passed", "passedHouseOn": "2026-11-17"])
            ], pairs: [["BILLS-119hr3", "BILLS-119s7"]])),
            congress119: .ok(Fixture.file([
                row("BILLS-119hr1", "Funds rural clinics", "2026-10-01"),
                row("BILLS-119hr3", "Extends a bridge deadline", "2026-05-01", ["billStatus": "Passed", "passedHouseOn": "2026-05-01"]),
                row("BILLS-119hr8", "Names a post office", "2026-04-01", ["shortTitles": ["Main Street Mail Act"]]),
                row("BILLS-119s7", "Extends a bridge deadline", "2026-03-01")
            ], pairs: [["BILLS-119hr3", "BILLS-119s7"]]))
        ])
    }

    private func store(_ server: PublicBillsServer, savingIn directory: URL? = nil, ignoresSwitch: Bool = false) -> BrowseStore {
        BrowseStore(service: server.service(savingIn: directory), ignoresSwitch: { ignoresSwitch }, now: { self.now })
    }

    /// Waits until `isTrue`, while the loads that were started go on.
    private func wait(until isTrue: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !isTrue(), Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isTrue())
    }

    /// Runs `body` with a signed-in API that records, and fails when anything was asked of it.
    private func withoutTheSignedInAPI(_ body: () async throws -> Void) async rethrows {
        try await APIClient.$current.withValue(signedInAPI.client) { try await body() }
        XCTAssertEqual(signedInAPI.requests, [])
    }

    private func temporaryDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func titles(_ bills: BrowseBills?) -> [String]? {
        bills?.listed.map(\.title)
    }

    // MARK: - The list

    func testTheListOpensOnTheRecentFileNewestChangeFirst() async {
        await withoutTheSignedInAPI {
            let server = server()
            let store = store(server)
            await store.loadIfNeeded()

            XCTAssertEqual(titles(store.recent), ["Changes a school lunch rule", "Extends a bridge deadline", "Funds rural clinics"])
            XCTAssertEqual(store.lastChecked, FlexibleISO8601.parse("2026-11-20T16:40:00.000Z"))
            XCTAssertFalse(store.isListOld)
            XCTAssertNil(store.problem)
            // The Congress's file is large: only Search and the lists of Where bills stand ask for it.
            XCTAssertEqual(server.paths, [index, recent])

            // Showing the screen again a moment later asks nothing.
            now += 4 * 60
            await store.loadIfNeeded()
            XCTAssertEqual(server.requests.count, 2)
            now += 2 * 60
            await store.loadIfNeeded()
            XCTAssertEqual(server.paths, [index, recent, index], "the recent file has the same name")
        }
    }

    /// The cards show what a signed-in card shows of the bill, and nothing about anyone: no tag for a topic, no sponsor
    /// and no mark.
    func testACardShowsTheBillAndNothingOfAPerson() async throws {
        let store = store(server())
        await store.load()
        let list = try XCTUnwrap(store.recent)
        let new = BrowseBillCards.content(of: list.card(for: list.listed[0]))
        XCTAssertEqual(new.numbers, ["H.R. 5"])
        XCTAssertEqual(new.stamp, .docket(status: .new, showsNew: true))
        XCTAssertEqual(new.tags, [])
        XCTAssertNil(new.sponsor)
        XCTAssertFalse(new.isWatched)
        let passed = BrowseBillCards.content(of: list.card(for: list.listed[2]))
        XCTAssertEqual(passed.passedChamber, .house)
    }

    /// "Bills as of" stands out once the server has not checked the list for 3 hours.
    func testAnOldListIsMarkedOld() async {
        let server = server()
        server[index] = .ok(Fixture.index(lastCheckedAt: "2026-11-20T13:59:00.000Z"))
        let store = store(server)
        await store.load()
        XCTAssertTrue(store.isListOld)
        XCTAssertNotNil(store.recent)
        XCTAssertNil(store.problem)
    }

    // MARK: - The switch

    func testTheSwitchClosesBrowseAndTestBuildsIgnoreIt() async {
        let server = server()
        server[index] = .ok(Fixture.index(browseEnabled: false))
        let closed = store(server)
        await closed.load()
        XCTAssertTrue(closed.isClosed)
        XCTAssertNil(closed.recent)
        XCTAssertEqual(server.paths, [index], "nothing else is asked for")
        guard case .closed = await closed.bill("BILLS-119hr5") else { return XCTFail("one bill is closed too") }
        await closed.loadEveryBill()
        XCTAssertNil(closed.everyBill)
        XCTAssertEqual(server.paths, [index])

        let testBuild = store(server, ignoresSwitch: true)
        await testBuild.load()
        XCTAssertFalse(testBuild.isClosed)
        XCTAssertEqual(testBuild.recent?.listed.count, 3)
        // The unit tests run a debug build.
        let isIgnored = await BrowseSwitch.isIgnoredByThisBuild()
        XCTAssertTrue(isIgnored)
    }

    func testSwitchingOffClosesAnOpenListAndSwitchingOnOpensItAgain() async {
        let server = server()
        let directory = temporaryDirectory()
        let store = store(server, savingIn: directory)
        await store.load()
        XCTAssertNotNil(store.recent)

        server[index] = .ok(Fixture.index(browseEnabled: false))
        await store.load()
        XCTAssertTrue(store.isClosed)
        XCTAssertNil(store.recent)
        XCTAssertNil(store.lastChecked, "no \"Bills as of\" over no bills")

        // The next start with no connection: the copy that was saved last says it is off, so its bills don't show.
        server[index] = .failure(URLError(.notConnectedToInternet))
        let next = self.store(server, savingIn: directory)
        await next.load()
        XCTAssertNil(next.recent)
        XCTAssertNotNil(next.problem)

        server[index] = .ok(Fixture.index())
        await store.load()
        XCTAssertFalse(store.isClosed)
        XCTAssertNotNil(store.recent)
    }

    // MARK: - When it doesn't load

    func testEachFailureHasItsWords() async {
        let cases: [(PublicBillsServer.Reply, String)] = [
            (.status(429), "A lot of people are reading right now. Try again in a minute."),
            (.failure(URLError(.notConnectedToInternet)), "Can't reach Billboard right now. Check your connection and try again."),
            (.status(503), "We couldn't load the bills right now. Try again in a moment.")
        ]
        for (reply, words) in cases {
            for path in [index, recent] {
                let server = server()
                server[path] = reply
                let store = store(server)
                await store.load()
                XCTAssertEqual(store.problem, words, path)
                XCTAssertNil(store.recent)
                XCTAssertNil(store.lastChecked)

                server[path] = path == index ? .ok(Fixture.index()) : self.server()[recent]
                await store.loadIfNeeded()
                XCTAssertNil(store.problem, "a failed load is tried again")
                XCTAssertEqual(store.recent?.listed.count, 3)
            }
        }
    }

    /// With no connection the copy from last time shows, with its own time, under the reason.
    func testTheSavedListShowsWithoutAConnection() async {
        let directory = temporaryDirectory()
        let server = server()
        await store(server, savingIn: directory).load()
        server[index] = .failure(URLError(.notConnectedToInternet))
        server.forgetRequests()

        let store = store(server, savingIn: directory)
        await store.load()
        XCTAssertEqual(store.recent?.listed.count, 3)
        XCTAssertEqual(store.lastChecked, FlexibleISO8601.parse("2026-11-20T16:40:00.000Z"))
        XCTAssertEqual(store.problem, "Can't reach Billboard right now. Check your connection and try again.")
        XCTAssertEqual(server.paths, [index])
    }

    /// Two loads at once, such as coming back to the app while the first load's connection was lost: the notice of the one
    /// that failed doesn't stay over the list that came in, whichever ended first.
    func testALoadThatFailsBesideOneThatWorksLeavesNoNotice() async throws {
        for failsFirst in [true, false] {
            let server = server()
            let (first, second) = (PublicBillsServer.HeldReply(), PublicBillsServer.HeldReply())
            let store = store(server)
            server[index] = .held(first)
            let lost = Task { await store.load() }
            try await wait { server.requests.count == 1 }
            server[index] = .held(second)
            let working = Task { await store.load() }
            try await wait { server.requests.count == 2 }

            if failsFirst {
                first.answer(.failure(URLError(.networkConnectionLost)))
                await lost.value
            }
            second.answer(.ok(Fixture.index()))
            await working.value
            first.answer(.failure(URLError(.networkConnectionLost)))
            await lost.value
            XCTAssertEqual(store.recent?.bills.count, 3)
            XCTAssertNil(store.problem, "fails first: \(failsFirst)")
        }
    }

    /// A newer list that doesn't come leaves the older one with its own time, and is asked for again.
    func testANewerListThatDoesNotComeIsAskedForAgain() async {
        let server = server()
        let store = store(server)
        await store.load()
        let newer = "v1/\(Fixture.newerRecentFile)"
        server[index] = .ok(Fixture.index(recent: Fixture.newerRecentFile, lastCheckedAt: "2026-11-20T17:05:00.000Z"))
        server[newer] = .status(429)
        now += 6 * 60
        await store.loadIfNeeded()
        XCTAssertEqual(store.problem, "A lot of people are reading right now. Try again in a minute.")
        XCTAssertEqual(store.recent?.bills.count, 3)
        XCTAssertEqual(store.lastChecked, FlexibleISO8601.parse("2026-11-20T16:40:00.000Z"))

        server[newer] = .ok(Fixture.file([row("BILLS-119hr6", "Opens a park", "2026-11-20")]))
        await store.loadIfNeeded()
        XCTAssertNil(store.problem)
        XCTAssertEqual(store.recent?.bills.map(\.title), ["Opens a park"])
        XCTAssertEqual(store.lastChecked, FlexibleISO8601.parse("2026-11-20T17:05:00.000Z"))
    }

    func testLeavingTheScreenIsNotAFailure() async {
        let server = server()
        server[index] = .failure(URLError(.cancelled))
        let store = store(server)
        await store.load()
        XCTAssertNil(store.problem)
        XCTAssertNil(store.recent)
    }

    // MARK: - Pairs

    /// The recent file has only S. 7 of a pair: what H.R. 3 did isn't known there, so S. 7 stands for itself. Once every
    /// bill is in, one card stands for both, dated by the newer change.
    func testAPairIsOneCardOnceBothBillsAreIn() async throws {
        let store = store(server())
        await store.load()
        let recent = try XCTUnwrap(store.recent)
        XCTAssertEqual(BrowseBillCards.content(of: recent.card(for: recent.listed[1])).numbers, ["S. 7"])

        await store.loadEveryBill()
        let all = try XCTUnwrap(store.everyBill)
        XCTAssertEqual(all.bills.count, 5)
        let found = all.matches(try XCTUnwrap(BillsSearch.Query("bridge")))
        XCTAssertEqual(found.map(\.guid), ["BILLS-119hr3"])
        let pair = BrowseBillCards.content(of: all.card(for: found[0]))
        XCTAssertEqual(pair.numbers, ["H.R. 3", "S. 7"])
        XCTAssertEqual(pair.status, .passed)
        XCTAssertEqual(pair.tags, [.identicalBills])
        XCTAssertEqual(pair.lastUpdated, FlexibleISO8601.parse("2026-11-18T10:00:00.000Z"))
    }

    // MARK: - Search

    private func found(_ text: String, in store: BrowseStore) throws -> [String] {
        try XCTUnwrap(store.everyBill ?? store.recent).matches(XCTUnwrap(BillsSearch.Query(text))).map(\.title)
    }

    func testSearchDownloadsEveryCongressAndFindsByNumberWordsAndShortTitle() async throws {
        try await withoutTheSignedInAPI {
            let server = server()
            server[index] = .ok(Fixture.index(congresses: [(120, Fixture.congress120File), (119, Fixture.congress119File)]))
            server[congress120] = .ok(Fixture.file([row("BILLS-120hr8", "Names a bridge", "2027-01-05")]))
            let store = store(server)
            await store.load()
            XCTAssertEqual(try found("post office", in: store), [])

            await store.loadEveryBill()
            XCTAssertEqual(store.coverage, .everyBill)
            XCTAssertEqual(server.paths, [index, recent, recent, congress120, congress119])
            XCTAssertEqual(try found("H.R. 8", in: store).sorted(), ["Names a bridge", "Names a post office"])
            XCTAssertEqual(try found("clinics rural", in: store), ["Funds rural clinics"])
            XCTAssertEqual(try found("main street mail", in: store), ["Names a post office"])
            XCTAssertEqual(try found("s7", in: store), ["Extends a bridge deadline"])
            // The recent file's copy of H.R. 1 is the newer one.
            XCTAssertEqual(store.everyBill?.bill("BILLS-119hr1")?.billStatus, .passed)

            // Search opened again with the same files.
            server.forgetRequests()
            await store.loadEveryBill()
            XCTAssertEqual(server.paths, [])
        }
    }

    func testSearchKeepsWhatIsInWhenAFileFails() async throws {
        let server = server()
        server[index] = .ok(Fixture.index(congresses: [(120, Fixture.congress120File), (119, Fixture.congress119File)]))
        server[congress120] = .ok(Fixture.file([row("BILLS-120hr8", "Names a bridge", "2027-01-05")]))
        server[congress119] = .status(429)
        let store = store(server)
        await store.loadEveryBill()
        XCTAssertEqual(store.coverage, .failed(message: "A lot of people are reading right now. Try again in a minute."))
        XCTAssertEqual(try found("bridge", in: store).sorted(), ["Extends a bridge deadline", "Names a bridge"], "the recent bills of the 119th are still found")

        // Try again says at once that it is working, before the index has come.
        server[congress119] = self.server()[congress119]
        let reply = PublicBillsServer.HeldReply()
        server[index] = .held(reply)
        server.forgetRequests()
        let retry = Task { await store.loadEveryBill(isRetry: true) }
        try await wait { server.paths == [index] }
        XCTAssertEqual(store.coverage, .loading)
        reply.answer(.ok(Fixture.index(congresses: [(120, Fixture.congress120File), (119, Fixture.congress119File)])))
        await retry.value
        XCTAssertEqual(store.coverage, .everyBill)
        XCTAssertEqual(try found("post office", in: store), ["Names a post office"])
    }

    /// Search opened again after a file changed: what was found before is still found while the new files come in, and when
    /// one of them doesn't.
    func testSearchOpenedAgainLosesNoBills() async throws {
        let server = server()
        let congresses = [(number: 120, file: Fixture.congress120File), (number: 119, file: Fixture.congress119File)]
        server[index] = .ok(Fixture.index(congresses: congresses))
        server[congress120] = .ok(Fixture.file([row("BILLS-120hr8", "Names a bridge", "2027-01-05")]))
        let store = store(server)
        await store.loadEveryBill()
        XCTAssertEqual(try found("post office", in: store), ["Names a post office"])

        server[index] = .ok(Fixture.index(recent: Fixture.newerRecentFile, congresses: congresses))
        server["v1/\(Fixture.newerRecentFile)"] = .ok(Fixture.file([row("BILLS-119hr6", "Opens a park", "2026-11-20")]))
        let reply = PublicBillsServer.HeldReply()
        server[congress119] = .held(reply)
        now += 6 * 60
        server.forgetRequests()
        let again = Task { await store.loadEveryBill() }
        try await wait { server.paths.contains(congress119) }
        XCTAssertEqual(try found("post office", in: store), ["Names a post office"])
        reply.answer(.status(429))
        await again.value
        XCTAssertEqual(store.coverage, .failed(message: "A lot of people are reading right now. Try again in a minute."))
        XCTAssertEqual(try found("post office", in: store), ["Names a post office"])

        server[congress119] = self.server()[congress119]
        await store.loadEveryBill()
        XCTAssertEqual(try found("park", in: store), ["Opens a park"])
        XCTAssertEqual(try found("post office", in: store), ["Names a post office"])
    }

    // MARK: - One bill

    private func ready(_ load: BrowseStore.BillLoad) throws -> BrowseBill {
        guard case .ready(let bill) = load else {
            XCTFail("\(load)")
            throw PublicBillsError.unreadable
        }
        return bill
    }

    /// The days a chamber passed the bill are only on its row, and the page's stamp needs them.
    func testABillTakesItsStampsFactsFromTheList() async throws {
        try await withoutTheSignedInAPI {
            let server = server()
            server["BILLS-119hr1"] = .ok(Fixture.bill("BILLS-119hr1", title: "Funds rural clinics", ["billStatus": "Passed"]))
            let store = store(server)
            await store.load()
            let bill = try ready(await store.bill("BILLS-119hr1"))
            XCTAssertEqual(bill.bill.passedOneChamberOnly, .house)
            XCTAssertEqual(bill.bill.soWhat, "Counties would get more time to repair bridges.")
            XCTAssertNil(bill.companion)
            XCTAssertEqual(bill.shareGuid, "BILLS-119hr1")
        }
    }

    /// A bill with no row here, such as an older one opened from a link, gets those days from its own actions, and so does
    /// one whose row is behind them.
    func testABillsOwnActionsSayWhichChamberPassedIt() async throws {
        func passed(_ code: String, _ day: String) -> [String: Any] {
            ["actionCode": code, "actionDate": day, "text": "On passage Passed by the Yeas and Nays: 231 - 196.", "type": "Floor"]
        }
        let house = passed("8000", "2026-06-10")
        let both = [passed("17000", "2026-07-01"), house]
        for (guid, actions, chamber) in [
            ("BILLS-119hr55", [house], PassedChamber.house), ("BILLS-119hr56", both, nil), ("BILLS-119hr1", both, nil)
        ] as [(String, [[String: Any]], PassedChamber?)] {
            let server = server()
            server[guid] = .ok(Fixture.bill(guid, title: "Funds rural clinics", ["billStatus": "Passed", "actions": actions]))
            let content = try ready(await store(server).bill(guid))
            XCTAssertEqual(BillFrontMatter.Content(bill: content.bill).passedChamber, chamber, guid)
        }
    }

    /// The index says that browsing is on. That is all a single bill needs: the list may be missing, slow or refused.
    func testABillOpensWithoutTheList() async throws {
        let server = server()
        server[recent] = .status(429)
        server["BILLS-119hr1"] = .ok(Fixture.bill("BILLS-119hr1", title: "Funds rural clinics"))
        let store = store(server)
        let content = try ready(await store.bill("BILLS-119hr1"))
        XCTAssertEqual(content.bill.title, "Funds rural clinics")
        XCTAssertNil(store.recent)

        // The list's own screen still says what is wrong, and asks again.
        XCTAssertEqual(store.problem, "A lot of people are reading right now. Try again in a minute.")
        server[recent] = self.server()[recent]
        await store.loadIfNeeded()
        XCTAssertNil(store.problem)
        XCTAssertEqual(store.recent?.bills.count, 3)
    }

    /// Opened from a link before any list was loaded: the index comes first, because it holds the switch.
    func testABillOpenedOnItsOwnReadsTheSwitchFirst() async throws {
        let server = server()
        server["BILLS-119hr1"] = .ok(Fixture.bill("BILLS-119hr1", title: "Funds rural clinics"))
        let open = try ready(await store(server).bill("BILLS-119hr1"))
        XCTAssertEqual(open.bill.title, "Funds rural clinics")
        XCTAssertEqual(server.paths, [index, recent, "BILLS-119hr1"])
    }

    func testAPairsPageReadsTheOtherBillToo() async throws {
        let group: [String: Any] = ["primaryGuid": "BILLS-119hr3", "memberGuids": ["BILLS-119hr3", "BILLS-119s7"], "relationship": "identical"]
        let server = server()
        server["BILLS-119s7"] = .ok(Fixture.bill("BILLS-119s7", title: "Extends a bridge deadline", ["companionGroup": group]))
        server["BILLS-119hr3"] = .ok(Fixture.bill("BILLS-119hr3", title: "Extends a bridge deadline", [
            "companionGroup": group, "billStatus": "Failed", "storedAt": "2026-11-19T15:00:00.000Z"
        ]))
        let store = store(server)
        let bill = try ready(await store.bill("BILLS-119s7"))
        XCTAssertEqual(bill.bill.guid, "BILLS-119s7")
        XCTAssertEqual(bill.companion?.numbers, ["H.R. 3", "S. 7"])
        XCTAssertEqual(bill.companion?.statusLead?.status, .failed)
        XCTAssertEqual(bill.others.map(\.guid), ["BILLS-119hr3"])
        XCTAssertNotNil(bill.others.first?.bill)
        XCTAssertEqual(bill.shareGuid, "BILLS-119hr3")
        // The date of the newer change to either, as on the pair's card.
        XCTAssertEqual(BrowseBillDocument.frontMatter(of: bill).lastUpdated, FlexibleISO8601.parse("2026-11-19T15:00:00.000Z"))

        // The other one doesn't come: the page shows its own bill, and says what isn't known.
        server["BILLS-119hr3"] = .status(503)
        let alone = try ready(await store.bill("BILLS-119s7"))
        XCTAssertNil(alone.companion)
        XCTAssertEqual(BrowseBillDocument.frontMatter(of: alone).lastUpdated, FlexibleISO8601.parse("2026-11-18T15:00:00.000Z"))
        XCTAssertEqual(alone.others.count, 1)
        XCTAssertNil(alone.others[0].bill)
    }

    func testABillThatDoesNotLoad() async {
        let server = server()
        server["BILLS-119hr1"] = .status(404)
        server["BILLS-119hr2"] = .status(429)
        let store = store(server)
        guard case .notFound = await store.bill("BILLS-119hr1") else { return XCTFail("not found") }
        guard case .failed(let busy) = await store.bill("BILLS-119hr2") else { return XCTFail("too many requests") }
        XCTAssertEqual(busy, "A lot of people are reading right now. Try again in a minute.")

        server[index] = .failure(URLError(.notConnectedToInternet))
        guard case .failed(let offline) = await self.store(server).bill("BILLS-119hr1") else { return XCTFail("offline") }
        XCTAssertEqual(offline, "Can't reach Billboard right now. Check your connection and try again.")
    }
}
