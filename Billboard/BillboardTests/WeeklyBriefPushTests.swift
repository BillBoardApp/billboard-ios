import SwiftUI
import XCTest
@testable import Billboard

/// The brief's reads for the Sunday push (UX-28): on arrival while the app runs, only for a release other than the
/// brief on hand; on a tap, one read with `trigger=push` (a project decision of 2026-11-23), as the tap's pending link opens
/// Updates. That `TabsBar` passes these to `PushDeepLinkRouter` and observes `billboardWeeklyBriefPushReceived` is
/// checked in review.
///
/// The stores run on a fixed clock (`now`, a Wednesday), so no test depends on the day it runs.
@MainActor
final class WeeklyBriefPushTests: XCTestCase {
    /// Wednesday Oct 28 2026, noon in New York: the week released on Sunday Oct 25.
    private static let now = Date(timeIntervalSince1970: 1_793_203_200)

    /// The delegate posts the brief push on arrival and on a tap, with its digest id; only a tap saves the pending
    /// link that opens Updates.
    func testTheDelegatePostsTheBriefPushOnArrivalAndOnATap() throws {
        let payload = PushNotificationPayload(userInfo: try PushNotificationPayloadTests.serversSundayPush())
        let suiteName = "WeeklyBriefPush.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let center = NotificationCenter()
        var posted: [(digestID: String?, tapped: Bool?)] = []
        let observer = center.addObserver(forName: .billboardWeeklyBriefPushReceived, object: nil, queue: nil) { note in
            posted.append((note.userInfo?["digestId"] as? String, note.userInfo?["user_interaction"] as? Bool))
        }
        defer { center.removeObserver(observer) }

        XCTAssertTrue(PushNotificationsAppDelegate.handlePushWithoutBills(payload, wasUserInteraction: false, defaults: defaults, notificationCenter: center))
        XCTAssertNil(PendingPushDeepLink.consume(defaults: defaults), "an arrival opens nothing")
        XCTAssertTrue(PushNotificationsAppDelegate.handlePushWithoutBills(payload, wasUserInteraction: true, defaults: defaults, notificationCenter: center))
        XCTAssertEqual(PendingPushDeepLink.consume(defaults: defaults), .weeklyDigest(digestId: "2026-11-22T15:00:00.000Z"))

        XCTAssertEqual(posted.map(\.digestID), ["2026-11-22T15:00:00.000Z", "2026-11-22T15:00:00.000Z"])
        XCTAssertEqual(posted.map(\.tapped), [false, true])
    }

    /// A push that arrives naming the brief on hand (by the server's id or the app's) reads nothing; one naming
    /// another release reads once, with no trigger, even with this week's brief here. One that names none reads
    /// only when this week's brief is not here.
    func testAPushThatArrivesReadsOnlyForAnotherRelease() async throws {
        let window = WeeklyDigestStore.latestPublishedWindow(relativeTo: Self.now)
        let service = FakeWeeklyDigestService(digest: brief(id: serverID(for: window), window: window))
        let (store, _, _) = try makeStore(service: service)
        await store.refresh(profile: profile)
        XCTAssertEqual(service.fetchCount, 1, "precondition: this week's brief")
        let reads = WeeklyBriefReads()

        for sameRelease in [serverID(for: window), window.id] {
            reads.readAfterPushArrival(digestID: sameRelease, store: store, profile: profile)
            for read in reads.pushReads.values { await read.value }
        }
        reads.readAfterPushArrival(digestID: nil, store: store, profile: profile)
        for read in reads.pushReads.values { await read.value }
        XCTAssertEqual(service.fetchCount, 1, "the brief on hand")

        let nextRelease = try XCTUnwrap(FlexibleISO8601.parse(serverID(for: window))).addingTimeInterval(7 * 24 * 60 * 60)
        reads.readAfterPushArrival(digestID: ISO8601DateFormatter().string(from: nextRelease), store: store, profile: profile)
        for read in reads.pushReads.values { await read.value }
        XCTAssertEqual(service.fetchCount, 2, "another release")
        XCTAssertEqual(service.triggers, [nil, nil], "an arrival is not an open")

        // Last week's brief on hand: a push for this week reads it.
        let lastWeek = Self.lastWeeksWindow()
        let older = FakeWeeklyDigestService(digest: brief(id: serverID(for: window), window: window))
        let (behind, _, _) = try makeStore(service: older, saved: brief(id: serverID(for: lastWeek), window: lastWeek))
        await behind.refreshOnPushReceipt(digestID: serverID(for: window), profile: profile)
        XCTAssertEqual(older.fetchCount, 1)
        XCTAssertEqual(behind.digest?.id, serverID(for: window))
    }

