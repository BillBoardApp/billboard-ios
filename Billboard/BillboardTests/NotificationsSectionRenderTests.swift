import SwiftUI
import UIKit
import UserNotifications
import XCTest
@testable import Billboard

/// Profile's Notifications section with the Weekly Brief push switch (UX-28 B): the six kinds under the master switch,
/// "Weekly Brief" last, with no footnote (the "Weekly Brief in Updates" row and its footnote are gone). Drawn hosted,
/// so the system switches draw as they do in the app, at the default text size in light and dark and at AX5 on a
/// 375 pt phone, and attached to the result bundle for review. VoiceOver reads each switch by its title, with its
/// state, and as dimmed while the kinds are held.
@MainActor
final class NotificationsSectionRenderTests: XCTestCase {
    private static let kindIdentifiers = NotificationKind.allCases.map(\.accessibilityIdentifier)

    private func section(
        _ settings: DeviceNotificationSettings,
        permission: UNAuthorizationStatus? = .authorized,
        isAwaitingServerCopy: Bool = false
    ) -> some View {
        NotificationsSectionContent(
            model: NotificationsSectionModel(permission: permission, settings: settings, isAwaitingServerCopy: isAwaitingServerCopy),
            errorMessage: nil,
            onSetMaster: { _ in },
            onSetKind: { _, _ in },
            onRequestPermission: {},
            onOpenSettings: {}
        )
        .padding(16)
        .background(BillboardColors.background)
    }

    private static var briefOff: DeviceNotificationSettings {
        var settings = DeviceNotificationSettings.allEnabled
        settings.notifyWeeklyBrief = false
        return settings
    }

    func testTheSectionDrawsAtTheDefaultSizeInDarkAndAtAX5() throws {
        let looks: [(name: String, style: UIUserInterfaceStyle, size: DynamicTypeSize, width: CGFloat)] = [
            ("light-default", .light, .large, 390),
            ("dark-default", .dark, .large, 390),
            ("light-AX5", .light, .accessibility5, 375)
        ]
        var heights: [String: Int] = [:]
        for look in looks {
            let image = try HostedRender.image(
                section(Self.briefOff).environment(\.dynamicTypeSize, look.size),
                width: look.width,
                height: nil,
                style: look.style,
                scale: 2
            )
            let attachment = XCTAttachment(image: UIImage(cgImage: image, scale: 2, orientation: .up))
            attachment.name = "profile-notifications-weekly-brief-\(look.name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            heights[look.name] = image.height / 2
            // The permission line, the master switch and six kinds, each at least 44 pt.
            XCTAssertGreaterThanOrEqual(image.height / 2, 8 * 44, look.name)
        }
        XCTAssertGreaterThan(heights["light-AX5", default: 0], heights["light-default", default: 0], "AX5 grows the rows")
    }

    /// The six switches in order under the master switch, the Weekly Brief last, read as "Weekly Brief" with its
    /// state: on while the server has not stored it, off once it is stored off.
    func testTheWeeklyBriefSwitchIsLastAndSaysItsState() {
        for (settings, isOn) in [(DeviceNotificationSettings.allEnabled, true), (Self.briefOff, false)] {
            let host = AccessibilityTreeText.Host(section(settings), size: CGSize(width: 390, height: 900))
            defer { host.close() }

            let frames = Self.kindIdentifiers.map { host.frame(ofIdentifier: $0) }
            XCTAssertFalse(frames.contains(nil), "every kind is there: \(frames)")
            let tops = frames.compactMap { $0?.minY }
            XCTAssertEqual(tops, tops.sorted(), "in order")
            XCTAssertEqual(Self.kindIdentifiers.last, "profile.notifications.weeklyBrief")
            XCTAssertGreaterThan(tops.last ?? 0, host.frame(ofIdentifier: "profile.notifications.master")?.minY ?? .greatestFiniteMagnitude)

            XCTAssertEqual(host.label(ofIdentifier: "profile.notifications.weeklyBrief"), "Weekly Brief")
            // New bills is on in both: the Weekly Brief reads as it does when on, and differently when off.
            let briefValue = host.value(ofIdentifier: "profile.notifications.weeklyBrief")
            let onValue = host.value(ofIdentifier: NotificationKind.newBills.accessibilityIdentifier)
            XCTAssertNotNil(briefValue)
            XCTAssertEqual(briefValue == onValue, isOn, "Weekly Brief \(String(describing: briefValue)), New bills \(String(describing: onValue))")
            XCTAssertEqual(host.traits(ofIdentifier: "profile.notifications.weeklyBrief")?.contains(.notEnabled), false)
            let text = host.text()
            XCTAssertFalse(text.contains("Weekly Brief in Updates"), text)
            XCTAssertFalse(text.contains("A short summary each week"), text)
        }
    }

    /// The Weekly Brief switch is dimmed with the other kinds: master switch off, iOS denied or not asked, or the
    /// server's copy not loaded yet.
    func testTheWeeklyBriefSwitchIsHeldWithTheOtherKinds() {
        var notificationsOff = DeviceNotificationSettings.allEnabled
        notificationsOff.notificationsEnabled = false
        let held: [(String, AnyView)] = [
            ("Notifications off", AnyView(section(notificationsOff))),
            ("iOS denied", AnyView(section(.allEnabled, permission: .denied))),
            ("iOS not asked", AnyView(section(.allEnabled, permission: .notDetermined))),
            ("server copy not loaded", AnyView(section(.allEnabled, isAwaitingServerCopy: true)))
        ]
        for (name, view) in held {
            let host = AccessibilityTreeText.Host(view, size: CGSize(width: 390, height: 1100))
            defer { host.close() }
            for identifier in Self.kindIdentifiers {
                XCTAssertEqual(host.traits(ofIdentifier: identifier)?.contains(.notEnabled), true, "\(name): \(identifier)")
            }
        }
    }
}
