import CryptoKit
import Security
import XCTest
@testable import Billboard

/// The Weekly Brief push switch outside Profile (UX-28 B, `WeeklyBriefPushSwitch`): the one-time copy of app 1.2's
/// "Weekly Brief in Updates" switch to the server at the signed-in bootstrap, and sign-out (a project decision,
/// 2026-11-26): the push is turned off for the device, best effort, after the account's choice is kept under a hashed
/// key that the sign-out purge leaves, and the choice is sent back at that account's next sign-in here.
///
/// The server is `FakeDeviceNotificationSettingsService`: a Weekly Brief save stores the flag (or, with
/// `storesWeeklyBrief` off, ignores it as a server that predates it does) and a later read returns it. Each test keeps
/// the choices in a Keychain service of its own and runs its own `WeeklyBriefSignOutGate`. That
/// `AuthManager.signOut` runs `prepareForSignOut` before `Amplify.Auth.signOut`, that `deleteCurrentAccount` and
/// `setSignedOutLocally` call `forgetAtAccountDeletion`, that `recoverFromInvalidSession` calls
/// `prepareForSignOutWithoutSession`, and that `RootView`'s bootstrap calls `syncAtSignIn` are checked in review: they
/// call Amplify. Profile's switch calls `saveFromProfile`, tested here.
@MainActor
final class WeeklyBriefSwitchTests: XCTestCase {
    private nonisolated static let device = "sample-device-1"
    private nonisolated static let account = "sample-account-1"
    private nonisolated static let otherAccount = "sample-account-2"
    private static let offline = URLError(.notConnectedToInternet)

    private let suiteName = "WeeklyBriefSwitchTests.\(UUID().uuidString)"
    private let keychainService = "BillboardTests.weeklyBrief.\(UUID().uuidString)"

    /// A throwaway suite, so no test touches the host app's `UserDefaults.standard`.
    private lazy var defaults: UserDefaults = {
        let suiteName = suiteName
        let defaults = UserDefaults(suiteName: suiteName) ?? UserDefaults()
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return defaults
    }()

    /// A throwaway Keychain service for the kept choices.
    private lazy var keychain: KeychainStore = {
        let keychain = KeychainStore(service: keychainService, accessibility: .afterFirstUnlockThisDeviceOnly)
        addTeardownBlock { keychain.deleteAll(accountPrefix: "") }
        return keychain
    }()

    private lazy var gate = WeeklyBriefSignOutGate()

    private func makeSwitch(_ service: FakeDeviceNotificationSettingsService, limit: Duration = .seconds(3)) -> WeeklyBriefPushSwitch {
        WeeklyBriefPushSwitch(
            service: service,
            defaults: defaults,
            keptChoices: keychain,
            deviceID: { Self.device },
            signOutLimit: limit,
            gate: gate
        )
    }

