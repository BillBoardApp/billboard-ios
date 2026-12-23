import Foundation

/// The list of Congress action pushes that versions up to 1.3 kept on the phone (`BillAlertsStore`), up to 200 for each
/// account. No screen showed it, and Updates lists the actions from the server (UX-35). Nothing stores or reads it now;
/// this removes what those versions left.
nonisolated enum StoredBillAlerts {
    /// What every stored value's name starts with: the list and its time, for one account or for none.
    private static let namePrefix = "BillAlertsStore.alerts."

    /// Removes the list of every account.
    static func removeAll(defaults: UserDefaults = .standard) {
        for name in defaults.dictionaryRepresentation().keys where name.hasPrefix(namePrefix) {
            defaults.removeObject(forKey: name)
        }
    }

    /// `removeAll` on a utility task, so the launch doesn't wait for it. Safe on every launch; the returned task is for
    /// tests.
    @discardableResult
    static func removeAllInBackground() -> Task<Void, Never> {
        Task.detached(priority: .utility) { removeAll() }
    }
}
