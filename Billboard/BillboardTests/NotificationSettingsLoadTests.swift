import Combine
import XCTest
@testable import Billboard

/// Profile > Notifications before the server's copy has loaded (UX-50). The switches used to start all On, and after
/// a failed load they stayed On and enabled. A flip saves all six values, so it turned back on the types the person had
/// turned off. They now start from the copy this device last saved, and stay disabled until the server's copy has
/// loaded once.
@MainActor
final class NotificationSettingsLoadTests: XCTestCase {
    private static let offline = URLError(.notConnectedToInternet)

    private let suiteName = "NotificationSettingsLoadTests.\(UUID().uuidString)"

    /// A throwaway suite, so no test touches the host app's `UserDefaults.standard`.
    private lazy var defaults: UserDefaults = {
        let suiteName = suiteName
        let defaults = UserDefaults(suiteName: suiteName) ?? UserDefaults()
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return defaults
    }()

    /// What a person who turned some types off has on this device: the master switch and the snapshot, both written
    /// by the store's last load or save.
    private func saveOnDevice(_ settings: DeviceNotificationSettings) {
        defaults.set(settings.notificationsEnabled, forKey: AppNotificationStorage.notificationsEnabledKey)
        PushPresentationSettings.save(settings, defaults: defaults)
    }

    private static var someTypesOff: DeviceNotificationSettings {
        var settings = DeviceNotificationSettings.allEnabled
        settings.notifyNew = false
        settings.notifyAlert = false
        return settings
    }

    private static func types(of settings: DeviceNotificationSettings) -> [Bool] {
        NotificationKind.allCases.map { $0.isOn(in: settings) }
    }

    // MARK: - Before any load

    func testTheSwitchesStartFromTheCopyThisDeviceSaved() {
        saveOnDevice(Self.someTypesOff)

        let store = NotificationSettingsStore(defaults: defaults, service: FakeDeviceNotificationSettingsService())

        XCTAssertTrue(store.settings.notificationsEnabled)
        XCTAssertEqual(Self.types(of: store.settings), [false, true, false, true, true, true], "New bills and Actions in Congress stay off")
        XCTAssertFalse(store.hasLoadedServerCopy)
    }

    func testWithNothingSavedEveryTypeStartsOn() {
        let store = NotificationSettingsStore(defaults: defaults, service: FakeDeviceNotificationSettingsService())
        XCTAssertEqual(store.settings, .allEnabled)

        defaults.set(false, forKey: AppNotificationStorage.notificationsEnabledKey)
        let masterOff = NotificationSettingsStore(defaults: defaults, service: FakeDeviceNotificationSettingsService())
        XCTAssertFalse(masterOff.settings.notificationsEnabled, "the master switch still comes from its own key")
        XCTAssertEqual(Self.types(of: masterOff.settings), [true, true, true, true, true, true])
    }

    // MARK: - Sign-out

    /// Sign-out forgets the switches this device saved, the master switch too. The next account to sign in here then
    /// starts from every switch on, and its bill pages' Watch row makes its promise, instead of reading the last
    /// account's "Notifications are off in Profile." The server keeps each account's own copy, which Profile loads.
    func testSignOutForgetsTheSavedSwitchesForTheNextAccount() {
        var saved = Self.someTypesOff
        saved.notificationsEnabled = false
        saveOnDevice(saved)
        let before = NotificationSettingsStore.savedSettings(defaults: defaults)
        XCTAssertFalse(before.notificationsEnabled, "precondition: the last account turned Notifications off")
        XCTAssertEqual(
            BillWatchNotificationBlock.make(permission: .authorized, settings: before, isWatching: true, hasAskedPermission: true),
            .notificationsOff
        )

        NotificationSettingsStore.clearSavedSettings(defaults: defaults)

        let after = NotificationSettingsStore.savedSettings(defaults: defaults)
        XCTAssertEqual(after, .allEnabled)
        XCTAssertNil(defaults.object(forKey: AppNotificationStorage.notificationsEnabledKey))
        XCTAssertNil(PushPresentationSettings.load(defaults: defaults))
        XCTAssertNil(
            BillWatchNotificationBlock.make(permission: .authorized, settings: after, isWatching: true, hasAskedPermission: true),
            "the Watch row makes its promise"
        )
        XCTAssertEqual(NotificationSettingsStore(defaults: defaults, service: FakeDeviceNotificationSettingsService()).settings, .allEnabled)
    }