    /// A tap opens Updates through its pending link and reads the brief once with `trigger=push`, though this week's
    /// brief is here, so the server counts the open. The brief stays read. A pending link opens once, so the tap
    /// reads once; a second tap reads again.
    func testATapOpensUpdatesAndReadsOnceWithTheTrigger() async throws {
        let window = WeeklyDigestStore.latestPublishedWindow(relativeTo: Self.now)
        let service = FakeWeeklyDigestService(digest: brief(id: serverID(for: window), window: window))
        let (store, _, _) = try makeStore(service: service)
        await store.refresh(profile: profile)
        store.markCurrentDigestRead()
        let reads = WeeklyBriefReads()
        let suiteName = "WeeklyBriefPush.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let payload = PushNotificationPayload(userInfo: try PushNotificationPayloadTests.serversSundayPush())
        let appState = AppState()
        appState.selectedTab = TabsBar.Tab.home.rawValue
        var profilePath = NavigationPath()

        func tapAndOpen() throws {
            _ = PushNotificationsAppDelegate.handlePushWithoutBills(payload, wasUserInteraction: true, defaults: defaults, notificationCenter: NotificationCenter())
            let pending = try XCTUnwrap(PendingPushDeepLink.consume(defaults: defaults))
            XCTAssertTrue(PushDeepLinkRouter.openPendingWithoutBills(
                pending,
                appState: appState,
                profilePath: &profilePath,
                readWeeklyBrief: { reads.readAfterPushTap(store: store, profile: self.profile) }
            ))
            XCTAssertNil(PendingPushDeepLink.consume(defaults: defaults), "opened once")
        }

        try tapAndOpen()
        for read in reads.pushReads.values { await read.value }
        XCTAssertEqual(appState.selectedTab, TabsBar.Tab.updates.rawValue)
        XCTAssertEqual(service.fetchCount, 2)
        XCTAssertEqual(service.triggers, [nil, .push])
        XCTAssertEqual(store.digest?.isRead, true, "the read state is kept")

        try tapAndOpen()
        for read in reads.pushReads.values { await read.value }
        XCTAssertEqual(service.triggers, [nil, .push, .push], "each tap is counted")

        // A district check is not a brief: it reads nothing.
        XCTAssertTrue(PushDeepLinkRouter.openPendingWithoutBills(
            .districtCheck,
            appState: appState,
            profilePath: &profilePath,
            readWeeklyBrief: { XCTFail("a district check read the brief") }
        ))
    }

    /// A cold launch from the Sunday push, with last week's brief on the device: while the tap's link waits to open
    /// Updates, the first read and a later read leave the brief to it, so the launch makes one request, the tap's.
    func testAColdLaunchFromThePushMakesOneRequest() async throws {
        let window = WeeklyDigestStore.latestPublishedWindow(relativeTo: Self.now)
        let lastWeek = Self.lastWeeksWindow()
        let service = FakeWeeklyDigestService(digest: brief(id: serverID(for: window), window: window))
        let (store, _, _) = try makeStore(service: service, saved: brief(id: serverID(for: lastWeek), window: lastWeek))
        let suiteName = "WeeklyBriefPush.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let payload = PushNotificationPayload(userInfo: try PushNotificationPayloadTests.serversSundayPush())
        _ = PushNotificationsAppDelegate.handlePushWithoutBills(payload, wasUserInteraction: true, defaults: defaults, notificationCenter: NotificationCenter())
        let reads = WeeklyBriefReads(isBriefTapPending: { WeeklyBriefReads.isBriefTapPending(defaults: defaults) })

        await reads.firstReadIfReady(store: store, profile: profile, profileHasLoaded: true)
        reads.readAgain(store: store, profile: profile)
        await reads.laterRead?.value
        XCTAssertEqual(service.fetchCount, 0, "left to the tap")
        XCTAssertTrue(reads.hasCompletedFirstRead)

        let pending = try XCTUnwrap(PendingPushDeepLink.consume(defaults: defaults))
        let appState = AppState()
        var profilePath = NavigationPath()
        XCTAssertTrue(PushDeepLinkRouter.openPendingWithoutBills(
            pending,
            appState: appState,
            profilePath: &profilePath,
            readWeeklyBrief: { reads.readAfterPushTap(store: store, profile: self.profile) }
        ))
        for read in reads.pushReads.values { await read.value }
        XCTAssertEqual(service.triggers, [.push], "one request, the tap's")
        XCTAssertEqual(store.digest?.id, serverID(for: window))

        // Once the link has opened, a later read asks nothing: this week's brief is here.
        reads.readAgain(store: store, profile: profile)
        await reads.laterRead?.value
        XCTAssertEqual(service.fetchCount, 1)
    }

