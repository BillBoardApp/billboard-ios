import CryptoKit
import Foundation
import os

/// The Weekly Brief push switch's steps outside the Notifications page (UX-28 B), in one type so the sign-out handling can
/// change in one place:
///
/// - At the signed-in bootstrap (`syncAtSignIn`): the choice kept from the account's last sign-out on this device is
///   sent back, then, once, app 1.2's "Weekly Brief in Updates" switch becomes the push's. Only a device whose row
///   says true gets the push (a project decision of 2026-11-23).
/// - The switch in Settings > Notifications (`saveFromProfile`): a choice the server stored replaces a kept one.
/// - Before sign-out (`prepareForSignOut`; a project decision, 2026-11-26): the account's choice is kept on this
///   device, and the server is asked, for at most `signOutLimit`, to stop the push to this device. Its lock-screen
///   text names the bills the person voted on, and a signed-out phone keeps its row.
/// - At account deletion (`forgetAtAccountDeletion`): nothing is sent, and the kept choice goes.
///
/// The kept choice is one Keychain item per account, this device only, named by a hash of the account id
/// (`keptChoiceKey`), never the raw id. No sign-out purge removes it, and like the device id the server's row is
/// keyed by (`DeviceIdStore`) it outlives a reinstall.
///
/// A sign-out can begin while the sign-in copy or a switch save is out: sign-out waits for its own request with
/// the session still working. `WeeklyBriefSignOutGate` keeps them apart: such a write sends and saves nothing once
/// the sign-out began, and the sign-out waits for its request first, so the off is the last the server gets. No new
/// write starts from then until the sign-out ends (`finishSignOut`), and a bootstrap that a sign-out outlived copies
/// nothing.
struct WeeklyBriefPushSwitch {
    var service: any DeviceNotificationSettingsServicing = DeviceNotificationSettingsService.Live()
    var defaults: UserDefaults = .standard
    /// Where the kept choices live.
    var keptChoices: KeychainStore = WeeklyBriefPushSwitch.keptChoiceKeychain
    var deviceID: () -> String = { DeviceIdStore.getOrCreate() }
    /// How long sign-out waits for the Weekly Brief writes out and then for the server to turn the push off.
    var signOutLimit: Duration = .seconds(3)
    /// Keeps this device's Weekly Brief writes and its sign-outs apart.
    var gate: WeeklyBriefSignOutGate = .shared

    // MARK: - Sign-in

    /// At the signed-in bootstrap (`RootView`), once a launch, for the account `accountID`:
    /// 1. A choice kept from this account's last sign-out here is sent once. It goes when the answer carries the flag.
    ///    Until then (a failure, or a server that predates the flag and ignores it) it is sent again at the next
    ///    launch, and step 2 waits: the server still holds the sign-out's off.
    /// 2. Otherwise the server's copy is read. A flag it holds is kept as it is, and nothing is sent. Without one,
    ///    app 1.2's switch is sent, on when 1.2 saved none. That switch is forgotten only once an answer carries the
    ///    flag, so a failure tries again at the next launch.
    ///
    /// The server's answer is saved on the device, as a load of the settings saves it, for the switches and foreground pushes.
    /// Returns it, or nil when nothing was read. A sign-out that begins while a request is out, or a bootstrap that
    /// stops, ends the copy: it sends and saves nothing more, and returns nil. While a sign-out is under way, or once
    /// one began after `signOutsAtBootstrap` (the bootstrap's `signOutCount` when it started), the copy sends and
    /// reads nothing.
    @discardableResult
    func syncAtSignIn(accountID: String, signOutsAtBootstrap: Int? = nil) async -> DeviceNotificationSettings? {
        guard let accountID = accountID.trimmedNonEmpty else { return nil }
        let signOuts = signOutsAtBootstrap ?? gate.signOuts
        guard let copied = await gate.run({ await copyAtSignIn(accountID: accountID, signOuts: signOuts) }) else {
            AppLog.push.notice("Weekly Brief switch: a sign-out is under way; the copy waits for the next sign-in")
            return nil
        }
        return copied
    }

