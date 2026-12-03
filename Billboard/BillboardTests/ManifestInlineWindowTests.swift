import XCTest
@testable import Billboard

/// The project's decision of 2026-11-26 (backend #32): with the bill facts, an inline windowed `GET /bills-manifest`
/// answer wider than about 13 to 14 weeks passes Lambda's 6 MiB response limit, and each such failure counts against
/// FetchBillsManifest's rollback alarm. So app 1.3 asks inline, with `facts=1`, for at most 8 weeks
/// (`BillsService.ManifestWindow`): a wider window is read from the snapshot, which carries the facts, the snapshot's
/// delta never reaches back more than 8 weeks, the full request does not ask for the facts, and widening the Bills
/// list's window stops after a failed load.
final class ManifestInlineWindowTests: XCTestCase {
    private static let day: TimeInterval = 24 * 60 * 60
    private static let eightWeeks: TimeInterval = 56 * day
    /// The clock the service tests fetch at.
    private static let now = Date(timeIntervalSince1970: 1_795_194_000) // 2026-11-20T17:00:00Z

    private var cache = BillsManifestCache(namespace: "manifest-inline-window-tests")

    override func setUp() {
        super.setUp()
        cache = BillsManifestCache(namespace: "manifest-inline-window-tests-\(UUID().uuidString)")
        StubURLProtocol.reset()
    }

    override func tearDown() {
        cache.clear()
        StubURLProtocol.reset()
        super.tearDown()
    }

    // MARK: - Fixtures

