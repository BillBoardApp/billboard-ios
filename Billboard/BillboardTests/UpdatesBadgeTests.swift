import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// The Updates badge (UX-35, approved 2026-11-23): Recent actions' rows not seen since Updates was last opened and not
/// cleared, plus 1 for an unread Weekly Brief from Sunday 10:00 to Monday 23:59 New York time, and nothing else. With
/// no seen rows saved for the account, the first list that loads counts as seen (decided by the maintainers
/// 2026-12-04). A bill push that reaches the running app reads Recent actions again, once for a burst, never dropping a
/// push that comes after a read started, keeping Updates' 2-minute rule, and never for an account that has signed out.
@MainActor
final class UpdatesBadgeTests: XCTestCase {
    // MARK: - What the badge counts

    func testOnlyRowsNotSeenAndNotClearedCount() async throws {
        let rows = try RecentActionsStoreTests.decodedFixture()
        // An account whose seen rows were saved before, so this list is not its first.
        let harness = try makeStore(rows: rows, seenRows: [])
        let store = harness.store
        await store.refresh()
        XCTAssertEqual(updatesBadge(store), 3, "every row is new")

        let undo = makeUndoCenter()
        store.clear([rows[0].id], message: .cleared(numbers: [rows[0].officialNumber]), undoCenter: undo)
        XCTAssertEqual(updatesBadge(store), 2, "a cleared row never counts")

        store.markAllSeen()
        XCTAssertEqual(updatesBadge(store), 0, "Updates has shown the rest")

        store.restoreCleared([rows[0].id])
        XCTAssertEqual(updatesBadge(store), 0, "Undo brings back a row Updates had in its list, and it was seen with it")

        // A newer action on H.R. 77 is a new row: it counts until it is seen, and never once it is cleared.
        let newer = RecentActionsStoreTests.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate")
        harness.service.result = .success([newer] + rows.dropFirst())
        await store.refresh()
        XCTAssertEqual(updatesBadge(store), 1)
        store.clear([newer.id], message: .cleared(numbers: [newer.officialNumber]), undoCenter: undo)
        XCTAssertEqual(updatesBadge(store), 0)
        store.restoreCleared([newer.id])
        XCTAssertEqual(updatesBadge(store), 1, "Undo of a row not seen yet counts it again")
    }

    /// Bills that passed or failed, and new and updated ones, count on Bills only: the Updates badge has no input for
    /// them, nor for the alerts pushes leave.
    func testNothingButTheRowsAndTheBriefCountsOnUpdates() {
        // A Passed bill that has passed only the House is back on Bills, stamped PASSED HOUSE (UX-38); one whose row
        // says nothing of its passage (H.R. 1) stays off.
        var oneChamber = bill("BILLS-119hr6", .passed)
        oneChamber.manifestFacts = BillsManifestItem.Facts(introducedDate: "2026-09-02", passedHouseOn: "2026-11-18")
        let bills: [Bill] = [
            bill("BILLS-119hr1", .passed),
            bill("BILLS-119hr2", .failed),
            bill("BILLS-119hr3", .finalized),
            bill("BILLS-119hr4", .new),
            bill("BILLS-119hr5", .updated),
            oneChamber
        ]
        let counts = TabBadgeCalculator.counts(for: snapshot(bills: bills, unseen: 0, brief: 0))
        XCTAssertEqual(counts.updates, 0)
        XCTAssertEqual(counts.home, 3, "the Bills badge counts the new, the updated and the PASSED HOUSE bill")

        XCTAssertEqual(TabBadgeCalculator.counts(for: snapshot(bills: bills, unseen: 4, brief: 0)).updates, 4)
        XCTAssertEqual(TabBadgeCalculator.counts(for: snapshot(bills: bills, unseen: 4, brief: 1)).updates, 5)
        XCTAssertEqual(TabBadgeCalculator.counts(for: snapshot(bills: bills, unseen: 4, brief: 1)).home, 3)
    }

