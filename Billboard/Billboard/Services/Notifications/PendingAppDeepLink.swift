import Foundation
import os

/// The bill that waits to be opened: from a link or a push that came before the tabs could open it, across a cold launch
/// too, or from a tap in Browse on something that needs an account. Only well-formed bill guids (see `BillGuid`) are kept or
/// returned.
///
/// One bill waits at a time: a later one takes its place, and opening it forgets it. It is on this phone only, in one small
/// file in Application Support left out of backups like the phone's age mark (`PhoneAgeMarkStore`): it can be a bill someone
/// wanted to vote on, and a new phone may belong to someone else.
nonisolated struct PendingAppDeepLink {
    /// What the waiting bill waits for. Once someone is signed in the tabs open it, whichever it is.
    enum Wait: String, Codable {
        /// The tabs, until they may navigate.
        case tabs
        /// Nothing: a link opened while nobody was signed in, which Browse opens at once (`SignedOutView`).
        case browse
        /// An account: someone without one tapped Yea, Nay, Abstain, Watch or Follow on the bill in Browse. Which of
        /// them is not kept, so it can't become a vote.
        case account
    }

    private struct Waiting: Codable {
        let guid: String
        let wait: Wait
        let savedAt: Date
    }

    /// How long a bill waits for an account: time to fetch the code from Mail. Whoever signs in here weeks later didn't ask
    /// for it.
    static let accountWaitLasts: TimeInterval = 24 * 60 * 60

    /// Where app 1.3 and earlier kept the guid of a waiting link, in UserDefaults.
    static let oldStorageName = "BillBoard.pendingAppDeepLink.billGuid.v1"

    private let directory: URL?
    private let defaults: UserDefaults

    /// `directory` holds the file (tests give their own, and their own `defaults`).
    init(directory: URL? = Self.standardDirectory, defaults: UserDefaults = .standard) {
        self.directory = directory
        self.defaults = defaults
    }

    static var standardDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("WaitingBill", isDirectory: true)
    }

    private var file: URL? { directory?.appendingPathComponent("bill.json") }

    func save(_ guid: String, waitingFor wait: Wait = .tabs, now: Date = Date()) {
        guard let guid = BillGuid.validated(guid) else { return }
        clear()
        write(Waiting(guid: guid, wait: wait, savedAt: now))
    }

    /// The bill that waits for `wait`, left where it is; nil when there is none or it waits for something else.
    func billGuid(waitingFor wait: Wait, now: Date = Date()) -> String? {
        load(now: now).flatMap { $0.wait == wait ? $0.guid : nil }
    }

    /// The waiting bill, whatever it waits for, which is then forgotten.
    func consume(now: Date = Date()) -> String? {
        let waiting = load(now: now)
        clear()
        return waiting?.guid
    }

    /// Forgets the waiting bill when it is `guid`.
    func clear(billGuid guid: String) {
        if load()?.guid == guid { clear() }
    }

    /// Forgets the waiting bill when it waits for `wait`.
    func clear(waitingFor wait: Wait) {
        if load()?.wait == wait { clear() }
    }

    func clear() {
        defaults.removeObject(forKey: Self.oldStorageName)
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    /// The waiting bill. One that has waited too long for an account is deleted here, and so is one from the future: the
    /// phone's clock was wrong. The app loads it at every start without an account (`SignedOutView`).
    private func load(now: Date = Date()) -> Waiting? {
        guard let file, let data = try? Data(contentsOf: file),
              let waiting = try? JSONDecoder().decode(Waiting.self, from: data) else {
            return BillGuid.validated(defaults.string(forKey: Self.oldStorageName)).map { Waiting(guid: $0, wait: .tabs, savedAt: now) }
        }
        guard BillGuid.validated(waiting.guid) != nil,
              waiting.wait != .account || (0..<Self.accountWaitLasts).contains(now.timeIntervalSince(waiting.savedAt)) else {
            clear()
            return nil
        }
        return waiting
    }

    private func write(_ waiting: Waiting) {
        guard var directory, let file else { return }
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            )
            // On the folder: an atomic write replaces the file, and its own setting with it.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try JSONEncoder().encode(waiting)
                .write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            AppLog.push.error("The waiting bill was not saved: \(String(describing: error), privacy: .private)")
        }
    }
}
