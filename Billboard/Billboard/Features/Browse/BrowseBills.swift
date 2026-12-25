import Foundation

/// The bills of the public files, made ready for the app's cards, search and bill page: the newest change first, by date
/// only.
nonisolated struct BrowseBills: Identifiable, Sendable {
    /// What one card stands for: a bill, or a pair of identical bills.
    nonisolated struct Card: Sendable {
        let bill: Bill
        /// The pair's two numbers, and the status of the one that got further.
        var companion: BillCompanionDisplay?
        /// When something last happened to the bill, or to either of the pair.
        let changedOn: Date?
    }

    /// A new one each time the list is made.
    let id = UUID()
    /// Every bill, both of a pair too.
    let bills: [Bill]
    /// The bill each card of the list is on (`card(for:)`), in its order. Empty for Search, which has an order of its own.
    let listed: [Bill]
    /// The pairs whose two bills are both here. The recent file can hold only one of a pair, and then what happened to
    /// the other isn't known, so that bill stands for itself.
    let companions: CompanionGroupIndex
    /// What each bill is found by, folded: what the signed-in Search reads, and Congress's short titles. Empty for the
    /// lists of Where bills stand, which nobody searches.
    private let searchTexts: [UUID: String]
    private let positions: [String: Int]

    /// The bills of `files`. A bill in more than one is taken from the first.
    @concurrent
    static func make(from files: [PublicBillsService.Bills], isListed: Bool = true) async -> BrowseBills {
        BrowseBills(files, isListed: isListed)
    }

    init(_ files: [PublicBillsService.Bills], isListed: Bool = true, isSearched: Bool = true) {
        let rows = files.flatMap(\.bills)
        // The list can hold a bill a second time, under the guid of one of its text versions.
        let bills = BillsStore.deduplicateManifest(rows.map(BillsManifestItem.init(publicBill:)))
            .map(BillsStore.placeholderBill(from:))
            .sorted { left, right in
                let (leftDate, rightDate) = (left.storedAt ?? "", right.storedAt ?? "")
                return leftDate == rightDate ? (left.guid ?? "") < (right.guid ?? "") : leftDate > rightDate
            }
        let positions = Dictionary(
            bills.enumerated().compactMap { position, bill in Self.plainGuid(bill.guid).map { ($0, position) } },
            uniquingKeysWith: { first, _ in first }
        )
        let companions = CompanionGroupIndex(groups: files.flatMap(\.companionGroups).compactMap(BillCompanionGroup.init(dto:)).filter { group in
            group.memberGuids.allSatisfy { positions[$0] != nil }
        })
        let shortTitles = Dictionary(rows.map { ($0.guid, $0.shortTitles ?? []) }, uniquingKeysWith: { first, _ in first })

        self.bills = bills
        self.positions = positions
        self.companions = companions
        searchTexts = isSearched ? Dictionary(bills.map { bill in
            let titles = bill.guid.flatMap { shortTitles[$0] } ?? []
            return (bill.id, ([BillsSearch.searchableText(of: bill)] + titles.map(BillsSearch.fold)).joined(separator: "\n"))
        }, uniquingKeysWith: { first, _ in first }) : [:]
        listed = isListed ? companions.collapsed(bills) : []
    }

    /// The list's copy of the bill with `guid`, a text version's too.
    func bill(_ guid: String) -> Bill? {
        Self.plainGuid(guid).flatMap { positions[$0] }.map { bills[$0] }
    }

    /// The bills that match, one for each card (`card(for:)`), in Search's order.
    @MainActor
    func matches(_ query: BillsSearch.Query) -> [Bill] {
        BillsSearch.results(in: bills, query: query, companions: companions) { searchTexts[$0.id] ?? "" }
    }

    /// The card on `bill`. It reads dates, which takes about a second for every bill, so it is made only for the slips
    /// that are drawn. `now` decides whether a pair's Congress has ended.
    func card(for bill: Bill, now: Date = CongressCalendar.now()) -> Card {
        guard let group = companions.group(for: bill) else {
            return Card(bill: bill, changedOn: FlexibleISO8601.parse(bill.storedAt))
        }
        let members = group.memberGuids.compactMap { positions[$0] }.map { bills[$0] }
        return Card(
            bill: bill,
            companion: BillCompanionDisplay(group: group, statusLead: companions.statusLead(for: group, memberBills: members, now: now)),
            changedOn: members.compactMap { FlexibleISO8601.parse($0.storedAt) }.max()
        )
    }

    private static func plainGuid(_ guid: String?) -> String? {
        guid.flatMap(CompanionGroupIndex.plainGuid)
    }
}

nonisolated extension BillsManifestItem {
    /// A public bill as a row of the signed-in list, so both become a `Bill` the same way. It has no sponsors, theme scores
    /// or In the news mark.
    init(publicBill: UserAPIContractsV1.PublicBill) {
        self.init(
            guid: publicBill.guid,
            congress: publicBill.congress,
            billType: publicBill.billType,
            billID: publicBill.billNumber,
            updatedAt: publicBill.updatedAt,
            subCategories: publicBill.subCategories,
            lifeAreas: publicBill.lifeAreas,
            sponsors: [],
            cosponsors: [],
            title: publicBill.title,
            billStatus: publicBill.billStatus,
            vetoed: publicBill.vetoed == true ? true : nil,
            facts: Facts(
                isCommemorative: publicBill.isCommemorative == true ? true : nil,
                introducedDate: publicBill.introducedDate,
                passedHouseOn: publicBill.passedHouseOn,
                passedSenateOn: publicBill.passedSenateOn,
                latestAction: publicBill.latestAction.map { Facts.LatestAction(actionDate: $0.actionDate, text: $0.text) },
                stage: publicBill.stage,
                stageOn: publicBill.stageOn,
                lastFloorOn: publicBill.lastFloorOn
            )
        )
    }
}