    /// A tap while another read is out is counted by one more request when that one ends, and a tap before the
    /// profile has its id (a cold launch) by the first read, which then asks the server though the brief is saved.
    func testATapIsCountedWhenAReadIsOutOrTheProfileIsNotHereYet() async throws {
        let window = WeeklyDigestStore.latestPublishedWindow(relativeTo: Self.now)
        let service = FakeWeeklyDigestService(digest: brief(id: serverID(for: window), window: window))
        let (store, _, _) = try makeStore(service: service)
        let hold = CancellableGate()
        service.hold = hold
        let reads = WeeklyBriefReads()

        let first = Task { await store.refresh(profile: profile) }
        await waitUntil { service.fetchCount == 1 }
        reads.readAfterPushTap(store: store, profile: profile)
        for read in reads.pushReads.values { await read.value }
        XCTAssertEqual(service.fetchCount, 1, "waits for the read that is out")
        hold.open()
        await first.value
        XCTAssertEqual(service.triggers, [nil, .push])

        // A cold launch: the tap before the profile has its id, then the first read with this week's brief saved.
        service.hold = nil
        let (cold, defaults, scope) = try makeStore(service: service, saved: brief(id: serverID(for: window), window: window))
        await cold.refresh(profile: .placeholder(), trigger: .push)
        XCTAssertEqual(service.fetchCount, 2, "no id yet")
        await cold.refresh(profile: profile)
        XCTAssertEqual(service.triggers, [nil, .push, .push])
        await cold.refresh(profile: profile)
        XCTAssertEqual(service.fetchCount, 3, "counted once; then the saved brief serves")
        XCTAssertNotNil(PrivateCacheStore(defaults: defaults).data(forKey: "BillBoard.weeklyDigest.v1.digest.\(scope)"))
    }

    // MARK: - Helpers

    private var profile: UserProfile { UserProfile.placeholder().updating(id: "user-1", subscribedSubCategories: ["Energy"]) }

    /// The id the server writes for `window`: its release time from `toISOString()`.
    private func serverID(for window: DigestPublicationWindow) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: window.releaseAt)
    }

    /// Last week's window: the one before this week's release.
    private static func lastWeeksWindow() -> DigestPublicationWindow {
        let window = WeeklyDigestStore.latestPublishedWindow(relativeTo: now)
        return WeeklyDigestStore.latestPublishedWindow(relativeTo: window.releaseAt.addingTimeInterval(-60))
    }

    private func brief(id: String, window: DigestPublicationWindow) -> WeeklyDigest {
        WeeklyDigest(
            id: id,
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

    /// A store on its own defaults suite at `now`, with `saved` as the brief saved on the device.
    private func makeStore(
        service: any WeeklyDigestServicing,
        saved: WeeklyDigest? = nil
    ) throws -> (WeeklyDigestStore, UserDefaults, String) {
        let scope = "weekly-brief-push-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: scope))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: scope) }
        if let saved {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            defaults.set(try encoder.encode(saved), forKey: "BillBoard.weeklyDigest.v1.digest.\(scope)")
        }
        let now = Self.now
        return (WeeklyDigestStore(scope: scope, defaults: defaults, digestService: service, now: { now }), defaults, scope)
    }

    /// Lets other tasks run until `condition` holds (at most 1,000 turns).
    private func waitUntil(_ condition: () -> Bool) async {
        var turns = 0
        while !condition(), turns < 1_000 {
            turns += 1
            await Task.yield()
        }
    }
}