    // MARK: - A failed load

    func testAFailedLoadKeepsTheSavedCopyAndEverySwitchDisabled() async {
        saveOnDevice(Self.someTypesOff)
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .failure(Self.offline)
        let store = NotificationSettingsStore(defaults: defaults, service: service)

        await store.load()

        XCTAssertEqual(store.errorMessage, NotificationSettingsStore.loadFailedMessage, "Pull down to try again")
        XCTAssertEqual(Self.types(of: store.settings), [false, true, false, true, true, true])
        XCTAssertFalse(store.hasLoadedServerCopy)

        let model = NotificationsSectionModel(permission: .authorized, store: store)
        XCTAssertFalse(model.isBusy, "the load has ended")
        XCTAssertTrue(model.isMasterOn, "the switch shows the saved value")
        XCTAssertTrue(model.isMasterDisabled)
        XCTAssertTrue(model.areKindTogglesDisabled)
        XCTAssertTrue(service.updateCalls.isEmpty)
    }

    /// Profile's section loads again each time Profile shows (back from a page, or from another tab). A load failure
    /// already up stays up through that load, so the line, which is said to VoiceOver when it appears (UX-45), is not
    /// said again each time. A pull to refresh clears it first, so a failure that repeats there is said again; a load
    /// that works clears it.
    func testALoadFailureStaysUpThroughALoadOnShowingAgain() async {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .failure(Self.offline)
        let store = NotificationSettingsStore(defaults: defaults, service: service)
        await store.load()
        XCTAssertEqual(store.errorMessage, NotificationSettingsStore.loadFailedMessage)

        var seen: [String?] = []
        let recording = store.$errorMessage.dropFirst().sink { seen.append($0) }
        defer { recording.cancel() }

        await store.load()
        XCTAssertFalse(seen.contains(nil), "the line never went: \(seen)")
        XCTAssertEqual(store.errorMessage, NotificationSettingsStore.loadFailedMessage)

        seen = []
        await store.load(isRefresh: true)
        XCTAssertEqual(seen, [nil, NotificationSettingsStore.loadFailedMessage], "a pull to refresh shows it anew")

        service.fetchResult = .success(.allEnabled)
        await store.load()
        XCTAssertNil(store.errorMessage, "a load that works clears it")
    }

    /// "Turn on notifications" saves the master switch without going through the switches. Before the server's copy
    /// loads it sends the saved types, not every type On.
    func testAChangeBeforeTheFirstLoadSendsTheSavedTypes() async throws {
        var saved = Self.someTypesOff
        saved.notificationsEnabled = false
        saveOnDevice(saved)
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .failure(Self.offline)
        let store = NotificationSettingsStore(defaults: defaults, service: service)
        await store.load()

        await store.setNotificationsEnabled(true)

        let sent = try XCTUnwrap(service.updateCalls.last)
        XCTAssertTrue(sent.notificationsEnabled)
        XCTAssertEqual(Self.types(of: sent), [false, true, false, true, true, true])
    }

    // MARK: - A load that works

    func testALoadEnablesTheSwitchesAndALaterFailedLoadLeavesThemEnabled() async {
        saveOnDevice(Self.someTypesOff)
        var server = DeviceNotificationSettings.allEnabled
        server.notifyPassed = false
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(server)
        let store = NotificationSettingsStore(defaults: defaults, service: service)

        await store.load()

        XCTAssertTrue(store.hasLoadedServerCopy)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(Self.types(of: store.settings), [true, true, true, false, true, true], "the server's copy replaces the saved one")
        XCTAssertEqual(PushPresentationSettings.load(defaults: defaults)?.notifyPassed, false, "and is saved on the device")
        var model = NotificationsSectionModel(permission: .authorized, store: store)
        XCTAssertFalse(model.isMasterDisabled)
        XCTAssertFalse(model.areKindTogglesDisabled)

        service.fetchResult = .failure(Self.offline)
        await store.load()

        XCTAssertEqual(store.errorMessage, NotificationSettingsStore.loadFailedMessage)
        XCTAssertTrue(store.hasLoadedServerCopy, "the server's copy has loaded once")
        XCTAssertEqual(Self.types(of: store.settings), [true, true, true, false, true, true])
        model = NotificationsSectionModel(permission: .authorized, store: store)
        XCTAssertFalse(model.isMasterDisabled)
        XCTAssertFalse(model.areKindTogglesDisabled)
    }

