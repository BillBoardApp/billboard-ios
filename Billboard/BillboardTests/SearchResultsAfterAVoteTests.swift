import XCTest
@testable import Billboard

/// A vote, a watch or a bill opened from Search's results changes the store's bills, and Search draws its results again
/// under the page that covers them. They were made by going through every bill, about 20,000, each time. Now only the
/// loaded bills are read again, and these tests compare the results, field by field, with the ones every bill gives.
@MainActor
final class SearchResultsAfterAVoteTests: XCTestCase {
    private var scope = ""

    override func setUp() async throws {
        scope = "search-after-a-vote-tests-\(UUID().uuidString)"
    }

    override func tearDown() async throws {
        await settleBillsCache(scope: scope)
        BillsStore.clearCachedBills(scope: scope)
    }

    // MARK: - Fixtures

    private func stamp(daysAgo: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(-daysAgo * 86_400))
    }

    private func row(_ number: Int, type: String = "hr", congress: Int = 119, title: String, daysAgo: Double = 400) -> BillsManifestItem {
        BillsManifestItem(
            guid: "BILLS-\(congress)\(type)\(number)", congress: "\(congress)", billType: type, billID: "\(number)",
            updatedAt: stamp(daysAgo: daysAgo), subCategories: ["Energy"], lifeAreas: [], sponsors: [], cosponsors: [],
            title: title, billStatus: "New"
        )
    }

    /// The bill's page once it has loaded.
    private func opened(_ guid: String, title: String = "", summary: String, daysAgo: Double = 400) -> Bill {
        Bill(
            id: UUID.deterministic(from: guid), title: title, category: "Other", summary: summary, soWhat: "",
            storedAt: stamp(daysAgo: daysAgo), billStatus: .new, guid: guid, userVoted: false, isProcessedDetailHydrated: true
        )
    }

    /// A store with `rows` in the manifest and none of them loaded.
    private func store(_ rows: [BillsManifestItem], groups: [BillCompanionGroup] = [], service: FakeBillsService? = nil) async -> BillsStore {
        let service = service ?? FakeBillsService()
        service.cachedManifest = rows
        service.cachedGroups = groups
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        await store.restoreCachedStateIfNeeded()
        XCTAssertEqual(store.manifestItems.count, rows.count, "precondition: the manifest is in")
        XCTAssertTrue(store.bills.isEmpty, "precondition: no row is loaded")
        return store
    }

    private func results(_ index: BillsSearchIndex, _ store: BillsStore, _ query: BillsSearch.Query) -> [Bill] {
        index.results(for: query, version: store.searchVersion, companions: store.companionGroupIndex) { store.searchableBillsByPosition() }
    }

    /// Every field of `bills`, in order.
    private func fields(_ bills: [Bill]) throws -> [String] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try bills.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
    }

    // MARK: - The same results as going through every bill

    /// Search as it is used: one index, whose searches follow each other while bills are opened, voted on and watched,
    /// and the manifest changes. After each step every search gives what every bill gives.
    func testEveryChangeGivesTheResultsEveryBillGives() async throws {
        let pair = BillCompanionGroup(primaryGuid: "BILLS-119hr60", memberGuids: ["BILLS-119hr60", "BILLS-119s61"], relationship: "identical")
        let service = FakeBillsService()
        let rows = [
            row(1, title: "Solar panels"),
            row(2, title: "Wind farms"),
            row(3, title: "Solar and wind"),
            row(60, title: "A bill on solar loans"),
            row(61, type: "s", title: "Its companion"),
            row(1, congress: 120, title: "A newer bill"),
            row(11, title: "Names H.R. 1 in its title")
        ]
        let store = await store(rows, groups: [pair], service: service)
        let queries = try ["solar", "wind", "bill", "hr 1", "s 61", "dental"].map { try XCTUnwrap(BillsSearch.Query($0)) }
        // One index that goes from search to search, and one for each search that stays on it.
        let moving = BillsSearchIndex()
        let staying = queries.map { _ in BillsSearchIndex() }
        func check(_ step: String, line: UInt = #line) throws {
            for (query, index) in zip(queries, staying) {
                let expected = BillsSearch.results(in: store.searchableBills(), query: query, companions: store.companionGroupIndex)
                XCTAssertEqual(try fields(results(index, store, query)), try fields(expected), "\(query.text), \(step)", line: line)
                XCTAssertEqual(try fields(results(moving, store, query)), try fields(expected), "\(query.text), moving, \(step)", line: line)
            }
        }
        try check("before anything is loaded")

        store.upsertProcessedBill(opened("BILLS-119hr1", summary: "Pays for panels on schools."))
        try check("a result opened")
        store.vote(billID: UUID.deterministic(from: "BILLS-119hr1"), vote: .yea, watch: nil)
        try check("a vote on it")
        store.vote(billID: UUID.deterministic(from: "BILLS-119hr1"), vote: .abstain, watch: true)
        try check("another vote, and a watch")

        store.upsertProcessedBill(opened("BILLS-119hr2", summary: "Adds dental cover for the crews."))
        try check("a bill whose summary has a word searched for")
        store.upsertProcessedBill(opened("BILLS-119hr2", summary: "Covers the crews.", daysAgo: 300))
        try check("that word gone")

        store.upsertProcessedBill(opened("BILLS-119s61", summary: "Lends for solar."))
        store.vote(billID: UUID.deterministic(from: "BILLS-119s61"), vote: .nay, watch: nil)
        try check("the companion opened and voted on")
        store.upsertProcessedBill(opened("BILLS-119hr60", summary: "Lends for solar."))
        try check("the primary opened")

        store.upsertProcessedBill(opened("BILLS-119hr900", title: "Solar, with no row", summary: ""))
        try check("a bill the manifest lacks")
        store.vote(billID: UUID.deterministic(from: "BILLS-119hr900"), vote: .nay, watch: nil)
        try check("a vote on it")

        store.bills.removeAll { $0.guid == "BILLS-119hr2" || $0.guid == "BILLS-119hr900" }
        try check("two bills no longer loaded")

        service.manifestResults = [.success(Array(rows.dropFirst(2)) + [row(5, title: "Solar roofs"), row(900, title: "Wind, with a row")])]
        await store.load(forceRefresh: true, loadFullManifest: true, historyWindow: .oneWeek)
        XCTAssertEqual(store.manifestItems.count, 7, "precondition: the new manifest is in")
        try check("another manifest")
        store.vote(billID: UUID.deterministic(from: "BILLS-119hr1"), vote: .nay, watch: false)
        try check("a vote after it")
    }

    /// The voted bill's own mark is on its result at once, and gone when the vote is undone; the other results are as
    /// they were.
    func testTheVotedBillsOwnMarkUpdates() async throws {
        let store = await store([row(1, title: "Solar panels"), row(2, title: "Solar roofs")])
        let index = BillsSearchIndex()
        let query = try XCTUnwrap(BillsSearch.Query("solar"))
        XCTAssertEqual(results(index, store, query).map(\.userVoted), [false, false])

        store.upsertProcessedBill(opened("BILLS-119hr2", summary: "Roofs."))
        let id = UUID.deterministic(from: "BILLS-119hr2")
        for vote in [UserVote.yea, .nay] {
            store.vote(billID: id, vote: vote, watch: nil)
            let found = results(index, store, query)
            XCTAssertEqual(found.compactMap(\.guid), ["BILLS-119hr1", "BILLS-119hr2"])
            XCTAssertEqual(found.map(\.userVote), [nil, vote])
            XCTAssertEqual(found.map(\.userVoted), [false, true])
        }

        let position = try XCTUnwrap(store.bills.firstIndex { $0.id == id })
        store.bills[position].userVoted = false
        store.bills[position].userVote = nil
        XCTAssertEqual(results(index, store, query).map(\.userVote), [nil, nil])
    }

    /// Everything a search reads in a bill counts as a change to it, and the person's own marks don't. A field added to
    /// `searchableText` belongs here too: without it the results would keep the old words.
    func testWhatASearchReadsInABill() {
        func bill(
            guid: String = "BILLS-119hr1", congress: String = "119", type: String = "hr", number: String = "1", title: String = "a",
            officialTitle: String = "b", category: String = "c", topic: String = "d", lifeAreas: [String] = ["e"],
            summary: String = "f", why: String = "g", vote: UserVote? = nil
        ) -> Bill {
            Bill(
                id: UUID.deterministic(from: "BILLS-119hr1"), title: title, officialTitle: officialTitle, category: category,
                subCategory: topic, summary: summary, soWhat: "",
                billBreakdown: BillBreakdown(who: nil, what: nil, how: nil, when: nil, where: nil, why: why),
                lifeAreas: lifeAreas, billStatus: .new, guid: guid, congress: congress, billType: type, billID: number,
                userVoted: vote != nil, userWatched: vote != nil, userVote: vote, lastVotedAt: vote.map { _ in Date() }
            )
        }
        XCTAssertTrue(BillsSearch.readsTheSame(bill(), bill(vote: .yea)))
        XCTAssertTrue(BillsSearch.readsTheSame(nil, nil))
        XCTAssertFalse(BillsSearch.readsTheSame(nil, bill()))
        XCTAssertFalse(BillsSearch.readsTheSame(bill(), nil))
        let words = [
            bill(title: "x"), bill(officialTitle: "x"), bill(category: "x"), bill(topic: "x"), bill(lifeAreas: ["x"]),
            bill(summary: "x"), bill(why: "x")
        ]
        for changed in words {
            XCTAssertNotEqual(BillsSearch.searchableText(of: changed), BillsSearch.searchableText(of: bill()))
            XCTAssertFalse(BillsSearch.readsTheSame(bill(), changed), BillsSearch.searchableText(of: changed))
        }
        for changed in [bill(guid: "BILLS-119hr2"), bill(congress: "120"), bill(type: "s"), bill(number: "2")] {
            XCTAssertFalse(BillsSearch.readsTheSame(bill(), changed))
        }
    }

    // MARK: - The time

    /// With 20,000 bills and a week of them loaded, the results after a vote take a small part of the time that making
    /// every bill takes, which was only the first part of what each vote cost before.
    func testAVoteDoesNotGoThroughTwentyThousandBillsAgain() async throws {
        let topics = ["Solar", "Housing", "School", "Clinic"]
        let rows = (0..<20_000).map { row($0, title: "\(topics[$0 % 4]) bill \($0)", daysAgo: Double($0) / 80) }
        let service = FakeBillsService()
        service.manifestResults = [.success(rows)]
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        let coverage = await store.loadEveryBillForSearch(historyWindow: .oneWeek)
        XCTAssertEqual(coverage, .everyBill)
        XCTAssertEqual(store.bills.count, 560, accuracy: 1, "precondition: a week of bills is loaded")

        let index = BillsSearchIndex()
        let query = try XCTUnwrap(BillsSearch.Query("solar"))
        let clock = ContinuousClock()
        var found: [Bill] = []
        let first = clock.measure { found = results(index, store, query) }
        XCTAssertEqual(found.count, 5_000)
        // A result from outside the week, opened from Search.
        store.upsertProcessedBill(opened("BILLS-119hr19000", summary: "An old bill."))
        let afterOpening = clock.measure { found = results(index, store, query) }
        var afterVotes: [Duration] = []
        for id in [UUID.deterministic(from: "BILLS-119hr19000")] + store.bills.prefix(9).map(\.id) {
            store.vote(billID: id, vote: .yea, watch: nil)
            afterVotes.append(clock.measure { found = results(index, store, query) })
        }
        var everyBill: [Bill] = []
        let everyBillTimes = (0..<3).map { _ in clock.measure { everyBill = store.searchableBills() } }
        let expected = BillsSearch.results(in: everyBill, query: query, companions: .empty)
        XCTAssertEqual(try fields(found), try fields(expected))
        XCTAssertTrue(found.contains { $0.guid == "BILLS-119hr19000" && $0.userVote == .yea })

        let times = XCTAttachment(string: "first \(first), after opening \(afterOpening), after each vote \(afterVotes), every bill \(everyBillTimes)")
        times.name = "search-results-after-a-vote"
        times.lifetime = .keepAlways
        add(times)
        // The fastest of each, against the same machine's time, so a pause or a slow machine doesn't count.
        let afterVote = try XCTUnwrap(afterVotes.min())
        XCTAssertLessThan(afterVote * 3, try XCTUnwrap(everyBillTimes.min()), "\(afterVotes)")
        XCTAssertLessThan(afterOpening, first, "a bill opened is folded alone")
    }
}
