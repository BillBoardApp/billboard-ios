import Combine
import Foundation
import os

/// Updates' Recent actions (UX-35): the server's list of the reader's bills with an action in Congress
/// (`GET /recent-actions`), one store per signed-in account, made by the tabs (`TabsBar`).
///
/// - It loads at launch, when Updates shows if the list is older than 2 minutes, on pull to refresh, and on a return
///   to the app if it is older than 15 minutes. A load already out is joined, not repeated.
/// - The last list is kept on the device for the account, so Updates shows it offline. A failed load keeps it.
/// - Clear hides a row on this device only (`clear`): it never votes and never ends a watch (UX-47). Undo puts it
///   back. Rows are remembered by the server's opaque id, which a newer action changes, so a cleared bill comes back
///   with its next action.
/// - Rows Updates has shown are remembered as seen (`markAllSeen`), for the Updates badge.
/// - Both remembered sets keep the latest 300 ids (`rememberedRowLimit`).
@MainActor
final class RecentActionsStore: ObservableObject {
    /// The last list, in the server's order, cleared rows included.
    @Published private(set) var rows: [RecentAction] = []
    /// A list has loaded on this device for the account: from the server, or the copy kept from an earlier launch.
    @Published private(set) var hasList = false
    @Published private(set) var isLoading = false
    /// Why the last load failed, in the approved words; nil after a load that worked.
    @Published private(set) var errorMessage: String?
    /// The rows cleared on this device, oldest first.
    @Published private(set) var clearedRowIDs: [String] = []
    /// The rows Updates has shown, oldest first.
    @Published private(set) var seenRowIDs: [String] = []
    /// When the last load that worked ended (the kept copy's time after a relaunch).
    private(set) var lastLoadedAt: Date?

    /// Updates shows: the list is read again when it is older than this.
    static let updatesRefreshAge: TimeInterval = 2 * 60
    /// A return to the app: the list is read again when it is older than this.
    static let returnRefreshAge: TimeInterval = 15 * 60
    /// How many cleared, and how many seen, row ids are kept.
    nonisolated static let rememberedRowLimit = 300

    private let scope: String
    private let defaults: UserDefaults
    private let service: any RecentActionsServicing
    private let now: () -> Date
    private var inFlight: Task<Void, Never>?
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BillBoard", category: "recentActions")

    /// How many times each account's copy was cleared in this run of the app (`clearCache`: sign-out and account
    /// deletion), how many times every account's was (`clearAllCaches`), and both counts when this store was made.
    private static var clearCounts: [String: Int] = [:]
    private static var clearAllCount = 0
    private let clearCountAtInit: Int
    private let clearAllCountAtInit: Int

    /// - Parameter now: the clock, which tests set.
    init(
        scope: String,
        defaults: UserDefaults = .standard,
        service: any RecentActionsServicing = RecentActionsService.Live(),
        now: @escaping () -> Date = { Date() }
    ) {
        self.scope = scope
        self.defaults = defaults
        self.service = service
        self.now = now
        self.clearCountAtInit = Self.clearCounts[scope, default: 0]
        self.clearAllCountAtInit = Self.clearAllCount
        if let saved = Self.loadList(scope: scope, defaults: defaults) {
            rows = saved.rows
            hasList = true
            lastLoadedAt = saved.loadedAt
        }
        clearedRowIDs = Self.loadIDs(Self.clearedStorageName(scope: scope), defaults: defaults)
        seenRowIDs = Self.loadIDs(Self.seenStorageName(scope: scope), defaults: defaults)
    }

    // MARK: - What Updates shows

    /// The rows not cleared on this device, in the server's order.
    var visibleRows: [RecentAction] {
        let cleared = Set(clearedRowIDs)
        return rows.filter { !cleared.contains($0.id) }
    }

    /// The rows not cleared and not yet seen on Updates (D64 a), for the Updates badge.
    var unseenRowCount: Int {
        let seen = Set(seenRowIDs)
        return visibleRows.filter { !seen.contains($0.id) }.count
    }

    /// What the Recent actions section shows.
    enum ListState: Equatable {
        /// The first load, with nothing kept on the device yet, or a load tried again after one failed, with no row
        /// to show.
        case loading
        /// NOTHING YET "No recent actions".
        case empty
        /// COULDN'T LOAD with the reason and Try again: the load failed and there is no row to show.
        case failed(message: String)
        case rows([RecentAction])
    }

    var listState: ListState {
        Self.listState(visibleRows: visibleRows, hasList: hasList, isLoading: isLoading, errorMessage: errorMessage)
    }

