import Combine
import XCTest
@testable import Billboard

/// When the Updates screen reads a store after it changes. A store's `@Published` publisher sends before the write
/// (willSet), so a handler that reads the store from it sees the old value; `NotificationsView.didChange(_:)` delivers
/// on the next main-queue turn, once the write is done (APPF-31). Updates marks the rows seen this way when a new
/// Recent actions list arrives while it shows (UX-35, approved 2026-11-23), so the rows marked are the new list's.
final class UpdatesFeedRefreshTests: XCTestCase {
    /// Runs what was already queued on the main queue, which is where the publisher delivers.
    @MainActor
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @MainActor
    private func makeStore(_ rows: [RecentAction]) throws -> (RecentActionsStore, FakeRecentActionsService) {
        let suite = "updates-feed-refresh-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let service = FakeRecentActionsService(rows: rows)
        return (RecentActionsStore(scope: suite, defaults: defaults, service: service), service)
    }

    @MainActor
    func testDidChangeDeliversANewRecentActionsListOnceItIsStored() async throws {
        let first = RecentActionsStoreTests.row("BILLS-119hr77#2026-11-19#aaaa")
        let newer = RecentActionsStoreTests.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate")
        let (store, service) = try makeStore([first])
        await store.refresh()

        var direct: [[String]] = []
        var deferred: [[String]] = []
        let directSubscription = store.$rows.sink { _ in direct.append(store.rows.map(\.id)) }
        let deferredSubscription = NotificationsView.didChange(store.$rows).sink { _ in deferred.append(store.rows.map(\.id)) }
        await drainMainQueue()
        direct.removeAll()
        deferred.removeAll()

        service.result = .success([newer])
        await store.refresh()
        await drainMainQueue()

        XCTAssertEqual(direct.last, [first.id], "a handler on $rows itself reads the list being replaced")
        XCTAssertEqual(deferred.last, [newer.id], "didChange delivers once the new list is stored")
        directSubscription.cancel()
        deferredSubscription.cancel()
    }

    /// As Updates does while it shows: each new list is marked seen, so the badge does not count rows on screen.
    @MainActor
    func testAListThatArrivesWhileUpdatesShowsIsSeen() async throws {
        let (store, service) = try makeStore([RecentActionsStoreTests.row("BILLS-119hr77#2026-11-19#aaaa")])
        let subscription = NotificationsView.didChange(store.$rows).sink { _ in store.markAllSeen() }
        await store.refresh()
        await drainMainQueue()
        XCTAssertEqual(store.unseenRowCount, 0)

        service.result = .success([
            RecentActionsStoreTests.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate"),
            RecentActionsStoreTests.row("BILLS-119s5#2026-11-20#cccc", guid: "BILLS-119s5", number: "S. 5")
        ])
        await store.refresh()
        await drainMainQueue()
        XCTAssertEqual(store.unseenRowCount, 0, "the new rows are on screen, so they are seen")
        XCTAssertEqual(store.seenRowIDs.count, 3)
        subscription.cancel()
    }

    /// APPF-31: a handler reading `userStore.profile` straight from `$profile` gets the profile being replaced;
    /// through `didChange` it gets the new one.
    @MainActor
    func testDidChangeDeliversTheProfileOnceItIsStored() async {
        let userStore = UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())
        var direct: [[BillContentTypePreference]] = []
        var deferred: [[BillContentTypePreference]] = []
        let directSubscription = userStore.$profile.sink { _ in direct.append(userStore.profile.selectedBillContentTypes) }
        let deferredSubscription = NotificationsView.didChange(userStore.$profile).sink { _ in
            deferred.append(userStore.profile.selectedBillContentTypes)
        }
        await drainMainQueue()
        direct.removeAll()
        deferred.removeAll()

        userStore.updateSelectedBillContentTypes([.jointResolutions])
        for _ in 0..<20 where userStore.profile.selectedBillContentTypes != [.jointResolutions] {
            await drainMainQueue()
        }
        await drainMainQueue()

        XCTAssertEqual(userStore.profile.selectedBillContentTypes, [.jointResolutions], "the profile changed")
        XCTAssertEqual(direct.first, [], "a handler on $profile itself reads the profile being replaced")
        XCTAssertEqual(deferred.first, [.jointResolutions], "didChange delivers once the new profile is stored")
        directSubscription.cancel()
        deferredSubscription.cancel()
    }
}