    /// An unread brief adds 1 from its release, Sunday 10:00 New York time, through Monday 23:59:59, and not before or
    /// after; a read brief adds nothing.
    func testTheBriefAddsOneOnlyFromSundayTenToMondayMidnight() throws {
        let release = try date("2026-11-15T15:00:00Z") // Sunday 10:00 EST
        let window = WeeklyDigestStore.latestPublishedWindow(relativeTo: release)
        XCTAssertEqual(window.releaseAt, release)
        let unread = brief(for: window)
        var read = unread
        read.isRead = true

        let times: [(String, String, Int)] = [
            ("Saturday noon", "2026-11-14T17:00:00Z", 0),
            ("Sunday 9:59:59", "2026-11-15T14:59:59Z", 0),
            ("Sunday 10:00", "2026-11-15T15:00:00Z", 1),
            ("Sunday evening", "2026-11-16T01:00:00Z", 1),
            ("Monday 23:59:59", "2026-11-17T04:59:59Z", 1),
            ("Tuesday 00:00", "2026-11-17T05:00:00Z", 0),
            ("Thursday", "2026-11-19T17:00:00Z", 0)
        ]
        for (name, text, added) in times {
            let now = try date(text)
            let briefCount = WeeklyDigestStore.unreadDigestCount(digest: unread, now: now)
            XCTAssertEqual(briefCount, added, name)
            XCTAssertEqual(TabBadgeCalculator.counts(for: snapshot(bills: [], unseen: 2, brief: briefCount)).updates, 2 + added, name)
            XCTAssertEqual(WeeklyDigestStore.unreadDigestCount(digest: read, now: now), 0, "\(name): a read brief")
        }
    }

    /// Opening Updates (`NotificationsView` with `isActive`) marks its rows seen, so the row part of the badge goes to
    /// 0; an unread brief still counts until it is opened.
    func testOpeningUpdatesZeroesTheRowPart() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let rows = try RecentActionsStoreTests.decodedFixture()
        let store = try makeStore(rows: rows, seenRows: []).store
        let loaded = expectation(description: "the launch read")
        Task {
            await store.refresh()
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 10)
        let sundayNoon = try date("2026-11-15T17:00:00Z")
        let briefCount = WeeklyDigestStore.unreadDigestCount(
            digest: brief(for: WeeklyDigestStore.latestPublishedWindow(relativeTo: sundayNoon)),
            now: sundayNoon
        )
        XCTAssertEqual(TabBadgeCalculator.counts(for: snapshot(bills: [], unseen: store.unseenRowCount, brief: briefCount)).updates, 4)

