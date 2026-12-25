import Foundation

// MARK: - The bills Search looks through, by position

extension BillsStore {
    /// The bills of `searchableBills()`, each made only when it is asked for. A vote changes one of about 20,000, and
    /// making them all again after each one stopped the app.
    nonisolated struct SearchableBills: Sendable {
        /// The manifest's rows, which come first: the same ones, in the same places, for one `SearchVersion.manifest`.
        let rows: [ManifestEntry]
        /// The store's copy of each row it holds one of, by the row's position.
        let copies: [Int: Bill]
        /// The loaded bills the manifest lacks. They come after the rows.
        let withoutRow: [Bill]

        var count: Int { rows.count + withoutRow.count }

        /// The store's own copy of the bill at `position`, or nil for a row that is not loaded.
        func copy(at position: Int) -> Bill? {
            position < rows.count ? copies[position] : withoutRow[position - rows.count]
        }

        /// The bill at `position`, as `searchableBills()` gives it.
        func bill(at position: Int) -> Bill {
            guard position < rows.count else { return withoutRow[position - rows.count] }
            let row = rows[position].placeholderBill
            guard let copy = copies[position] else { return row }
            return mergedBillPreservingExistingContext(incoming: row, existing: copy, source: .manifestRow)
        }
    }

    /// The loaded bill of each row that has one, by the row's position. Only the rows a loaded bill can lead to are read.
    nonisolated static func loadedCopies(
        in manifestEntries: [ManifestEntry],
        rowPositions: ManifestRowPositions,
        billsByGuid: [String: Bill],
        billsByID: [UUID: Bill]
    ) -> [Int: Bill] {
        var candidates = Set(rowPositions.unindexed)
        candidates.formUnion(billsByID.keys.compactMap { rowPositions.byBillID[$0] })
        candidates.formUnion(billsByGuid.keys.compactMap { rowPositions.byBillID[UUID.deterministic(from: $0)] })

        var copies: [Int: Bill] = [:]
        for position in candidates {
            copies[position] = loadedBill(for: manifestEntries[position], billsByGuid: billsByGuid, billsByID: billsByID)
        }
        return copies
    }
}
