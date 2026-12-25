import Combine
import Foundation

/// Bills for the signed-in user: the bills manifest, the bills built from it, and the user's
/// votes and watches on them.
///
/// The store is split by concern across files:
/// - `BillsStore.swift`: state, loading, and scheduling the `activeManifestBills` recalculation.
/// - `BillsStore+Manifest.swift`: manifest normalization, deduplication and placeholder bills.
/// - `BillsStore+ActiveManifest.swift`: resolving the history window into `activeManifestBills`.
/// - `BillsStore+SearchableBills.swift`: the bills Search looks through, by position.
/// - `BillsStore+PassedBills.swift`: the passed bills among every bill, for Search's Passed list.
/// - `BillsStore+Hydration.swift`: processed-bill hydration and merging bills with local state.
/// - `BillsStore+Cache.swift`: the per-user disk cache, and preparing it for the restore.
/// - `BillsStore+Voting.swift`: votes, watches and revotes.
///
/// Extensions in other files cannot see `private` members, so the members they share are
/// internal. Only the store and its extensions write its state.
@MainActor
final class BillsStore: ObservableObject {
    /// Written by the extensions too, so the setter is not `private`.
    @Published var bills: [Bill] {
        didSet {
            billsRevision &+= 1
            refreshBillLookups()
            requestActiveManifestBillsRecalculation()
        }
    }
    @Published private(set) var manifestItems: [BillsManifestItem] {
        didSet {
            manifestRevision &+= 1
            if let preparedEntries = preparedManifestEntriesOverride {
                manifestEntries = preparedEntries
                preparedManifestEntriesOverride = nil
            } else {
                refreshManifestEntries()
            }
            requestActiveManifestBillsRecalculation()
        }
    }
    @Published private(set) var activeManifestBills: [Bill]
    /// The companion groups (APPF-23) of the manifest: identical House and Senate bills shown as one.
    /// Empty when the server lists none (or predates them), which gives today's one card per bill.
    @Published private(set) var companionGroupIndex: CompanionGroupIndex = .empty {
        didSet {
            guard companionGroupIndex != oldValue else { return }
            companionMemberBillsCache = nil
            requestActiveManifestBillsRecalculation()
        }
    }
    /// The loaded bills of each group member (`loadedBills(ofMember:)`), for one `billsRevision`.
    private var companionMemberBillsCache: (revision: Int, byMember: [String: [Bill]])?
    /// The loaded bills by plain guid, in `bills` order (`loadedBills(ofPlainGuid:)`), for one `billsRevision`.
    private var billsByPlainGuidCache: (revision: Int, byPlainGuid: [String: [Bill]])?
    /// The manifest rows' introduction days by plain guid (`introducedDate(forGUID:)`), for one `manifestRevision`.
    private var introducedDateByPlainGuidCache: (revision: Int, byPlainGuid: [String: String])?
    /// The manifest rows' passages by plain guid (`oneChamberPassage(forGUID:)`), for one `manifestRevision`: only
    /// rows with a passage day, each with the one chamber that passed the bill, or nil when both did.
    private var passageByPlainGuidCache: (revision: Int, byPlainGuid: [String: PassedChamber?])?
    /// Each manifest row's position in `manifestEntries` by plain guid (`manifestRowBill(ofMember:)`), for one
    /// `manifestRevision`.
    private var manifestPositionByPlainGuidCache: (revision: Int, byPlainGuid: [String: Int])?
    /// Where each loaded bill's manifest row is (`manifestRowPositions()`), for one `manifestRevision`.
    private var manifestRowPositionsCache: (revision: Int, positions: ManifestRowPositions)?
    /// Whether the manifest has stages (`hasBillStages`), for one `manifestRevision`.
    private var hasBillStagesCache: (revision: Int, value: Bool)?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var hasLoadedOnce: Bool = false
    @Published private(set) var hasFullManifestCoverage: Bool
    /// User-facing error for the most recent failed operation.
    /// Views can bind with `BBErrorBanner(message: $billsStore.errorMessage)`.
    @Published var errorMessage: String?
    /// `errorMessage` after a failed `load()`.
    static let loadFailedBanner = "Could not load bills right now. Pull to refresh and try again."
    /// Set when the most recent `load()` failed; cleared when a load starts or succeeds.
    /// Screens use it to show a load-failure state instead of an empty one.
    @Published private(set) var loadErrorMessage: String?

    /// Bill IDs that should be treated as requiring a revote (e.g., due to a meaningful update push).
    var requiresRevoteIDs: Set<UUID> = []

    /// The latest vote recorded per guid whose write has not ended (APPF-27): only its result may roll
    /// the bill's vote back, so an earlier vote's refusal never undoes a newer vote.
    var latestVoteWrites: [String: UUID] = [:]

    /// Optional reference to the vote store so `vote()` can be the single entry point
    /// for recording votes, keeping both stores in sync automatically.
    private(set) weak var voteStore: BillVoteStore?

    /// Optional reference to the user store for syncing watch state to backend.
    private(set) weak var userStore: UserStore?

    /// Connect to a BillVoteStore so votes are automatically synced.
    /// Call this once after both stores are created (e.g., in TabsBar).
    /// A vote not saved yet that the server confirms another way gets its Bill row here (UX-49b).
    func connect(voteStore: BillVoteStore) {
        self.voteStore = voteStore
        voteStore.onUnsavedVoteConfirmed = { [weak self] guid, _ in self?.unsavedVoteConfirmed(guid: guid) }
        voteStore.onUnsavedVoteReplaced = { [weak self] guid, vote in self?.unsavedVoteReplaced(guid: guid, by: vote) }
    }

    /// Connect to UserStore so watch state syncs to backend preferences.
    func connect(userStore: UserStore) {
        self.userStore = userStore
    }

    enum LoadMode {
        /// Load only the bills manifest and create placeholder bills (fast, title-only use cases).
        /// Bill details are hydrated on demand via `ensureHydrated(billID:)`.
        case manifestOnly
    }

    nonisolated struct ManifestEntry: Sendable {
        let item: BillsManifestItem
        let updatedAtDate: Date?
        let placeholderBill: Bill
    }