    /// App 1.2's switch for `account`, as 1.2 saved it.
    private func save12Switch(_ isEnabled: Bool, account: String = account) {
        defaults.set(Data(#"{"isEnabled":\#(isEnabled)}"#.utf8), forKey: WeeklyDigestStore.legacySettingsKey(scope: account))
    }

    private func has12Switch(_ account: String = account) -> Bool {
        defaults.object(forKey: WeeklyDigestStore.legacySettingsKey(scope: account)) != nil
    }

    private func keptChoice(_ account: String = account) -> Bool? {
        makeSwitch(FakeDeviceNotificationSettingsService()).keptChoice(accountID: account)
    }

    private func dropKeptChoice(_ account: String = account) {
        keychain.delete(account: WeeklyBriefPushSwitch.keptChoiceKey(accountID: account))
    }

    /// The names of the items in this test's Keychain service.
    private func keychainItemNames() -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }

    /// What sign-out clears after `prepareForSignOut` (`AuthManager.purgeLocalDataForSignOut`), on the test suite. The
    /// address drafts are cleared from the app's own Keychain, as sign-out clears them.
    private func purgeAsSignOutDoes(_ account: String? = account) {
        PushRegistrationService.clearCachedRegistrations(defaults: defaults)
        NotificationSettingsStore.clearSavedSettings(defaults: defaults)
        VerificationAddressStore.clearAll(defaults: defaults)
        UserLocalDataPurge.purge(userId: account, defaults: defaults)
    }

    /// Lets other tasks run until `condition` holds (at most 1,000 turns).
    private func waitUntil(_ condition: () -> Bool) async {
        var turns = 0
        while !condition(), turns < 1_000 {
            turns += 1
            await Task.yield()
        }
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
        dropKeptChoice()
        PushPresentationSettings.save(Self.serverRow(weeklyBrief: nil), defaults: defaults)
        save12Switch(false)
        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        XCTAssertEqual(keptChoice(), false, "an unsynced 1.2 off")

        purgeAsSignOutDoes()
        dropKeptChoice()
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

    /// The kept choice survives every purge on the sign-out and account-data paths: `UserLocalDataPurge` with and
    /// without the account, `WeeklyDigestStore.clearCache`, the saved switches and registrations, and the address
    /// drafts sign-out clears from the app's Keychain. It is kept in the app's Keychain as the app keeps it, under the
    /// SHA-256 hash of the account id, never the id, and nothing in UserDefaults names either.
    func testTheKeptChoiceSurvivesThePurgeAndIsKeyedByAHash() async throws {
        // The app's own Keychain, for an account no other test uses.
        let account = "sample-account-\(UUID().uuidString)"
        let key = WeeklyBriefPushSwitch.keptChoiceKey(accountID: account)
        let appKeychain = WeeklyBriefPushSwitch.keptChoiceKeychain
        addTeardownBlock { appKeychain.delete(account: key) }
        var inApp = makeSwitch(FakeDeviceNotificationSettingsService())
        inApp.keptChoices = appKeychain
        PushPresentationSettings.save(Self.serverRow(weeklyBrief: false), defaults: defaults)
        await inApp.prepareForSignOut(accountID: account)

        purgeAsSignOutDoes(account)
        UserLocalDataPurge.purge(userId: nil, defaults: defaults)
        WeeklyDigestStore.clearCache(scope: account, defaults: defaults)
        XCTAssertEqual(inApp.keptChoice(accountID: account), false)

        let hash = SHA256.hash(data: Data(account.utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(key, WeeklyBriefPushSwitch.keptChoiceItemPrefix + hash)
        XCTAssertFalse(key.contains(account))
        XCTAssertNotEqual(key, WeeklyBriefPushSwitch.keptChoiceKey(accountID: Self.otherAccount))
        XCTAssertFalse(
            defaults.dictionaryRepresentation().keys.contains { $0.contains(account) || $0.contains(hash) },
            "nothing in UserDefaults names the account"
        )

        // The only item written is the hashed one.
        await makeSwitch(FakeDeviceNotificationSettingsService()).prepareForSignOut(accountID: Self.account)
        XCTAssertEqual(keychainItemNames(), [WeeklyBriefPushSwitch.keptChoiceKey(accountID: Self.account)])
    }

    /// The kept choice outlives a reinstall, as the device id the server's row is keyed by does: with the app's
    /// UserDefaults gone, the account's next sign-in still sends its choice back instead of keeping the row's
    /// sign-out off.
    func testTheKeptChoiceOutlivesAReinstall() async throws {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(Self.serverRow(weeklyBrief: true))
        PushPresentationSettings.save(Self.serverRow(weeklyBrief: true), defaults: defaults)
        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        purgeAsSignOutDoes()
        XCTAssertEqual(try service.fetchResult.get().notifyWeeklyBrief, false, "precondition: off while signed out")

        // A reinstall: iOS deletes the app's UserDefaults and keeps its Keychain.
        defaults.removePersistentDomain(forName: suiteName)
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.allSatisfy { !$0.hasPrefix("BillBoard.") }, "precondition")

        let synced = await makeSwitch(service).syncAtSignIn(accountID: Self.account)

        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false, true])
        XCTAssertEqual(service.fetchCount, 0, "the kept choice is sent; the row's off is not read and kept")
        XCTAssertEqual(synced?.notifyWeeklyBrief, true)
        XCTAssertNil(keptChoice())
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

    /// Account deletion sends nothing and removes the account's kept choice. A sign-in copy still out then saves
    /// nothing.
    func testAccountDeletionSendsNothingAndForgetsTheKeptChoice() async throws {
        let service = FakeDeviceNotificationSettingsService()
        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        let signOutCalls = service.weeklyBriefCalls.count
        XCTAssertNotNil(keptChoice())

        makeSwitch(service).forgetAtAccountDeletion(accountID: Self.account)

        XCTAssertNil(keptChoice())
        XCTAssertEqual(service.weeklyBriefCalls.count, signOutCalls, "nothing sent")
        XCTAssertEqual(service.fetchCount, 0)
        XCTAssertTrue(service.updateCalls.isEmpty)
        makeSwitch(service).forgetAtAccountDeletion(accountID: nil)
        makeSwitch(service).forgetAtAccountDeletion(accountID: "  ")

        let hold = Gate()
        addTeardownBlock { @MainActor in hold.open() }
        service.fetchHold = hold
        service.fetchResult = .success(Self.serverRow(weeklyBrief: true))
        let sync = Task { await makeSwitch(service).syncAtSignIn(accountID: Self.account) }
        await waitUntil { service.fetchCount == 1 }
        makeSwitch(service).forgetAtAccountDeletion(accountID: Self.account)
        purgeAsSignOutDoes()
        hold.open()
        let synced = await sync.value
        XCTAssertNil(synced)
        XCTAssertNil(PushPresentationSettings.load(defaults: defaults), "nothing saved after the deletion")
        XCTAssertEqual(service.weeklyBriefCalls.count, signOutCalls, "still nothing sent")
    }

    /// A sign-out whose session no longer works keeps the choice too, and sends nothing.
    func testAnInvalidSessionKeepsTheChoiceWithoutSending() {
        let service = FakeDeviceNotificationSettingsService()
        save12Switch(false)

        makeSwitch(service).prepareForSignOutWithoutSession(accountID: Self.account)
        purgeAsSignOutDoes()

        XCTAssertEqual(keptChoice(), false)
        XCTAssertTrue(service.weeklyBriefCalls.isEmpty)
    }

    // MARK: - A sign-out while a write is out

    /// A sign-out that begins while the sign-in copy sends the kept choice waits for that request, then sends the
    /// off last. The copy's late answer saves nothing: the kept on survives for the next sign-in, and the device keeps
    /// no switches after the purge.
    func testASignOutDuringTheCopysSaveKeepsTheChoiceAndSendsTheOffLast() async throws {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(Self.serverRow(weeklyBrief: true))
        PushPresentationSettings.save(Self.serverRow(weeklyBrief: true), defaults: defaults)
        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        purgeAsSignOutDoes()
        XCTAssertEqual(keptChoice(), true, "precondition")

        let hold = Gate()
        addTeardownBlock { @MainActor in hold.open() }
        service.weeklyBriefHold = hold
        let sync = Task { await makeSwitch(service).syncAtSignIn(accountID: Self.account) }
        await waitUntil { service.weeklyBriefCalls.count == 2 }
        let signOut = Task { await makeSwitch(service).prepareForSignOut(accountID: Self.account) }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(service.weeklyBriefCalls.count, 2, "the off waits for the copy's request")

        hold.open()
        await signOut.value
        purgeAsSignOutDoes()
        let synced = await sync.value

        XCTAssertNil(synced, "the copy saves nothing once the sign-out began")
        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false, true, false], "the off is last")
        XCTAssertEqual(try service.fetchResult.get().notifyWeeklyBrief, false)
        XCTAssertEqual(keptChoice(), true, "the account's on is still kept")
        XCTAssertNil(PushPresentationSettings.load(defaults: defaults), "no switches saved after the purge")
    }

