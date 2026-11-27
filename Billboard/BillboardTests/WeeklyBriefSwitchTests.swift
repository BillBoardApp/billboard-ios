import CryptoKit
import XCTest
@testable import Billboard

/// The Weekly Brief push switch outside Profile (UX-28 B, `WeeklyBriefPushSwitch`): the one-time copy of app 1.2's
/// "Weekly Brief in Updates" switch to the server at the signed-in bootstrap, and sign-out (a project decision,
/// 2026-11-26): the push is turned off for the device, best effort, after the account's choice is kept under a hashed
/// key that the sign-out purge leaves, and the choice is sent back at that account's next sign-in here.
///
/// The server is `FakeDeviceNotificationSettingsService`: a Weekly Brief save stores the flag (or, with
/// `storesWeeklyBrief` off, ignores it as a server that predates it does) and a later read returns it. That
/// `AuthManager.signOut` runs `prepareForSignOut` before `Amplify.Auth.signOut`, that `deleteCurrentAccount` and
/// `setSignedOutLocally` call `forgetKeptChoice`, and that `RootView`'s bootstrap calls `syncAtSignIn` are checked in
/// review: they call Amplify.
@MainActor
final class WeeklyBriefSwitchTests: XCTestCase {
    private nonisolated static let device = "sample-device-1"
    private nonisolated static let account = "sample-account-1"
    private nonisolated static let otherAccount = "sample-account-2"
    private static let offline = URLError(.notConnectedToInternet)

    private let suiteName = "WeeklyBriefSwitchTests.\(UUID().uuidString)"

    /// A throwaway suite, so no test touches the host app's `UserDefaults.standard`.
    private lazy var defaults: UserDefaults = {
        let suiteName = suiteName
        let defaults = UserDefaults(suiteName: suiteName) ?? UserDefaults()
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return defaults
    }()

    private func makeSwitch(_ service: FakeDeviceNotificationSettingsService, limit: Duration = .seconds(3)) -> WeeklyBriefPushSwitch {
        WeeklyBriefPushSwitch(service: service, defaults: defaults, deviceID: { Self.device }, signOutLimit: limit)
    }

