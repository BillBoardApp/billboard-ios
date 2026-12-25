import Foundation

/// The bills of each Congress sorted by how far they got, for Where bills stand: the groups of the shared stage table
/// (`UserAPIContractsV1.billStageTable`) with their bills in order. The table says which group a stage belongs to, so
/// nothing here reads Congress's action codes or a bill's status.
///
/// A plain value made from plain bills, off the main actor: it knows no store, no account and no votes, so a reader
/// without an account can be shown the same lists from another source of bills.
nonisolated struct BillStageLists: Sendable {
    /// One Congress's lists.
    struct Congress: Sendable {
        /// 119 for the 119th.
        let number: Int
        /// Whether it has ended, which decides which of the table's two lists of groups applies.
        let hasEnded: Bool
        /// For each group of the table, the empty ones too, its bills in the order they show.
        let groups: [String: [Place]]

        /// How many bills each group has.
        var counts: [String: Int] { groups.mapValues(\.count) }
    }

    /// One bill of a group, or a pair of identical ones.
    struct Place: Equatable, Sendable {
        /// Where the bill is in the list the groups were sorted from.
        let position: Int
        /// The day the group is sorted by, YYYY-MM-DD: the later of the day it reached its stage and the last day a
        /// chamber took it up. A pair's is of the bill that got furthest. Empty when neither day is known.
        let latestStep: String
    }

    /// The first Congress whose bills Billboard covers in full; the list has a stray bill of an earlier one.
    static let firstCongress = 119

    /// The Congresses with bills, the newest first.
    let congresses: [Congress]

    /// Sorts `bills`:
    /// - a bill with no stage, or a stage the table does not have, is in no group;
    /// - a pair of identical bills counts once, in the group of the one whose stage comes first in the table, and shows
    ///   on the primary's bill, as everywhere in the app;
    /// - each group is newest first by the later of the day a bill reached its stage and the last day a chamber took it
    ///   up, with the ceremonial resolutions last. Bills of one day go by type and number. The order `bills` come in,
    ///   which puts the bills in the news first, votes and parties never count.
    init(
        _ bills: some Sequence<Bill>,
        companions: CompanionGroupIndex,
        now: Date = CongressCalendar.now()
    ) {
        let table = UserAPIContractsV1.billStageTable
        let ranks = Dictionary(table.stages.enumerated().map { ($1.stage, $0) }, uniquingKeysWith: { first, _ in first })
        var sorted: [Int: [Entry]] = [:]
        var pairs: [String: Pair] = [:]
        for (position, bill) in bills.enumerated() {
            guard let key = BillsStore.billIdentityKey(
                congress: bill.congress, billType: bill.billType, billID: bill.billID, guid: bill.guid
            ), let congress = Int(key.congress), congress >= Self.firstCongress else { continue }
            let facts = bill.manifestFacts
            let entry = facts?.stage.flatMap { ranks[$0] }.map { rank in
                Entry(
                    position: position,
                    rank: rank,
                    newestDay: [facts?.stageOn, facts?.lastFloorOn].compactMap(BillsManifestItem.Facts.calendarDay).max() ?? "",
                    isCeremonial: bill.isCeremonial,
                    type: Self.typeOrder[key.billType] ?? Self.typeOrder.count,
                    number: Int(key.billNumber) ?? .max
                )
            }
            if let group = companions.group(for: key) {
                let isPrimary = CompanionGroupIndex.identityKey(forGUID: group.primaryGuid) == key
                pairs[group.primaryGuid, default: Pair(congress: congress)].add(entry, position: position, isPrimary: isPrimary)
            } else if let entry {
                sorted[congress, default: []].append(entry)
            }
        }
        for pair in pairs.values {
            if let entry = pair.entry { sorted[pair.congress, default: []].append(entry) }
        }

        congresses = sorted.map { congress, entries in
            let hasEnded = CongressCalendar.hasEnded(congress, at: now)
            var groups = Dictionary(uniqueKeysWithValues: table.groups(hasEnded: hasEnded).map { ($0.group, [Place]()) })
            for entry in entries.sorted(by: Entry.isListedBefore) {
                let stage = table.stages[entry.rank]
                groups[hasEnded ? stage.endedGroup : stage.group, default: []]
                    .append(Place(position: entry.position, latestStep: entry.newestDay))
            }
            return Congress(number: congress, hasEnded: hasEnded, groups: groups)
        }.sorted { $0.number > $1.number }
    }

    /// Whether the table of this version has `stage`.
    static func knows(_ stage: String?) -> Bool {
        stage.map(knownStages.contains) ?? false
    }

    private static let knownStages = Set(UserAPIContractsV1.billStageTable.stages.map(\.stage))

    /// The order of the bill types among bills of one day, the website's.
    private static let typeOrder = Dictionary(
        uniqueKeysWithValues: ["hr", "s", "hjres", "sjres", "hconres", "sconres", "hres", "sres"].enumerated().map { ($1, $0) }
    )

    /// What sorts one bill.
    private struct Entry {
        var position: Int
        /// The place of its stage in the table: smaller is further along.
        let rank: Int
        /// YYYY-MM-DD, or empty when neither day is known: such a bill comes after the ones with a day.
        let newestDay: String
        let isCeremonial: Bool
        let type: Int
        let number: Int

        static func isListedBefore(_ a: Entry, _ b: Entry) -> Bool {
            if a.isCeremonial != b.isCeremonial { return b.isCeremonial }
            if a.newestDay != b.newestDay { return a.newestDay > b.newestDay }
            return (a.type, a.number) < (b.type, b.number)
        }
    }

    /// A pair of identical bills while its members are found.
    private struct Pair {
        let congress: Int
        /// The member that got furthest; the primary when both got as far.
        private var furthest: Entry?
        private var primaryPosition: Int?

        init(congress: Int) {
            self.congress = congress
        }

        mutating func add(_ entry: Entry?, position: Int, isPrimary: Bool) {
            if isPrimary { primaryPosition = position }
            guard let entry else { return }
            guard let furthest else {
                self.furthest = entry
                return
            }
            if entry.rank < furthest.rank || (entry.rank == furthest.rank && isPrimary) { self.furthest = entry }
        }

        /// The furthest member's place in the lists, on the primary's bill when the list has it.
        var entry: Entry? {
            guard var entry = furthest else { return nil }
            entry.position = primaryPosition ?? entry.position
            return entry
        }
    }
}

nonisolated extension UserAPIContractsV1.BillStageTable {
    /// The groups of a Congress, in the order they show, with their words.
    func groups(hasEnded: Bool) -> [UserAPIContractsV1.BillStageGroupEntry] {
        hasEnded ? endedGroups : groups
    }
}