    /// A date as the service writes it in a query.
    private static func queryDate(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// A manifest of the bills `BILLS-119hr<number>`, each updated `daysAgo` days before `now` and carrying a fact.
    private func manifest(_ rows: [(number: Int, daysAgo: Double)], now: Date, generatedAt: Date? = nil) -> Data {
        let bills = rows.map { row in
            let updatedAt = Self.queryDate(now.addingTimeInterval(-row.daysAgo * Self.day))
            return #"{"guid":"BILLS-119hr\#(row.number)","billType":"hr","congress":"119","billNumber":"\#(row.number)","title":"Bill \#(row.number)","updatedAt":"\#(updatedAt)","introducedDate":"2026-01-12"}"#
        }
        let generated = Self.queryDate(generatedAt ?? now)
        return Data(#"{"generatedAt":"\#(generated)","count":\#(rows.count),"bills":[\#(bills.joined(separator: ","))]}"#.utf8)
    }

    /// A snapshot pointer to `StubURLProtocol`'s session.
    private func pointer(generatedAt: Date) -> Data {
        let generated = Self.queryDate(generatedAt)
        return Data(#"{"snapshotUrl":"https://snapshots.example.test/bills-manifest.v1.json.gz","generatedAt":"\#(generated)","count":3,"expiresAt":"2999-01-01T00:00:00.000Z"}"#.utf8)
    }

    private func snapshot(_ body: Data) {
        StubURLProtocol.reset([StubURLProtocol.Stub(body: body)])
    }

    /// One `getBillsManifest` call at `now`, over this test's cache.
    @MainActor
    private func getManifest(updatedAfter: Date?, at now: Date, transport: RecordingTransport) async throws -> [BillsManifestItem] {
        let snapshotClient = BillsManifestSnapshotClient(session: StubURLProtocol.session())
        return try await APIClient.$current.withValue(transport.client) {
            try await BillsManifestSnapshotClient.$current.withValue(snapshotClient) {
                try await BillsManifestCache.$current.withValue(cache) {
                    try await BillsService.ManifestWindow.$clock.withValue({ now }) {
                        try await BillsService.getBillsManifest(updatedAfter: updatedAfter)
                    }
                }
            }
        }
    }

    /// Each request that asks for the facts (`facts=1`) names an `updatedAfter` at most 8 weeks (and the slack) before
    /// `now`, and the request for the snapshot does not ask for them.
    private func assertFactsOnlyWithinEightWeeks(
        _ requests: [APIClient.Request],
        now: Date,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertFalse(requests.isEmpty, file: file, line: line)
        for request in requests {
            let query = request.queryParameters ?? [:]
            if query["delivery"] != nil {
                XCTAssertNil(query["facts"], "\(query)", file: file, line: line)
            }
            guard let facts = query["facts"] else { continue }
            XCTAssertEqual(facts, "1", file: file, line: line)
            guard let since = FlexibleISO8601.parse(query["updatedAfter"]) else {
                XCTFail("facts=1 without updatedAfter: \(query)", file: file, line: line)
                continue
            }
            XCTAssertLessThanOrEqual(
                now.timeIntervalSince(since),
                Self.eightWeeks + BillsService.ManifestWindow.slack,
                "\(query)",
                file: file,
                line: line
            )
        }
    }

    // MARK: - The rule

    func testAnInlineWindowIsAtMostEightWeeksAndTheSnapshotDeltaNeverReachesFurther() {
        let window = BillsService.ManifestWindow.self
        let now = Self.now
        XCTAssertEqual(window.maxInline, Self.eightWeeks)

        XCTAssertTrue(window.fitsInline(updatedAfter: now.addingTimeInterval(-7 * Self.day), now: now))
        XCTAssertTrue(window.fitsInline(updatedAfter: now.addingTimeInterval(-Self.eightWeeks), now: now))
        XCTAssertTrue(window.fitsInline(updatedAfter: now.addingTimeInterval(-Self.eightWeeks - window.slack), now: now))
        XCTAssertFalse(window.fitsInline(updatedAfter: now.addingTimeInterval(-Self.eightWeeks - window.slack - 1), now: now))
        XCTAssertFalse(window.fitsInline(updatedAfter: now.addingTimeInterval(-63 * Self.day), now: now))

        // 15 minutes before a recent snapshot; never more than 8 weeks before now.
        let recent = now.addingTimeInterval(-60 * 60)
        XCTAssertEqual(window.snapshotDeltaStart(generatedAt: recent, now: now), recent.addingTimeInterval(-15 * 60))
        XCTAssertEqual(window.snapshotDeltaStart(generatedAt: now.addingTimeInterval(-100 * Self.day), now: now), now.addingTimeInterval(-Self.eightWeeks))
        XCTAssertEqual(
            window.snapshotDeltaStart(generatedAt: now.addingTimeInterval(-Self.eightWeeks + 10 * 60), now: now),
            now.addingTimeInterval(-Self.eightWeeks)
        )
    }

    // MARK: - The requests

    @MainActor
    func testAWindowOfEightWeeksIsAskedInlineWithTheFacts() async throws {
        let transport = RecordingTransport()
        transport.responses = [manifest([(1, 3)], now: Self.now)]
        let since = Self.now.addingTimeInterval(-Self.eightWeeks)

        let items = try await getManifest(updatedAfter: since, at: Self.now, transport: transport)

        XCTAssertEqual(items.map(\.guid), ["BILLS-119hr1"])
        XCTAssertEqual(transport.requests.map(\.queryParameters), [["updatedAfter": Self.queryDate(since), "facts": "1"]])
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
        XCTAssertEqual(cache.coverage(), .windowed)
    }

    @MainActor
    func testAWiderWindowIsReadFromTheSnapshotCachedAsEveryBillAndHandedBackAsTheWindow() async throws {
        let generatedAt = Self.now.addingTimeInterval(-60 * 60)
        let transport = RecordingTransport()
        transport.responses = [pointer(generatedAt: generatedAt), manifest([(4, 0.01)], now: Self.now)]
        snapshot(manifest([(1, 3), (2, 60), (3, 200)], now: Self.now, generatedAt: generatedAt))
        let since = Self.now.addingTimeInterval(-63 * Self.day)

        let items = try await getManifest(updatedAfter: since, at: Self.now, transport: transport)

        // The pointer (without the facts), the snapshot from S3, then its delta with the facts.
        XCTAssertEqual(transport.requests.map(\.queryParameters), [
            ["delivery": "snapshot"],
            ["updatedAfter": Self.queryDate(generatedAt.addingTimeInterval(-15 * 60)), "facts": "1"]
        ])
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        // The window's bills, as an inline answer would have held them; the copy holds every bill, with its facts.
        XCTAssertEqual(Set(items.map(\.guid)), ["BILLS-119hr1", "BILLS-119hr2", "BILLS-119hr4"])
        let cached = try XCTUnwrap(cache.items())
        XCTAssertEqual(cache.coverage(), .full)
        XCTAssertEqual(Set(cached.map(\.guid)), ["BILLS-119hr1", "BILLS-119hr2", "BILLS-119hr3", "BILLS-119hr4"])
        XCTAssertEqual(Set(cached.map(\.facts)), [BillsManifestItem.Facts(introducedDate: "2026-01-12")])

        // Nothing changes for the saved copy: the same keys, and an item written as it always was.
        XCTAssertEqual(cache.dataKey, "\(cache.namespace).data.v6")
        XCTAssertEqual(cache.coverageKey, "\(cache.namespace).coverage.v4")
        let written = try XCTUnwrap(DiskJSONCache.data(forKey: cache.dataKey))
        let objects = try XCTUnwrap(JSONSerialization.jsonObject(with: written) as? [[String: Any]])
        XCTAssertEqual(
            Set(objects.flatMap(\.keys)),
            ["guid", "congress", "billType", "billID", "updatedAt", "subCategories", "lifeAreas", "sponsors", "cosponsors", "title", "introducedDate"]
        )
    }

    @MainActor
    func testTheDeltaOfASnapshotOlderThanEightWeeksCoversTheLastEightWeeks() async throws {
        let generatedAt = Self.now.addingTimeInterval(-100 * Self.day)
        let transport = RecordingTransport()
        transport.responses = [pointer(generatedAt: generatedAt), Data()]
        snapshot(manifest([(1, 120)], now: Self.now, generatedAt: generatedAt))

        _ = try await getManifest(updatedAfter: nil, at: Self.now, transport: transport)

        XCTAssertEqual(transport.requests.map(\.queryParameters), [
            ["delivery": "snapshot"],
            ["updatedAfter": Self.queryDate(Self.now.addingTimeInterval(-Self.eightWeeks)), "facts": "1"]
        ])
        XCTAssertEqual(cache.coverage(), .full, "the snapshot is still every bill")
    }

    /// Every way the app asks: the full fetch, windows of 1, 8, 9 and 20 weeks and a year (the widest the Bills list
    /// goes), and the full fetch of a snapshot generated 100 days ago.
    @MainActor
    func testOnlyRequestsOfEightWeeksOrLessAskForTheFacts() async throws {
        let inline: [Double] = [7, 56]
        let fromTheSnapshot: [Double?] = [nil, 63, 140, 364]
        var requests: [APIClient.Request] = []

        for days in inline {
            let transport = RecordingTransport()
            transport.responses = [manifest([(1, 3)], now: Self.now)]
            _ = try await getManifest(updatedAfter: Self.now.addingTimeInterval(-days * Self.day), at: Self.now, transport: transport)
            XCTAssertEqual(transport.requests.count, 1, "\(days) days")
            requests += transport.requests
        }
        for days in fromTheSnapshot {
            for generatedDaysAgo in [0.01, 100] {
                let generatedAt = Self.now.addingTimeInterval(-generatedDaysAgo * Self.day)
                let transport = RecordingTransport()
                transport.responses = [pointer(generatedAt: generatedAt), Data()]
                snapshot(manifest([(1, 3), (2, 300)], now: Self.now, generatedAt: generatedAt))
                _ = try await getManifest(updatedAfter: days.map { Self.now.addingTimeInterval(-$0 * Self.day) }, at: Self.now, transport: transport)
                XCTAssertEqual(transport.requests.map { $0.queryParameters?["delivery"] }, ["snapshot", nil], "\(String(describing: days)) days")
                requests += transport.requests
            }
        }

        assertFactsOnlyWithinEightWeeks(requests, now: Self.now)
        XCTAssertEqual(requests.filter { $0.queryParameters?["facts"] == "1" }.count, inline.count + 2 * fromTheSnapshot.count)
    }

    // MARK: - Widening the Bills list's window

    @MainActor
    private func makeStore(_ service: any BillsServicing) -> (store: BillsStore, scope: String) {
        let scope = "manifest-inline-window-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        return (BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService()), scope)
    }

    /// Waits for the bills cache write a successful load schedules, so it does not land in a later test.
    @MainActor
    private func waitForCacheWrite(scope: String) async {
        await BillsStore.latestBillsCacheWrite(scope: scope)?.value
        let timestampKey = ScopedStorageKey.make(base: "BillsStore.bills.timestamp", scope: scope)
        for _ in 0..<500 where UserDefaults.standard.object(forKey: timestampKey) == nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        UserDefaults.standard.removeObject(forKey: timestampKey)
    }

    @MainActor
    func testWideningStopsAfterAFailedLoadAndTheNextRefreshTriesAgain() async {
        let service = FakeBillsService()
        service.manifestResults = [.success([]), .failure(FakeServiceError())]
        let (store, scope) = makeStore(service)
        var widened: [Int] = []

        await store.widenHistoryWindow(
            from: .fourWeeks,
            widenFirst: true,
            didWiden: { widened.append($0.rawValue) },
            hasPendingBills: { _ in false }
        )

        // 5 weeks loaded and 6 weeks failed: no 7th week, rather than one failing request a week up to a year.
        XCTAssertEqual(widened, [35, 42])
        XCTAssertEqual(service.manifestRequests.count, 2)
        XCTAssertNotNil(store.loadErrorMessage, "the failure shows, with its retry")

        await store.load(forceRefresh: true, historyWindow: BillboardHistoryWindow(rawValue: 42))
        XCTAssertEqual(service.manifestRequests.count, 3, "the next refresh tries again")
        await waitForCacheWrite(scope: scope)
    }

    @MainActor
    func testWideningStopsWhenTheSnapshotForAWindowPastEightWeeksCannotBeRead() async {
        let transport = RecordingTransport()
        transport.failure = { request in
            request.queryParameters?["delivery"] == "snapshot" ? FakeServiceError() as Error : nil
        }
        let (store, _) = makeStore(SnapshotBackedBillsService(cache: cache, transport: transport))
        var widened: [Int] = []

        await store.widenHistoryWindow(
            from: BillboardHistoryWindow(rawValue: 56),
            widenFirst: true,
            didWiden: { widened.append($0.rawValue) },
            hasPendingBills: { _ in false }
        )

        XCTAssertEqual(widened, [63])
        XCTAssertEqual(transport.requests.map(\.queryParameters), [["delivery": "snapshot"]], "one request, then the widening stops")
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
        XCTAssertNotNil(store.loadErrorMessage)
    }

    /// From 7 weeks: 8 weeks inline, 9 weeks from the snapshot, then 10 and 11 weeks from the manifest in memory (the
    /// store has every bill, so the loads are not forced and make no request).
    @MainActor
    func testWideningPastEightWeeksReadsTheSnapshotOnceAndThenFiltersOnTheDevice() async throws {
        let now = Date()
        let generatedAt = now.addingTimeInterval(-60 * 60)
        let transport = RecordingTransport()
        transport.responses = [manifest([(1, 3)], now: now), pointer(generatedAt: generatedAt), Data()]
        snapshot(manifest([(1, 3), (2, 60), (3, 75)], now: now, generatedAt: generatedAt))
        let (store, scope) = makeStore(SnapshotBackedBillsService(cache: cache, transport: transport))
        var widened: [Int] = []

        await store.widenHistoryWindow(
            from: BillboardHistoryWindow(rawValue: 49),
            widenFirst: true,
            didWiden: { widened.append($0.rawValue) },
            hasPendingBills: { $0.rawValue >= 77 }
        )

        XCTAssertEqual(widened, [56, 63, 70, 77])
        XCTAssertEqual(transport.requests.map { $0.queryParameters?["delivery"] }, [nil, "snapshot", nil])
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        assertFactsOnlyWithinEightWeeks(transport.requests, now: Date())
        XCTAssertTrue(store.hasFullManifestCoverage)
        XCTAssertEqual(Set(store.manifestItems.map(\.guid)), ["BILLS-119hr1", "BILLS-119hr2", "BILLS-119hr3"])
        XCTAssertNil(store.loadErrorMessage)
        await waitForCacheWrite(scope: scope)
    }

    /// A store that holds every bill, as the Bills tab reads it: the window shows a bill once the store's visible bills
    /// hold one. Each load returns with its window's bills, also when the manifest did not change (the loads past 8
    /// weeks reuse the manifest in memory), so the widening stops at 12 weeks, the first window with a bill, rather
    /// than running on to a year while the debounced recalculation waits. The 8-week window is still asked inline.
    @MainActor
    func testWideningOverEveryBillInMemoryStopsAtTheFirstWindowWithABill() async throws {
        let now = Date()
        let generatedAt = now.addingTimeInterval(-60 * 60)
        let transport = RecordingTransport()
        transport.responses = [pointer(generatedAt: generatedAt), Data(), manifest([], now: now)]
        snapshot(manifest([(2, 80), (3, 150)], now: now, generatedAt: generatedAt))
        let (store, scope) = makeStore(SnapshotBackedBillsService(cache: cache, transport: transport))
        await store.load(loadFullManifest: true, historyWindow: BillboardHistoryWindow(rawValue: 49))
        await waitForCacheWrite(scope: scope)
        XCTAssertTrue(store.hasFullManifestCoverage)
        XCTAssertTrue(store.activeManifestBills.isEmpty)
        var widened: [Int] = []

        await store.widenHistoryWindow(
            from: BillboardHistoryWindow(rawValue: 49),
            widenFirst: false,
            didWiden: { widened.append($0.rawValue) },
            hasPendingBills: { _ in !store.activeManifestBills.isEmpty }
        )

        XCTAssertEqual(widened, [56, 63, 70, 77, 84])
        XCTAssertEqual(store.activeManifestBills.compactMap(\.guid), ["BILLS-119hr2"])
        // The full load (pointer, then delta), then the 8-week window inline; nothing past 8 weeks.
        XCTAssertEqual(transport.requests.map { $0.queryParameters?["delivery"] }, ["snapshot", nil, nil])
        XCTAssertEqual(transport.requests.last?.queryParameters?["facts"], "1")
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        assertFactsOnlyWithinEightWeeks(transport.requests, now: Date())
        XCTAssertNil(store.loadErrorMessage)
        await waitForCacheWrite(scope: scope)
    }

    /// "Load older bills" past 8 weeks caches the whole manifest (from the snapshot) and keeps the store's window. The
    /// next load that reuses the store's manifest (a topic page's or Search's `ensureFullManifestLoaded`) reads that
    /// copy rather than claim every bill for the window, with no request.
    @MainActor
    func testLoadMorePastEightWeeksThenEveryBillClaimsEveryBillOnlyWithEveryBill() async throws {
        let now = Date()
        let generatedAt = now.addingTimeInterval(-60 * 60)
        let transport = RecordingTransport()
        transport.responses = [manifest([(1, 3)], now: now), pointer(generatedAt: generatedAt), Data()]
        snapshot(manifest([(1, 3), (2, 60), (3, 150)], now: now, generatedAt: generatedAt))
        let (store, scope) = makeStore(SnapshotBackedBillsService(cache: cache, transport: transport))
        await store.load(forceRefresh: true, historyWindow: BillboardHistoryWindow(rawValue: 56))
        await waitForCacheWrite(scope: scope)

        // At least a week further back than 8 weeks: read from the snapshot, which is cached as every bill.
        await store.loadMore()
        await waitForCacheWrite(scope: scope)
        XCTAssertEqual(transport.requests.map { $0.queryParameters?["delivery"] }, [nil, "snapshot", nil])
        XCTAssertEqual(cache.coverage(), .full)
        XCTAssertFalse(store.hasFullManifestCoverage)
        XCTAssertEqual(store.manifestItems.map(\.guid), ["BILLS-119hr1"])
        XCTAssertTrue(store.bills.contains { $0.guid == "BILLS-119hr2" })

        await store.ensureFullManifestLoaded()

        XCTAssertTrue(store.hasFullManifestCoverage)
        XCTAssertEqual(Set(store.manifestItems.map(\.guid)), ["BILLS-119hr1", "BILLS-119hr2", "BILLS-119hr3"])
        XCTAssertEqual(transport.requests.count, 3, "the cached copy is read, not fetched again")
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        await waitForCacheWrite(scope: scope)
    }
}

/// The live `BillsService` over a test's own manifest cache, a recording transport and `StubURLProtocol`'s snapshot
/// session, so the store, the service, the snapshot path and the cache's rules run as in the app.
@MainActor
private final class SnapshotBackedBillsService: BillsServicing {
    let cache: BillsManifestCache
    let transport: RecordingTransport

    init(cache: BillsManifestCache, transport: RecordingTransport) {
        self.cache = cache
        self.transport = transport
    }

    func getBillsManifest(updatedAfter: Date?) async throws -> [BillsManifestItem] {
        let snapshotClient = BillsManifestSnapshotClient(session: StubURLProtocol.session())
        return try await APIClient.$current.withValue(transport.client) {
            try await BillsManifestSnapshotClient.$current.withValue(snapshotClient) {
                try await BillsManifestCache.$current.withValue(cache) {
                    try await BillsService.getBillsManifest(updatedAfter: updatedAfter)
                }
            }
        }
    }

    func getProcessedBill(guid: String, congress: String?, billType: String?, billID: String?) async throws -> Bill {
        throw FakeServiceError()
    }

    nonisolated func cachedBillsManifest() -> [BillsManifestItem]? {
        BillsManifestCache.$current.withValue(cache) { BillsService.cachedBillsManifest() }
    }

    nonisolated func cachedBillsManifestIsFresh(maxAge: TimeInterval) -> Bool {
        BillsManifestCache.$current.withValue(cache) { BillsService.cachedBillsManifestIsFresh(maxAge: maxAge) }
    }

    nonisolated func cachedBillsManifestIsFull() -> Bool {
        BillsManifestCache.$current.withValue(cache) { BillsService.cachedBillsManifestIsFull() }
    }

    nonisolated func cachedBillsManifestIsFull(maxAge: TimeInterval) -> Bool {
        BillsManifestCache.$current.withValue(cache) { BillsService.cachedBillsManifestIsFull(maxAge: maxAge) }
    }

    nonisolated func cachedCompanionGroups() -> [BillCompanionGroup]? {
        BillsManifestCache.$current.withValue(cache) { BillsService.cachedCompanionGroups() }
    }
}