    /// Rows show whenever there are any, a kept copy after a failed load too (offline). With none: COULDN'T LOAD after
    /// a failed load, and the spinner while it is tried again (Try again, pull to refresh, or Updates showing), so the
    /// section never says NOTHING YET before a read has worked; NOTHING YET once a list has loaded; and loading before
    /// the first list.
    static func listState(visibleRows: [RecentAction], hasList: Bool, isLoading: Bool, errorMessage: String?) -> ListState {
        if !visibleRows.isEmpty { return .rows(visibleRows) }
        if let errorMessage { return isLoading ? .loading : .failed(message: errorMessage) }
        return hasList ? .empty : .loading
    }

    // MARK: - Loading

    /// Reads the list from the server: at launch, on pull to refresh and on Try again. A load already out is joined.
    func refresh() async {
        if let running = inFlight {
            await running.value
            return
        }
        let running = Task { [weak self] in
            guard let self else { return }
            await self.load()
        }
        inFlight = running
        await running.value
        if inFlight == running { inFlight = nil }
    }

    /// Reads the list when it is older than `maxAge` (`updatesRefreshAge` when Updates shows, `returnRefreshAge` on a
    /// return to the app), or has never loaded.
    func refreshIfOlder(than maxAge: TimeInterval) async {
        if let lastLoadedAt {
            let age = now().timeIntervalSince(lastLoadedAt)
            if age >= 0, age < maxAge { return }
        }
        await refresh()
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await service.fetchRecentActions()
            // The account signed out while the read was out: its list must not come back after sign-out cleared it.
            guard isAccountStillHere else {
                logger.notice("A Recent actions read answered after sign-out; nothing is kept")
                return
            }
            rows = fetched
            hasList = true
            errorMessage = nil
            lastLoadedAt = now()
            persistList()
        } catch {
            if APIErrorResponse.isCancellation(error) { return }
            guard isAccountStillHere else { return }
            errorMessage = UserFacingLoadError.message(for: error, loading: "recent actions")
            let status = APIErrorDebug.httpStatusCode(from: error).map(String.init) ?? "none"
            let offline = UserFacingLoadError.isConnectivityProblem(error)
            logger.error("Recent actions read failed: status=\(status, privacy: .public) offline=\(offline, privacy: .public)")
        }
    }

    // MARK: - Clear and seen

    /// Clears `rowIDs` on this device as one action with Undo (`SkipUndoMessage.cleared(numbers:)` for a row,
    /// `.clearedActions(count:)` for Clear all). It writes no vote and no preference, so every watch stays (UX-47).
    /// Returns the ids it cleared: none, and no Undo, when all were cleared already.
    @discardableResult
    func clear(_ rowIDs: [String], message: SkipUndoMessage, undoCenter: UndoCenter? = nil) -> [String] {
        let center = undoCenter ?? .shared
        // End the previous action's Undo before this one changes anything.
        center.commitPending()
        let (list, added) = Self.remembering(rowIDs, in: clearedRowIDs, limit: Self.rememberedRowLimit)
        guard !added.isEmpty else { return [] }
        clearedRowIDs = list
        persistIDs(list, key: Self.clearedStorageName(scope: scope))
        center.register(UndoAction(message: message.text, accessibilityMessage: message.accessibilityText) { [weak self] in
            self?.restoreCleared(added)
        })
        return added
    }

    /// Undo: shows `rowIDs` again.
    func restoreCleared(_ rowIDs: [String]) {
        let restored = Set(rowIDs)
        guard clearedRowIDs.contains(where: restored.contains) else { return }
        clearedRowIDs.removeAll { restored.contains($0) }
        persistIDs(clearedRowIDs, key: Self.clearedStorageName(scope: scope))
    }

    /// Remembers every row of the list as seen: Updates calls it when it shows, and when a new list arrives while it
    /// shows.
    func markAllSeen() {
        let (list, added) = Self.remembering(rows.map(\.id), in: seenRowIDs, limit: Self.rememberedRowLimit)
        guard !added.isEmpty else { return }
        seenRowIDs = list
        persistIDs(list, key: Self.seenStorageName(scope: scope))
    }

    /// `ids` remembered in `list`: each once, the given ones last (most recent), the oldest dropped past `limit`.
    /// `added` are the ids that were not in `list` before, in the order given.
    nonisolated static func remembering(_ ids: [String], in list: [String], limit: Int) -> (list: [String], added: [String]) {
        var unique = Set<String>()
        let incoming = ids.filter { unique.insert($0).inserted }
        let held = Set(list)
        let added = incoming.filter { !held.contains($0) }
        var merged = list.filter { !unique.contains($0) } + incoming
        if merged.count > limit { merged.removeFirst(merged.count - limit) }
        return (merged, added)
    }

    // MARK: - The row's vote and watch

    /// The vote and watch an Updates row shows: this device's first, then the server's.
    struct Shown: Equatable {
        let vote: VoteType?
        let isWatched: Bool
    }

    /// For `row`: the vote the reader holds on its bill on this device, found by companion group with a vote not saved
    /// yet included (`BillsStore.heldVote(forBillGUID:)`), else the server's; and Watching from the profile's watches
    /// and the loaded bills of any member (`localWatch`), else the server's while the account's follows are not known
    /// (`followsAreKnown`: the profile has loaded from the server without an error).
    static func shown(_ row: RecentAction, billsStore: BillsStore, watchedGUIDs: [String], followsAreKnown: Bool) -> Shown {
        Shown(
            vote: row.shownVote(localVote: billsStore.heldVote(forBillGUID: row.billGuid)),
            isWatched: row.isWatched(
                localWatch: localWatch(onGUID: row.billGuid, billsStore: billsStore, watchedGUIDs: watchedGUIDs),
                localWatchIsKnown: followsAreKnown
            )
        )
    }

    /// Whether this device holds a watch on the bill `guid` names or on any member of its companion group: in the
    /// profile's watches (by plain guid) or on a loaded bill.
    static func localWatch(onGUID guid: String, billsStore: BillsStore, watchedGUIDs: [String]) -> Bool {
        let cleaned = guid.trimmingCharacters(in: .whitespacesAndNewlines)
        let members = billsStore.companionGroupIndex.group(forGUID: cleaned)?.memberGuids ?? [cleaned]
        let plainMembers = Set(members.map { CompanionGroupIndex.plainGuid($0) ?? $0 })
        let watchedInProfile = watchedGUIDs.contains { watched in
            let trimmed = watched.trimmingCharacters(in: .whitespacesAndNewlines)
            return plainMembers.contains(CompanionGroupIndex.plainGuid(trimmed) ?? trimmed)
        }
        if watchedInProfile { return true }
        return plainMembers.contains { billsStore.loadedBills(ofPlainGuid: $0).contains(where: \.userWatched) }
    }

    // MARK: - On the device

    private struct SavedList: Codable {
        let rows: [RecentAction]
        let loadedAt: Date
    }

    /// False once this store's account was signed out or deleted (`clearCache`, `clearAllCaches`) after the store was
    /// made: it then writes nothing more on the device for it.
    private var isAccountStillHere: Bool {
        Self.clearCounts[scope, default: 0] == clearCountAtInit && Self.clearAllCount == clearAllCountAtInit
    }

    private func persistList() {
        guard isAccountStillHere, let loadedAt = lastLoadedAt else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(SavedList(rows: rows, loadedAt: loadedAt)) else { return }
        defaults.set(data, forKey: Self.listStorageName(scope: scope))
    }

    private func persistIDs(_ ids: [String], key: String) {
        guard isAccountStillHere else { return }
        defaults.set(ids, forKey: key)
    }

    private static func loadList(scope: String, defaults: UserDefaults) -> SavedList? {
        guard let data = defaults.data(forKey: listStorageName(scope: scope)) else { return nil }
        return try? JSONDecoder.usingDefaultKeys(dates: .iso8601).decode(SavedList.self, from: data)
    }

    private static func loadIDs(_ key: String, defaults: UserDefaults) -> [String] {
        Array((defaults.stringArray(forKey: key) ?? []).suffix(rememberedRowLimit))
    }

    private static let storagePrefix = "BillBoard.recentActions.v1."

    private static func listStorageName(scope: String) -> String { "\(storagePrefix)list.\(scope)" }
    private static func clearedStorageName(scope: String) -> String { "\(storagePrefix)cleared.\(scope)" }
    private static func seenStorageName(scope: String) -> String { "\(storagePrefix)seen.\(scope)" }

    /// Removes an account's kept list and its cleared and seen rows, at sign-out and account deletion
    /// (`UserLocalDataPurge`). A store made before this writes nothing more for the account.
    static func clearCache(scope: String?, defaults: UserDefaults = .standard) {
        guard let scope = scope.trimmedNonEmpty else { return }
        clearCounts[scope, default: 0] += 1
        defaults.removeObject(forKey: listStorageName(scope: scope))
        defaults.removeObject(forKey: clearedStorageName(scope: scope))
        defaults.removeObject(forKey: seenStorageName(scope: scope))
    }

    /// `clearCache` for every account, at a sign-out that does not know the account (`UserLocalDataPurge`). No store
    /// made before this writes anything more.
    static func clearAllCaches(defaults: UserDefaults = .standard) {
        clearAllCount += 1
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(storagePrefix) {
            defaults.removeObject(forKey: key)
        }
    }
}