    let cacheScope: String?
    let service: any BillsServicing
    let preferencesService: any PreferencesServicing
    private static let activeManifestRecalculationDebounceNanoseconds: UInt64 = 100_000_000
    /// The one restore of the cached manifest and bills. Every load awaits it, so a restore that
    /// finishes after a load cannot replace the load's newer manifest and bills with the cache.
    private var cacheRestoreTask: Task<Void, Never>?
    /// The one-time full load after the update while it runs (UX-51); true when it got the full manifest. It
    /// holds no `isLoading`, and every `load` cancels it and waits for it to end before its own
    /// (`yieldVetoedFlagFullLoad`).
    private var vetoedFlagFullLoadTask: Task<Bool, Never>?
    /// The one-time full load is tried at most once per store, so once per launch and user.
    private var hasTriedVetoedFlagFullLoad = false
    private var manifestEntries: [ManifestEntry] = []
    private var preparedManifestEntriesOverride: [ManifestEntry]?
    private var billsByGuid: [String: Bill]
    private var billsByID: [UUID: Bill]
    /// Bumped on every change to `bills`, so work done off the main actor can tell whether the bills
    /// it started from are still current.
    private var billsRevision = 0
    /// Bumped on every change to `manifestItems` (Search's index follows it, UX-39).
    private var manifestRevision = 0
    private let activeManifestBillsRecalculator = DebouncedRecalculator(
        debounceNanoseconds: BillsStore.activeManifestRecalculationDebounceNanoseconds,
        priority: .userInitiated
    )
    private var activeManifestBillsRecalculationSuppressionCount: Int = 0
    private var needsDeferredActiveManifestBillsRecalculation = false
    private var activeManifestHistoryWindow: BillboardHistoryWindow = .current {
        didSet {
            scheduleActiveManifestBillsRecalculation()
        }
    }

    init(
        bills: [Bill]? = nil,
        cacheScope: String? = nil,
        service: any BillsServicing = BillsService.Live(),
        preferencesService: any PreferencesServicing = PreferencesService.Live()
    ) {
        let normalizedScope = Self.normalizedScope(cacheScope)
        let initialBills: [Bill]
        if let bills {
            initialBills = Self.normalizeAbstainVotes(in: Self.deduplicate(bills))
        } else {
            initialBills = []
        }

        self.cacheScope = normalizedScope
        self.service = service
        self.preferencesService = preferencesService
        self.hasFullManifestCoverage = service.cachedBillsManifestIsFull()
        self.manifestItems = []
        self.bills = initialBills
        self.activeManifestBills = []
        self.billsByGuid = Self.makeBillLookupByGuid(from: initialBills)
        self.billsByID = Self.makeBillLookupByID(from: initialBills)
    }

    private func refreshManifestEntries() {
        manifestEntries = Self.preparedManifestEntries(from: manifestItems)
    }

    private func refreshBillLookups() {
        billsByGuid = Self.makeBillLookupByGuid(from: bills)
        billsByID = Self.makeBillLookupByID(from: bills)
    }

    private func replaceManifestItemsIfNeeded(
        _ manifest: [BillsManifestItem],
        preparedEntries: [ManifestEntry]? = nil
    ) -> Bool {
        guard !Self.manifestsAreEquivalent(manifest, manifestItems) else { return false }
        preparedManifestEntriesOverride = preparedEntries
        manifestItems = manifest
        return true
    }

    private func requestActiveManifestBillsRecalculation() {
        if activeManifestBillsRecalculationSuppressionCount > 0 {
            needsDeferredActiveManifestBillsRecalculation = true
            return
        }
        scheduleActiveManifestBillsRecalculation()
    }

    func performActiveManifestBillsBatchUpdate(_ updates: () -> Void) {
        activeManifestBillsRecalculationSuppressionCount += 1
        updates()
        activeManifestBillsRecalculationSuppressionCount -= 1

        guard activeManifestBillsRecalculationSuppressionCount == 0 else { return }
        guard needsDeferredActiveManifestBillsRecalculation else { return }

        needsDeferredActiveManifestBillsRecalculation = false
        scheduleActiveManifestBillsRecalculation()
    }

    private func scheduleActiveManifestBillsRecalculation() {
        activeManifestBillsRecalculator.schedule(
            snapshot: { self.activeManifestBillsInput() },
            compute: { Self.resolveActiveManifestBills($0) },
            apply: { resolvedBills in
                self.activeManifestBills = resolvedBills
            }
        )
    }

    /// Resolves `activeManifestBills` for the current window now, off the main actor, and returns once they
    /// are applied; the pending debounced recalculation is superseded. A load whose manifest did not change
    /// calls it, so the bills it leaves are its window's when it returns: `widenHistoryWindow` reads them next.
    private func recalculateActiveManifestBillsNow() async {
        await activeManifestBillsRecalculator.runNow(
            snapshot: { self.activeManifestBillsInput() },
            compute: { Self.resolveActiveManifestBills($0) },
            apply: { resolvedBills in
                self.activeManifestBills = resolvedBills
            }
        )
    }

    /// What `activeManifestBills` is resolved from, read on the main actor.
    nonisolated struct ActiveManifestBillsInput: Sendable {
        let manifestEntries: [ManifestEntry]
        let billsByGuid: [String: Bill]
        let billsByID: [UUID: Bill]
        let historyWindow: BillboardHistoryWindow
        let companions: CompanionGroupIndex
    }

    private func activeManifestBillsInput() -> ActiveManifestBillsInput {
        ActiveManifestBillsInput(
            manifestEntries: manifestEntries,
            billsByGuid: billsByGuid,
            billsByID: billsByID,
            historyWindow: activeManifestHistoryWindow,
            companions: companionGroupIndex
        )
    }

    nonisolated private static func resolveActiveManifestBills(_ input: ActiveManifestBillsInput) -> [Bill] {
        #if DEBUG
        let startedAt = CFAbsoluteTimeGetCurrent()
        #endif

        let visibleManifestEntries = Self.visibleManifestEntries(
            from: input.manifestEntries,
            historyWindow: input.historyWindow,
            companions: input.companions
        )

        let resolvedBills = Self.resolveManifestBills(
            manifestEntries: visibleManifestEntries,
            billsByGuid: input.billsByGuid,
            billsByID: input.billsByID
        )

        #if DEBUG
        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1_000)
        if elapsedMs >= 40 {
            HomePerfTimeline.mark(
                "active_manifest_bills_recalculated",
                detail: "visible=\(resolvedBills.count) manifest=\(input.manifestEntries.count) bills=\(input.billsByID.count) elapsedMs=\(elapsedMs)"
            )
        }
        #endif

