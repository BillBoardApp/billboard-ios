import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// Settings > Notifications (project decision, 2026-12-24): the Notifications section left the Profile page for a
/// page of its own, opened from a row in Settings. Profile still reads the switches, so the copy saved on the device,
/// which the bill page's Watch row and foreground pushes use, stays current without the page being opened.
@MainActor
final class NotificationSettingsPageTests: XCTestCase {
    private let suiteName = "NotificationSettingsPageTests.\(UUID().uuidString)"

    /// A throwaway suite, so no test touches the host app's `UserDefaults.standard`.
    private lazy var defaults: UserDefaults = {
        let suiteName = suiteName
        let defaults = UserDefaults(suiteName: suiteName) ?? UserDefaults()
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return defaults
    }()

    private static let switchIdentifiers = ["profile.notifications.master"]
        + NotificationKind.allCases.map(\.accessibilityIdentifier)

    private func scene() throws -> UIWindowScene {
        try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    }

    private func userStore() -> UserStore {
        UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())
    }

    func testSettingsHasANotificationsRowThatOpensItsPage() throws {
        let auth = AuthManager()
        auth.cancelSignIn()
        let host = AccessibilityTreeText.Host(
            NavigationStack { ProfileSettingsMenuView() }
                .environmentObject(auth)
                .environmentObject(userStore()),
            size: CGSize(width: 390, height: 1200),
            settle: 0.3,
            scene: try scene()
        )
        defer { host.close() }

        XCTAssertEqual(host.identifier(of: "Notifications"), "settings.notifications", host.text())
        let labels = host.elements().map(\.label)
        let appSettings = try XCTUnwrap(labels.firstIndex(of: "App settings"), host.text())
        let row = try XCTUnwrap(labels.firstIndex(of: "Notifications"), host.text())
        let about = try XCTUnwrap(labels.firstIndex(of: "About Billboard"), host.text())
        XCTAssertTrue(appSettings < row && row < about, labels.joined(separator: " | "))
        XCTAssertGreaterThanOrEqual(host.frame(ofIdentifier: "settings.notifications")?.height ?? 0, 44)

        XCTAssertTrue(host.activate(identifier: "settings.notifications"), host.text())
        XCTAssertTrue(
            host.run(untilSettled: { host.identifiers().isSuperset(of: Self.switchIdentifiers) }),
            host.text()
        )
        XCTAssertTrue(host.identifiers().contains("profile.notifications.permission"), host.text())
    }

    func testProfileNoLongerHasTheSectionButStillSavesTheSwitchesOnTheDevice() throws {
        var server = DeviceNotificationSettings.allEnabled
        server.notifyAlert = false
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(server)
        let civic = FakeCivicService()
        let profile = NavigationStack {
            ProfileView(isActive: false, notificationSettings: NotificationSettingsStore(defaults: defaults, service: service))
        }
        .environmentObject(AppState())
        .environmentObject(userStore())
        .environmentObject(CivicProfileStore(service: civic))
        .environmentObject(CivicScoreStore(scope: "notification-page", userDefaults: self.defaults, service: civic))
        .environmentObject(CongressMembersManifestStore(service: FakeCongressService()))
        let host = AccessibilityTreeText.Host(profile, size: CGSize(width: 390, height: 2400), settle: 0.5, scene: try scene())
        defer { host.close() }

        XCTAssertTrue(host.run(until: { NotificationSettingsStore.savedSettings(defaults: self.defaults).notifyAlert == false }))
        XCTAssertGreaterThanOrEqual(service.fetchCount, 1)
        XCTAssertTrue(
            host.identifiers().isDisjoint(with: Self.switchIdentifiers + ["profile.notifications.permission"]),
            "\(host.identifiers())"
        )
        let text = host.text()
        XCTAssertFalse(text.contains("iOS permission"), text)
        XCTAssertFalse(text.contains("Actions in Congress"), text)
    }

    /// The page reads the server's copy itself, and a failed read says so on the page.
    func testThePageLoadsAndShowsAFailedLoad() throws {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .failure(URLError(.notConnectedToInternet))
        let page = NavigationStack {
            NotificationSettingsPage(store: NotificationSettingsStore(defaults: self.defaults, service: service))
        }
        .environmentObject(userStore())
        let host = AccessibilityTreeText.Host(page, size: CGSize(width: 390, height: 1400), settle: 0.3, scene: try scene())
        defer { host.close() }

        XCTAssertTrue(
            host.run(until: { host.label(ofIdentifier: "profile.notifications.error") != nil }),
            host.text()
        )
        XCTAssertEqual(host.label(ofIdentifier: "profile.notifications.error"), NotificationSettingsStore.loadFailedMessage)
        XCTAssertEqual(service.fetchCount, 1)
        // Each switch sits in a row at least 44 pt tall, so one is at least that far under the last.
        let middles = Self.switchIdentifiers.compactMap { host.frame(ofIdentifier: $0)?.midY }
        XCTAssertEqual(middles.count, Self.switchIdentifiers.count, host.text())
        for (above, below) in zip(middles, middles.dropFirst()) {
            XCTAssertGreaterThanOrEqual(below - above, 44, "\(middles)")
        }
    }

    /// At AX5 on a 375 pt phone the page scrolls, and every switch is still there.
    func testThePageKeepsEverySwitchAtTheLargestTextSize() throws {
        let page = NavigationStack {
            NotificationSettingsPage(
                store: NotificationSettingsStore(defaults: self.defaults, service: FakeDeviceNotificationSettingsService())
            )
        }
        .environmentObject(userStore())
        .environment(\.dynamicTypeSize, .accessibility5)
        let host = AccessibilityTreeText.Host(page, size: CGSize(width: 375, height: 667), settle: 0.3, scene: try scene())
        defer { host.close() }

        XCTAssertTrue(host.run(until: { host.identifiers().isSuperset(of: Self.switchIdentifiers) }), host.text())
    }
}