    // MARK: - The Weekly Brief switch (UX-28 B)

    /// The Weekly Brief switch saves on its own PUT (the device and the switch, no other switch), and the server's
    /// answer is kept and saved on the device, where foreground pushes and the next launch read it.
    func testTheWeeklyBriefSwitchSavesAloneAndIsKeptOnTheDevice() async throws {
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(Self.someTypesOff)
        let store = NotificationSettingsStore(defaults: defaults, service: service)
        await store.load()

        let saved = await store.setNotifyWeeklyBrief(false)

        XCTAssertTrue(saved)
        XCTAssertEqual(service.weeklyBriefCalls.map(\.enabled), [false])
        XCTAssertTrue(service.updateCalls.isEmpty, "the six-switch PUT is not sent")
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.settings.notifyWeeklyBrief, false)
        XCTAssertEqual(Self.types(of: store.settings), [false, true, false, true, true, false])
        XCTAssertEqual(PushPresentationSettings.load(defaults: defaults)?.notifyWeeklyBrief, false)
        XCTAssertEqual(NotificationSettingsStore.savedSettings(defaults: defaults).notifyWeeklyBrief, false, "the next launch starts from it")
    }

    /// A failed Weekly Brief save turns the switch back and says "Couldn't save that change. Check your connection
    /// and try again.", as the other switches do. So does an answer without the flag: a server that predates it
    /// ignores the field and stores nothing.
    func testAWeeklyBriefSaveThatIsNotStoredTurnsBack() async throws {
        for requestFails in [true, false] {
            let service = FakeDeviceNotificationSettingsService()
            if requestFails {
                service.weeklyBriefError = Self.offline
            } else {
                service.storesWeeklyBrief = false
            }
            let store = NotificationSettingsStore(defaults: defaults, service: service)
            await store.load()
            XCTAssertNil(store.settings.notifyWeeklyBrief, "precondition: not stored")

            let saved = await store.setNotifyWeeklyBrief(false)

            XCTAssertFalse(saved, "request fails: \(requestFails)")
            XCTAssertEqual(service.weeklyBriefCalls.count, 1)
            XCTAssertEqual(store.errorMessage, NotificationSettingsStore.saveFailedMessage)
            XCTAssertNil(store.settings.notifyWeeklyBrief, "turned back (request fails: \(requestFails))")
            XCTAssertTrue(NotificationKind.weeklyBrief.isOn(in: store.settings))
            XCTAssertNil(PushPresentationSettings.load(defaults: defaults)?.notifyWeeklyBrief)
        }
    }

    /// A change to the master switch or a bill type keeps the Weekly Brief flag the server answered with, and never
    /// sends it (`DeviceNotificationSettingsService.switchesBody`).
    func testAnotherSwitchKeepsTheWeeklyBriefFlag() async throws {
        var server = DeviceNotificationSettings.allEnabled
        server.notifyWeeklyBrief = false
        let service = FakeDeviceNotificationSettingsService()
        service.fetchResult = .success(server)
        let store = NotificationSettingsStore(defaults: defaults, service: service)
        await store.load()

        await store.setNotifyNew(false)

        XCTAssertEqual(service.updateCalls.count, 1)
        XCTAssertTrue(service.weeklyBriefCalls.isEmpty)
        XCTAssertEqual(store.settings.notifyWeeklyBrief, false)
        let body = try JSONSerialization.jsonObject(with: try DeviceNotificationSettingsService.switchesBody(try XCTUnwrap(service.updateCalls.first)))
        XCTAssertNil((body as? [String: Any])?["notify_weekly_brief"])
    }
}