        return resolvedBills
    }

    /// Default time window for fetching updated bills. Controlled by the user's Home history setting.
    private static func updatedAfterInterval(for historyWindow: BillboardHistoryWindow?) -> TimeInterval {
        (historyWindow ?? BillboardHistoryWindow.current).timeInterval
    }

    /// Tracks the oldest date we've fetched bills from. Used for "load more" functionality.
    @Published private(set) var oldestFetchedDate: Date?

    /// Whether more older bills can potentially be loaded.
    @Published private(set) var canLoadMore: Bool = true

    /// - Parameter historyWindow: the Bills tab's window to keep (Search passes the session's); nil uses the
    ///   saved setting, as topic pages do.
    func ensureFullManifestLoaded(mode: LoadMode = .manifestOnly, historyWindow: BillboardHistoryWindow? = nil) async {
        // The restore checks the cached copy itself, so a full copy that is gone or unreadable does not
        // count as coverage.
        await restoreCachedStateIfNeeded()
        guard !hasFullManifestCoverage else { return }
        await load(mode: mode, loadFullManifest: true, historyWindow: historyWindow)
    }

    /// Which `searchableBills()` the store holds: it changes with every change to `bills` or the manifest, so
    /// Search can keep its index until then.
    struct SearchVersion: Equatable {
        let bills: Int
        let manifest: Int
    }

    var searchVersion: SearchVersion { SearchVersion(bills: billsRevision, manifest: manifestRevision) }

    /// Every bill Search can find (UX-39): each manifest row, which is every bill once the full manifest is
    /// loaded, as the loaded bill when the store holds it (with the user's state) and else as the row's
    /// placeholder, in manifest order; then the loaded bills the manifest lacks. `bills` alone holds only the
    /// Bills tab's window, so a bill that didn't change lately was never found.
    ///
    /// Search reads the same bills through `searchableBillsByPosition()`, which doesn't make all of them after each vote.
    /// This is the plain version: the tests compare Search's results and its Passed list with it.
    func searchableBills() -> [Bill] {
        let fromManifest = Self.resolveManifestBills(
            manifestEntries: manifestEntries,
            billsByGuid: billsByGuid,
            billsByID: billsByID
        )
        var seen = Set(fromManifest.map(\.id))
        var all = fromManifest
        for bill in bills where seen.insert(bill.id).inserted {
            all.append(bill)
        }
        return all
    }

    /// `searchableBills()` by position, for Search's index: only the loaded bills are read here, and a bill is made when
    /// it is asked for.
    func searchableBillsByPosition() -> SearchableBills {
        let rowPositions = manifestRowPositions()
        var seen = Set<UUID>()
        return SearchableBills(
            rows: manifestEntries,
            copies: Self.loadedCopies(in: manifestEntries, rowPositions: rowPositions, billsByGuid: billsByGuid, billsByID: billsByID),
            withoutRow: bills.filter { rowPositions.byBillID[$0.id] == nil && seen.insert($0.id).inserted }
        )
    }

    /// Where the manifest's rows are, found once per `manifestRevision`: Search and its Passed list ask after every vote.
    private func manifestRowPositions() -> ManifestRowPositions {
        if let cache = manifestRowPositionsCache, cache.revision == manifestRevision { return cache.positions }
        let positions = ManifestRowPositions(manifestEntries)
        manifestRowPositionsCache = (manifestRevision, positions)
        return positions
    }

    /// The manifest's passed rows, for Search's Passed list. They change only with `searchVersion.manifest`; the store's
    /// own copies of some of them, which stand in their place, are in `loadedPassedBills(followedBy:)`.
    func passedManifestRows() -> [PassedBill] {
        Self.passedManifestRows(in: manifestEntries)
    }

    /// The passed bills of `searchableBills()` that the store holds and `profile` follows. A vote changes only these, so
    /// this goes through `bills`, not through every row.
    func loadedPassedBills(followedBy profile: UserProfile) -> LoadedPassedBills {
        let rowPositions = manifestRowPositions()
        var loaded = Self.loadedPassedRows(
            in: manifestEntries,
            followedBy: profile,
            rowPositions: rowPositions,
            billsByGuid: billsByGuid,
            billsByID: billsByID
        )
        loaded.bills += Self.passedBillsWithoutRow(
            in: bills,
            followedBy: profile,
            rowPositions: rowPositions,
            rowCount: manifestEntries.count
        )
        return loaded
    }

    // MARK: - Where bills stand

    /// Whether the manifest says how far its bills got, so the app offers Where bills stand. False for a list from a
    /// server that sends no stages yet. Read on every redraw of the Bills tab and of Search, so it is found once per
    /// `manifestRevision`.
    var hasBillStages: Bool {
        if let cache = hasBillStagesCache, cache.revision == manifestRevision { return cache.value }
        let value = manifestItems.contains { BillStageLists.knows($0.facts.stage) }
        hasBillStagesCache = (manifestRevision, value)
        return value
    }

    /// The manifest's rows, every bill once the full manifest is in, for Where bills stand to sort off the main actor.
    var manifestRows: [ManifestEntry] { manifestEntries }

    /// The bills of `rows`, each as `searchableBills()` gives it: the store's own copy where it holds one.
    func bills(ofRows rows: [ManifestEntry]) -> [Bill] {
        Self.resolveManifestBills(manifestEntries: rows, billsByGuid: billsByGuid, billsByID: billsByID)
    }

    func load(
        forceRefresh: Bool = false,
        mode: LoadMode = .manifestOnly,
        loadFullManifest: Bool = false,
        historyWindow: BillboardHistoryWindow? = nil
    ) async {
        _ = await loadReportingSuccess(
            forceRefresh: forceRefresh,
            mode: mode,
            loadFullManifest: loadFullManifest,
            historyWindow: historyWindow
        )
    }

    /// `load`, saying whether the manifest for `historyWindow` (the whole manifest with `loadFullManifest`)
    /// was loaded and applied: false when the load failed (the error messages say so), was cancelled, or was
    /// skipped because a load was already running (`widenHistoryWindow` stops then).
    func loadReportingSuccess(
        forceRefresh: Bool = false,
        mode: LoadMode = .manifestOnly,
        loadFullManifest: Bool = false,
        historyWindow: BillboardHistoryWindow? = nil
    ) async -> Bool {
        activeManifestHistoryWindow = historyWindow ?? .current
        let historyWindow = activeManifestHistoryWindow
        HomePerfTimeline.mark(
            "bills_load_requested",
            detail: "forceRefresh=\(forceRefresh) mode=\(mode) fullManifest=\(loadFullManifest) historyWindow=\(historyWindow.rawValue)"
        )
        await restoreCachedStateIfNeeded()
        // The one-time full load after the update gives way to every load (UX-51).
        await yieldVetoedFlagFullLoad()
        if isLoading {
            HomePerfTimeline.mark("bills_load_skipped_already_loading")
            return false
        }

        isLoading = true
        errorMessage = nil
        loadErrorMessage = nil
        defer {
            isLoading = false
            hasLoadedOnce = true
            HomePerfTimeline.mark(
                "bills_load_completed",
                detail: "manifestItems=\(manifestItems.count) bills=\(bills.count) activeManifestBills=\(activeManifestBills.count)"
            )
        }

        do {
            try await fetchAndApplyManifest(
                forceRefresh: forceRefresh,
                loadFullManifest: loadFullManifest,
                historyWindow: historyWindow
            )
            return true
        } catch {
            // Amplify reports a cancelled request as an `APIError` wrapping `URLError.cancelled`.
            if APIErrorResponse.isCancellation(error) { return false }
            errorMessage = Self.loadFailedBanner
            loadErrorMessage = UserFacingLoadError.message(for: error, loading: "your bills")
            #if DEBUG
            print("[BillsStore] load() failed: \(APIErrorDebug.debugString(for: error))")
            #endif
            return false
        }
    }

    /// The body of `load` and of the one-time full load (UX-51): fetches the manifest (or reuses the one in
    /// memory while the cached copy is fresh), applies it, and writes the bills cache. It touches neither
    /// `isLoading` nor the error messages; a failed fetch is thrown.
    private func fetchAndApplyManifest(
        forceRefresh: Bool,
        loadFullManifest: Bool,
        historyWindow: BillboardHistoryWindow
    ) async throws {
        var manifest: [BillsManifestItem]
        // Published only once the manifest is applied (below): until then Search reads the old one, and
        // "every bill" would let it say a bill doesn't exist while the full list is still being processed.
        let fullManifestCoverage: Bool
        if !forceRefresh,
           service.cachedBillsManifestIsFresh(maxAge: ManifestCachePolicy.ttl),
           !manifestItems.isEmpty {
            let cachedManifestIsFull = service.cachedBillsManifestIsFull(maxAge: ManifestCachePolicy.ttl)
            // The manifest in memory is every bill only when the store says so: `loadMore` reaching back more
            // than 8 weeks caches the whole manifest as a full copy and keeps the store's window. The store then
            // reads that copy, so it never claims every bill for its window (Search's "in every bill").
            let cachedFullManifest = cachedManifestIsFull && !hasFullManifestCoverage
                ? await Self.readCachedManifest(from: service).flatMap { $0.isEmpty ? nil : $0 }
                : nil
            let memoryHoldsEveryBill = cachedManifestIsFull && hasFullManifestCoverage
            if let cachedFullManifest {
                manifest = cachedFullManifest
                HomePerfTimeline.mark("manifest_upgraded_to_cached_full", detail: "count=\(manifest.count)")
                oldestFetchedDate = nil
                canLoadMore = false
                fullManifestCoverage = true
            } else if loadFullManifest && !memoryHoldsEveryBill {
                HomePerfTimeline.mark("manifest_request_started", detail: "source=full_refresh")
                manifest = try await service.getBillsManifest(updatedAfter: nil)
                HomePerfTimeline.mark("manifest_response_received", detail: "source=full_refresh count=\(manifest.count)")
                oldestFetchedDate = nil
                canLoadMore = false
                fullManifestCoverage = true
            } else {
                manifest = manifestItems
                HomePerfTimeline.mark(
                    "manifest_reused_in_memory",
                    detail: "count=\(manifest.count) isFull=\(memoryHoldsEveryBill)"
                )
                if memoryHoldsEveryBill {
                    oldestFetchedDate = nil
                    canLoadMore = false
                    fullManifestCoverage = true
                } else {
                    oldestFetchedDate = oldestFetchedDate ?? Date(timeIntervalSinceNow: -Self.updatedAfterInterval(for: historyWindow))
                    canLoadMore = true
                    fullManifestCoverage = false
                }
            }
        } else if loadFullManifest {
            // Load full manifest without date filter (for pull-to-refresh or explicit "load all").
            HomePerfTimeline.mark("manifest_request_started", detail: "source=full_refresh")
            manifest = try await service.getBillsManifest(updatedAfter: nil)
            HomePerfTimeline.mark("manifest_response_received", detail: "source=full_refresh count=\(manifest.count)")
            oldestFetchedDate = nil
            canLoadMore = false
            fullManifestCoverage = true
        } else {
            // Use updatedAfter to fetch only bills updated within the selected Home history window.
            // This reduces payload size since the API now returns DDB table items directly. A window
            // wider than 8 weeks is read from the snapshot and cached as a full copy, which the branch
            // below then uses (`BillsService.ManifestWindow`).
            let updatedAfter = Date(timeIntervalSinceNow: -Self.updatedAfterInterval(for: historyWindow))
            HomePerfTimeline.mark(
                "manifest_request_started",
                detail: "source=windowed historyWindow=\(historyWindow.rawValue)"
            )
            manifest = try await service.getBillsManifest(updatedAfter: updatedAfter)
            HomePerfTimeline.mark("manifest_response_received", detail: "source=windowed count=\(manifest.count)")
            if service.cachedBillsManifestIsFull(),
               let cachedFullManifest = await Self.readCachedManifest(from: service) {
                // When a full manifest cache already exists, incremental refreshes merge into it (one
                // that leaves a gap replaces it instead, so it is no longer full: `BillsManifestCache`).
                // Use that same cache as the live source of truth so a stale cold start and the
                // next immediate cold start produce the same Home count.
                manifest = cachedFullManifest
                HomePerfTimeline.mark(
                    "manifest_upgraded_to_cached_full",
                    detail: "count=\(manifest.count)"
                )
                oldestFetchedDate = nil
                canLoadMore = false
                fullManifestCoverage = true
            } else {
                oldestFetchedDate = updatedAfter
                canLoadMore = true
                fullManifestCoverage = false
            }
        }

        if !applyManifestUpdate(await manifestUpdate(for: manifest)) {
            // Nothing changed, so nothing was applied, but the window may be new (a wider window over the manifest
            // in memory). Resolve its bills before the load returns rather than after the debounce.
            await recalculateActiveManifestBillsNow()
        }
        hasFullManifestCoverage = fullManifestCoverage
        #if DEBUG
        reportDuplicateBillIDs()
        #endif

        cacheBills(bills)
    }

    // MARK: - The one-time full load after the update (UX-51)

    /// Whether an earlier version's manifest cache (1.3's `data.v6` or `coverage.v4`, or an older one) was on the
    /// device when this launch started, so the launch follows an update. `BillBoardApp` reads it before
    /// `discardEarlierCachesInBackground` deletes that cache.
    static var earlierManifestCacheFoundAtLaunch = false

    /// The UserDefaults key of the one-time full load (UX-51), per signed-in user like the bills cache.
    var vetoedFlagFullLoadKey: String {
        ScopedStorageKey.make(base: Self.vetoedFlagFullLoadKeyBase, scope: cacheScope)
    }

    /// The base of `vetoedFlagFullLoadKey`; `clearCachedBills` removes the user's key with the bills cache.
    nonisolated static let vetoedFlagFullLoadKeyBase = "BillsStore.vetoedFlagFullLoad.v1"

    /// Whether the one-time full load can change a bill the store holds (UX-51). Every bill the manifest lists
    /// takes its row's veto flag on each apply (`applyingManifestRowFacts`), and the only bills the store keeps
    /// outside the manifest's window are voted and watched ones (`mergeIncomingBillsPreservingProtected`). So it
    /// can matter after an update (`earlierManifestCacheFound`), or when the store holds a voted or watched bill
    /// the manifest does not list: one restored from the bills cache that is outside the window. Never when the
    /// store has the full manifest.
    func vetoedFlagFullLoadCanMatter(earlierManifestCacheFound: Bool) -> Bool {
        guard !hasFullManifestCoverage else { return false }
        if earlierManifestCacheFound { return true }
        let listed = Set(manifestItems.map { $0.guid.trimmingCharacters(in: .whitespacesAndNewlines) })
        return bills.contains { bill in
            guard bill.userVoted || bill.userWatched,
                  let guid = bill.guid?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !guid.isEmpty else { return false }
            return !listed.contains(guid)
        }
    }

    /// UX-51 (project decision 2026-11-19), once per install and user after the update to 1.3: loads the full
    /// manifest, so every bill the store holds takes its row's veto flag (`applyingManifestRowFacts`). Bills held
    /// from 1.2 have no flag, and a windowed load reaches only the bills in its window: a voted or watched
    /// vetoed bill outside it would otherwise keep FAILED on its card and its page, since opening a bill held as
    /// hydrated does not fetch it again.
    ///
    /// - It runs only when it can matter (`vetoedFlagFullLoadCanMatter`); otherwise it is marked done without a
    ///   download, as on a fresh install.
    /// - It waits for a load that is running, then runs in the background: it holds no `isLoading`, so the Bills
    ///   tab's pull-to-refresh stays on and no load is skipped for it, and it never sets the error messages. Any
    ///   `load` cancels it and waits for it to end first (`yieldVetoedFlagFullLoad`).
    /// - It is marked done only once the store has the full manifest. A failure, or a load that cancelled it, is
    ///   silent, and it is tried again on a later launch: at most once per store.
    ///
    /// `TabsBar` calls it once Home's startup reconciliation is over, with the Bills tab's window.
    /// - Parameter earlierManifestCacheFound: nil for `earlierManifestCacheFoundAtLaunch` (tests pass a value).
    func loadFullManifestOnceForVetoedFlagIfNeeded(
        historyWindow: BillboardHistoryWindow?,
        earlierManifestCacheFound: Bool? = nil,
        defaults: UserDefaults = .standard
    ) async {
        let key = vetoedFlagFullLoadKey
        guard !hasTriedVetoedFlagFullLoad, !defaults.bool(forKey: key) else { return }
        hasTriedVetoedFlagFullLoad = true
        await restoreCachedStateIfNeeded()
        var waitedForLoad = false
        while isLoading, !Task.isCancelled {
            waitedForLoad = true
            for await loading in $isLoading.values where !loading { break }
        }
        guard !Task.isCancelled else { return }
        let afterUpdate = earlierManifestCacheFound ?? Self.earlierManifestCacheFoundAtLaunch
        guard vetoedFlagFullLoadCanMatter(earlierManifestCacheFound: afterUpdate) else {
            HomePerfTimeline.mark("vetoed_flag_full_load_not_needed", detail: "fullManifest=\(hasFullManifestCoverage)")
            defaults.set(true, forKey: key)
            return
        }

        // A load that ran while it waited set the window the Bills tab shows now; the window passed in was read
        // before that load, so it would put an older window back.
        let historyWindow = waitedForLoad ? activeManifestHistoryWindow : (historyWindow ?? .current)
        let task = Task { await self.loadFullManifestInBackground(historyWindow: historyWindow) }
        vetoedFlagFullLoadTask = task
        let loaded = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        vetoedFlagFullLoadTask = nil
        if loaded {
            defaults.set(true, forKey: key)
        }
    }

    /// The one-time full load's body: `load`'s fetch and apply for the full manifest, keeping the Bills tab's
    /// window, without `isLoading` or the error messages. True when the store then has the full manifest.
    private func loadFullManifestInBackground(historyWindow: BillboardHistoryWindow) async -> Bool {
        HomePerfTimeline.mark("vetoed_flag_full_load_started", detail: "historyWindow=\(historyWindow.rawValue)")
        do {
            // A load that cancelled it before it started never waits for a download, and keeps its own window:
            // the window is set only once this load goes ahead.
            try Task.checkCancellation()
            activeManifestHistoryWindow = historyWindow
            try await fetchAndApplyManifest(forceRefresh: false, loadFullManifest: true, historyWindow: historyWindow)
        } catch {
            HomePerfTimeline.mark(
                "vetoed_flag_full_load_ended",
                detail: "outcome=\(APIErrorResponse.isCancellation(error) ? "cancelled" : "failed")"
            )
            return false
        }
        HomePerfTimeline.mark("vetoed_flag_full_load_ended", detail: "outcome=loaded fullManifest=\(hasFullManifestCoverage)")
        return hasFullManifestCoverage
    }

    /// Cancels the one-time full load, if it runs, and waits for it to end. A download in progress stops at once
    /// (the fetch throws `CancellationError`); a manifest already fetched is still applied, as `load` applies
    /// one, so the store's manifest stays the one the fetch cached, and two applies never overlap.
    private func yieldVetoedFlagFullLoad() async {
        guard let task = vetoedFlagFullLoadTask else { return }
        HomePerfTimeline.mark("vetoed_flag_full_load_yielding")
        task.cancel()
        _ = await task.value
    }

    /// `manifest` normalized against the current manifest and bills, off the main actor like the cache
    /// restore: deduplicating it, building its placeholder bills and merging them with the bills covers
    /// every manifest item (tens of thousands for a full manifest).
    private func manifestUpdate(for manifest: [BillsManifestItem]) async -> (update: ManifestUpdate, billsRevision: Int) {
        let currentManifest = manifestItems
        let currentCompanionIndex = companionGroupIndex
        let existingBills = bills
        let existingBillsRevision = billsRevision
        let historyWindow = activeManifestHistoryWindow
        let service = service
        let update = await Task.detached(priority: .userInitiated) {
            // The fetch kept the cached groups current: a response's list replaced them, and one without
            // the field left them (`BillsService.getBillsManifest`).
            Self.manifestUpdate(
                for: manifest,
                companionGroups: service.cachedCompanionGroups() ?? [],
                replacing: currentManifest,
                currentCompanionIndex: currentCompanionIndex,
                existingBills: existingBills,
                historyWindow: historyWindow
            )
        }.value
        HomePerfTimeline.mark("manifest_deduplicated", detail: "count=\(update.manifest.count)")
        return (update, existingBillsRevision)
    }

    /// Publishes a manifest update. When `bills` changed while it was computed (a vote, a hydration),
    /// the placeholders are merged into the current bills instead, so that change is kept. False when the
    /// manifest and its groups had not changed, so nothing was published.
    private func applyManifestUpdate(_ computed: (update: ManifestUpdate, billsRevision: Int)) -> Bool {
        let update = computed.update
        guard let changes = update.changes else {
            HomePerfTimeline.mark("manifest_apply_skipped_no_change", detail: "count=\(update.manifest.count)")
            return false
        }

        var mergedBills = changes.mergedBills
        var resolvedActiveManifestBills = changes.resolvedActiveManifestBills
        if billsRevision != computed.billsRevision {
            mergedBills = Self.applyingManifestRowFacts(update.manifest, to: Self.mergeIncomingBillsPreservingProtected(
                changes.visibleEntries.map(\.placeholderBill),
                existing: bills,
                source: .manifestRow
            ))
            resolvedActiveManifestBills = Self.resolveManifestBills(
                manifestEntries: changes.visibleEntries,
                billsByGuid: Self.makeBillLookupByGuid(from: mergedBills),
                billsByID: Self.makeBillLookupByID(from: mergedBills)
            )
        }
        HomePerfTimeline.mark(
            "manifest_apply_started",
            detail: "visibleEntries=\(changes.visibleEntries.count) mergedBills=\(mergedBills.count)"
        )
        // Watched and voted bills outside the new manifest window stay (mergeIncomingBillsPreservingProtected).
        performActiveManifestBillsBatchUpdate {
            _ = replaceManifestItemsIfNeeded(update.manifest, preparedEntries: changes.preparedEntries)
            companionGroupIndex = update.companionIndex
            bills = mergedBills
            activeManifestBills = resolvedActiveManifestBills
        }
        HomePerfTimeline.mark(
            "manifest_apply_completed",
            detail: "manifestItems=\(manifestItems.count) bills=\(bills.count)"
        )
        applyRevoteFlagsIfNeeded()
        reconcileVotesFromCache()
        HomePerfTimeline.mark("manifest_post_apply_reconciliation_completed")
        return true
    }

    #if DEBUG
    private func reportDuplicateBillIDs() {
        let uniqueIds = Set(bills.map { $0.id })
        guard uniqueIds.count != bills.count else { return }
        print("[BillsStore] WARNING: bills array contains duplicates! Total: \(bills.count), Unique: \(uniqueIds.count)")
        var idCounts: [UUID: Int] = [:]
        for bill in bills {
            idCounts[bill.id, default: 0] += 1
        }
        for (id, count) in idCounts.filter({ $0.value > 1 }) {
            if let bill = bills.first(where: { $0.id == id }) {
                print("[BillsStore] Duplicate bill: \(bill.title) (guid: \(bill.guid ?? "nil"), id: \(id), count: \(count))")
            }
        }
    }
    #endif

    /// The cached manifest, read and decoded off the main actor (it holds the full manifest).
    private static func readCachedManifest(from service: any BillsServicing) async -> [BillsManifestItem]? {
        await Task.detached(priority: .userInitiated) {
            service.cachedBillsManifest()
        }.value
    }

    /// Restores the cached manifest and bills once; later calls wait for that restore to finish.
    /// `load`, `loadMore` and `ensureFullManifestLoaded` call it first, so the restore never applies
    /// the cache over a newer manifest.
    func restoreCachedStateIfNeeded() async {
        if let cacheRestoreTask {
            await cacheRestoreTask.value
            return
        }
        let task = Task { await self.restoreCachedState() }
        cacheRestoreTask = task
        await task.value
    }

    private func restoreCachedState() async {
        HomePerfTimeline.mark("cache_restore_started")
        let startBillsRevision = billsRevision

        #if DEBUG
        let startedAt = CFAbsoluteTimeGetCurrent()
        #endif

        let scope = cacheScope
        let service = service
        let manifestTask = Task.detached(priority: .userInitiated) {
            service.cachedBillsManifest() ?? []
        }
        let billsTask = Task.detached(priority: .userInitiated) {
            Self.cachedBills(scope: scope) ?? []
        }

        let cachedManifest = await manifestTask.value
        let cachedBills = await billsTask.value
        HomePerfTimeline.mark(
            "cache_reads_completed",
            detail: "manifest=\(cachedManifest.count) bills=\(cachedBills.count)"
        )

        let historyWindow = activeManifestHistoryWindow
        let restoreSnapshot = await Task.detached(priority: .userInitiated) {
            // The companion groups (APPF-23) are a small file of their own, read with the snapshot.
            let groups = service.cachedCompanionGroups() ?? []
            return Self.cacheRestoreSnapshot(cachedManifest: cachedManifest, cachedBills: cachedBills, cachedCompanionGroups: groups, historyWindow: historyWindow)
        }.value

        // A full copy counts only when it was read: the file can be gone (Caches purged) or unreadable
        // while its coverage is still recorded.
        hasFullManifestCoverage = !cachedManifest.isEmpty && service.cachedBillsManifestIsFull()

        if var restoredBills = restoreSnapshot.restoredBills {
            var resolvedActiveManifestBills = restoreSnapshot.resolvedActiveManifestBills
            if billsRevision != startBillsRevision {
                // `bills` changed while the cache was read (a vote, a hydrated bill): merge the restored
                // bills into them so that change is kept, with the life areas loaded since (UX-29).
                restoredBills = Self.mergeIncomingBillsPreservingProtected(restoredBills, existing: bills, source: .cachedBill)
                resolvedActiveManifestBills = Self.resolveManifestBills(
                    manifestEntries: restoreSnapshot.visibleManifestEntries,
                    billsByGuid: Self.makeBillLookupByGuid(from: restoredBills),
                    billsByID: Self.makeBillLookupByID(from: restoredBills)
                )
            }
            performActiveManifestBillsBatchUpdate {
                _ = replaceManifestItemsIfNeeded(
                    restoreSnapshot.deduplicatedManifest,
                    preparedEntries: restoreSnapshot.preparedManifestEntries
                )
                companionGroupIndex = restoreSnapshot.companionIndex
                bills = restoredBills
                activeManifestBills = resolvedActiveManifestBills
            }
        } else {
            performActiveManifestBillsBatchUpdate {
                _ = replaceManifestItemsIfNeeded(
                    restoreSnapshot.deduplicatedManifest,
                    preparedEntries: restoreSnapshot.preparedManifestEntries
                )
                companionGroupIndex = restoreSnapshot.companionIndex
                activeManifestBills = restoreSnapshot.resolvedActiveManifestBills
            }
        }

        reconcileVotesFromCache()
        HomePerfTimeline.mark(
            "cache_restore_completed",
            detail: "manifest=\(restoreSnapshot.deduplicatedManifest.count) bills=\(bills.count) visible=\(restoreSnapshot.visibleManifestEntries.count)"
        )

        #if DEBUG
        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1_000)
        HomePerfTimeline.mark(
            "bills_cache_restored",
            detail: "manifest=\(restoreSnapshot.deduplicatedManifest.count) cachedBills=\(restoreSnapshot.normalizedCachedBills.count) visibleManifest=\(restoreSnapshot.visibleManifestEntries.count) elapsedMs=\(elapsedMs)"
        )
        #endif
    }

    /// Load older bills by extending the date range further back.
    /// Each call extends by another selected Home history window. Once that reaches back more than 8 weeks,
    /// `BillsService.getBillsManifest` reads it from the snapshot and returns only the window. The store's
    /// manifest stays its window until the next load, which reads the full copy that cached
    /// (`fetchAndApplyManifest`).
    @Published private(set) var isLoadingMore: Bool = false

    func loadMore() async {
        await restoreCachedStateIfNeeded()
        guard canLoadMore, !isLoadingMore, !isLoading else { return }

        isLoadingMore = true
        defer { isLoadingMore = false }

        do {
            // Extend the window by another selected Home history window from the oldest date we've fetched.
            let baseDate = oldestFetchedDate ?? Date()
            let newOldestDate = baseDate.addingTimeInterval(-Self.updatedAfterInterval(for: nil))

            // Run through the same dedup pipeline used by initial loads before comparing.
            let olderManifest = Self.deduplicateManifest(try await service.getBillsManifest(updatedAfter: newOldestDate))
            // The response's companion groups replaced the cached list (APPF-23).
            if let groups = service.cachedCompanionGroups() {
                companionGroupIndex = CompanionGroupIndex(groups: groups)
            }

            // If we got no new logical items, we've reached the end.
            let existingGuids = Set(
                bills.compactMap {
                    $0.guid?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }.filter { !$0.isEmpty }
            )
            let existingBillKeys = Set(
                bills.compactMap { bill in
                    Self.billIdentityKey(congress: bill.congress, billType: bill.billType, billID: bill.billID, guid: bill.guid)
                }
            )

            // An item is new unless the store has its guid or another guid of the same bill. Titles
            // are not compared: distinct bills can share a generated title.
            let newItems = olderManifest.filter { item in
                if existingGuids.contains(item.guid) { return false }
                if let key = Self.billIdentityKey(congress: item.congress, billType: item.billType, billID: item.billID, guid: item.guid),
                   existingBillKeys.contains(key) {
                    return false
                }
                return true
            }

            if newItems.isEmpty {
                canLoadMore = false
                return
            }

            // Create placeholders for new items and merge.
            let newPlaceholders = newItems.map { Self.placeholderBill(from: $0) }

            // Merge with existing bills.
            var allBills = bills + newPlaceholders

            // Deduplicate before capping to ensure no duplicates slip through
            allBills = Self.deduplicate(allBills)

            // Cap total bills. Always keep voted/watched bills.
            if allBills.count > Self.maxBillsInMemory {
                allBills = Self.capBills(allBills, limit: Self.maxBillsInMemory)
                canLoadMore = false  // Hit the cap, stop loading more.
            }

            bills = allBills
            oldestFetchedDate = newOldestDate
            cacheBills(bills)
        } catch {
            if APIErrorResponse.isCancellation(error) { return }
            errorMessage = "Could not load more bills. Try again later."
            #if DEBUG
            print("[BillsStore] loadMore failed: \(APIErrorDebug.debugString(for: error))")
            #endif
        }
    }

    func bill(for billID: UUID) -> Bill? {
        bills.first { $0.id == billID }
    }

    func bill(forGUID guid: String) -> Bill? {
        let normalized = guid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        return bills.first {
            $0.guid?.trimmingCharacters(in: .whitespacesAndNewlines) == normalized
        }
    }

    /// The day the bill with `guid` (a text-version guid stands for its bill) was introduced, YYYY-MM-DD: as its
    /// manifest row says (`BillsManifestItem.Facts.introducedDate`), else as a loaded copy of the bill holds it; nil
    /// when neither says. The member page's Their bills and the Weekly Brief stamp NEW by it as the slips do (UX-29,
    /// approved 2026-11-23): a bill whose day is not known is not new.
    func introducedDate(forGUID guid: String) -> String? {
        let trimmed = guid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let plain = CompanionGroupIndex.plainGuid(trimmed) ?? trimmed
        if let day = manifestIntroducedDates()[plain] { return day }
        return loadedBills(ofPlainGuid: plain).lazy.compactMap { $0.manifestFacts?.introducedDate }.first
    }

    /// The manifest rows' introduction days by plain guid, built once per `manifestRevision`: the member page and the
    /// Weekly Brief ask once per row on every redraw.
    private func manifestIntroducedDates() -> [String: String] {
        if let cache = introducedDateByPlainGuidCache, cache.revision == manifestRevision {
            return cache.byPlainGuid
        }
        var byPlainGuid: [String: String] = [:]
        for item in manifestItems {
            guard let day = item.facts.introducedDate else { continue }
            let guid = item.guid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !guid.isEmpty else { continue }
            byPlainGuid[CompanionGroupIndex.plainGuid(guid) ?? guid] = day
        }
        introducedDateByPlainGuidCache = (manifestRevision, byPlainGuid)
        return byPlainGuid
    }

    /// The one chamber that passed the bill with `guid` (a text-version guid stands for its bill) when only one has:
    /// as its manifest row's passage days say (`BillsManifestItem.Facts.oneChamberPassage`), else as a loaded copy's
    /// say; nil when both chambers passed it, for a simple resolution, and when neither says a chamber passed it.
    /// Whatever its status: a docket line uses it only on a stamp that would read PASSED (`StatusStamp.Kind.docket`).
    /// The member page's Their bills, the Weekly Brief and Updates rows stamp PASSED HOUSE or PASSED SENATE by it, as
    /// the slips do (UX-38, approved 2026-11-23).
    func oneChamberPassage(forGUID guid: String) -> PassedChamber? {
        let trimmed = guid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let plain = CompanionGroupIndex.plainGuid(trimmed) ?? trimmed
        if let fromRow = manifestPassages()[plain] { return fromRow }
        return loadedBills(ofPlainGuid: plain).lazy.compactMap(\.oneChamberPassage).first
    }

    /// The passages of the manifest rows that have a passage day, by plain guid, built once per `manifestRevision`:
    /// the member page, the Weekly Brief and Updates ask once per row on every redraw. A row that says both chambers
    /// passed the bill holds nil, so a loaded copy's older days do not stand over it.
    private func manifestPassages() -> [String: PassedChamber?] {
        if let cache = passageByPlainGuidCache, cache.revision == manifestRevision {
            return cache.byPlainGuid
        }
        var byPlainGuid: [String: PassedChamber?] = [:]
        for item in manifestItems {
            guard item.facts.passedHouseOn?.trimmedNonEmpty != nil || item.facts.passedSenateOn?.trimmedNonEmpty != nil else {
                continue
            }
            let guid = item.guid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !guid.isEmpty else { continue }
            let typeCode = BillDisplayFormatting.billTypeCode(billType: item.billType, billNumber: item.billID, guid: guid)
            byPlainGuid[CompanionGroupIndex.plainGuid(guid) ?? guid] = .some(
                BillsManifestItem.Facts.oneChamberPassage(typeCode: typeCode, facts: item.facts)
            )
        }
        passageByPlainGuidCache = (manifestRevision, byPlainGuid)
        return byPlainGuid
    }
}

