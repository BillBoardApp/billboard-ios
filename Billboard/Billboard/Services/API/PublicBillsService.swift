import Foundation

/// Reads the public bill files as the contract says to: the index, then the files it names, with the recent file's bills
/// over a Congress's. For people without an account, and with one for the House's weekly lists in the index
/// (`HouseListsStore`); nothing here knows about an account (`PublicBillsClient`).
///
/// A file's name changes with its contents, so a saved one is used until the index names another
/// (`PublicBillFilesCache`). One bill is never saved: what someone reads leaves no trace on the phone.
///
/// Off the main actor (`@concurrent`): a Congress's file has thousands of bills.
nonisolated struct PublicBillsService: Sendable {
    typealias Index = UserAPIContractsV1.PublicBillsIndex
    typealias Bills = UserAPIContractsV1.PublicBillsFile

    /// One bill, with the pair it is in when an identical bill was introduced in the other chamber.
    struct Answer: Sendable {
        let bill: Bill
        let companionGroup: BillCompanionGroup?
    }

    var client = PublicBillsClient()
    var files = PublicBillFilesCache()

    /// The index as the address has it now. It is saved once its list is here too (`keepNewIndex()`).
    @concurrent
    func index() async throws -> Index {
        let data = try await client.index()
        let index = try Self.decode(Index.self, from: data, label: "PublicBills index")
        try Task.checkCancellation()
        files.save(data, as: PublicBillFilesCache.newIndexName)
        keepNewIndex()
        return index
    }

    /// The index saved last; nil when there is none.
    @concurrent
    func savedIndex() async -> Index? {
        files.data(PublicBillFilesCache.indexName).flatMap { try? Self.decode(Index.self, from: $0, label: "PublicBills saved index") }
    }

    /// The bills something happened to in the last 4 weeks, of every Congress, the newest first.
    @concurrent
    func recentBills(in index: Index) async throws -> Bills {
        let bills = try await bills(inFile: index.recent.file)
        keepNewIndex()
        return bills
    }

    /// The same from the saved file alone; nil when `index` names another.
    @concurrent
    func savedRecentBills(in index: Index) async -> Bills? {
        savedBills(inFile: index.recent.file)
    }

    /// Every bill of one Congress, the newest first: its own file, up to 6 hours old, with `recent` over it.
    @concurrent
    func bills(of congress: UserAPIContractsV1.PublicBillsCongress, under recent: Bills) async throws -> Bills {
        Self.lay(recent, over: try await bills(inFile: congress.file), congress: congress.congress)
    }

    /// One bill, read now.
    @concurrent
    func bill(_ guid: String) async throws -> Answer {
        try await BillsService.decodePublicBill(from: client.bill(guid))
    }

    // MARK: Files

    /// Makes the index read last the saved one, and deletes the files it no longer names. Not before its recent file is
    /// saved: until then the older index and its list stay, so a start without a connection still has a list to show. One
    /// that switches browsing off has no list to wait for.
    private func keepNewIndex() {
        guard let data = files.data(PublicBillFilesCache.newIndexName),
              let index = try? Self.decode(Index.self, from: data, label: "PublicBills new index"),
              !index.browseEnabled || (PublicBillsFileName.isValid(index.recent.file) && files.has(index.recent.file)) else { return }
        files.save(data, as: PublicBillFilesCache.indexName)
        files.keepOnly(Set([PublicBillFilesCache.indexName, index.recent.file] + index.congresses.map(\.file)))
    }

    private func bills(inFile name: String) async throws -> Bills {
        if let saved = savedBills(inFile: name) { return saved }
        let data = try await client.file(name)
        let bills = try Self.decode(Bills.self, from: data, label: "PublicBills file")
        try Task.checkCancellation()
        files.save(data, as: name)
        return bills
    }

    /// The saved file; nil when there is none, or it no longer reads and has to be downloaded again.
    private func savedBills(inFile name: String) -> Bills? {
        guard PublicBillsFileName.isValid(name), let data = files.data(name) else { return nil }
        return try? Self.decode(Bills.self, from: data, label: "PublicBills saved file")
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data, label: String) throws -> T {
        do {
            return try APIDecoding.decode(type, from: data, label: label)
        } catch {
            throw PublicBillsError.unreadable
        }
    }

    /// `recent`'s bills of `congress` over that Congress's file, bill by bill, by guid: the recent file is the newer one.
    /// That goes for the pairs of identical bills too: one that the recent file no longer lists for a bill it holds is no
    /// longer a pair. The newest change first, then by guid, as the server orders each file. By date only, never by party
    /// or votes.
    static func lay(_ recent: Bills, over file: Bills, congress: Int) -> Bills {
        let newer = recent.bills.filter { $0.congress == String(congress) }
        let newerGuids = Set(newer.map(\.guid))
        let bills = (newer + file.bills.filter { !newerGuids.contains($0.guid) }).sorted { left, right in
            let (leftDate, rightDate) = (left.updatedAt ?? "", right.updatedAt ?? "")
            return leftDate == rightDate ? left.guid < right.guid : leftDate > rightDate
        }
        let pairs = recent.companionGroups.filter { $0.memberGuids.contains(where: newerGuids.contains) }
            + file.companionGroups.filter { !$0.memberGuids.contains(where: newerGuids.contains) }
        return Bills(bills: bills, companionGroups: pairs)
    }
}