    /// App 1.2's switch for `account`, as 1.2 saved it.
    private func save12Switch(_ isEnabled: Bool, account: String = account) {
        defaults.set(Data(#"{"isEnabled":\#(isEnabled)}"#.utf8), forKey: WeeklyDigestStore.legacySettingsKey(scope: account))
    }

    private func has12Switch(_ account: String = account) -> Bool {
        defaults.object(forKey: WeeklyDigestStore.legacySettingsKey(scope: account)) != nil
    }

    private func keptChoice(_ account: String = account) -> Bool? {
        defaults.object(forKey: WeeklyBriefPushSwitch.keptChoiceKey(accountID: account)) as? Bool
    }

    /// What sign-out clears after `prepareForSignOut` (`AuthManager.purgeLocalDataForSignOut`), on the test suite.
    private func purgeAsSignOutDoes(_ account: String? = account) {
        NotificationSettingsStore.clearSavedSettings(defaults: defaults)
        UserLocalDataPurge.purge(userId: account, defaults: defaults)
    }

    private static func serverRow(weeklyBrief: Bool?) -> DeviceNotificationSettings {
        var settings = DeviceNotificationSettings.allEnabled
        settings.deviceID = device
        settings.notifyWeeklyBrief = weeklyBrief
        return settings
    }

    // MARK: - The wire shape

    /// The backend's fixture (`contracts/fixtures/openapi/DeviceNotificationSettings.valid.json`, its device id
    /// replaced by a plainly fake one) decodes with the flag, and a row that never stored it decodes as nil.
    func testTheSettingsDecodeWithAndWithoutTheWeeklyBriefFlag() throws {
        let fixture = #"""
        {
          "device_id": "sample-device-1",
          "notifications_enabled": true,
          "notify_new": true,
          "notify_updated": false,
          "notify_alert": true,
          "notify_passed": true,
          "notify_failed": true,
          "notify_weekly_brief": true
        }
        """#
        let stored = try JSONDecoder.usingDefaultKeys().decode(DeviceNotificationSettings.self, from: Data(fixture.utf8))
        XCTAssertEqual(stored.notifyWeeklyBrief, true)
        XCTAssertFalse(stored.notifyUpdated)
        XCTAssertEqual(stored.deviceID, Self.device)

        let without = fixture.replacingOccurrences(of: ",\n  \"notify_weekly_brief\": true", with: "")
        XCTAssertFalse(without.contains("notify_weekly_brief"), "precondition")
        let neverStored = try JSONDecoder.usingDefaultKeys().decode(DeviceNotificationSettings.self, from: Data(without.utf8))
        XCTAssertNil(neverStored.notifyWeeklyBrief)
        XCTAssertEqual(neverStored.notifyFailed, true)
    }

    /// A snapshot app 1.2 saved on the device has no Weekly Brief field: it still decodes, as not stored.
    func testAnOldSnapshotWithoutTheFieldDecodes() throws {
        let snapshot12 = #"{"notifications_enabled":false,"notify_new":true,"notify_updated":false,"notify_alert":true,"notify_passed":true,"notify_failed":true}"#
        defaults.set(Data(snapshot12.utf8), forKey: PushPresentationSettings.snapshotKey)

        let snapshot = try XCTUnwrap(PushPresentationSettings.load(defaults: defaults))
        XCTAssertNil(snapshot.notifyWeeklyBrief)
        XCTAssertFalse(snapshot.notificationsEnabled)
        XCTAssertFalse(snapshot.notifyUpdated)
    }

    // MARK: - The one-time copy at sign-in

    /// A row without the flag gets app 1.2's switch once, and the 1.2 key goes only once the answer carries the flag.
    /// The next launch finds the flag and sends nothing. With no 1.2 key, the push is on.
    func testAnAbsentFlagSendsThe12SwitchOnceAndForgetsItOnSuccess() async throws {
        for (saved12, expected) in [(false, false), (true, true), (nil, true)] as [(Bool?, Bool)] {
            let service = FakeDeviceNotificationSettingsService()
            service.fetchResult = .success(Self.serverRow(weeklyBrief: nil))
            if let saved12 { save12Switch(saved12) } else { defaults.removeObject(forKey: WeeklyDigestStore.legacySettingsKey(scope: Self.account)) }
            let name = "1.2 switch \(String(describing: saved12))"

            let synced = await makeSwitch(service).syncAtSignIn(accountID: Self.account)

            XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [expected], name)
            XCTAssertEqual(service.weeklyBriefCalls.map(\.deviceID), [Self.device], name)
            XCTAssertTrue(service.updateCalls.isEmpty, "the six-switch PUT is not sent: \(name)")
            XCTAssertEqual(synced?.notifyWeeklyBrief, expected, name)
            XCTAssertFalse(has12Switch(), "the 1.2 key goes once stored: \(name)")
            XCTAssertEqual(PushPresentationSettings.load(defaults: defaults)?.notifyWeeklyBrief, expected, "saved on the device: \(name)")

            // The next launch: the server holds the flag.
            await makeSwitch(service).syncAtSignIn(accountID: Self.account)
            XCTAssertEqual(service.weeklyBriefCalls.count, 1, "sent once: \(name)")
        }
    }

    /// A flag the server holds is kept as it is: nothing is sent, whatever app 1.2 saved, and the 1.2 key goes.
    func testAPresentFlagIsAdoptedWithNothingSent() async throws {
        for flag in [true, false] {
            let service = FakeDeviceNotificationSettingsService()
            service.fetchResult = .success(Self.serverRow(weeklyBrief: flag))
            save12Switch(!flag)

            let synced = await makeSwitch(service).syncAtSignIn(accountID: Self.account)

            XCTAssertTrue(service.weeklyBriefCalls.isEmpty, "flag \(flag)")
            XCTAssertTrue(service.updateCalls.isEmpty)
            XCTAssertEqual(service.fetchCount, 1)
            XCTAssertEqual(synced?.notifyWeeklyBrief, flag)
            XCTAssertEqual(NotificationSettingsStore.savedSettings(defaults: defaults).notifyWeeklyBrief, flag, "Profile starts from it")
            XCTAssertFalse(has12Switch())
        }
    }

    /// A failed copy keeps the 1.2 key and is tried again at the next launch: a failed request, a server that predates
    /// the flag and answers without it, and a read that failed (nothing is sent then).
    func testAFailedCopyKeepsThe12SwitchAndTriesAgainNextLaunch() async throws {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(Self.serverRow(weeklyBrief: nil))
        save12Switch(false)

        service.weeklyBriefError = Self.offline
        await makeSwitch(service).syncAtSignIn(accountID: Self.account)
        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false])
        XCTAssertTrue(has12Switch(), "a failed request")

        service.weeklyBriefError = nil
        service.storesWeeklyBrief = false
        await makeSwitch(service).syncAtSignIn(accountID: Self.account)
        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false, false])
        XCTAssertTrue(has12Switch(), "an answer without the flag")
        XCTAssertNil(PushPresentationSettings.load(defaults: defaults)?.notifyWeeklyBrief)

        service.fetchResult = .failure(Self.offline)
        await makeSwitch(service).syncAtSignIn(accountID: Self.account)
        XCTAssertEqual(service.weeklyBriefCalls.count, 2, "nothing is sent without the server's copy")
        XCTAssertTrue(has12Switch(), "a failed read")

        // The server stores it at last.
        service.fetchResult = .success(Self.serverRow(weeklyBrief: nil))
        service.storesWeeklyBrief = true
        await makeSwitch(service).syncAtSignIn(accountID: Self.account)
        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false, false, false])
        XCTAssertFalse(has12Switch())
    }

    // MARK: - Sign-out

    /// Sign-out sends this device's Weekly Brief off, and waits for its answer before it goes on.
    func testSignOutTurnsThePushOffForThisDevice() async throws {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(Self.serverRow(weeklyBrief: true))

        await makeSwitch(service).prepareForSignOut(accountID: Self.account)

        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false])
        XCTAssertEqual(service.weeklyBriefCalls.map(\.deviceID), [Self.device])
        XCTAssertTrue(service.updateCalls.isEmpty, "no other switch changes")
        XCTAssertEqual(try service.fetchResult.get().notifyWeeklyBrief, false, "answered before sign-out goes on")
    }

    /// A request that never answers, and ignores cancellation, cannot hold sign-out past the limit; one that fails
    /// does not fail it. Either way the choice is kept.
    func testSignOutCannotBeHeldOrFailedByTheRequest() async throws {
        let hold = Gate()
        addTeardownBlock { @MainActor in hold.open() }
        let service = FakeDeviceNotificationSettingsService()
        service.weeklyBriefHold = hold
        PushPresentationSettings.save(Self.serverRow(weeklyBrief: true), defaults: defaults)

        let started = ContinuousClock.now
        await makeSwitch(service, limit: .milliseconds(200)).prepareForSignOut(accountID: Self.account)
        let waited = ContinuousClock.now - started

        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false], "the request was sent")
        XCTAssertGreaterThanOrEqual(waited, .milliseconds(150))
        XCTAssertLessThan(waited, .seconds(2), "sign-out went on at the limit")
        XCTAssertEqual(keptChoice(), true)

        let failing = FakeDeviceNotificationSettingsService()
        failing.weeklyBriefError = Self.offline
        await makeSwitch(failing).prepareForSignOut(accountID: Self.otherAccount)
        XCTAssertEqual(failing.weeklyBriefCalls.count, 1)
        XCTAssertEqual(keptChoice(Self.otherAccount), true)

        let quick = await WeeklyBriefPushSwitch.waitAtMost(.seconds(2)) { 7 }
        XCTAssertEqual(quick, 7, "an operation that ends in time gives its result")
    }

    /// The choice kept at sign-out is the account's effective one: the server's flag when this device's copy carries
    /// it, else app 1.2's switch not copied yet, else on.
    func testSignOutKeepsTheServersFlagElseThe12SwitchElseOn() async throws {
        let service = FakeDeviceNotificationSettingsService()

        PushPresentationSettings.save(Self.serverRow(weeklyBrief: false), defaults: defaults)
        save12Switch(true)
        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        XCTAssertEqual(keptChoice(), false, "the server's flag wins")

        purgeAsSignOutDoes()
        defaults.removeObject(forKey: WeeklyBriefPushSwitch.keptChoiceKey(accountID: Self.account))
        PushPresentationSettings.save(Self.serverRow(weeklyBrief: nil), defaults: defaults)
        save12Switch(false)
        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        XCTAssertEqual(keptChoice(), false, "an unsynced 1.2 off")

        purgeAsSignOutDoes()
        defaults.removeObject(forKey: WeeklyBriefPushSwitch.keptChoiceKey(accountID: Self.account))
        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        XCTAssertEqual(keptChoice(), true, "nothing saved: on")
    }

    /// App 1.2's off that never reached the server (one that predates the flag) is still off after a sign-out and
    /// the next sign-in, though the sign-out purge removes the 1.2 key.
    func testAnUnsynced12OffStaysOffAcrossSignOutAndTheNextSignIn() async throws {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(Self.serverRow(weeklyBrief: nil))
        service.storesWeeklyBrief = false
        save12Switch(false)
        await makeSwitch(service).syncAtSignIn(accountID: Self.account)
        XCTAssertTrue(has12Switch(), "precondition: not copied")

        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        purgeAsSignOutDoes()
        XCTAssertFalse(has12Switch(), "the purge removes the 1.2 key")
        XCTAssertEqual(keptChoice(), false)

        // The server now stores the flag. The next sign-in of the same account sends the kept off.
        service.storesWeeklyBrief = true
        service.fetchResult = .success(Self.serverRow(weeklyBrief: nil))
        let synced = await makeSwitch(service).syncAtSignIn(accountID: Self.account)

        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false, false, false], "copy, sign-out, restore")
        XCTAssertEqual(synced?.notifyWeeklyBrief, false)
        XCTAssertEqual(NotificationSettingsStore.savedSettings(defaults: defaults).notifyWeeklyBrief, false)
        XCTAssertFalse(NotificationKind.weeklyBrief.isOn(in: NotificationSettingsStore.savedSettings(defaults: defaults)))
        XCTAssertNil(keptChoice())
    }

    // MARK: - The kept choice

    /// The kept choice survives every purge on sign-out and account-data paths (`UserLocalDataPurge` with and without
    /// the account, `WeeklyDigestStore.clearCache`, the saved switches), and its key is the SHA-256 hash of the account
    /// id, never the id.
    func testTheKeptChoiceSurvivesThePurgeAndIsKeyedByAHash() async throws {
        PushPresentationSettings.save(Self.serverRow(weeklyBrief: false), defaults: defaults)
        await makeSwitch(FakeDeviceNotificationSettingsService()).prepareForSignOut(accountID: Self.account)

        purgeAsSignOutDoes()
        UserLocalDataPurge.purge(userId: nil, defaults: defaults)
        WeeklyDigestStore.clearCache(scope: Self.account, defaults: defaults)
        XCTAssertEqual(keptChoice(), false)

        let key = WeeklyBriefPushSwitch.keptChoiceKey(accountID: Self.account)
        let hash = SHA256.hash(data: Data(Self.account.utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(key, WeeklyBriefPushSwitch.keptChoiceItemPrefix + hash)
        XCTAssertFalse(key.contains(Self.account))
        let written = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(WeeklyBriefPushSwitch.keptChoiceItemPrefix) }
        XCTAssertEqual(written, [key])
        XCTAssertFalse(defaults.dictionaryRepresentation().keys.contains { $0.contains(Self.account) }, "no key names the account")
        XCTAssertNotEqual(key, WeeklyBriefPushSwitch.keptChoiceKey(accountID: Self.otherAccount))
    }

    /// The kept choice goes only once an answer carries the flag. While the server predates it, or the request fails,
    /// it is sent again at each launch, and the one-time copy waits: the server still holds the sign-out's off.
    func testTheKeptChoiceGoesOnlyOnceAnAnswerCarriesTheFlag() async throws {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(Self.serverRow(weeklyBrief: true))
        PushPresentationSettings.save(Self.serverRow(weeklyBrief: true), defaults: defaults)
        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        purgeAsSignOutDoes()
        XCTAssertEqual(try service.fetchResult.get().notifyWeeklyBrief, false, "off while signed out")

        service.weeklyBriefError = Self.offline
        let failed = await makeSwitch(service).syncAtSignIn(accountID: Self.account)
        XCTAssertNil(failed)
        XCTAssertEqual(keptChoice(), true, "a failed request")

        service.weeklyBriefError = nil
        service.storesWeeklyBrief = false
        let ignored = await makeSwitch(service).syncAtSignIn(accountID: Self.account)
        XCTAssertNil(ignored)
        XCTAssertEqual(keptChoice(), true, "an answer without the flag")
        XCTAssertEqual(service.fetchCount, 0, "the one-time copy waits for it")

        service.storesWeeklyBrief = true
        let synced = await makeSwitch(service).syncAtSignIn(accountID: Self.account)
        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false, true, true, true])
        XCTAssertEqual(synced?.notifyWeeklyBrief, true)
        XCTAssertNil(keptChoice(), "stored at last")
        XCTAssertEqual(PushPresentationSettings.load(defaults: defaults)?.notifyWeeklyBrief, true)

        // Sent back once: the next launch reads the server's flag and sends nothing.
        await makeSwitch(service).syncAtSignIn(accountID: Self.account)
        XCTAssertEqual(service.weeklyBriefCalls.count, 4)
        XCTAssertEqual(service.fetchCount, 1)
    }

    /// Another account's sign-in on this device never reads the kept choice: it runs its own copy, and the first
    /// account's choice still waits for that account.
    func testTheKeptChoiceIsRestoredOnlyForTheSameAccount() async throws {
        let service = FakeDeviceNotificationSettingsService()
        PushPresentationSettings.save(Self.serverRow(weeklyBrief: false), defaults: defaults)
        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        purgeAsSignOutDoes()

        // Another account signs in here. Its row has no flag, and it had no 1.2 switch: on.
        service.fetchResult = .success(Self.serverRow(weeklyBrief: nil))
        await makeSwitch(service).syncAtSignIn(accountID: Self.otherAccount)
        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false, true])
        XCTAssertEqual(keptChoice(), false, "still kept for the first account")
        XCTAssertNil(keptChoice(Self.otherAccount))

        // The first account signs in again (the fake keeps one row; the server keeps one per account).
        service.fetchResult = .success(Self.serverRow(weeklyBrief: false))
        await makeSwitch(service).syncAtSignIn(accountID: Self.account)
        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false, true, false])
        XCTAssertNil(keptChoice())
    }

    /// Account deletion sends nothing and removes the account's kept choice. A Weekly Brief choice saved from Profile
    /// replaces a kept one the same way.
    func testAccountDeletionSendsNothingAndForgetsTheKeptChoice() async throws {
        let service = FakeDeviceNotificationSettingsService()
        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        let signOutCalls = service.weeklyBriefCalls.count
        XCTAssertNotNil(keptChoice())

        makeSwitch(service).forgetKeptChoice(accountID: Self.account)

        XCTAssertNil(keptChoice())
        XCTAssertEqual(service.weeklyBriefCalls.count, signOutCalls, "nothing sent")
        XCTAssertEqual(service.fetchCount, 0)
        XCTAssertTrue(service.updateCalls.isEmpty)
        makeSwitch(service).forgetKeptChoice(accountID: nil)
        makeSwitch(service).forgetKeptChoice(accountID: "  ")
    }

    /// A sign-out whose session no longer works keeps the choice too, and sends nothing.
    func testAnInvalidSessionKeepsTheChoiceWithoutSending() {
        let service = FakeDeviceNotificationSettingsService()
        save12Switch(false)

        makeSwitch(service).keepChoiceForNextSignIn(accountID: Self.account)
        purgeAsSignOutDoes()

        XCTAssertEqual(keptChoice(), false)
        XCTAssertTrue(service.weeklyBriefCalls.isEmpty)
    }
}