// MARK: - Companion groups (APPF-23)

extension BillsStore {
    /// The companion group of the bill with this id (a member's bill, a legacy text-version bill of a
    /// member, or a group card's id before the primary's bill is loaded); nil when it is in none.
    func companionGroup(forBillID billID: UUID) -> BillCompanionGroup? {
        guard !companionGroupIndex.isEmpty else { return nil }
        if let bill = billsByID[billID], let group = companionGroupIndex.group(for: bill) { return group }
        return companionGroupIndex.groups.first { $0.memberBillIDs.contains(billID) }
    }

    /// The companion group of `guid` (a member's plain guid or a text-version guid of one).
    func companionGroup(forGUID guid: String) -> BillCompanionGroup? {
        companionGroupIndex.group(forGUID: guid)
    }

    /// The loaded bills of `group`, one per member, primary first. A member whose bill is not loaded
    /// is missing (the detail screen fetches it with `getProcessedBill`).
    func companionMemberBills(of group: BillCompanionGroup) -> [Bill] {
        companionGroupIndex.memberBills(of: group, in: bills)
    }

    /// The loaded bills of one group member (its plain guid): the bill with that guid first, then
    /// legacy text-version bills of it. Built once per change to `bills` or the groups, since screens
    /// ask for every card.
    func loadedBills(ofMember member: String) -> [Bill] {
        if let cache = companionMemberBillsCache, cache.revision == billsRevision {
            return cache.byMember[member] ?? []
        }
        var byMember: [String: [Bill]] = [:]
        for bill in bills {
            guard let memberGuid = companionGroupIndex.memberGuid(for: bill) else { continue }
            if bill.guid?.trimmingCharacters(in: .whitespacesAndNewlines) == memberGuid {
                byMember[memberGuid, default: []].insert(bill, at: 0)
            } else {
                byMember[memberGuid, default: []].append(bill)
            }
        }
        companionMemberBillsCache = (billsRevision, byMember)
        return byMember[member] ?? []
    }

