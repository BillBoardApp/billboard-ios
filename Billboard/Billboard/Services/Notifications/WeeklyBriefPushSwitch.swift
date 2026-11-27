import CryptoKit
import Foundation
import os

/// The Weekly Brief push switch's steps outside Profile (UX-28 B), in one type so the sign-out handling can change in
/// one place:
///
/// - At the signed-in bootstrap (`syncAtSignIn`): the choice kept from the account's last sign-out on this device is
///   sent back, then, once, app 1.2's "Weekly Brief in Updates" switch becomes the push's. Only a device whose row
///   says true gets the push (a project decision, D54).
/// - Before sign-out (`prepareForSignOut`; a project decision, 2026-11-26): the account's choice is kept on this
///   device, and the server is asked, for at most `signOutLimit`, to stop the push to this device. Its lock-screen
///   text names the bills the person voted on, and a signed-out phone keeps its row.
/// - At account deletion (`forgetKeptChoice`): nothing is sent, and the kept choice goes.
///
/// The kept choice is one key per account, named by a hash of the account id (`keptChoiceKey`), never the raw id.
/// Neither `UserLocalDataPurge` nor `WeeklyDigestStore.clearCache` removes it.
struct WeeklyBriefPushSwitch {
    var service: any DeviceNotificationSettingsServicing = DeviceNotificationSettingsService.Live()
    var defaults: UserDefaults = .standard
    var deviceID: () -> String = { DeviceIdStore.getOrCreate() }
    /// How long sign-out waits for the server to turn the push off.
    var signOutLimit: Duration = .seconds(3)

    // MARK: - Sign-in

    /// At the signed-in bootstrap (`RootView`), once a launch, for the account `accountID`:
    /// 1. A choice kept from this account's last sign-out here is sent once. It goes when the answer carries the flag.
    ///    Until then (a failure, or a server that predates the flag and ignores it) it is sent again at the next
    ///    launch, and step 2 waits: the server still holds the sign-out's off.
    /// 2. Otherwise the server's copy is read. A flag it holds is kept as it is, and nothing is sent. Without one,
    ///    app 1.2's switch is sent, on when 1.2 saved none. That switch is forgotten only once an answer carries the
    ///    flag, so a failure tries again at the next launch.
    ///
    /// The server's answer is saved on the device, as Profile saves it, for the switches and foreground pushes.
    /// Returns it, or nil when nothing was read.
    @discardableResult
    func syncAtSignIn(accountID: String) async -> DeviceNotificationSettings? {
        guard let accountID = accountID.trimmedNonEmpty else { return nil }
        let device = deviceID()

        if let kept = keptChoice(accountID: accountID) {
            guard let saved = await storeWeeklyBrief(kept, deviceID: device) else {
                AppLog.push.notice("Weekly Brief switch: the choice kept at sign-out is not stored yet; it is sent again next launch")
                return nil
            }
            forgetKeptChoice(accountID: accountID)
            defaults.removeObject(forKey: WeeklyDigestStore.legacySettingsKey(scope: accountID))
            adopt(saved)
            AppLog.push.info("Weekly Brief switch: the choice kept at sign-out is stored again")
            return saved
        }

        let current: DeviceNotificationSettings
        do {
            current = try await service.fetchSettings(deviceID: device)
        } catch {
            AppLog.push.notice("Weekly Brief switch: the settings did not load; the copy is tried again next launch")
            return nil
        }

        if current.notifyWeeklyBrief != nil {
            defaults.removeObject(forKey: WeeklyDigestStore.legacySettingsKey(scope: accountID))
            adopt(current)
            return current
        }

        guard let saved = await storeWeeklyBrief(legacyChoice(accountID: accountID) ?? true, deviceID: device) else {
            AppLog.push.notice("Weekly Brief switch: the copy of the earlier switch is not stored yet; it is tried again next launch")
            adopt(current)
            return current
        }
        defaults.removeObject(forKey: WeeklyDigestStore.legacySettingsKey(scope: accountID))
        adopt(saved)
        AppLog.push.info("Weekly Brief switch: the earlier switch is copied to the server")
        return saved
    }

    /// Sends `enabled` for this device: the answer when it carries the flag, else nil (a failure, or a server that
    /// predates the flag).
    private func storeWeeklyBrief(_ enabled: Bool, deviceID: String) async -> DeviceNotificationSettings? {
        guard let saved = try? await service.updateWeeklyBrief(deviceID: deviceID, enabled: enabled),
              saved.notifyWeeklyBrief != nil else { return nil }
        return saved
    }

