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
/// - Rows Updates has shown are remembered as seen (`markAllSeen`), for the Updates badge (`unseenRowCount`). With no
///   seen rows saved for the account, the first list that loads counts as seen (`seeFirstList`), so the badge starts
///   at 0 and counts only rows that arrive in later lists.
/// - Both remembered sets keep the latest 300 ids (`rememberedRowLimit`).
/// - A bill push that reaches the app while it runs has the list read again once its burst is over
///   (`refreshAfterBillPush`).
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
    /// The rows Updates has shown, and the first list's (`seeFirstList`), oldest first.
    @Published private(set) var seenRowIDs: [String] = []
    /// When the last load that worked ended (the kept copy's time after a relaunch).
    private(set) var lastLoadedAt: Date?
    /// The account's seen rows are saved on this device, possibly none: false until the first list has loaded for the
    /// account (the first 1.3 launch after an update, a new device, and after a sign-in, since sign-out removes them).
    private var seenRowsAreSaved = false

    /// Updates shows: the list is read again when it is older than this.
    static let updatesRefreshAge: TimeInterval = 2 * 60
    /// A return to the app: the list is read again when it is older than this.
    static let returnRefreshAge: TimeInterval = 15 * 60
    /// How many cleared, and how many seen, row ids are kept.
    nonisolated static let rememberedRowLimit = 300

    /// After a bill push, the list waits this long for more pushes before it is read (`refreshAfterBillPush`).
    static let pushQuietPeriod: Duration = .seconds(2)
    /// Pushes that keep coming hold the read back no longer than this.
    static let pushLongestWait: Duration = .seconds(10)

    private let scope: String
    private let storage: PrivateCacheStore
    private let service: any RecentActionsServicing
    private let now: () -> Date
    /// Waits for a time to pass (`Task.sleep`; tests set it).
    private let pause: @Sendable (Duration) async throws -> Void
    /// The read out now; it clears itself when it ends.
    private var inFlight: Task<Void, Never>?
    /// The bill pushes received, and how many of them had arrived when the latest read started: a read that starts
    /// after a push answers for it.
    private var pushesReceived = 0
    private var pushesBeforeLatestRead = 0
    /// Waits out a burst of pushes, then reads (`readForPushes`); nil when no push waits.
    private var pushReads: Task<Void, Never>?
    private var pushReadsNumber = 0
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BillBoard", category: "recentActions")

    /// How many times each account's copy was cleared in this run of the app (`clearCache`: sign-out and account
    /// deletion), how many times every account's was (`clearAllCaches`), and both counts when this store was made.
    private static var clearCounts: [String: Int] = [:]
    private static var clearAllCount = 0
    private let clearCountAtInit: Int
    private let clearAllCountAtInit: Int

    /// - Parameters:
    ///   - now: the clock, which tests set.
    ///   - pause: waits for a time to pass, which tests set.
    init(
        scope: String,
        defaults: UserDefaults = .standard,
        service: any RecentActionsServicing = RecentActionsService.Live(),
        now: @escaping () -> Date = { Date() },
        pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.scope = scope
        let storage = PrivateCacheStore(defaults: defaults)
        self.storage = storage
        self.service = service
        self.now = now
        self.pause = pause
        self.clearCountAtInit = Self.clearCounts[scope, default: 0]
        self.clearAllCountAtInit = Self.clearAllCount
        if let saved = Self.loadList(scope: scope, storage: storage) {
            rows = saved.rows
            hasList = true
            lastLoadedAt = saved.loadedAt
        }
        clearedRowIDs = Self.loadIDs(Self.clearedStorageName(scope: scope), storage: storage)
        let savedSeen = storage.stringArray(forKey: Self.seenStorageName(scope: scope))
        seenRowIDs = Array((savedSeen ?? []).suffix(Self.rememberedRowLimit))
        seenRowsAreSaved = savedSeen != nil
        if !seenRowsAreSaved, hasList {
            // A kept list with no seen rows saved: see `seeFirstList`.
            seeFirstList(rows)
        }
    }

    // MARK: - What Updates shows

    /// The rows not cleared on this device, in the server's order.
    var visibleRows: [RecentAction] {
        let cleared = Set(clearedRowIDs)
        return rows.filter { !cleared.contains($0.id) }
    }

    /// The rows not cleared and not yet seen on Updates, for the Updates badge (UX-35, approved 2026-11-23): Updates
    /// marks every row seen when it shows (`markAllSeen`), and a cleared row never counts.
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
        await startRead().value
    }

    /// Starts a read, which answers for every bill push received so far and clears `inFlight` when it ends.
    private func startRead() -> Task<Void, Never> {
        pushesBeforeLatestRead = pushesReceived
        let running = Task { [weak self] in
            guard let self else { return }
            await self.load()
            self.inFlight = nil
        }
        inFlight = running
        return running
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
            // Before the list is kept, so a list is never saved without the seen rows it set.
            if !seenRowsAreSaved { seeFirstList(fetched) }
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

    // MARK: - Bill pushes

    /// A bill push reached the app while it runs (`billboardBillDidChange`, `billboardBillAlertDidChange`; UX-35): the
    /// list is read again, once for a burst.
    /// - The read waits until no push has come for `pushQuietPeriod`, and no longer than `pushLongestWait`.
    /// - A read that starts after the last push answers for it, so none more is made. A read already out when a push
    ///   came may have missed it: the list is read again after it.
    /// - It keeps Updates' 2-minute rule (`updatesRefreshAge`): a list read less than 2 minutes ago is read again when
    ///   it turns 2 minutes old, and a read made during that wait starts the 2 minutes again. A push is never dropped.
    /// - `cancelPushReads` stops the wait under way (the tabs went); a later push schedules a new read. Nothing is read
    ///   for an account that has signed out (`clearCache`).
    func refreshAfterBillPush() {
        guard isAccountStillHere else { return }
        pushesReceived += 1
        guard pushReads == nil else { return }
        pushReadsNumber += 1
        let number = pushReadsNumber
        pushReads = Task { [weak self] in
            await self?.readForPushes(number: number)
        }
    }

    /// Stops the wait under way to read for bill pushes: the tabs went, at sign-out. A push after this schedules a new
    /// read, unless the account has signed out.
    func cancelPushReads() {
        pushReads?.cancel()
        pushReads = nil
    }

    /// True while a push has come since the latest read started.
    private var pushWaitsForARead: Bool {
        pushesBeforeLatestRead < pushesReceived
    }

    /// Reads until a read has started after the last push. A push that comes while this runs is read by it; once it
    /// returns, the task numbered `number` is done and the next push starts another.
    private func readForPushes(number: Int) async {
        defer {
            if pushReadsNumber == number { pushReads = nil }
        }
        while pushWaitsForARead {
            guard await waitForPushesToStop(), pushWaitsForARead else { return }
            guard await waitForUpdatesRefreshAge(), pushWaitsForARead else { return }
            guard isAccountStillHere, !Task.isCancelled else { return }
            if let running = inFlight {
                // It started before the last push, and may not have its news: it ends first, then the list is read.
                await running.value
                continue
            }
            await startRead().value
        }
    }

    /// Waits until no push has come for `pushQuietPeriod`, or `pushLongestWait` has passed. False when cancelled.
    private func waitForPushesToStop() async -> Bool {
        var waited: Duration = .zero
        while true {
            let received = pushesReceived
            do {
                try await pause(Self.pushQuietPeriod)
            } catch {
                return false
            }
            guard !Task.isCancelled else { return false }
            waited += Self.pushQuietPeriod
            if pushesReceived == received || waited >= Self.pushLongestWait { return true }
        }
    }

    /// Waits until the list is `updatesRefreshAge` old, as `refreshIfOlder` asks when Updates shows. The age is worked
    /// out again after each pause, so a read that ended during it (pull to refresh, Updates showing) starts the wait
    /// again. False when cancelled.
    private func waitForUpdatesRefreshAge() async -> Bool {
        while let lastLoadedAt {
            let age = now().timeIntervalSince(lastLoadedAt)
            guard age >= 0, age < Self.updatesRefreshAge else { break }
            do {
                try await pause(.seconds(Self.updatesRefreshAge - age))
            } catch {
                return false
            }
            guard !Task.isCancelled else { return false }
        }
        return !Task.isCancelled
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
        saveSeen(list)
    }

    /// The first list that loads for an account with no seen rows saved counts as seen, so the Updates badge starts at
    /// 0 and counts only rows that arrive in later lists (UX-35, decided by the maintainers 2026-12-04). That is the
    /// first 1.3 launch after an update, a new device, and a sign-in (sign-out's `clearCache` removes the seen rows).
    /// - A read seeds when it works (at launch, when Updates shows, on pull to refresh, or after a bill push); a failed
    ///   read seeds nothing and the next one that works does. A read for an account that signed out writes nothing.
    /// - The seen rows are saved even when that list is empty, so the rows of the next list count.
    /// - `load` saves them before the list, so a list is not saved without them. A list kept on the device with no seen
    ///   rows saved comes from a build before this rule, or from a launch that saved the list and lost the seen rows.
    ///   It counts as the first list (`init`): it loaded on this device for the account and the reader could have seen
    ///   it (Updates shows it offline; an empty one shows NOTHING YET and saves no seen row). Its rows count as seen,
    ///   so the badge never counts that backlog, and rows that arrive in the next read count, so none that came after
    ///   it is hidden. Seeding from the next read instead would hide every row that arrived since the kept list.
    private func seeFirstList(_ list: [RecentAction]) {
        let (ids, _) = Self.remembering(list.map(\.id), in: seenRowIDs, limit: Self.rememberedRowLimit)
        saveSeen(ids)
    }

    private func saveSeen(_ ids: [String]) {
        seenRowIDs = ids
        persistIDs(ids, key: Self.seenStorageName(scope: scope))
        seenRowsAreSaved = true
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
        storage.set(data, forKey: Self.listStorageName(scope: scope))
    }

    private func persistIDs(_ ids: [String], key: String) {
        guard isAccountStillHere else { return }
        storage.set(ids, forKey: key)
    }

    private static func loadList(scope: String, storage: PrivateCacheStore) -> SavedList? {
        guard let data = storage.data(forKey: listStorageName(scope: scope)) else { return nil }
        return try? JSONDecoder.usingDefaultKeys(dates: .iso8601).decode(SavedList.self, from: data)
    }

    private static func loadIDs(_ key: String, storage: PrivateCacheStore) -> [String] {
        Array((storage.stringArray(forKey: key) ?? []).suffix(rememberedRowLimit))
    }

    private static let storagePrefix = "BillBoard.recentActions.v1."

    /// Where an account's kept list, cleared rows and seen rows are stored in `PrivateCacheStore` (tests read the list's and
    /// the seen rows').
    static func listStorageName(scope: String) -> String { "\(storagePrefix)list.\(scope)" }
    private static func clearedStorageName(scope: String) -> String { "\(storagePrefix)cleared.\(scope)" }
    static func seenStorageName(scope: String) -> String { "\(storagePrefix)seen.\(scope)" }

    /// Removes an account's kept list and its cleared and seen rows, at sign-out and account deletion
    /// (`UserLocalDataPurge`). A store made before this writes nothing more for the account.
    static func clearCache(scope: String?, defaults: UserDefaults = .standard) {
        guard let scope = scope.trimmedNonEmpty else { return }
        clearCounts[scope, default: 0] += 1
        let storage = PrivateCacheStore(defaults: defaults)
        storage.removeObject(forKey: listStorageName(scope: scope))
        storage.removeObject(forKey: clearedStorageName(scope: scope))
        storage.removeObject(forKey: seenStorageName(scope: scope))
    }

    /// `clearCache` for every account, at a sign-out that does not know the account (`UserLocalDataPurge`). No store
    /// made before this writes anything more.
    static func clearAllCaches(defaults: UserDefaults = .standard) {
        clearAllCount += 1
        let storage = PrivateCacheStore(defaults: defaults)
        storage.keys(withPrefix: storagePrefix).forEach(storage.removeObject(forKey:))
    }
}