    /// Sign-outs and account deletions on this device since launch. The signed-in bootstrap reads it when it starts,
    /// so a sign-out after that stops its copy (`syncAtSignIn`).
    var signOutCount: Int { gate.signOuts }

    private func copyAtSignIn(accountID: String, signOuts: Int) async -> DeviceNotificationSettings? {
        let device = deviceID()
        let isStillSignedIn = { gate.signOuts == signOuts && !Task.isCancelled }
        guard isStillSignedIn() else { return nil }

        if let kept = keptChoice(accountID: accountID) {
            let saved = await storeWeeklyBrief(kept, deviceID: device)
            guard isStillSignedIn() else { return Self.logStopped() }
            guard let saved else {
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
        guard isStillSignedIn() else { return Self.logStopped() }

        if current.notifyWeeklyBrief != nil {
            defaults.removeObject(forKey: WeeklyDigestStore.legacySettingsKey(scope: accountID))
            adopt(current)
            return current
        }

        let saved = await storeWeeklyBrief(legacyChoice(accountID: accountID) ?? true, deviceID: device)
        guard isStillSignedIn() else { return Self.logStopped() }
        guard let saved else {
            AppLog.push.notice("Weekly Brief switch: the copy of the earlier switch is not stored yet; it is tried again next launch")
            adopt(current)
            return current
        }
        defaults.removeObject(forKey: WeeklyDigestStore.legacySettingsKey(scope: accountID))
        adopt(saved)
        AppLog.push.info("Weekly Brief switch: the earlier switch is copied to the server")
        return saved
    }

    private static func logStopped() -> DeviceNotificationSettings? {
        AppLog.push.notice("Weekly Brief switch: a sign-out began while the copy was out; it saves nothing")
        return nil
    }

    /// Sends `enabled` for this device: the answer when it carries the flag, else nil (a failure, or a server that
    /// predates the flag).
    private func storeWeeklyBrief(_ enabled: Bool, deviceID: String) async -> DeviceNotificationSettings? {
        guard let saved = try? await service.updateWeeklyBrief(deviceID: deviceID, enabled: enabled),
              saved.notifyWeeklyBrief != nil else { return nil }
        return saved
    }

    /// Saves the server's copy on this device, as `NotificationSettingsStore` does after a load.
    private func adopt(_ settings: DeviceNotificationSettings) {
        NotificationSettingsStore.saveLocally(settings, defaults: defaults)
    }

    // MARK: - The switch

    /// The Weekly Brief switch in Settings > Notifications (`NotificationSettingsStore.setNotifyWeeklyBrief`), for the signed-in account
    /// `accountID`. A choice the server stored replaces one kept from this account's last sign-out here, unless a
    /// sign-out began while the save was out: that sign-out kept the choice afresh. While a sign-out is under way the
    /// change is not made: the switch stays as it was, and nothing is sent.
    func saveFromProfile(_ enabled: Bool, store: NotificationSettingsStore, accountID: String?) async {
        let signOuts = gate.signOuts
        guard let stored = await gate.run({ await store.setNotifyWeeklyBrief(enabled) }) else {
            AppLog.push.notice("Weekly Brief switch: a sign-out is under way; the change is not sent")
            return
        }
        guard stored, gate.signOuts == signOuts else { return }
        forgetKeptChoice(accountID: accountID)
    }

    // MARK: - Sign-out

    /// Before sign-out, while the session still works (`AuthManager.signOut`): keeps the account's choice, then asks
    /// the server to turn the push off for this device. A Weekly Brief write still out (the sign-in copy, a switch
    /// save) ends first, for at most half of `signOutLimit`, then is cancelled, so the off is the last the server
    /// gets, and no new one starts until `finishSignOut`. When nothing on the device says what the account chose (a
    /// reinstall, or a sign-in copy whose read failed), the server's row is read first, for at most half the time
    /// left, and a flag it holds is the choice kept; else on is. Best effort: sign-out waits at most `signOutLimit`
    /// in all, and then goes on while the request is cancelled. Never throws.
    func prepareForSignOut(accountID: String?) async {
        let deadline = ContinuousClock.now + signOutLimit
        let accountID = accountID.trimmedNonEmpty
        let writesOut = gate.beginSignOut()
        let knownChoice = accountID.flatMap { choiceOnDevice(accountID: $0) }
        keep(knownChoice ?? true, accountID: accountID)

        if !writesOut.isEmpty {
            let ended = await Self.waitAtMost(signOutLimit / 2) { () -> Bool in
                for write in writesOut { await write.value }
                return true
            }
            writesOut.forEach { $0.cancel() }
            if ended != true {
                AppLog.push.notice("Weekly Brief switch: a write was still out at sign-out; it is cancelled")
            }
        }

        let device = deviceID()
        let service = service
        if knownChoice == nil, let accountID {
            let rowFlag = await Self.waitAtMost((deadline - ContinuousClock.now) / 2) {
                (try? await service.fetchSettings(deviceID: device))?.notifyWeeklyBrief
            }
            if case .some(.some(let stored)) = rowFlag {
                keep(stored, accountID: accountID)
            }
        }

        let answer = await Self.waitAtMost(deadline - ContinuousClock.now) {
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

    /// A sign-out whose session no longer works (`AuthManager.recoverFromInvalidSession`): it can send nothing, so
    /// the account's Sunday push goes on reaching this device until the account signs in here again. The choice is
    /// kept, as at a sign-out, before the purge removes what it is read from, a write still out saves nothing, and
    /// no new one starts until `finishSignOut`.
    func prepareForSignOutWithoutSession(accountID: String?) {
        gate.beginSignOut().forEach { $0.cancel() }
        if let accountID = accountID.trimmedNonEmpty {
            keep(effectiveChoice(accountID: accountID), accountID: accountID)
        }
    }

    /// Once the sign-out's `Amplify.Auth.signOut` has returned, whatever its result (`AuthManager.signOut` and
    /// `recoverFromInvalidSession`): the session no longer sends, so Weekly Brief writes may start again, for a later
    /// sign-in. Each `prepareForSignOut` and `prepareForSignOutWithoutSession` is followed by one.
    func finishSignOut() {
        gate.endSignOut()
    }

    /// Keeps `enabled` as the account's choice under its hashed key, for its next sign-in here.
    private func keep(_ enabled: Bool, accountID: String?) {
        guard let accountID = accountID.trimmedNonEmpty else { return }
        if !keptChoices.set(enabled ? Self.keptOn : Self.keptOff, account: Self.keptChoiceKey(accountID: accountID)) {
            AppLog.push.error("Weekly Brief switch: the choice could not be kept on this device")
        }
    }

    /// The account's choice as this device knows it (`choiceOnDevice`), else on.
    func effectiveChoice(accountID: String) -> Bool {
        choiceOnDevice(accountID: accountID) ?? true
    }

    /// The account's choice on this device: one kept from its last sign-out and not sent back yet; else the server's
    /// flag as this device last read or saved it (`PushPresentationSettings`); else app 1.2's switch, not copied to
    /// the server yet, so an unsynced 1.2 off stays off. Nil when the device holds none of them.
    func choiceOnDevice(accountID: String) -> Bool? {
        keptChoice(accountID: accountID)
            ?? PushPresentationSettings.load(defaults: defaults)?.notifyWeeklyBrief
            ?? legacyChoice(accountID: accountID)
    }

    // MARK: - Account deletion

    /// After account deletion (`AuthManager.deleteCurrentAccount` and `setSignedOutLocally`), once the session is
    /// gone: nothing is sent, a write still out saves nothing, and the account's kept choice goes.
    func forgetAtAccountDeletion(accountID: String?) {
        gate.beginSignOut().forEach { $0.cancel() }
        gate.endSignOut()
        forgetKeptChoice(accountID: accountID)
    }

    // MARK: - The kept choice

    /// Removes the choice kept for `accountID`, once the server stored a newer one, or at account deletion.
    func forgetKeptChoice(accountID: String?) {
        guard let accountID = accountID.trimmedNonEmpty else { return }
        keptChoices.delete(account: Self.keptChoiceKey(accountID: accountID))
    }

    /// The choice kept for `accountID`, if any.
    func keptChoice(accountID: String) -> Bool? {
        switch keptChoices.string(account: Self.keptChoiceKey(accountID: accountID)) {
        case Self.keptOn: return true
        case Self.keptOff: return false
        default: return nil
        }
    }

    /// The Keychain the kept choices live in: the app's, readable after the first unlock, this device only (never
    /// in a backup that is restored onto another device), as `DeviceIdStore` keeps the device id.
    nonisolated static let keptChoiceKeychain = KeychainStore(accessibility: .afterFirstUnlockThisDeviceOnly)

    nonisolated static let keptChoiceItemPrefix = "weekly_brief_kept_choice.v1."
    private nonisolated static let keptOn = "on"
    private nonisolated static let keptOff = "off"

    /// The Keychain item name of the choice kept for `accountID`: its SHA-256 hash in hex, so the raw id is never
    /// written.
    nonisolated static func keptChoiceKey(accountID: String) -> String {
        let hash = SHA256.hash(data: Data(accountID.utf8))
        return keptChoiceItemPrefix + hash.map { String(format: "%02x", $0) }.joined()
    }

    /// Removes every kept choice on this device (a UI test's fresh start, `AppLaunchOptions`).
    nonisolated static func forgetAllKeptChoices(in keychain: KeychainStore = keptChoiceKeychain) {
        keychain.deleteAll(accountPrefix: keptChoiceItemPrefix)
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

/// Keeps this device's Weekly Brief writes (the sign-in copy, a switch save) and its sign-outs apart. Sign-out
/// sends its off while the session still works, so a write can still be out then. Once a sign-out began
/// (`beginSignOut`), a write started before it sends and saves nothing more: the purge has cleared the account's
/// settings on the device, and the sign-out has kept the account's choice. The sign-out waits for the writes out
/// before it sends the off. Until it ends (`endSignOut`, once the session no longer sends), no new write starts.
@MainActor
final class WeeklyBriefSignOutGate {
    static let shared = WeeklyBriefSignOutGate()

    /// Sign-outs and account deletions on this device since launch. A write compares it with the count when it began.
    private(set) var signOuts = 0
    /// Sign-outs begun and not ended yet.
    private var signOutsUnderWay = 0
    /// The writes out now, each until it ends. Each forwards a cancel to its write.
    private var writesOut: [UUID: Task<Void, Never>] = [:]

    /// A sign-out has begun and not ended: no write starts.
    var isSigningOut: Bool { signOutsUnderWay > 0 }

    /// Runs `write` as a write a sign-out waits for, and gives its result; while a sign-out is under way, runs
    /// nothing and gives nil. A cancel of the caller cancels it.
    func run<Value: Sendable>(_ write: @escaping @MainActor () async -> Value) async -> Value? {
        guard !isSigningOut else { return nil }
        let task = Task { await write() }
        let id = UUID()
        writesOut[id] = Task {
            await withTaskCancellationHandler {
                _ = await task.value
            } onCancel: {
                task.cancel()
            }
        }
        defer { writesOut[id] = nil }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Counts a sign-out (or an account deletion), refuses new writes until `endSignOut`, and gives the writes out,
    /// for it to wait for or cancel.
    func beginSignOut() -> [Task<Void, Never>] {
        signOuts += 1
        signOutsUnderWay += 1
        return Array(writesOut.values)
    }

    /// Ends a sign-out `beginSignOut` began, once the session no longer sends: writes may start again.
    func endSignOut() {
        signOutsUnderWay = max(signOutsUnderWay - 1, 0)
    }
}
