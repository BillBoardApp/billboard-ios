import XCTest
@testable import Billboard

/// APPF-33: the phone fetches its full bill list again once the copy's last full fetch is 30 days old, since a windowed
/// fetch never brings what the server repaired or added with an older date. The old copy stays in use meanwhile and when
/// the fetch fails, a failed fetch waits a day, and phones that fetched together fall due up to three days apart.
@MainActor
final class FullListRefreshTests: XCTestCase {
    private nonisolated static let day: TimeInterval = 86_400
    private var cache = BillsManifestCache(namespace: "full-list-refresh-tests")
    private var scope = ""

    override func setUp() async throws {
        cache = BillsManifestCache(namespace: "full-list-refresh-tests-\(UUID().uuidString)")
        scope = "full-list-refresh-tests-\(UUID().uuidString)"
    }

    override func tearDown() async throws {
        cache.clear()
        BillsStore.clearCachedBills(scope: scope)
    }

    private func item(_ number: Int, title: String? = nil, daysAgo: Double = 400) -> BillsManifestItem {
        BillsManifestItem(
            guid: "BILLS-119hr\(number)",
            congress: "119",
            billType: "hr",
            billID: "\(number)",
            updatedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-daysAgo * Self.day)),
            subCategories: [],
            lifeAreas: [],
            sponsors: [],
            cosponsors: [],
            title: title ?? "Bill \(number)"
        )
    }

    private var due: TimeInterval {
        UserDefaults.standard.double(forKey: cache.fullRefreshDueKey)
    }

    // MARK: - When a copy falls due

    /// 30 days after the full fetch, and at most 3 days more: a day before that no phone fetches, and after it each does.
    func testAFullFetchFallsDueAgainAfterThirtyDaysAndAtMostThreeMore() {
        let stored = Date()
        cache.store([item(1)], fetched: .full)

        XCTAssertFalse(cache.claimFullRefresh(now: stored))
        XCTAssertFalse(cache.claimFullRefresh(now: stored.addingTimeInterval(29.9 * Self.day)))
        XCTAssertTrue(cache.claimFullRefresh(now: stored.addingTimeInterval(33.1 * Self.day)))
    }

    /// Phones that fetched in the same minute don't fall due in the same hour: the due times of 200 are spread over the
    /// three days, with at most a few in any hour.
    func testPhonesThatFetchedTogetherFallDueApart() {
        let start = Date().timeIntervalSince1970
        let hours = (0..<200).map { _ in
            cache.store([item(1)], fetched: .full)
            return Int((due - start - 30 * Self.day) / 3600)
        }
        XCTAssertGreaterThanOrEqual(hours.min() ?? -1, 0)
        XCTAssertLessThanOrEqual(hours.max() ?? .max, 72)
        XCTAssertGreaterThan(Set(hours).count, 40, "of 72 hours")
        XCTAssertLessThan(Dictionary(grouping: hours, by: { $0 }).values.map(\.count).max() ?? .max, 20)
    }

    /// The Bills tab's windowed fetches keep the copy current but don't renew the bills outside their window, so they
    /// don't put the refresh off.
    func testAWindowedFetchDoesNotPutTheRefreshOff() {
        cache.store([item(1)], fetched: .full)
        let before = due

        XCTAssertEqual(cache.store([item(2, daysAgo: 1)], fetched: .windowed(updatedAfter: Date().addingTimeInterval(-7 * Self.day))), .full)

        XCTAssertGreaterThan(before, 0)
        XCTAssertEqual(due, before)
    }

    /// Asking is a try. One that brought nothing (it failed, was cancelled, or the app was closed) leaves the next for a
    /// day later, whatever number of times the app is opened meanwhile.
    func testATryThatBroughtNothingWaitsADay() {
        cache.store([item(1)], fetched: .full)
        let first = Date().addingTimeInterval(40 * Self.day)
        XCTAssertTrue(cache.claimFullRefresh(now: first))

        for minutes in [0, 1, 60, 23 * 60] as [TimeInterval] {
            XCTAssertFalse(cache.claimFullRefresh(now: first.addingTimeInterval(minutes * 60)), "\(minutes) minutes later")
        }
        XCTAssertTrue(cache.claimFullRefresh(now: first.addingTimeInterval(Self.day + 1)))
        XCTAssertFalse(cache.claimFullRefresh(now: first.addingTimeInterval(Self.day + 2)))
    }

    /// A copy written by 1.3 has no due time, so its age is not known: it falls due within three days, not at once on
    /// every phone that updates.
    func testACopyWithNoRecordFallsDueWithinThreeDays() {
        cache.store([item(1)], fetched: .full)
        UserDefaults.standard.removeObject(forKey: cache.fullRefreshDueKey)
        let now = Date()

        XCTAssertFalse(cache.claimFullRefresh(now: now))
        XCTAssertGreaterThanOrEqual(due, now.timeIntervalSince1970)
        XCTAssertLessThan(due, now.timeIntervalSince1970 + 3 * Self.day)
        XCTAssertTrue(cache.claimFullRefresh(now: now.addingTimeInterval(3 * Self.day)))
    }

    // MARK: - A clock that was wrong

    /// The clock was years ahead when the list was fetched, then set right: the due time it left is not waited for.
    func testAClockThatWasAheadDoesNotStopTheRefresh() {
        let now = Date()
        for ahead in [34, 365, 20 * 365] as [TimeInterval] {
            UserDefaults.standard.set(now.timeIntervalSince1970 + ahead * Self.day, forKey: cache.fullRefreshDueKey)
            XCTAssertFalse(cache.claimFullRefresh(now: now), "\(ahead) days: not at once")
            XCTAssertTrue(cache.claimFullRefresh(now: now.addingTimeInterval(3 * Self.day)), "\(ahead) days: within three days")
        }
    }

    /// The clock was behind, or is behind now: at most one fetch comes early, and never one after the other.
    func testAClockThatWasBehindBringsOneEarlyRefresh() {
        let now = Date()
        UserDefaults.standard.set(now.timeIntervalSince1970 - 5 * 365 * Self.day, forKey: cache.fullRefreshDueKey)
        XCTAssertTrue(cache.claimFullRefresh(now: now))
        XCTAssertFalse(cache.claimFullRefresh(now: now))

        cache.store([item(1)], fetched: .full)
        let past = now.addingTimeInterval(-5 * 365 * Self.day)
        XCTAssertFalse(cache.claimFullRefresh(now: past), "the clock now says a time before the fetch")
        XCTAssertFalse(cache.claimFullRefresh(now: past.addingTimeInterval(60)))
    }

    // MARK: - The store

    /// A store that restored a full copy of `old`.
    private func store(_ service: FakeBillsService, old: [BillsManifestItem]) async -> BillsStore {
        service.cachedManifest = old
        service.cacheIsFull = true
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        await store.restoreCachedStateIfNeeded()
        XCTAssertTrue(store.hasFullManifestCoverage, "precondition: every bill is in")
        return store
    }

    private func titles(_ store: BillsStore) -> [String] {
        store.searchableBills().map(\.title)
    }

    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), line: line)
    }

    /// The whole manifest is fetched again, also when the last windowed fetch was a minute ago. While it downloads,
    /// Search goes on with every bill of the old copy, with no loading line and nothing that says a load is running.
    func testTheOldListStaysWhileTheNewOneDownloads() async {
        let service = FakeBillsService()
        let store = await store(service, old: [item(1, title: "Before the repair")])
        service.cacheIsFresh = true
        service.fullRefreshIsDue = true
        service.manifestResults = [.success([item(1, title: "Repaired"), item(2, title: "Added with an old date")])]
        let download = CancellableGate()
        service.holdFullManifest = download

        let refresh = Task { await store.refreshFullManifestIfTooOld() }
        await waitUntil { service.manifestRequests.count == 1 }
        XCTAssertEqual(service.manifestRequests, [nil], "the whole manifest")
        XCTAssertEqual(titles(store), ["Before the repair"])
        XCTAssertTrue(store.hasFullManifestCoverage, "still every bill: Search shows no loading line")
        XCTAssertFalse(store.isLoading)

        download.open()
        await refresh.value
        XCTAssertEqual(titles(store), ["Repaired", "Added with an old date"])
        XCTAssertTrue(store.hasFullManifestCoverage)
        await settleBillsCache(scope: scope)
    }

    /// Offline, or an empty answer: the old copy stays, and nothing says that something failed.
    func testTheOldListStaysWhenTheFetchFails() async {
        let service = FakeBillsService()
        let store = await store(service, old: [item(1), item(2)])
        service.fullRefreshIsDue = true
        service.manifestResults = [.failure(FakeServiceError()), .success([])]

        for name in ["offline", "an empty answer"] {
            await store.refreshFullManifestIfTooOld()
            XCTAssertEqual(titles(store), ["Bill 1", "Bill 2"], name)
            XCTAssertTrue(store.hasFullManifestCoverage, name)
            XCTAssertNil(store.errorMessage, name)
            XCTAssertNil(store.loadErrorMessage, name)
            XCTAssertFalse(store.isLoading, name)
        }
        XCTAssertEqual(service.manifestRequests.count, 2)
    }

    /// The same for a phone's first full list, which Search asks for soon after the Bills tab's own fetch: an empty answer
    /// is not every bill. The bills stay, Search says the load failed, and Try again fetches the list.
    func testAnEmptyFirstFullListIsNotEveryBill() async {
        let service = FakeBillsService()
        service.manifestResults = [.success([item(1, daysAgo: 1)]), .success([]), .success([item(1, daysAgo: 1), item(2)])]
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        await store.load(historyWindow: .oneWeek)
        service.cacheIsFresh = true

        await store.ensureFullManifestLoaded(historyWindow: .oneWeek)
        XCTAssertEqual(service.manifestRequests.count, 2)
        XCTAssertNil(service.manifestRequests.last ?? nil, "the whole manifest")
        XCTAssertFalse(store.hasFullManifestCoverage)
        XCTAssertEqual(titles(store), ["Bill 1"])
        XCTAssertNotNil(store.loadErrorMessage)

        await store.ensureFullManifestLoaded(historyWindow: .oneWeek)
        XCTAssertTrue(store.hasFullManifestCoverage)
        XCTAssertEqual(titles(store), ["Bill 1", "Bill 2"])
        XCTAssertNil(store.loadErrorMessage)
        await settleBillsCache(scope: scope)
    }

    /// Nothing is fetched before the copy is due, nor for a phone that holds only the Bills tab's window: the next screen
    /// that needs every bill fetches that one's.
    func testNothingIsFetchedForAYoungCopyOrAPartialOne() async {
        let young = FakeBillsService()
        let youngStore = await store(young, old: [item(1)])
        await youngStore.refreshFullManifestIfTooOld()
        XCTAssertTrue(young.manifestRequests.isEmpty)

        let partial = FakeBillsService()
        partial.cachedManifest = [item(1, daysAgo: 1)]
        partial.fullRefreshIsDue = true
        let partialStore = BillsStore(cacheScope: scope, service: partial, preferencesService: FakePreferencesService())
        await partialStore.refreshFullManifestIfTooOld()
        XCTAssertFalse(partialStore.hasFullManifestCoverage)
        XCTAssertTrue(partial.manifestRequests.isEmpty)
    }

    /// A pull to refresh while the list downloads is not skipped: the download gives way to it.
    func testAPullToRefreshComesFirst() async {
        let service = FakeBillsService()
        let store = await store(service, old: [item(1)])
        service.fullRefreshIsDue = true
        service.manifestResults = [.success([item(1, title: "From the refresh")]), .success([item(1), item(3, daysAgo: 1)])]
        service.holdFullManifest = CancellableGate()

        let refresh = Task { await store.refreshFullManifestIfTooOld() }
        await waitUntil { service.manifestRequests.count == 1 }
        // What the pull's fetch leaves in the cache: merged into the full copy.
        service.cachedManifest = [item(1), item(3, daysAgo: 1)]
        let pulled = await store.loadReportingSuccess(forceRefresh: true, historyWindow: .oneWeek)
        await refresh.value

        XCTAssertTrue(pulled)
        XCTAssertEqual(service.manifestRequests.count, 2)
        XCTAssertNotNil(service.manifestRequests.last ?? nil, "the pull's own windowed fetch")
        XCTAssertEqual(titles(store), ["Bill 1", "Bill 3"])
        await settleBillsCache(scope: scope)
    }

    // MARK: - The store over the live cache

    private func payload(_ titles: [String]) -> Data {
        let bills = titles.enumerated().map { number, title in
            #"{"guid":"BILLS-119hr\#(number + 1)","billType":"hr","congress":"119","billNumber":"\#(number + 1)","title":"\#(title)","updatedAt":"2025-07-04T12:00:00.000Z"}"#
        }
        return Data(#"{"generatedAt":"2026-12-22T12:00:00.000Z","count":\#(titles.count),"bills":[\#(bills.joined(separator: ","))]}"#.utf8)
    }

    /// From the phone's own copy to the server's answer: a fetch that fails leaves the copy and waits a day, and one that
    /// succeeds replaces it and is not made again for 30 days.
    func testAFailedRefreshWaitsADayAndAStoredOneThirty() async throws {
        let service = LiveCacheBillsService(cache: cache, transport: RecordingTransport())
        service.transport.responses = [payload(["Before the repair"])]
        _ = try await service.getBillsManifest(updatedAfter: nil)
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        await store.refreshFullManifestIfTooOld()
        XCTAssertEqual(service.transport.requests.count, 1, "the copy is new")

        // Offline, then a server that answers with no bills at all, which is not every bill either.
        service.transport.responses = []
        service.transport.failure = { _ in FakeServiceError() }
        for (name, requests) in [("offline", 2), ("no bills", 3)] {
            UserDefaults.standard.set(Date().timeIntervalSince1970 - 60, forKey: cache.fullRefreshDueKey)
            await store.refreshFullManifestIfTooOld()
            await store.refreshFullManifestIfTooOld()
            XCTAssertEqual(service.transport.requests.count, requests, "\(name): one try")
            XCTAssertEqual(due, Date().timeIntervalSince1970 + Self.day, accuracy: 60, name)
            XCTAssertEqual(cache.items()?.map(\.title), ["Before the repair"], name)
            XCTAssertEqual(cache.coverage(), .full, name)
            XCTAssertEqual(titles(store), ["Before the repair"], name)
            service.transport.failure = nil
            service.transport.responses = [payload([])]
        }

        UserDefaults.standard.set(Date().timeIntervalSince1970 - 60, forKey: cache.fullRefreshDueKey)
        service.transport.responses = [payload(["Repaired", "Added with an old date"])]
        await store.refreshFullManifestIfTooOld()
        await store.refreshFullManifestIfTooOld()
        XCTAssertEqual(service.transport.requests.count, 4)
        XCTAssertGreaterThan(due, Date().timeIntervalSince1970 + 29 * Self.day)
        XCTAssertEqual(cache.items()?.count, 2)
        XCTAssertEqual(titles(store), ["Repaired", "Added with an old date"])
        await settleBillsCache(scope: scope)
    }
}

/// The live `BillsService` over a test's own manifest cache and a recording transport.
@MainActor
private final class LiveCacheBillsService: BillsServicing {
    let cache: BillsManifestCache
    let transport: RecordingTransport

    init(cache: BillsManifestCache, transport: RecordingTransport) {
        self.cache = cache
        self.transport = transport
    }

    func getBillsManifest(updatedAfter: Date?) async throws -> [BillsManifestItem] {
        try await APIClient.$current.withValue(transport.client) {
            try await BillsManifestCache.$current.withValue(cache) {
                try await BillsService.getBillsManifest(updatedAfter: updatedAfter)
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

    nonisolated func claimFullManifestRefresh() -> Bool {
        BillsManifestCache.$current.withValue(cache) { BillsService.claimFullManifestRefresh() }
    }
}