    /// Saves the server's copy on this device, as Profile does after a load.
    private func adopt(_ settings: DeviceNotificationSettings) {
        NotificationSettingsStore.saveLocally(settings, defaults: defaults)
    }

    // MARK: - Sign-out

    /// Before sign-out, while the session still works (`AuthManager.signOut`): keeps the account's choice
    /// (`keepChoiceForNextSignIn`), then asks the server to turn the push off for this device. Best effort: sign-out
    /// waits at most `signOutLimit`, and then goes on while the request is cancelled. Never throws.
    func prepareForSignOut(accountID: String?) async {
        keepChoiceForNextSignIn(accountID: accountID)
        let device = deviceID()
        let service = service
        let answer = await Self.waitAtMost(signOutLimit) {
            (try? await service.updateWeeklyBrief(deviceID: device, enabled: false))?.notifyWeeklyBrief
        }
        switch answer {
        case .some(.some(false)):
            AppLog.push.info("Weekly Brief switch: the push is off for this device at sign-out")
        case .some:
            AppLog.push.notice("Weekly Brief switch: the server did not turn the push off at sign-out")
        case .none:
            AppLog.push.notice("Weekly Brief switch: no answer in time at sign-out; signing out")
        }
    }

    /// Keeps the account's choice (`effectiveChoice`) under its hashed key for its next sign-in here, before the
    /// sign-out purge removes what it is read from. A sign-out whose session no longer works
    /// (`AuthManager.recoverFromInvalidSession`) keeps it too, though it can send nothing.
    func keepChoiceForNextSignIn(accountID: String?) {
        guard let accountID = accountID.trimmedNonEmpty else { return }
        defaults.set(effectiveChoice(accountID: accountID), forKey: Self.keptChoiceKey(accountID: accountID))
    }

    /// The account's choice on this device: one kept from its last sign-out and not sent back yet; else the server's
    /// flag as this device last read or saved it (`PushPresentationSettings`); else app 1.2's switch, not copied to
    /// the server yet; else on. An unsynced 1.2 off stays off.
    func effectiveChoice(accountID: String) -> Bool {
        keptChoice(accountID: accountID)
            ?? PushPresentationSettings.load(defaults: defaults)?.notifyWeeklyBrief
            ?? legacyChoice(accountID: accountID)
            ?? true
    }

    // MARK: - The kept choice

    /// Removes the choice kept for `accountID`: at account deletion, where nothing is sent, and once the server stored
    /// a newer one (Profile's switch, or `syncAtSignIn`).
    func forgetKeptChoice(accountID: String?) {
        guard let accountID = accountID.trimmedNonEmpty else { return }
        defaults.removeObject(forKey: Self.keptChoiceKey(accountID: accountID))
    }

    /// The choice kept for `accountID`, if any.
    func keptChoice(accountID: String) -> Bool? {
        defaults.object(forKey: Self.keptChoiceKey(accountID: accountID)) as? Bool
    }

    nonisolated static let keptChoiceItemPrefix = "BillBoard.weeklyBrief.keptChoice.v1."

    /// The key of the choice kept for `accountID`: its SHA-256 hash in hex, so the raw id is never written as a key.
    nonisolated static func keptChoiceKey(accountID: String) -> String {
        let hash = SHA256.hash(data: Data(accountID.utf8))
        return keptChoiceItemPrefix + hash.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - App 1.2's switch

    /// App 1.2's "Weekly Brief in Updates" switch for the account, if 1.2 saved one
    /// (`WeeklyDigestStore.legacySettingsKey`).
    func legacyChoice(accountID: String) -> Bool? {
        guard let data = defaults.data(forKey: WeeklyDigestStore.legacySettingsKey(scope: accountID)) else { return nil }
        return try? JSONDecoder.usingDefaultKeys().decode(LegacySettings.self, from: data).isEnabled
    }

    /// The shape app 1.2 saved its switch in.
    private struct LegacySettings: Decodable {
        let isEnabled: Bool
    }

    // MARK: - Waiting

    /// `operation`'s result if it ends within `limit`, else nil. Past the limit the operation is cancelled and not
    /// waited for, so a request that ignores cancellation cannot hold sign-out.
    static func waitAtMost<Value: Sendable>(
        _ limit: Duration,
        _ operation: @escaping @Sendable () async -> Value
    ) async -> Value? {
        let (results, continuation) = AsyncStream<Value?>.makeStream()
        let work = Task {
            continuation.yield(await operation())
            continuation.finish()
        }
        let timer = Task {
            try? await Task.sleep(for: limit)
            continuation.yield(nil)
            continuation.finish()
        }
        defer {
            work.cancel()
            timer.cancel()
        }
        for await result in results {
            return result
        }
        return nil
    }
}
