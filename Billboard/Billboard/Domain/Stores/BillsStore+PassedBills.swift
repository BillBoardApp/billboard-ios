import Foundation

// MARK: - The passed bills among every bill

/// Search's Passed list, from the bills that can be on it: going through `searchableBills()` for it, which makes a bill
/// of each of about 20,000 rows, stopped the app after every vote.
extension BillsStore {
    /// A passed bill of `searchableBills()`, with what orders the Passed list.
    nonisolated struct PassedBill: Sendable {
        /// Its position among `searchableBills()`, which orders bills of the same moment.
        let position: Int
        /// `Bill.boardSortDate`.
        let date: Date
        let bill: Bill

        /// The Passed list's order: newest first.
        static func isListedBefore(_ a: PassedBill, _ b: PassedBill) -> Bool {
            a.date == b.date ? a.position < b.position : a.date > b.date
        }
    }

    /// The passed bills of `searchableBills()` that the store holds and a profile follows, as it gives them.
    nonisolated struct LoadedPassedBills: Sendable {
        var bills: [PassedBill]
        /// The positions of the rows the store holds a copy of. `bills` has the ones on the list, so none of these rows
        /// is listed as `passedManifestRows()` gives it.
        let loadedPositions: Set<Int>
    }

    /// Where the row of a loaded bill is in `manifestEntries`.
    nonisolated struct ManifestRowPositions: Sendable {
        /// By the id of the row's bill, the first row with it.
        private(set) var byBillID: [UUID: Int] = [:]
        /// The rows a loaded bill's id or guid may not lead to: another row has the id, or the row's guid has spaces
        /// around it, which `resolveManifestBills` drops. None in the server's manifest.
        private(set) var unindexed: [Int] = []

        init(_ manifestEntries: [ManifestEntry]) {
            byBillID.reserveCapacity(manifestEntries.count)
            for position in manifestEntries.indices {
                let id = manifestEntries[position].placeholderBill.id
                let guid = manifestEntries[position].item.guid
                let isFirst = byBillID[id] == nil
                if isFirst { byBillID[id] = position }
                if !isFirst || guid != guid.trimmingCharacters(in: .whitespacesAndNewlines) { unindexed.append(position) }
            }
        }
    }

    /// The passed rows as the placeholders `searchableBills()` gives for a bill that is not loaded.
    nonisolated static func passedManifestRows(in manifestEntries: [ManifestEntry]) -> [PassedBill] {
        manifestEntries.indices.compactMap { position in
            guard manifestEntries[position].placeholderBill.billStatus.isPassedOutcome else { return nil }
            let entry = manifestEntries[position]
            // The placeholder's own date (`storedAt`), read when the entries were made.
            return PassedBill(position: position, date: entry.updatedAtDate ?? .distantPast, bill: entry.placeholderBill)
        }
    }

    /// Whether `bill` is on something `profile` follows or has a priority, which may have run out: what
    /// `Bill.matchesPriorityAwareSubscription` can be true of.
    nonisolated static func mayBeFollowed(_ bill: Bill, by profile: UserProfile) -> Bool {
        bill.isPriority || bill.matchesSubscribedInterests(profile)
    }

    /// The loaded bills that have a row, which are the only rows read.
    nonisolated static func loadedPassedRows(
        in manifestEntries: [ManifestEntry],
        followedBy profile: UserProfile,
        rowPositions: ManifestRowPositions,
        billsByGuid: [String: Bill],
        billsByID: [UUID: Bill]
    ) -> LoadedPassedBills {
        var candidates = Set(rowPositions.unindexed)
        candidates.formUnion(billsByID.keys.compactMap { rowPositions.byBillID[$0] })
        candidates.formUnion(billsByGuid.keys.compactMap { rowPositions.byBillID[UUID.deterministic(from: $0)] })

        var passed: [PassedBill] = []
        var loadedPositions = Set<Int>()
        for position in candidates {
            let entry = manifestEntries[position]
            guard let loaded = loadedBill(for: entry, billsByGuid: billsByGuid, billsByID: billsByID) else { continue }
            loadedPositions.insert(position)
            // The merge is most of the work and few bills need it: it takes its status, its topic, its life areas and
            // its members from the row and the copy, so a bill is on the list only when one of them could be.
            guard entry.placeholderBill.billStatus.isPassedOutcome || loaded.billStatus.isPassedOutcome,
                  mayBeFollowed(entry.placeholderBill, by: profile) || mayBeFollowed(loaded, by: profile) else { continue }
            let bill = mergedBillPreservingExistingContext(incoming: entry.placeholderBill, existing: loaded, source: .manifestRow)
            guard bill.billStatus.isPassedOutcome, bill.matchesPriorityAwareSubscription(profile) else { continue }
            passed.append(PassedBill(position: position, date: bill.boardSortDate, bill: bill))
        }
        return LoadedPassedBills(bills: passed, loadedPositions: loadedPositions)
    }

    /// The loaded bills the manifest lacks. They come after its `rowCount` rows, as in `searchableBills()`.
    nonisolated static func passedBillsWithoutRow(
        in bills: [Bill],
        followedBy profile: UserProfile,
        rowPositions: ManifestRowPositions,
        rowCount: Int
    ) -> [PassedBill] {
        bills.indices.compactMap { index in
            guard bills[index].billStatus.isPassedOutcome, rowPositions.byBillID[bills[index].id] == nil else { return nil }
            let bill = bills[index]
            guard bill.matchesPriorityAwareSubscription(profile) else { return nil }
            return PassedBill(position: rowCount + index, date: bill.boardSortDate, bill: bill)
        }
    }
}
