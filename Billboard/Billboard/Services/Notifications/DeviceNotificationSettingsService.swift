import Amplify
import Foundation

struct DeviceNotificationSettings: Codable, Equatable {
    var deviceID: String
    var notificationsEnabled: Bool
    var notifyNew: Bool
    var notifyUpdated: Bool
    var notifyAlert: Bool
    var notifyPassed: Bool
    var notifyFailed: Bool
    /// The Sunday Weekly Brief push on this device (UX-28 B), or nil when this device's row has never stored it. The
    /// server sends that push only to a row that says true (a project decision of 2026-11-23), and only app 1.3 or later
    /// writes it, on its own PUT (`DeviceNotificationSettingsService.updateWeeklyBrief`): the six-switch PUT never
    /// carries it.
    var notifyWeeklyBrief: Bool?

    static let allEnabled = DeviceNotificationSettings(
        deviceID: "",
        notificationsEnabled: true,
        notifyNew: true,
        notifyUpdated: true,
        notifyAlert: true,
        notifyPassed: true,
        notifyFailed: true,
        notifyWeeklyBrief: nil
    )

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case notificationsEnabled = "notifications_enabled"
        case notifyNew = "notify_new"
        case notifyUpdated = "notify_updated"
        case notifyAlert = "notify_alert"
        case notifyPassed = "notify_passed"
        case notifyFailed = "notify_failed"
        case notifyWeeklyBrief = "notify_weekly_brief"
    }
}

enum DeviceNotificationSettingsService {
    private static let path = "device-notification-settings"

    static func fetchSettings(deviceID: String) async throws -> DeviceNotificationSettings {
        let cleanedDeviceID = try cleaned(deviceID)
        try await requireSignedIn()

        let data = try await APIClient.current.payload(
            .get,
            path,
            query: ["device_id": cleanedDeviceID],
            label: "DeviceNotificationSettingsService GET"
        )
        return try decodeSettings(from: data, label: "DeviceNotificationSettingsService GET")
    }

    /// Checks the session before a save (`requireSignedIn`). Tests pass one that lets the request go, so they can
    /// read the body each save sends.
    typealias SessionCheck = () async throws -> Void

    /// Saves the master switch and the five bill types. The body never carries `notify_weekly_brief`
    /// (`switchesBody`), so a change to another switch leaves the Weekly Brief flag as the server stored it.
    static func updateSettings(
        _ settings: DeviceNotificationSettings,
        checkSession: SessionCheck = DeviceNotificationSettingsService.requireSignedIn
    ) async throws -> DeviceNotificationSettings {
        var settings = settings
        settings.deviceID = try cleaned(settings.deviceID)
        try await checkSession()
        return try await put(switchesBody(settings))
    }

    /// Saves the Weekly Brief push switch alone (UX-28 B): the body is only the device and `notify_weekly_brief`
    /// (`weeklyBriefBody`). The server keeps every other switch as stored. A server that predates the flag ignores
    /// it and answers without it, so callers read the flag in the answer to know it was stored.
    static func updateWeeklyBrief(
        deviceID: String,
        enabled: Bool,
        checkSession: SessionCheck = DeviceNotificationSettingsService.requireSignedIn
    ) async throws -> DeviceNotificationSettings {
        let cleanedDeviceID = try cleaned(deviceID)
        try await checkSession()
        return try await put(weeklyBriefBody(deviceID: cleanedDeviceID, enabled: enabled))
    }

    // MARK: - Request bodies

    /// The six-switch PUT's body: what apps 1.1 and 1.2 send too, and never `notify_weekly_brief`.
    static func switchesBody(_ settings: DeviceNotificationSettings) throws -> Data {
        try JSONEncoder().encode(SwitchesBody(
            deviceID: settings.deviceID,
            notificationsEnabled: settings.notificationsEnabled,
            notifyNew: settings.notifyNew,
            notifyUpdated: settings.notifyUpdated,
            notifyAlert: settings.notifyAlert,
            notifyPassed: settings.notifyPassed,
            notifyFailed: settings.notifyFailed
        ))
    }

    /// The Weekly Brief PUT's body: exactly `device_id` and `notify_weekly_brief`.
    static func weeklyBriefBody(deviceID: String, enabled: Bool) throws -> Data {
        try JSONEncoder().encode(WeeklyBriefBody(deviceID: deviceID, notifyWeeklyBrief: enabled))
    }

    private struct SwitchesBody: Encodable {
        let deviceID: String
        let notificationsEnabled: Bool
        let notifyNew: Bool
        let notifyUpdated: Bool
        let notifyAlert: Bool
        let notifyPassed: Bool
        let notifyFailed: Bool

        enum CodingKeys: String, CodingKey {
            case deviceID = "device_id"
            case notificationsEnabled = "notifications_enabled"
            case notifyNew = "notify_new"
            case notifyUpdated = "notify_updated"
            case notifyAlert = "notify_alert"
            case notifyPassed = "notify_passed"
            case notifyFailed = "notify_failed"
        }
    }

    private struct WeeklyBriefBody: Encodable {
        let deviceID: String
        let notifyWeeklyBrief: Bool

        enum CodingKeys: String, CodingKey {
            case deviceID = "device_id"
            case notifyWeeklyBrief = "notify_weekly_brief"
        }
    }

    // MARK: - Request

    /// The PUT once the session is checked, with `body` as sent: tests run it on a recording transport.
    static func put(_ body: Data) async throws -> DeviceNotificationSettings {
        let data = try await APIClient.current.payload(
            .put,
            path,
            body: body,
            label: "DeviceNotificationSettingsService PUT"
        )
        return try decodeSettings(from: data, label: "DeviceNotificationSettingsService PUT")
    }

    private static func decodeSettings(from data: Data, label: String) throws -> DeviceNotificationSettings {
        guard !data.isEmpty else {
            throw APIServiceError.invalidPayload(path)
        }
        return try APIDecoding.decode(DeviceNotificationSettings.self, from: data, decoder: .usingDefaultKeys(), label: label)
    }

    private static func cleaned(_ deviceID: String) throws -> String {
        let cleanedDeviceID = deviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedDeviceID.isEmpty else {
            throw APIServiceError.invalidPayload(path)
        }
        return cleanedDeviceID
    }

    static func requireSignedIn() async throws {
        let session = try await Amplify.Auth.fetchAuthSession()
        guard session.isSignedIn else {
            throw APIServiceError.notSignedIn
        }
    }
}