    /// The loaded bills whose guid, text-version suffix dropped, is `plainGuid`, in `bills` order. One dictionary
    /// read per call after the first for a `billsRevision`, since the Weekly Brief asks once per item on every redraw.
    func loadedBills(ofPlainGuid plainGuid: String) -> [Bill] {
        if let cache = billsByPlainGuidCache, cache.revision == billsRevision {
            return cache.byPlainGuid[plainGuid] ?? []
        }
        var byPlainGuid: [String: [Bill]] = [:]
        for bill in bills {
            guard let billGuid = Self.trimmedOrNil(bill.guid) else { continue }
            byPlainGuid[CompanionGroupIndex.plainGuid(billGuid) ?? billGuid, default: []].append(bill)
        }
        billsByPlainGuidCache = (billsRevision, byPlainGuid)
        return byPlainGuid[plainGuid] ?? []
    }

    /// Every bill id a card stands for: `billID`, each member's id and the ids of the members' loaded
    /// legacy text-version bills. `[billID]` for a bill in no group. Dismissals use it, so a dismissed
    /// group stays hidden whichever member's id is checked.
    func companionMemberBillIDs(forBillID billID: UUID) -> [UUID] {
        guard let group = companionGroup(forBillID: billID) else { return [billID] }
        return Self.uniqueIDs([billID] + memberBillIDs(of: group))
    }