    /// A copy whose request is still out at half the sign-out limit is cancelled, and the off is sent then. Its answer
    /// after the purge saves nothing.
    func testASignOutStopsWaitingForTheCopyAtHalfItsLimit() async throws {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(Self.serverRow(weeklyBrief: true))
        PushPresentationSettings.save(Self.serverRow(weeklyBrief: true), defaults: defaults)
        await makeSwitch(service).prepareForSignOut(accountID: Self.account)
        purgeAsSignOutDoes()

        let hold = Gate()
        addTeardownBlock { @MainActor in hold.open() }
        service.weeklyBriefHold = hold
        let sync = Task { await makeSwitch(service).syncAtSignIn(accountID: Self.account) }
        await waitUntil { service.weeklyBriefCalls.count == 2 }

        let started = ContinuousClock.now
        await makeSwitch(service, limit: .milliseconds(400)).prepareForSignOut(accountID: Self.account)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false, true, false], "the off is sent")
        purgeAsSignOutDoes()

        hold.open()
        let synced = await sync.value
        XCTAssertNil(synced)
        XCTAssertEqual(keptChoice(), true)
        XCTAssertNil(PushPresentationSettings.load(defaults: defaults))
    }

    /// A sign-out that begins while the copy reads the server's settings waits for the read. The copy then sends
    /// nothing, so the only save is the off, and app 1.2's unsynced off is the choice kept.
    func testASignOutDuringTheCopysReadSendsOnlyTheOff() async throws {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(Self.serverRow(weeklyBrief: nil))
        save12Switch(false)
        let hold = Gate()
        addTeardownBlock { @MainActor in hold.open() }
        service.fetchHold = hold

        let sync = Task { await makeSwitch(service).syncAtSignIn(accountID: Self.account) }
        await waitUntil { service.fetchCount == 1 }
        let signOut = Task { await makeSwitch(service).prepareForSignOut(accountID: Self.account) }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertTrue(service.weeklyBriefCalls.isEmpty, "the off waits for the copy's read")

        hold.open()
        await signOut.value
        purgeAsSignOutDoes()
        let synced = await sync.value

        XCTAssertNil(synced)
        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false], "only the off")
        XCTAssertEqual(keptChoice(), false, "app 1.2's unsynced off")
        XCTAssertNil(PushPresentationSettings.load(defaults: defaults))
    }

    // MARK: - Profile

    /// Profile's switch: a choice the server stored replaces a kept one, and a failed save keeps it. A save still
    /// out when the account signs out ends first, the off is sent after it, and the sign-out keeps the new choice,
    /// which the save's late answer does not remove.
    func testAProfileSaveReplacesTheKeptChoiceAndEndsBeforeTheSignOutsOff() async throws {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(Self.serverRow(weeklyBrief: false))
        let store = NotificationSettingsStore(defaults: defaults, service: service)
        await store.load()
        makeSwitch(service).prepareForSignOutWithoutSession(accountID: Self.account)
        XCTAssertEqual(keptChoice(), false, "precondition")

        service.weeklyBriefError = Self.offline
        await makeSwitch(service).saveFromProfile(true, store: store, accountID: Self.account)
        XCTAssertEqual(keptChoice(), false, "a failed save keeps it")
        XCTAssertEqual(store.errorMessage, NotificationSettingsStore.saveFailedMessage)

        service.weeklyBriefError = nil
        await makeSwitch(service).saveFromProfile(true, store: store, accountID: Self.account)
        XCTAssertNil(keptChoice(), "a stored save replaces it")
        XCTAssertEqual(store.settings.notifyWeeklyBrief, true)

        let hold = Gate()
        addTeardownBlock { @MainActor in hold.open() }
        service.weeklyBriefHold = hold
        let save = Task { await makeSwitch(service).saveFromProfile(false, store: store, accountID: Self.account) }
        await waitUntil { service.weeklyBriefCalls.count == 3 }
        let signOut = Task { await makeSwitch(service).prepareForSignOut(accountID: Self.account) }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(service.weeklyBriefCalls.count, 3, "the off waits for the save")

        hold.open()
        await signOut.value
        await save.value

        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [true, true, false, false], "the off is last")
        XCTAssertEqual(keptChoice(), false, "the new choice is kept")
    }
}
