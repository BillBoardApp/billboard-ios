import Foundation

/// One Congress's bills from the public files, sorted by how far they got: the lists of Where bills stand for someone
/// without an account. Made off the main actor: a Congress has up to about 20,000 bills.
nonisolated struct BrowseStages: Sendable {
    /// What the lists were made from.
    nonisolated struct Source: Equatable, Sendable {
        let congress: Int
        /// Whether the Congress had ended when its list was tapped (`BrowseStageGroup.hasEnded`).
        let hasEnded: Bool
        /// The names of the recent file and the Congress's own.
        let files: [String]
    }

    let source: Source
    let bills: BrowseBills
    /// Each group's bills in the order they show, by their place in `bills`.
    let groups: [String: [BillStageLists.Place]]

    /// How many bills each group has.
    var counts: [String: Int] { groups.mapValues(\.count) }

    /// The bills of one of the House's lists, in its order.
    func bills(of week: HouseLists.Week) -> [Bill] {
        week.bills(companions: bills.companions, find: bills.bill)
    }

    /// Sorts the bills of `file`, a Congress's with `recent` already over it. Nil when the Congress's own file is from before
    /// its bills had stages: the index counts them as soon as they do, but the file can be 6 hours old. The few that `recent`
    /// gives a stage would look like all there are.
    @concurrent
    static func make(from file: PublicBillsService.Bills, under recent: PublicBillsService.Bills, source: Source) async -> BrowseStages? {
        let recentGuids = Set(recent.bills.map(\.guid))
        let older = file.bills.filter { !recentGuids.contains($0.guid) }
        guard older.isEmpty || older.contains(where: { BillStageLists.knows($0.stage) }) else { return nil }
        let bills = BrowseBills([file], isListed: false, isSearched: false)
        let now = CongressCalendar.time(whenCongress: source.congress, hasEnded: source.hasEnded)
        let lists = BillStageLists(bills.bills, companions: bills.companions, now: now)
        return lists.congresses.first { $0.number == source.congress }.map { BrowseStages(source: source, bills: bills, groups: $0.groups) }
    }
}

/// A list of Where bills stand as its row had it when it was tapped.
///
/// The public index says whether a Congress has ended, and can say so some minutes before or after this phone's clock
/// does. So the list opens as what its row went by: its words, its bills and their stamps then agree, also when the index
/// moves on during the download. When someone comes back to the list later, it goes by the index again (`onceEnded`).
protocol BrowseStagesList: Hashable {
    var congress: Int { get }
    var hasEnded: Bool { get }
    /// The list its bills are in when the Congress ends; nil when there is none.
    var onceEnded: Self? { get }
}

/// One of the House's weekly lists. They are of the Congress in office only, and stop counting when it ends.
struct BrowseHouseList: BrowseStagesList {
    let congress: Int
    let week: HouseLists.Week
    var hasEnded: Bool { false }
    var onceEnded: BrowseHouseList? { nil }
}

/// The bills of a group.
struct BrowseStageGroup: BrowseStagesList {
    let congress: Int
    let hasEnded: Bool
    let group: UserAPIContractsV1.BillStageGroupEntry

    /// The group its bills are in when the Congress ends. The table gives every stage of a group the same one. Nil for a
    /// Congress that has ended.
    var onceEnded: BrowseStageGroup? {
        let table = UserAPIContractsV1.billStageTable
        guard !hasEnded, let ended = table.stages.first(where: { $0.group == group.group })?.endedGroup else { return nil }
        return table.endedGroups.first { $0.group == ended }.map { BrowseStageGroup(congress: congress, hasEnded: true, group: $0) }
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(congress)
        hasher.combine(hasEnded)
        hasher.combine(group.group)
    }
}