    /// `companionMemberBillIDs(forBillID:)` for a guid: every member's bill id for a grouped guid,
    /// else the guid's own bill id.
    func companionMemberBillIDs(forGUID guid: String) -> [UUID] {
        let cleaned = guid.trimmingCharacters(in: .whitespacesAndNewlines)
        let ownID = UUID.deterministic(from: cleaned)
        guard let group = companionGroupIndex.group(forGUID: cleaned) else { return [ownID] }
        return Self.uniqueIDs([ownID] + memberBillIDs(of: group))
    }

    private func memberBillIDs(of group: BillCompanionGroup) -> [UUID] {
        group.memberBillIDs + group.memberGuids.flatMap { loadedBills(ofMember: $0).map(\.id) }
    }

    /// Stores the processed bill of a member of `group` that the detail screen fetched
    /// (`BillCompanionMembersSection`). A full store drops another bill to make room, never one of the
    /// group's members: a dropped member would be fetched again, and storing it would drop this one,
    /// without end.
    func upsertCompanionMemberBill(_ processed: Bill, of group: BillCompanionGroup) {
        upsertProcessedBill(processed, alsoKeeping: Set(memberBillIDs(of: group)))
    }

    private static func uniqueIDs(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// The bill to open for a deep link or push to `guid`: the group's primary when its bill is
    /// loaded, else the guid's own bill (the detail screen shows the group for either member).
    /// `deepLinkTarget(forGUID:)` adds the guid to fetch when that bill is not loaded (APPF-26).
    func deepLinkBillID(forGUID guid: String) -> UUID {
        deepLinkTarget(forGUID: guid).billID
    }

    /// The bill a tapped push for `guids` opens: `deepLinkBillID(forGUID:)` of the first guid when the
    /// push names one bill, or only members of one companion group (a push describing one bill also
    /// carries its folded partner's id); nil when it names several bills (the Board tab opens).
    func pushDeepLinkBillID(forGUIDs guids: [String]) -> UUID? {
        pushDeepLinkTarget(forGUIDs: guids)?.billID
    }

    /// The group's status lead (the member furthest along) from the loaded member bills, and for a member with none
    /// from its manifest row: Search lists every bill of the manifest and the store loads only some, so a law nobody
    /// had opened counted as New, with no stamp, and once its Congress ended with a note that it did not become law.
    /// `now` decides whether the Congress has ended.
    func companionStatusLead(for group: BillCompanionGroup, now: Date = CongressCalendar.now()) -> CompanionStatusLead {
        let memberBills = group.memberGuids.flatMap { member -> [Bill] in
            let loaded = loadedBills(ofMember: member)
            guard loaded.isEmpty, let row = manifestRowBill(ofMember: member) else { return loaded }
            return [row]
        }
        return companionGroupIndex.statusLead(for: group, memberBills: memberBills, now: now)
    }

    /// The placeholder bill of a group member's manifest row (`member` is its plain guid), the one Search shows for a
    /// bill that is not loaded; nil when the manifest does not list it. The manifest's load built it already.
    private func manifestRowBill(ofMember member: String) -> Bill? {
        manifestPositions()[member].map { manifestEntries[$0].placeholderBill }
    }

    /// The manifest rows' positions in `manifestEntries` by plain guid, built once per `manifestRevision`: Search asks
    /// for every group it shows on every redraw. The row with the plain guid wins over a text-version row of the bill.
    private func manifestPositions() -> [String: Int] {
        if let cache = manifestPositionByPlainGuidCache, cache.revision == manifestRevision {
            return cache.byPlainGuid
        }
        var byPlainGuid: [String: Int] = [:]
        for (position, entry) in manifestEntries.enumerated() {
            guard let plain = CompanionGroupIndex.plainGuid(entry.item.guid) else { continue }
            if byPlainGuid[plain] == nil || plain == entry.item.guid {
                byPlainGuid[plain] = position
            }
        }
        manifestPositionByPlainGuidCache = (manifestRevision, byPlainGuid)
        return byPlainGuid
    }
}
