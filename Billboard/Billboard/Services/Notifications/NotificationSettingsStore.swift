import Foundation
import Combine

@MainActor
final class NotificationSettingsStore: ObservableObject {
    /// Shown when the server's copy could not be read (the Notifications page can be pulled down to load again).
    static let loadFailedMessage = "Couldn't load your notification settings. Pull down to try again."
    /// Shown when a change could not be saved; the switch goes back to its previous position.
    static let saveFailedMessage = "Couldn't save that change. Check your connection and try again."

    @Published private(set) var settings: DeviceNotificationSettings
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isSaving: Bool = false
    @Published var errorMessage: String?
    /// The server's copy has loaded at least once (UX-50). Until then `settings` is the copy this device last
    /// saved, which may be out of date, and the switches stay off limits: a change to the master switch or a bill
    /// type saves all six of those values.
    @Published private(set) var hasLoadedServerCopy: Bool = false

    private let defaults: UserDefaults
    private let service: any DeviceNotificationSettingsServicing

    init(
        defaults: UserDefaults = .standard,
        service: any DeviceNotificationSettingsServicing = DeviceNotificationSettingsService.Live()
    ) {
        self.defaults = defaults
        self.service = service
        self.settings = Self.savedSettings(defaults: defaults)
    }

    /// The settings as this device last saved them (UX-50): the master switch from its own key, and the five types
    /// and the Weekly Brief from the snapshot `persistLocalSettings` keeps. Every switch is on when nothing is saved
    /// yet (the Weekly Brief as not stored, which shows on). The bill page's Watch row reads them too (UX-47).
    static func savedSettings(defaults: UserDefaults) -> DeviceNotificationSettings {
        var settings = DeviceNotificationSettings.allEnabled
        if let saved = PushPresentationSettings.load(defaults: defaults) {
            settings.notifyNew = saved.notifyNew
            settings.notifyUpdated = saved.notifyUpdated
            settings.notifyAlert = saved.notifyAlert
            settings.notifyPassed = saved.notifyPassed
            settings.notifyFailed = saved.notifyFailed
            settings.notifyWeeklyBrief = saved.notifyWeeklyBrief
        }
        settings.notificationsEnabled = defaults.object(forKey: AppNotificationStorage.notificationsEnabledKey) as? Bool ?? true
        return settings
    }

    /// Reads the server's copy. A failure shows "Couldn't load your notification settings. Pull down to try again.",
    /// which the Notifications page says to VoiceOver when it appears (UX-45). A load while the line is up (the page
    /// showing again) keeps it through that load, and it goes only when a load
    /// works, so it is not said again each time. A pull to refresh (`isRefresh`) clears it first, so a failure that
    /// repeats there is said again.
    func load(isRefresh: Bool = false) async {
        isLoading = true
        if isRefresh {
            errorMessage = nil
        }
        defer { isLoading = false }

        let deviceID = DeviceIdStore.getOrCreate()
        do {
            var loaded = try await service.fetchSettings(deviceID: deviceID)
            loaded.deviceID = deviceID
            settings = loaded
            hasLoadedServerCopy = true
            errorMessage = nil
            persistLocalSettings(loaded)
        } catch {
            // Leaving the screen mid-load is not a failure (APPF-22).
            if APIErrorResponse.isCancellation(error) { return }
            // Keep the copy on screen. Until one load has worked, the switches stay off limits (UX-50).
            errorMessage = Self.loadFailedMessage
        }
    }

    func setNotificationsEnabled(_ enabled: Bool) async {
        await persistChange { next in
            next.notificationsEnabled = enabled
        }
    }

    func setNotifyNew(_ enabled: Bool) async {
        await persistChange { next in
            next.notifyNew = enabled
        }
    }

    func setNotifyUpdated(_ enabled: Bool) async {
        await persistChange { next in
            next.notifyUpdated = enabled
        }
    }

    func setNotifyAlert(_ enabled: Bool) async {
        await persistChange { next in
            next.notifyAlert = enabled
        }
    }

    func setNotifyPassed(_ enabled: Bool) async {
        await persistChange { next in
            next.notifyPassed = enabled
        }
    }

    func setNotifyFailed(_ enabled: Bool) async {
        await persistChange { next in
            next.notifyFailed = enabled
        }
    }

    /// The Weekly Brief push switch (UX-28 B), saved on its own PUT, which carries only this device and the switch.
    /// Like the others it changes at once, and turns back with `saveFailedMessage` when the save fails. An answer
    /// without the flag fails too: a server that predates it ignores the field and stores nothing. True once the
    /// server stored it.
    @discardableResult
    func setNotifyWeeklyBrief(_ enabled: Bool) async -> Bool {
        let service = service
        return await persistChange(
            { next in next.notifyWeeklyBrief = enabled },
            save: { next in
                let saved = try await service.updateWeeklyBrief(deviceID: next.deviceID, enabled: enabled)
                guard saved.notifyWeeklyBrief != nil else { throw WeeklyBriefNotStored() }
                return saved
            }
        )
    }

    /// The server answered a Weekly Brief save without the flag.
    private struct WeeklyBriefNotStored: Error {}

    /// Shows the change at once, saves it with `save` (by default the six-switch PUT), and keeps the server's answer;
    /// a failure puts the switches back and says `saveFailedMessage`. True when the save worked.
    @discardableResult
    private func persistChange(
        _ mutate: (inout DeviceNotificationSettings) -> Void,
        save: ((DeviceNotificationSettings) async throws -> DeviceNotificationSettings)? = nil
    ) async -> Bool {
        if settings.deviceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            settings.deviceID = DeviceIdStore.getOrCreate()
        }

        let previous = settings
        var next = settings
        mutate(&next)

        settings = next
        persistLocalSettings(next)

        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        do {
            let service = service
            var saved = try await (save ?? { try await service.updateSettings($0) })(next)
            saved.deviceID = settings.deviceID
            settings = saved
            persistLocalSettings(saved)
            return true
        } catch {
            settings = previous
            persistLocalSettings(previous)
            errorMessage = Self.saveFailedMessage
#if DEBUG
            print("[NotificationSettingsStore] save failed: \(APIErrorDebug.debugString(for: error))")
#endif
            return false
        }
    }

    /// Mirrors the settings locally so foreground pushes respect both the master switch
    /// and the per-type toggles (see `PushPresentationSettings`).
    private func persistLocalSettings(_ settings: DeviceNotificationSettings) {
        Self.saveLocally(settings, defaults: defaults)
    }

    /// Saves the switches on this device as `savedSettings(defaults:)` reads them back: the master switch under its
    /// own key, and the types' snapshot.
    static func saveLocally(_ settings: DeviceNotificationSettings, defaults: UserDefaults) {
        defaults.set(settings.notificationsEnabled, forKey: AppNotificationStorage.notificationsEnabledKey)
        PushPresentationSettings.save(settings, defaults: defaults)
    }

    /// Sign-out: forgets the switches this device saved, the master switch and the types' snapshot, so the next
    /// account to sign in here starts from every switch on (`savedSettings`), not from the last account's. The
    /// server keeps each account's own copy, which Profile and the Notifications page load. They and the bill page's
    /// Watch row read this
    /// copy until then (UX-47, UX-50).
    static func clearSavedSettings(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: AppNotificationStorage.notificationsEnabledKey)
        PushPresentationSettings.clear(defaults: defaults)
    }
}
