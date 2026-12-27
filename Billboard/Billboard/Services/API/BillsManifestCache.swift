import Foundation
import os

/// The device's copy of the bills manifest: every item as JSON in a file under Caches
/// (`DiskJSONCache`), plus when it was written, its size and how much of the manifest it covers
/// (small values in UserDefaults).
///
/// A full fetch replaces the copy and marks it `.full`. A windowed fetch is merged into a `.full`
/// copy (which stays full) when its window reaches back to the copy's last write, and otherwise
/// replaces the copy as `.windowed`. Nothing is dropped, so a `.full` copy holds every bill of the
/// last full fetch and every change since; before this, the cache kept at most 2,000 items yet still
/// recorded a full fetch as `.full`, and the store then treated a truncated copy as complete. Those
/// caches used other keys, which the next write removes.
///
/// A windowed fetch that does not reach back leaves a gap: someone who opened Search once (a full
/// copy) and then stayed away longer than the Bills tab's window (7 days by default) would keep a
/// "full" copy without the bills published or changed meanwhile, and Search, which trusts a full copy,
/// would say it looked for a bill "in every bill" when that bill exists. So that copy is replaced, and
/// the next screen that needs every bill (Search, a topic page) fetches the full manifest again.
///
/// 1.1's copy (`data.v4`, `coverage.v2`) was kept in the order it ranked bills by other users' vote
/// count, with the counts in it. 1.2 reads other keys (`data.v5`, `coverage.v3`), so an upgraded
/// install starts from a fresh fetch and never merges into that order, and deletes the old copy at
/// launch (`discardEarlierCachesInBackground`).
///
/// 1.2's copy (`data.v5`, `coverage.v3`) has no veto flags (UX-51, project decision 2026-11-19): 1.3 reads
/// `data.v6` and `coverage.v4`, so its first fetch writes a fresh copy that carries them, and the launch
/// deletes 1.2's. A full fetch is still made only when a screen needs every bill, as before; the one-time
/// full load after the update (`BillsStore.loadFullManifestOnceForVetoedFlagIfNeeded`) is one, and the refresh
/// of a full copy that has reached its age limit (below) another. The launch
/// notes first whether an earlier copy was there (`holdsEarlierCache`), so a fresh install never makes it.
///
/// The same bump is APPF-33's. The REL-56 backfill dated the bills it added by congress.gov's update time, often
/// before a copy's window, so a full copy made before its clean-up misses the bills the clean-up added, and no
/// windowed fetch brings them; that clean-up ran on 2026-11-23, when REL-56 closed. The bill facts
/// (`BillsManifestItem.Facts`, server PR S1) are the same: rows get them from S1's rows-only replay, and a full copy
/// made before it keeps the rows outside the window without them, since a windowed fetch brings only the rows inside
/// it and Search and topic pages trust a full copy. The first App Store build that reads `data.v6` therefore ships
/// only after S1's replay has finished and its canary was checked. Every 1.2 device then drops its copy and makes one
/// full fetch, which brings every bill with its facts (from the snapshot, which always carries them; the windowed
/// fetches that keep the copy current ask for them with `facts=1`, since the server adds them only to a request that
/// asks, and ask inline for at most 8 weeks: `BillsService.ManifestWindow`), and the copy keeps them. Bump again (v7,
/// with the v6 keys in the legacy lists, and decide whether `BillsStore.vetoedFlagFullLoadKeyBase` moves too) if a
/// build reading v6 reaches the App Store before the replay. A copy written without the facts still decodes, with
/// none; TestFlight devices that already hold a v6 full copy keep it so until a full fetch replaces it.
///
/// A full copy also has an age limit (APPF-33, decided 2026-12-22). A windowed fetch brings only the bills dated
/// inside its window, so what the server repairs or adds with an older date never reaches a full copy kept current that
/// way, and Search and topic pages go on trusting it. Once the copy's last full fetch is `fullCopyMaxAge` old the
/// whole manifest is fetched again (`claimFullRefresh`, `BillsStore.refreshFullManifestIfTooOld`); the copy stays in
/// use until the new one is written, and for as long as that fails.
///
/// 1.3's copy (`data.v6`, `coverage.v4`) has no short titles, which 1.3 did not read. Windowed fetches would add them
/// to the window's rows alone, and Search, which trusts a full copy, would not find the other bills by theirs. So 1.4
/// reads `data.v7` and `coverage.v5`, and drops 1.3's copy as 1.3 did 1.2's; Search and the topic pages then fetch
/// every bill when they next open. The first App Store build that reads `data.v7` ships only after the server's replay
/// has put the short titles on every row; otherwise bump again. `BillsStore.vetoedFlagFullLoadKeyBase` did not move:
/// until one of those fetches, a bill outside the window only goes without the "Also called" line on its page.
///
/// Writes are serialized (`writeLock`) and the coverage is only reported for the file it was
/// recorded with, so the coverage and the file always match.
///
/// The companion groups (APPF-23) are kept apart, under `companionGroupsKey`: every manifest response
/// lists all of them, so the latest list replaces the cached one, and a response without the field
/// (a server that predates them) leaves it. Adding them bumped neither the data nor the coverage key.
///
/// `BillsService` reads `BillsManifestCache.current`; tests give it their own keys for one call tree
/// with `BillsManifestCache.$current.withValue(BillsManifestCache(namespace:))`.
nonisolated struct BillsManifestCache: Sendable {
    nonisolated enum Coverage: String, Sendable {
        /// The bills updated inside one history window.
        case windowed
        /// Every bill in the manifest.
        case full
    }

    /// What one fetch asked for: the whole manifest, or the bills updated after a date.
    nonisolated enum Fetch: Equatable, Sendable {
        case full
        case windowed(updatedAfter: Date)

        var coverage: Coverage {
            switch self {
            case .full: .full
            case .windowed: .windowed
            }
        }
    }

    /// How far before the copy's last write a windowed fetch must start to keep a full copy full. A
    /// manifest row is dated by its bill's document, stored shortly before the row is written, so a row
    /// written while the last fetch ran can carry a date a little before that fetch was written.
    static let gapAllowance: TimeInterval = 60 * 60

    /// How long after its last full fetch a full copy is fetched again (APPF-33).
    static let fullCopyMaxAge: TimeInterval = 30 * 86_400
    /// Each refresh falls due up to this much later, at random: phones that fetched together, after an app update say,
    /// don't all fetch again together.
    static let fullRefreshSpread: TimeInterval = 3 * 86_400
    /// How long a refresh waits after a try that brought nothing.
    static let fullRefreshRetryDelay: TimeInterval = 86_400

    static let liveNamespace = "BillsService.billsManifest"

    /// Serializes the writes (`store`, `clear`, and clearing the coverage of a copy that does not
    /// decode). `store` reads the copy, merges into it and writes it back, and two fetches can finish
    /// at once (a Load More during a pull-to-refresh, the weekly digest's windowed fetch): unserialized,
    /// a windowed copy could replace a full one written in between, or be recorded as full. It is held
    /// across the encode and the file write, so readers do not take it; `coverage()` checks the file
    /// instead.
    private static let writeLock = OSAllocatedUnfairLock()

    @TaskLocal static var current = BillsManifestCache()

    let namespace: String
    var dataKey: String { "\(namespace).data.v7" }
    var timestampKey: String { "\(namespace).timestamp.v7" }
    var coverageKey: String { "\(namespace).coverage.v5" }
    /// The size of the file the coverage was recorded for.
    var byteCountKey: String { "\(namespace).bytes.v4" }
    /// When a full copy is to be fetched again (`claimFullRefresh`), in seconds since 1970.
    var fullRefreshDueKey: String { "\(namespace).fullRefreshDue.v1" }
    /// The companion groups of the latest response that listed them (a file under Caches).
    var companionGroupsKey: String { "\(namespace).companionGroups.v1" }

    /// The keys of earlier caches, removed at launch and by the next write: the unversioned keys of the
    /// first cache (its items were a UserDefaults blob), the capped v3 cache, 1.1's v4 cache (INT-11:
    /// ranked by vote count, counts included), 1.2's v5 cache (no veto flags, UX-51) and 1.3's v6 cache (no short titles).
    /// Data keys are removed from both UserDefaults and Caches.
    var legacyDataKeys: [String] {
        ["\(namespace).data", "\(namespace).data.v3", "\(namespace).data.v4", "\(namespace).data.v5", "\(namespace).data.v6"]
    }
    var legacyDefaultsKeys: [String] {
        [
            "\(namespace).timestamp", "\(namespace).timestamp.v3", "\(namespace).coverage.v1",
            "\(namespace).timestamp.v4", "\(namespace).coverage.v2", "\(namespace).bytes.v1",
            "\(namespace).timestamp.v5", "\(namespace).coverage.v3", "\(namespace).bytes.v2",
            "\(namespace).timestamp.v6", "\(namespace).coverage.v4", "\(namespace).bytes.v3"
        ]
    }

    init(namespace: String = BillsManifestCache.liveNamespace) {
        self.namespace = namespace
    }

    // MARK: - Reading

    /// Every cached item, or nil when there is no readable copy. A copy that does not decode loses its
    /// coverage, so it is not taken for full (or windowed) again.
    func items() -> [BillsManifestItem]? {
        guard let data = DiskJSONCache.data(forKey: dataKey) else { return nil }
        if let items = Self.decodedItems(data) { return items }
        Self.writeLock.withLock {
            // Unless a write replaced the file since it was read.
            guard DiskJSONCache.byteCount(forKey: dataKey) == data.count else { return }
            UserDefaults.standard.removeObject(forKey: coverageKey)
        }
        return nil
    }

    /// `items` with each item that has no bill facts given the facts the copy holds for its guid; items with
    /// facts, and items the copy has none for, are unchanged, and without a readable copy `items` is returned
    /// as it is.
    ///
    /// For the answer to a request that did not ask for the facts (`BillsService.FetchedManifest.carriesFacts`:
    /// the whole manifest inline). Its rows have none because none were asked for, so they must not wipe the
    /// copy's when they are stored. The facts may then be older than the row until an answer with the facts
    /// replaces them. An answer with the facts replaces a row's facts as one set, none included.
    func keepingCachedFacts(in items: [BillsManifestItem]) -> [BillsManifestItem] {
        guard let cached = self.items() else { return items }
        var factsByGuid: [String: BillsManifestItem.Facts] = [:]
        for item in cached where item.facts != .empty && factsByGuid[item.guid] == nil {
            factsByGuid[item.guid] = item.facts
        }
        guard !factsByGuid.isEmpty else { return items }
        return items.map { item in
            guard item.facts.canonical == .empty,
                  let facts = factsByGuid[item.guid.trimmingCharacters(in: .whitespacesAndNewlines)] else { return item }
            return item.replacingFacts(facts)
        }
    }

    /// True when the copy was written at most `maxAge` seconds ago.
    func isFresh(maxAge: TimeInterval) -> Bool {
        let timestamp = UserDefaults.standard.double(forKey: timestampKey)
        guard timestamp > 0 else { return false }
        let age = Date().timeIntervalSince1970 - timestamp
        return age >= 0 && age <= maxAge
    }

    /// How much of the manifest the copy covers, or nil when there is no usable copy: none was
    /// written, a write is in progress or was cut short, the file is gone (iOS purges Caches when
    /// storage runs low) or is not the one the coverage was recorded for, or it did not decode
    /// (`items()`). Checks the file's size, not its contents, so it is cheap on the main actor.
    func coverage() -> Coverage? {
        let defaults = UserDefaults.standard
        guard let recorded = defaults.string(forKey: coverageKey).flatMap(Coverage.init(rawValue:)) else { return nil }
        let byteCount = defaults.integer(forKey: byteCountKey)
        guard byteCount > 0, DiskJSONCache.byteCount(forKey: dataKey) == byteCount else { return nil }
        // `store` clears the coverage before it replaces the file and records the new coverage last,
        // so while the value is unchanged the file checked above is the one it describes.
        guard defaults.string(forKey: coverageKey) == recorded.rawValue else { return nil }
        return recorded
    }

    // MARK: - The age limit of a full copy (APPF-33)

    /// Whether a full copy has reached its age limit, so the caller fetches the whole manifest now. Callers check that
    /// the copy is full.
    ///
    /// A yes first moves the due time on by `fullRefreshRetryDelay`; a full fetch that is stored then sets the next one.
    /// So a fetch that fails, is cancelled, or ends with the app waits a day, and a server that cannot answer gets
    /// at most one try a day from each phone.
    ///
    /// The due time is set within `fullRefreshSpread` from now, and the answer is no, when there is none (a version
    /// before 1.4 wrote the copy, so its age is not known) and when it is further away than any fetch sets it: the
    /// phone's clock was ahead when it was set, and that time may be years off. A clock that was behind only brings the
    /// refresh forward.
    func claimFullRefresh(now: Date = Date()) -> Bool {
        let defaults = UserDefaults.standard
        let now = now.timeIntervalSince1970
        let due = defaults.double(forKey: fullRefreshDueKey)
        guard due > 0, due <= now + Self.fullCopyMaxAge + Self.fullRefreshSpread else {
            setFullRefreshDue(after: 0, from: now)
            return false
        }
        guard due <= now else { return false }
        defaults.set(now + Self.fullRefreshRetryDelay, forKey: fullRefreshDueKey)
        return true
    }

    /// Sets the due time to `delay` after `now`, and up to `fullRefreshSpread` more.
    private func setFullRefreshDue(after delay: TimeInterval, from now: TimeInterval) {
        let spread = TimeInterval.random(in: 0..<Self.fullRefreshSpread)
        UserDefaults.standard.set(now + delay + spread, forKey: fullRefreshDueKey)
    }

    // MARK: - Writing

    /// Caches the items of one fetch: `.full` for a fetch of the whole manifest, `.windowed` with the
    /// fetch's `updatedAfter` for a windowed one. Returns the coverage of the copy now cached, or nil
    /// when it could not be written; the previous copy then stays, with its coverage (the file is
    /// written atomically).
    ///
    /// Serialized with the other writes (`writeLock`), so a windowed fetch is merged into the copy the
    /// previous write left, whichever fetch finishes first.
    @discardableResult
    func store(_ fetchedItems: [BillsManifestItem], fetched: Fetch) -> Coverage? {
        let source = fetched == .full ? "full" : "incremental"
        let incoming = Self.cacheEntries(from: Self.deduplicatedItems(fetchedItems))
        HomePerfTimeline.mark("manifest_cache_normalized", detail: "source=\(source) count=\(incoming.count)")
        return Self.writeLock.withLock {
            write(incoming, fetched: fetched, source: source)
        }
    }

    /// `store` under `writeLock`.
    private func write(_ incoming: [CacheEntry], fetched: Fetch, source: String) -> Coverage? {
        let entries: [CacheEntry]
        let coverage: Coverage
        // Keep a full copy warm with windowed updates that leave no gap, but do not merge windowed
        // fetches together across launches: replacing a windowed copy keeps stale items from reappearing.
        if case .windowed(let updatedAfter) = fetched, self.coverage() == .full,
           reachesBackToLastWrite(updatedAfter),
           let existingData = DiskJSONCache.data(forKey: dataKey),
           let existing = Self.decodedItems(existingData) {
            entries = Self.mergingIncremental(incoming, into: Self.cacheEntries(from: existing))
            coverage = .full
            HomePerfTimeline.mark("manifest_cache_merged_existing", detail: "source=\(source) count=\(entries.count)")
        } else {
            entries = incoming.sorted { $0.sortKey < $1.sortKey }
            coverage = fetched.coverage
            HomePerfTimeline.mark("manifest_cache_sorted", detail: "source=\(source) count=\(entries.count)")
        }

        guard let data = try? JSONEncoder().encode(entries.map(\.item)) else { return nil }
        HomePerfTimeline.mark("manifest_cache_encoded", detail: "source=\(source) bytes=\(data.count)")

        // The coverage is cleared while the file is replaced, so a copy whose write was cut short is
        // not taken for the new coverage. A failed write leaves the previous file as it was, so its
        // coverage is put back.
        let defaults = UserDefaults.standard
        let previousCoverage = defaults.string(forKey: coverageKey)
        defaults.removeObject(forKey: coverageKey)
        guard DiskJSONCache.store(data, forKey: dataKey) else {
            if let previousCoverage { defaults.set(previousCoverage, forKey: coverageKey) }
            HomePerfTimeline.mark("manifest_cache_write_failed", detail: "source=\(source) bytes=\(data.count)")
            return nil
        }
        let now = Date().timeIntervalSince1970
        defaults.set(data.count, forKey: byteCountKey)
        defaults.set(now, forKey: timestampKey)
        defaults.set(coverage.rawValue, forKey: coverageKey)
        // Only a full fetch: a windowed one keeps a full copy current but does not renew the rows outside its window.
        if fetched == .full { setFullRefreshDue(after: Self.fullCopyMaxAge, from: now) }
        removeLegacyCache()
        HomePerfTimeline.mark("manifest_cache_stored", detail: "source=\(source) bytes=\(data.count) coverage=\(coverage.rawValue)")
        return coverage
    }

    /// Whether a windowed fetch from `updatedAfter` covers every change since the copy was last written
    /// (with `gapAllowance` to spare), so merging it into a full copy leaves no gap.
    private func reachesBackToLastWrite(_ updatedAfter: Date) -> Bool {
        let lastWrite = UserDefaults.standard.double(forKey: timestampKey)
        guard lastWrite > 0 else { return false }
        return updatedAfter.timeIntervalSince1970 <= lastWrite - Self.gapAllowance
    }

    // MARK: - Companion groups

    /// The cached companion groups, or nil when none were stored (or the file is gone or unreadable).
    func companionGroups() -> [BillCompanionGroup]? {
        guard let data = DiskJSONCache.data(forKey: companionGroupsKey) else { return nil }
        return try? JSONDecoder().decode([BillCompanionGroup].self, from: data)
    }

    /// Replaces the cached companion groups with `groups`, the complete list of one response; `[]`
    /// clears them. Callers skip a response without the field, which keeps the cached list. Returns
    /// false when the file could not be written (the previous list stays).
    @discardableResult
    func storeCompanionGroups(_ groups: [BillCompanionGroup]) -> Bool {
        guard let data = try? JSONEncoder().encode(groups) else { return false }
        return Self.writeLock.withLock {
            DiskJSONCache.store(data, forKey: companionGroupsKey)
        }
    }

    /// Removes this cache's file and values (tests).
    func clear() {
        Self.writeLock.withLock {
            DiskJSONCache.removeData(forKey: companionGroupsKey)
            DiskJSONCache.removeData(forKey: dataKey)
            UserDefaults.standard.removeObject(forKey: timestampKey)
            UserDefaults.standard.removeObject(forKey: coverageKey)
            UserDefaults.standard.removeObject(forKey: byteCountKey)
            UserDefaults.standard.removeObject(forKey: fullRefreshDueKey)
        }
    }

    /// Deletes the earlier caches of this namespace (`legacyDataKeys`, `legacyDefaultsKeys`) on a utility
    /// task, so the launch that follows an update does not wait for the file system: the full manifest
    /// runs to tens of thousands of items. Nothing reads those keys any more, so the cache that is read
    /// is unaffected and no lock is needed. Safe to run on every launch; the returned task is for tests.
    @discardableResult
    func discardEarlierCachesInBackground() -> Task<Void, Never> {
        Task.detached(priority: .utility) { removeLegacyCache() }
    }

    func removeLegacyCache() {
        legacyDataKeys.forEach(DiskJSONCache.removeData(forKey:))
        legacyDefaultsKeys.forEach(UserDefaults.standard.removeObject(forKey:))
    }

    /// Whether an earlier version's cache of this namespace is still on the device (`legacyDataKeys`,
    /// `legacyDefaultsKeys`): 1.3's `data.v6` or `coverage.v4`, or an older one. True at the first launch after
    /// an update, until `removeLegacyCache` runs, so the launch reads it first (UX-51). Checks the file's
    /// attributes, not its contents.
    func holdsEarlierCache() -> Bool {
        let defaults = UserDefaults.standard
        return legacyDataKeys.contains { DiskJSONCache.byteCount(forKey: $0) != nil || defaults.object(forKey: $0) != nil }
            || legacyDefaultsKeys.contains { defaults.object(forKey: $0) != nil }
    }

    private static func decodedItems(_ data: Data) -> [BillsManifestItem]? {
        try? JSONDecoder.convertingFromSnakeCase().decode([BillsManifestItem].self, from: data)
    }

    // MARK: - Order

    /// Product order of the cached items: priority rank, then most recently updated, then guid. Never by
    /// vote count (INT-11); a count an old cache file or server still has is ignored and not written back.
    nonisolated struct SortKey: Comparable {
        let priorityRank: Int
        let updatedAt: Date
        let guid: String

        init(item: BillsManifestItem) {
            priorityRank = item.isPriority == true ? (item.priorityRank.flatMap { $0 > 0 ? $0 : nil } ?? Int.max) : Int.max
            updatedAt = FlexibleISO8601.parse(item.updatedAt) ?? .distantPast
            guid = item.guid
        }

        static func < (lhs: SortKey, rhs: SortKey) -> Bool {
            if lhs.priorityRank != rhs.priorityRank { return lhs.priorityRank < rhs.priorityRank }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.guid < rhs.guid
        }
    }

    nonisolated private struct CacheEntry {
        let item: BillsManifestItem
        let sortKey: SortKey

        init(item: BillsManifestItem) {
            self.item = item
            sortKey = SortKey(item: item)
        }
    }

    private static func cacheEntries(from items: [BillsManifestItem]) -> [CacheEntry] {
        items.map(CacheEntry.init)
    }

    /// `existing` without the items `incoming` replaces, with each incoming item inserted in order. An
    /// incoming item older than the existing item of its guid is left out: a windowed fetch that
    /// started before the full fetch it is merged into can carry older versions of its bills.
    private static func mergingIncremental(_ incoming: [CacheEntry], into existing: [CacheEntry]) -> [CacheEntry] {
        guard !incoming.isEmpty else { return existing }

        let existingUpdatedAt = Dictionary(existing.map { ($0.item.guid, $0.sortKey.updatedAt) }) { first, _ in first }
        let incoming = incoming.filter { entry in
            guard let current = existingUpdatedAt[entry.item.guid] else { return true }
            return entry.sortKey.updatedAt >= current
        }
        let incomingGUIDs = Set(incoming.map(\.item.guid))
        var merged = existing.filter { !incomingGUIDs.contains($0.item.guid) }
        merged.reserveCapacity(merged.count + incoming.count)
        for entry in incoming {
            merged.insert(entry, at: insertionIndex(for: entry.sortKey, in: merged))
        }
        return merged
    }

    private static func insertionIndex(for sortKey: SortKey, in entries: [CacheEntry]) -> Int {
        var lowerBound = 0
        var upperBound = entries.count
        while lowerBound < upperBound {
            let midpoint = (lowerBound + upperBound) / 2
            if entries[midpoint].sortKey < sortKey {
                lowerBound = midpoint + 1
            } else {
                upperBound = midpoint
            }
        }
        return lowerBound
    }

    // MARK: - Normalization

    /// One item per guid: duplicates are merged, preferring the newer (then the more complete) item. The
    /// preferred item's life areas are kept as they are, an empty list included (UX-29), so an older
    /// duplicate cannot bring back a life area the server removed; so are its bill facts (`Facts`).
    static func deduplicatedItems(_ items: [BillsManifestItem]) -> [BillsManifestItem] {
        var byGuid: [String: BillsManifestItem] = [:]
        var order: [String] = []
        for rawItem in items {
            let item = canonicalItem(rawItem)
            if let existing = byGuid[item.guid] {
                byGuid[item.guid] = mergedItem(existing, item)
            } else {
                byGuid[item.guid] = item
                order.append(item.guid)
            }
        }
        #if DEBUG
        if order.count < items.count {
            print("[BillsManifestCache] deduplicated \(items.count - order.count) duplicate manifest items before caching")
        }
        #endif
        return order.compactMap { byGuid[$0] }
    }

    private static func mergedItem(_ lhs: BillsManifestItem, _ rhs: BillsManifestItem) -> BillsManifestItem {
        let preferred = shouldPrefer(lhs, over: rhs) ? lhs : rhs
        let fallback = preferred == lhs ? rhs : lhs

        return BillsManifestItem(
            guid: preferred.guid,
            congress: preferred.congress ?? fallback.congress,
            billType: preferred.billType ?? fallback.billType,
            billID: preferred.billID ?? fallback.billID,
            updatedAt: preferred.updatedAt ?? fallback.updatedAt,
            subCategories: canonicalizedValues(preferred.subCategories + fallback.subCategories),
            lifeAreas: preferred.lifeAreas,
            sponsors: canonicalizedValues(preferred.sponsors + fallback.sponsors),
            cosponsors: canonicalizedValues(preferred.cosponsors + fallback.cosponsors),
            isPriority: preferred.isPriority == true || fallback.isPriority == true,
            priorityRank: [preferred.priorityRank, fallback.priorityRank].compactMap { $0 }.min(),
            priorityReason: preferred.priorityReason ?? fallback.priorityReason,
            priorityExpiresAt: preferred.priorityExpiresAt ?? fallback.priorityExpiresAt,
            title: preferred.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback.title : preferred.title,
            billStatus: preferred.billStatus ?? fallback.billStatus,
            // The veto flag of the item whose status is used (UX-51).
            vetoed: preferred.billStatus != nil || fallback.billStatus == nil ? preferred.vetoed : fallback.vetoed,
            // The preferred item's facts as one set, none included, like its life areas: an older copy must not bring
            // back a fact the server dropped (a resolution no longer tagged ceremonial).
            facts: preferred.facts,
            civicProfile: preferred.civicProfile ?? fallback.civicProfile
        )
    }

    private static func shouldPrefer(_ lhs: BillsManifestItem, over rhs: BillsManifestItem) -> Bool {
        switch (FlexibleISO8601.parse(lhs.updatedAt), FlexibleISO8601.parse(rhs.updatedAt)) {
        case let (left?, right?) where left != right:
            return left > right
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            return completenessScore(lhs) >= completenessScore(rhs)
        }
    }

    private static func completenessScore(_ item: BillsManifestItem) -> Int {
        let hasTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1
        return hasTitle
            + item.subCategories.count
            + item.lifeAreas.count
            + item.sponsors.count
            + item.cosponsors.count
            + (item.billStatus == nil ? 0 : 1)
            + (item.vetoed == true ? 1 : 0)
            + item.facts.presentCount
            + (item.civicProfile == nil ? 0 : 1)
    }

    private static func canonicalItem(_ item: BillsManifestItem) -> BillsManifestItem {
        BillsManifestItem(
            guid: item.guid.trimmingCharacters(in: .whitespacesAndNewlines),
            congress: trimmedOrNil(item.congress),
            billType: trimmedOrNil(item.billType),
            billID: trimmedOrNil(item.billID),
            updatedAt: trimmedOrNil(item.updatedAt),
            subCategories: canonicalizedValues(item.subCategories),
            lifeAreas: canonicalizedValues(item.lifeAreas),
            sponsors: canonicalizedValues(item.sponsors),
            cosponsors: canonicalizedValues(item.cosponsors),
            isPriority: item.isPriority,
            priorityRank: item.priorityRank,
            priorityReason: trimmedOrNil(item.priorityReason),
            priorityExpiresAt: trimmedOrNil(item.priorityExpiresAt),
            title: item.title.trimmingCharacters(in: .whitespacesAndNewlines),
            billStatus: trimmedOrNil(item.billStatus),
            vetoed: item.vetoed,
            facts: item.facts.canonical,
            civicProfile: item.civicProfile
        )
    }

    /// Trimmed, non-empty, unique values in case-insensitive order.
    static func canonicalizedValues(_ values: [String]) -> [String] {
        var seen = Set<String>()
        var unique: [String] = []
        unique.reserveCapacity(values.count)
        for value in values {
            let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, seen.insert(cleaned).inserted else { continue }
            unique.append(cleaned)
        }
        return unique.sorted { lhs, rhs in
            let comparison = lhs.localizedCaseInsensitiveCompare(rhs)
            if comparison == .orderedSame { return lhs < rhs }
            return comparison == .orderedAscending
        }
    }

    private static func trimmedOrNil(_ value: String?) -> String? {
        guard let cleaned = value?.trimmingCharacters(in: .whitespacesAndNewlines), !cleaned.isEmpty else { return nil }
        return cleaned
    }
}
