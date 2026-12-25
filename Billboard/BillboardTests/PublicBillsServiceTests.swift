import XCTest
@testable import Billboard

/// Reading the public bill files and single bills without an account (`PublicBillsClient`, `PublicBillsService`): what a
/// request says about the phone (nothing), its limits, and which files are downloaded and kept.
final class PublicBillsServiceTests: XCTestCase {
    private typealias Fixture = PublicBillsFixture

    private var directory: URL!

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        StubURLProtocol.reset()
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private var savedNames: Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
    }

    /// A client that sends through a real URLSession, answered by `StubURLProtocol`.
    private func stubbedClient(_ stubs: [StubURLProtocol.Stub], byteLimit: Int? = nil) -> PublicBillsClient {
        StubURLProtocol.reset(stubs)
        let session = StubURLProtocol.session(configuration: PublicBillsClient.makeSessionConfiguration())
        return PublicBillsClient(baseURL: URL(string: "https://bills.example.com")) {
            try await PublicBillsClient.download($0, byteLimit: byteLimit ?? $1, session: session)
        }
    }

    private func error(_ body: () async throws -> some Any) async -> (any Error)? {
        do {
            _ = try await body()
            return nil
        } catch {
            return error
        }
    }

    // MARK: - What a request says

    func testTheAppAsksTheProjectsAddress() {
        XCTAssertEqual(PublicBillsClient.configuredBaseURL?.absoluteString, "https://bills.billboard-project.com")
        for raw in [nil, "", "$(PUBLIC_BILLS_BASE_URL)", "http://bills.example.com", "https://"] {
            XCTAssertNil(PublicBillsClient.baseURL(from: raw), "\(raw ?? "nil")")
        }
    }

    /// No token, cookie, install ID or version, and not the phone's languages: the whole request is pinned.
    func testARequestSaysNothingAboutThePhoneOrThePerson() async throws {
        let client = stubbedClient([
            .init(headers: ["Set-Cookie": "id=1; Path=/"], body: Data("{}".utf8)),
            .init(body: Data("{}".utf8)),
            .init(body: Data("{}".utf8))
        ])
        _ = try await client.index()
        _ = try await client.file(Fixture.recentFile)
        _ = try await client.bill("BILLS-119hr1234")

        XCTAssertEqual(StubURLProtocol.requests.map { $0.url?.absoluteString }, [
            "https://bills.example.com/v1/index.json",
            "https://bills.example.com/v1/\(Fixture.recentFile)",
            "https://bills.example.com/public/processed-bill?guid=BILLS-119hr1234"
        ])
        for request in StubURLProtocol.requests {
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.allHTTPHeaderFields, ["Accept": "application/json", "Accept-Language": "en", "User-Agent": "Billboard"])
            XCTAssertNil(request.httpBody)
        }
    }

    func testTheSessionKeepsNothingAndIsLimitedInTime() {
        let configuration = PublicBillsClient.makeSessionConfiguration()
        XCTAssertNil(configuration.httpCookieStorage)
        XCTAssertEqual(configuration.httpCookieAcceptPolicy, .never)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertNil(configuration.urlCredentialStorage)
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpAdditionalHeaders)
        XCTAssertEqual(configuration.timeoutIntervalForRequest, 30)
        XCTAssertEqual(configuration.timeoutIntervalForResource, 90)
    }

    // MARK: - Answers

    func testAnAnswerOverItsLimitIsStopped() async throws {
        let body = Data(repeating: 0x20, count: 100)
        let small = try await stubbedClient([.init(body: body)], byteLimit: 100).index()
        XCTAssertEqual(small, body)

        let tooLarge = await error { try await self.stubbedClient([.init(body: body)], byteLimit: 99).index() }
        XCTAssertEqual(tooLarge as? PublicBillsError, .tooLarge)
    }

    func testEachRefusalIsToldApart() async {
        for (status, expected) in [(429, PublicBillsError.tooManyRequests), (404, .notFound), (403, .httpStatus(403)), (503, .httpStatus(503))] {
            let refusal = await error { try await self.stubbedClient([.init(status: status)]).bill("BILLS-119hr1234") }
            XCTAssertEqual(refusal as? PublicBillsError, expected)
        }
        let offline = await error { try await self.stubbedClient([.init(error: URLError(.notConnectedToInternet))]).index() }
        XCTAssertEqual((offline as? URLError)?.code, .notConnectedToInternet)
    }

    /// The names go into a web address and a path on the phone, so only the contract's forms are taken.
    func testAnOddFileNameOrGuidIsNeverAskedFor() async {
        let client = stubbedClient([])
        for name in ["../index.json", "recent-3f0c.json", "congress-119-5b7e30d9c1f8a264.json/..", "index.json", ""] {
            let refusal = await error { try await client.file(name) }
            XCTAssertEqual(refusal as? PublicBillsError, .badFileName, name)
        }
        let refusal = await error { try await client.bill("BILLS-119hr1&guid=x") }
        XCTAssertEqual(refusal as? PublicBillsError, .notFound)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    /// Cancelled once the request is out. The address never answers, so only the cancelling can end it.
    func testACancelledDownloadEnds() async throws {
        let client = stubbedClient([.init(isAnswered: false)])
        let download = Task {
            try await client.index()
        }
        let deadline = Date().addingTimeInterval(10)
        while StubURLProtocol.requests.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        download.cancel()
        let result = await error { try await download.value }
        XCTAssertTrue(result is CancellationError, "\(String(describing: result))")
    }

    // MARK: - Files

    func testAFileIsDownloadedAgainOnlyWhenItsNameChanges() async throws {
        let server = PublicBillsServer([
            "v1/index.json": .ok(Fixture.index()),
            "v1/\(Fixture.recentFile)": .ok(Fixture.file([Fixture.row("BILLS-119hr1", title: "One", updatedAt: "2026-11-18T10:00:00.000Z")])),
            "v1/\(Fixture.newerRecentFile)": .ok(Fixture.file([Fixture.row("BILLS-119hr2", title: "Two", updatedAt: "2026-11-19T10:00:00.000Z")]))
        ])
        let first = server.service(savingIn: directory)
        let index = try await first.index()
        let bills = try await first.recentBills(in: index)
        XCTAssertEqual(bills.bills.map(\.guid), ["BILLS-119hr1"])
        XCTAssertEqual(server.paths, ["v1/index.json", "v1/\(Fixture.recentFile)"])

        // The next launch: the saved copies, with no request.
        server.forgetRequests()
        let next = server.service(savingIn: directory)
        let savedIndex = await next.savedIndex()
        let saved = await next.savedRecentBills(in: try XCTUnwrap(savedIndex))
        XCTAssertEqual(saved?.bills.map(\.title), ["One"])
        _ = try await next.recentBills(in: index)
        XCTAssertEqual(server.paths, [])

        // The index names a newer file: it is downloaded, and the older one goes.
        server["v1/index.json"] = .ok(Fixture.index(recent: Fixture.newerRecentFile))
        let newer = try await next.index()
        let newerBills = try await next.recentBills(in: newer)
        XCTAssertEqual(newerBills.bills.map(\.title), ["Two"])
        XCTAssertEqual(savedNames, ["index.json", Fixture.newerRecentFile])
        let stale = await next.savedRecentBills(in: index)
        XCTAssertNil(stale)
    }

    /// The saved list stays until the one the next index names is here: with the index alone, a start without a connection
    /// would have nothing to show.
    func testTheSavedListStaysUntilTheNextOneIsHere() async throws {
        let server = PublicBillsServer([
            "v1/index.json": .ok(Fixture.index()),
            "v1/\(Fixture.recentFile)": .ok(Fixture.file([Fixture.row("BILLS-119hr1", title: "One", updatedAt: "2026-11-18T10:00:00.000Z")])),
            "v1/\(Fixture.newerRecentFile)": .status(429)
        ])
        let service = server.service(savingIn: directory)
        _ = try await service.recentBills(in: try await service.index())

        server["v1/index.json"] = .ok(Fixture.index(recent: Fixture.newerRecentFile, lastCheckedAt: "2026-11-20T17:10:00.000Z"))
        let next = try await service.index()
        let refusal = await error { try await service.recentBills(in: next) }
        XCTAssertEqual(refusal as? PublicBillsError, .tooManyRequests)
        let saved = try await savedList(service)
        XCTAssertEqual(saved.titles, ["One"])
        XCTAssertEqual(saved.lastCheckedAt, "2026-11-20T16:40:00.000Z", "the saved list keeps its own time")

        server["v1/\(Fixture.newerRecentFile)"] = .ok(Fixture.file([Fixture.row("BILLS-119hr2", title: "Two", updatedAt: "2026-11-19T10:00:00.000Z")]))
        _ = try await service.recentBills(in: next)
        let newer = try await savedList(service)
        XCTAssertEqual(newer.titles, ["Two"])
        XCTAssertEqual(newer.lastCheckedAt, "2026-11-20T17:10:00.000Z")
        XCTAssertEqual(savedNames, ["index.json", Fixture.newerRecentFile])

        // A later check that found nothing new: the same list with the later time.
        server["v1/index.json"] = .ok(Fixture.index(recent: Fixture.newerRecentFile, lastCheckedAt: "2026-11-20T17:20:00.000Z"))
        _ = try await service.index()
        let checked = try await savedList(service)
        XCTAssertEqual(checked.lastCheckedAt, "2026-11-20T17:20:00.000Z")
    }

    /// An index that switches browsing off is kept at once: it has no list to wait for.
    func testAnIndexThatSwitchesBrowsingOffIsSavedAtOnce() async throws {
        let server = PublicBillsServer(["v1/index.json": .ok(Fixture.index()), "v1/\(Fixture.recentFile)": .ok(Fixture.file([]))])
        let service = server.service(savingIn: directory)
        _ = try await service.recentBills(in: try await service.index())
        server["v1/index.json"] = .ok(Fixture.index(recent: Fixture.newerRecentFile, browseEnabled: false))
        _ = try await service.index()
        let saved = await service.savedIndex()
        XCTAssertEqual(saved?.browseEnabled, false)
    }

    /// What a start without a connection shows.
    private func savedList(_ service: PublicBillsService) async throws -> (titles: [String]?, lastCheckedAt: String) {
        let savedIndex = await service.savedIndex()
        let index = try XCTUnwrap(savedIndex)
        let bills = await service.savedRecentBills(in: index)
        return (bills?.bills.map(\.title), index.lastCheckedAt)
    }

    func testADamagedCopyIsDownloadedAgain() async throws {
        let server = PublicBillsServer([
            "v1/index.json": .ok(Fixture.index()),
            "v1/\(Fixture.recentFile)": .ok(Fixture.file([Fixture.row("BILLS-119hr1", title: "One", updatedAt: "2026-11-18T10:00:00.000Z")]))
        ])
        let service = server.service(savingIn: directory)
        let index = try await service.index()
        service.files.save(Data("{\"bills\":[".utf8), as: Fixture.recentFile)
        let bills = try await service.recentBills(in: index)
        XCTAssertEqual(bills.bills.count, 1)
        let saved = await service.savedRecentBills(in: index)
        XCTAssertEqual(saved?.bills.count, 1)
    }

    /// An index the app cannot read leaves the saved one, and the files it names, as they are.
    func testAnUnreadableIndexChangesNothingSaved() async throws {
        let server = PublicBillsServer(["v1/index.json": .ok(Fixture.index())])
        let service = server.service(savingIn: directory)
        service.files.save(Fixture.file([]), as: Fixture.recentFile)
        _ = try await service.index()
        server["v1/index.json"] = .ok(Data("<html>".utf8))
        let unreadable = await error { try await service.index() }
        XCTAssertEqual(unreadable as? PublicBillsError, .unreadable)
        XCTAssertEqual(savedNames, ["index.json", Fixture.recentFile])
    }

    /// Caches is the folder iOS leaves out of backups.
    func testTheSavedCopyIsLeftOutOfBackups() throws {
        let caches = try XCTUnwrap(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
        XCTAssertEqual(PublicBillFilesCache().directory?.deletingLastPathComponent().standardizedFileURL, caches.standardizedFileURL)
    }

    // MARK: - The recent file over a Congress's

    func testTheRecentFileLiesOverTheCongressFileByGuid() async throws {
        let server = PublicBillsServer([
            "v1/index.json": .ok(Fixture.index()),
            "v1/\(Fixture.recentFile)": .ok(Fixture.file([
                Fixture.row("BILLS-120hr9", title: "Another Congress", updatedAt: "2026-11-20T10:00:00.000Z"),
                Fixture.row("BILLS-119hr1", title: "One, newer", updatedAt: "2026-11-19T10:00:00.000Z", ["billStatus": "Passed"]),
                Fixture.row("BILLS-119s7", title: "Seven", updatedAt: "2026-11-18T10:00:00.000Z")
            ], pairs: [["BILLS-119hr3", "BILLS-119s7"], ["BILLS-120hr9", "BILLS-120s9"]])),
            "v1/\(Fixture.congress119File)": .ok(Fixture.file([
                Fixture.row("BILLS-119hr2", title: "Two", updatedAt: "2026-11-18T10:00:00.000Z"),
                Fixture.row("BILLS-119hr1", title: "One", updatedAt: "2026-11-01T10:00:00.000Z"),
                Fixture.row("BILLS-119hr3", title: "Three", updatedAt: "2026-05-01T10:00:00.000Z"),
                Fixture.row("BILLS-119hr4", title: "Four", updatedAt: "2026-04-01T10:00:00.000Z"),
                Fixture.row("BILLS-119s1", title: "One, once its pair", updatedAt: "2026-03-01T10:00:00.000Z")
            ], pairs: [["BILLS-119hr1", "BILLS-119s1"], ["BILLS-119hr4", "BILLS-119s4"]]))
        ])
        let service = server.service()
        let index = try await service.index()
        let bills = try await service.bills(of: index.congresses[0], under: service.recentBills(in: index))

        // The newest change first; the same day by guid.
        XCTAssertEqual(bills.bills.map(\.title), ["One, newer", "Two", "Seven", "Three", "Four", "One, once its pair"])
        XCTAssertEqual(bills.bills.first?.billStatus, "Passed")
        // H.R. 1 is in the recent file, which no longer pairs it. S. 7 is new there, with its pair.
        XCTAssertEqual(bills.companionGroups.map(\.memberGuids), [["BILLS-119hr3", "BILLS-119s7"], ["BILLS-119hr4", "BILLS-119s4"]])
    }

    // MARK: - The contract

    /// The House's weekly lists come with the index. What the app makes of them is `HouseListsTests`'.
    func testTheIndexCarriesTheHousesWeeklyLists() async throws {
        let server = PublicBillsServer(["v1/index.json": .ok(Fixture.index(houseLists: [[
            "weekOf": "2026-11-16", "readAt": "2026-11-20T16:00:00.000Z", "showUntil": "2026-11-21T16:00:00.000Z",
            "bills": [["guid": "BILLS-119s5", "senateChanges": true], ["guid": "BILLS-119hr6"]]
        ]]))])
        let index = try await server.service().index()
        let list = try XCTUnwrap(index.houseLists?.first)
        XCTAssertEqual(list.weekOf, "2026-11-16")
        XCTAssertEqual(list.showUntil, "2026-11-21T16:00:00.000Z")
        XCTAssertEqual(list.bills.map(\.guid), ["BILLS-119s5", "BILLS-119hr6"])
        XCTAssertEqual(list.bills.map(\.senateChanges), [true, nil])
        XCTAssertEqual(index.congresses.first?.groups.map(\.count), [3, 1])
    }

    // MARK: - One bill

    /// The bill as the bill page takes it, under its own guid, with its pair and without its In the news mark.
    @MainActor
    func testABillComesWithItsPairAndWithoutItsNewsMark() async throws {
        let guid = "BILLS-119hr1234"
        let server = PublicBillsServer(["BILLS-119hr1234ih": .ok(Fixture.bill(guid, title: "Extends a bridge deadline", [
            "isPriority": true, "priorityRank": 1, "priorityReason": "In the headlines", "priorityExpiresAt": "2999-01-01T00:00:00.000Z",
            "vetoed": true,
            "companionGroup": ["primaryGuid": guid, "memberGuids": [guid, "BILLS-119s570"], "relationship": "identical"]
        ]))])
        let answer = try await server.service(savingIn: directory).bill("BILLS-119hr1234ih")
        XCTAssertEqual(answer.bill.guid, guid)
        XCTAssertEqual(answer.bill.id, UUID.deterministic(from: guid))
        XCTAssertEqual([answer.bill.congress, answer.bill.billType, answer.bill.billID], ["119", "hr", "1234"])
        XCTAssertEqual(answer.bill.sponsorDetail?.name, "Jane Doe")
        XCTAssertTrue(answer.bill.isVetoed)
        XCTAssertFalse(answer.bill.hasActivePriority)
        XCTAssertNil(answer.bill.priorityReason)
        XCTAssertEqual(answer.companionGroup?.memberGuids, [guid, "BILLS-119s570"])
        XCTAssertEqual(savedNames, [], "which bill was read is never saved")
    }

    func testABillThatIsNotThereAndOneThatDoesNotRead() async {
        let server = PublicBillsServer(["BILLS-119hr1": .status(404), "BILLS-119hr2": .ok(Data("{}".utf8))])
        let missing = await error { try await server.service().bill("BILLS-119hr1") }
        XCTAssertEqual(missing as? PublicBillsError, .notFound)
        let odd = await error { try await server.service().bill("BILLS-119hr2") }
        XCTAssertEqual(odd as? PublicBillsError, .unreadable)
    }
}