        let host = AccessibilityTreeText.Host(
            updatesTab(store),
            size: CGSize(width: scene.screen.bounds.width, height: 1200),
            settle: 0.3,
            scene: scene
        )
        defer { host.close() }
        XCTAssertTrue(host.run(until: { store.unseenRowCount == 0 }), "Updates marks the rows it shows seen")
        XCTAssertEqual(TabBadgeCalculator.counts(for: snapshot(bills: [], unseen: store.unseenRowCount, brief: briefCount)).updates, 1)
    }

    // MARK: - Bill pushes

    func testABurstOfBillPushesIsReadOnce() async throws {
        let pause = ManualPause()
        let harness = try makeStore(rows: try RecentActionsStoreTests.decodedFixture(), seenRows: [], pause: pause)
        let (store, service) = (harness.store, harness.service)

        // A push about five bills posts one notification for each.
        for _ in 0..<5 { store.refreshAfterBillPush() }
        try await until { pause.isWaiting }
        XCTAssertEqual(pause.requested, [RecentActionsStore.pushQuietPeriod])
        XCTAssertEqual(service.fetchCount, 0, "it waits for the burst to end")

        // Another push in the quiet period: it waits again.
        store.refreshAfterBillPush()
        pause.finish()
        try await until { pause.requested.count == 2 && pause.isWaiting }
        XCTAssertEqual(service.fetchCount, 0)

        pause.finish()
        try await until { service.fetchCount == 1 && !store.isLoading }
        try await settle()
        XCTAssertEqual(service.fetchCount, 1, "one read for the burst")
        XCTAssertFalse(pause.isWaiting, "nothing more waits")
        XCTAssertEqual(store.unseenRowCount, 3)
    }

    /// The read a bill push starts seeds like any other: with no seen rows saved for the account, its list is the first
    /// and counts as seen; a row that a later push brings counts.
    func testTheFirstListAPushReadsCountsAsSeen() async throws {
        let pause = ManualPause()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let rows = try RecentActionsStoreTests.decodedFixture()
        let harness = try makeStore(rows: rows, now: { clock }, pause: pause)
        let (store, service) = (harness.store, harness.service)

        store.refreshAfterBillPush()
        try await until { pause.isWaiting }
        pause.finish()
        try await until { service.fetchCount == 1 && !store.isLoading }
        XCTAssertEqual(updatesBadge(store), 0, "the first list counts as seen")
        XCTAssertEqual(RecentActionsStoreTests.savedSeenRows(scope: harness.scope, defaults: harness.defaults), rows.map(\.id))

        clock += RecentActionsStore.updatesRefreshAge
        let newer = RecentActionsStoreTests.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate")
        service.result = .success([newer] + rows.dropFirst())
        store.refreshAfterBillPush()
        try await until { pause.isWaiting }
        pause.finish()
        try await until { service.fetchCount == 2 && !store.isLoading }
        XCTAssertEqual(updatesBadge(store), 1, "a row a later push brings counts")
    }

    /// Pushes that keep coming hold the read back no longer than `pushLongestWait`.
    func testPushesThatKeepComingAreReadWithinTheLongestWait() async throws {
        let pause = ManualPause()
        let harness = try makeStore(pause: pause)
        let (store, service) = (harness.store, harness.service)
        store.refreshAfterBillPush()
        let pauses = Int(RecentActionsStore.pushLongestWait / RecentActionsStore.pushQuietPeriod)
        for count in 1...pauses {
            try await until { pause.requested.count == count && pause.isWaiting }
            store.refreshAfterBillPush()
            pause.finish()
        }
        try await until { service.fetchCount == 1 && !store.isLoading }
        XCTAssertEqual(pause.requested.count, pauses)
    }

    /// A read already out when a push comes may not have its news: the list is read again after it, once the list is 2
    /// minutes old (Updates' rule). The push is not dropped.
    func testAPushDuringAReadIsReadAgainAfterIt() async throws {
        let pause = ManualPause()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let harness = try makeStore(rows: try RecentActionsStoreTests.decodedFixture(), now: { clock }, pause: pause)
        let (store, service) = (harness.store, harness.service)
        let gate = CancellableGate()
        service.hold = gate
        let launch = Task { await store.refresh() }
        try await until { service.fetchCount == 1 }

        store.refreshAfterBillPush()
        try await until { pause.isWaiting }
        pause.finish()
        try await settle()
        XCTAssertEqual(service.fetchCount, 1, "the read out is not joined as if it answered for the push")

        clock += 1
        gate.open()
        await launch.value
        try await until { pause.requested.count == 2 && pause.isWaiting }
        XCTAssertEqual(pause.requested.last, RecentActionsStore.pushQuietPeriod)
        pause.finish()
        try await until { pause.requested.count == 3 && pause.isWaiting }
        XCTAssertEqual(pause.requested.last, .seconds(RecentActionsStore.updatesRefreshAge), "until the list is 2 minutes old")
        XCTAssertEqual(service.fetchCount, 1)

        clock += RecentActionsStore.updatesRefreshAge
        pause.finish()
        try await until { service.fetchCount == 2 && !store.isLoading }
        try await settle()
        XCTAssertEqual(service.fetchCount, 2)
        XCTAssertFalse(pause.isWaiting)
    }

    /// A push to a list read less than 2 minutes ago is read when the list turns 2 minutes old; to an older list, as
    /// soon as the burst ends.
    func testAPushKeepsUpdatesTwoMinuteRule() async throws {
        let pause = ManualPause()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let harness = try makeStore(rows: try RecentActionsStoreTests.decodedFixture(), now: { clock }, pause: pause)
        let (store, service) = (harness.store, harness.service)
        await store.refresh()

        clock += 30
        store.refreshAfterBillPush()
        try await until { pause.isWaiting }
        pause.finish()
        try await until { pause.requested.count == 2 && pause.isWaiting }
        XCTAssertEqual(pause.requested.last, .seconds(RecentActionsStore.updatesRefreshAge - 30))
        XCTAssertEqual(service.fetchCount, 1)
        clock += RecentActionsStore.updatesRefreshAge - 30
        pause.finish()
        try await until { service.fetchCount == 2 && !store.isLoading }

        clock += RecentActionsStore.updatesRefreshAge
        store.refreshAfterBillPush()
        try await until { pause.requested.count == 3 && pause.isWaiting }
        pause.finish()
        try await until { service.fetchCount == 3 && !store.isLoading }
        XCTAssertEqual(pause.requested.count, 3, "a list 2 minutes old is read as soon as the burst ends")
    }

    /// A read that ends while a push waits for the 2-minute mark (a pull to refresh) starts the 2 minutes again: a push
    /// that came after that read is read when that read's list is 2 minutes old, not sooner.
    func testAReadDuringTheTwoMinuteWaitStartsItAgain() async throws {
        let pause = ManualPause()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let harness = try makeStore(rows: try RecentActionsStoreTests.decodedFixture(), now: { clock }, pause: pause)
        let (store, service) = (harness.store, harness.service)
        await store.refresh()

        clock += 10
        store.refreshAfterBillPush()
        try await until { pause.isWaiting }
        pause.finish()
        try await until { pause.requested.count == 2 && pause.isWaiting }
        XCTAssertEqual(pause.requested.last, .seconds(RecentActionsStore.updatesRefreshAge - 10))

        // A pull to refresh 100 s after the first read answers for that push; a push 10 s later waits for a read.
        clock += 90
        await store.refresh()
        XCTAssertEqual(service.fetchCount, 2)
        clock += 10
        store.refreshAfterBillPush()

        // The first wait ends 20 s after the pull to refresh: the store waits until that list is 2 minutes old.
        clock += 10
        pause.finish()
        try await until { pause.requested.count == 3 && pause.isWaiting }
        XCTAssertEqual(pause.requested.last, .seconds(RecentActionsStore.updatesRefreshAge - 20))
        XCTAssertEqual(service.fetchCount, 2, "no read 20 s after the last one")

        clock += RecentActionsStore.updatesRefreshAge - 20
        pause.finish()
        try await until { service.fetchCount == 3 && !store.isLoading }
        try await settle()
        XCTAssertEqual(service.fetchCount, 3)
        XCTAssertFalse(pause.isWaiting)
    }

    /// A read that starts after the last push (pull to refresh, Updates showing, a return to the app) answers for it.
    func testAReadThatStartsAfterThePushAnswersForIt() async throws {
        let pause = ManualPause()
        let harness = try makeStore(rows: try RecentActionsStoreTests.decodedFixture(), pause: pause)
        let (store, service) = (harness.store, harness.service)
        store.refreshAfterBillPush()
        try await until { pause.isWaiting }
        await store.refresh()
        XCTAssertEqual(service.fetchCount, 1)

        pause.finish()
        try await settle()
        XCTAssertEqual(service.fetchCount, 1, "no second read")
        XCTAssertFalse(pause.isWaiting)
    }

    func testNothingIsReadAfterSignOutOrOnceTheTabsGo() async throws {
        let pause = ManualPause()
        let harness = try makeStore(rows: try RecentActionsStoreTests.decodedFixture(), pause: pause)
        let (store, service) = (harness.store, harness.service)
        store.refreshAfterBillPush()
        try await until { pause.isWaiting }
        store.cancelPushReads()
        try await until { !pause.isWaiting }
        try await settle()
        XCTAssertEqual(service.fetchCount, 0, "the tabs went")

        // A push after that is read as usual.
        store.refreshAfterBillPush()
        try await until { pause.isWaiting }
        RecentActionsStore.clearCache(scope: harness.scope, defaults: harness.defaults)
        pause.finish()
        try await settle()
        XCTAssertEqual(service.fetchCount, 0, "the account signed out while the push waited")

        store.refreshAfterBillPush()
        try await settle()
        XCTAssertFalse(pause.isWaiting, "a push after sign-out waits for nothing")
        XCTAssertEqual(service.fetchCount, 0)
    }

    // MARK: - Helpers

    private struct Harness {
        let store: RecentActionsStore
        let service: FakeRecentActionsService
        let scope: String
        let defaults: UserDefaults
    }

    /// A store for a fresh account on its own defaults, a fake service, the clock `now` reads and, when given, `pause`.
    /// With `seenRows`, those are saved as the account's seen rows first (`RecentActionsStoreTests.saveSeenRows`).
    private func makeStore(
        rows: [RecentAction] = [],
        seenRows: [String]? = nil,
        now: @escaping () -> Date = { Date() },
        pause: ManualPause? = nil
    ) throws -> Harness {
        let scope = "updates-badge-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: scope))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: scope) }
        if let seenRows { RecentActionsStoreTests.saveSeenRows(seenRows, scope: scope, defaults: defaults) }
        let service = FakeRecentActionsService(rows: rows)
        let store: RecentActionsStore
        if let pause {
            store = RecentActionsStore(scope: scope, defaults: defaults, service: service, now: now, pause: { try await pause.pause($0) })
            addTeardownBlock { @MainActor in
                store.cancelPushReads()
                pause.finish()
            }
        } else {
            store = RecentActionsStore(scope: scope, defaults: defaults, service: service, now: now)
        }
        return Harness(store: store, service: service, scope: scope, defaults: defaults)
    }

    private func updatesBadge(_ store: RecentActionsStore) -> Int {
        TabBadgeCalculator.counts(for: snapshot(bills: [], unseen: store.unseenRowCount, brief: 0)).updates
    }

    private func snapshot(bills: [Bill], unseen: Int, brief: Int) -> TabBadgeCalculator.Snapshot {
        TabBadgeCalculator.Snapshot(
            activeManifestBills: bills,
            dismissedBillIDs: [],
            userProfile: .placeholder(),
            unseenRecentActionCount: unseen,
            unreadDigestCount: brief,
            historyWindow: .oneWeek,
            voteStatesByBillID: [:]
        )
    }

    /// A recent bill with an active priority, so it matches the placeholder profile.
    private func bill(_ guid: String, _ status: BillStatus) -> Bill {
        Bill(
            id: UUID.deterministic(from: guid),
            title: "Bill \(guid)",
            category: "Other",
            soWhat: "",
            storedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-60 * 60)),
            billStatus: status,
            guid: guid,
            userVoted: false,
            isPriority: true,
            // Introduced today: a New bill carries NEW, so the Bills badge counts it (UX-29).
            manifestFacts: BillsManifestItem.Facts(introducedDate: EasternDay.key(for: CongressCalendar.now()))
        )
    }

    private func brief(for window: DigestPublicationWindow) -> WeeklyDigest {
        WeeklyDigest(
            id: window.id,
            title: "Your Week in Congress",
            summary: "One bill you watch moved this week.",
            weekStart: window.start,
            weekEnd: window.end,
            publishedAt: window.releaseAt,
            source: .remote,
            isRead: false,
            stats: [],
            sections: []
        )
    }

    private func date(_ text: String) throws -> Date {
        try XCTUnwrap(FlexibleISO8601.parse(text), text)
    }

    private func makeUndoCenter() -> UndoCenter {
        UndoCenter(
            scheduler: ManualUndoScheduler(),
            notificationCenter: NotificationCenter(),
            isVoiceOverRunning: { false },
            isSwitchControlRunning: { false },
            announce: { _ in }
        )
    }

    /// Updates as the tabs show it, with its stores on fakes.
    private func updatesTab(_ store: RecentActionsStore) -> some View {
        let scope = "updates-badge-tab-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: scope) ?? .standard
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: scope) }
        let billsStore = BillsStore(bills: [], cacheScope: scope, service: FakeBillsService(), preferencesService: FakePreferencesService())
        let voteStore = BillVoteStore(cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)), service: FakeBillVotesService())
        billsStore.connect(voteStore: voteStore)
        addTeardownBlock { withExtendedLifetime(voteStore) {} }
        return NavigationStack { NotificationsView(isActive: true) }
            .environmentObject(billsStore)
            .environmentObject(voteStore)
            .environmentObject(UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService()))
            .environmentObject(CivicScoreStore(scope: scope, userDefaults: defaults, service: FakeCivicService()))
            .environmentObject(WeeklyDigestStore(scope: scope, defaults: defaults, digestService: EmptyWeeklyDigestService()))
            .environmentObject(store)
    }

    /// Lets the store's tasks run until `condition` holds; fails after 5 seconds.
    private func until(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("timed out", file: file, line: line)
                return
            }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Lets the store's tasks run for a moment, for a check that nothing more happens.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(100))
    }
}

/// `RecentActionsStore`'s pause, ended by the test: `finish()` ends the pauses under way as if their time had passed.
/// A cancelled task's pause throws `CancellationError`, as `Task.sleep` does.
@MainActor
final class ManualPause {
    private(set) var requested: [Duration] = []
    private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]

    var isWaiting: Bool { !waiters.isEmpty }

    func pause(_ duration: Duration) async throws {
        requested.append(duration)
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters[id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    func finish() {
        let pending = Array(waiters.values)
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }

    private func cancel(_ id: UUID) {
        waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
}
