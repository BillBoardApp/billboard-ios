import Combine
import SwiftUI

/// The row that opens Where bills stand, on the Bills tab and under Search's lists. The caller shows it only once the
/// bill list has stages (`BillsStore.hasBillStages`).
struct BillStagesEntry: View {
    let identifier: String

    var body: some View {
        RollSheet {
            NavigationLink {
                BillStagesScreen()
            } label: {
                RollLinkRow(title: BillStagesScreen.title)
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityIdentifier(identifier)
        }
    }
}

// MARK: - The screen

/// Where bills stand: every bill of a Congress sorted by how far it got, on a screen of its own (a project decision,
/// 2026-12-22). The groups, their order and their words are the shared stage table's; each opens its bills. Never sorted
/// by votes or party. The House's weekly lists are above the groups, and none of them.
///
/// It loads every bill, as Search's Passed list does, and shows no count until they are all in.
struct BillStagesScreen: View {
    static let title = "Where bills stand"
    static let loadingText = "Loading bills…"

    @EnvironmentObject private var billsStore: BillsStore
    @EnvironmentObject private var appState: AppState
    @StateObject private var model = BillStagesModel()
    @State private var coverage: BillsSearch.Coverage = .loading
    /// The Congress picked in the menu; the newest until one is.
    @State private var pickedCongress: Int?

    var body: some View {
        ScrollView {
            BillStagesContent(
                congresses: model.congresses,
                pickedCongress: $pickedCongress,
                // Loading until every bill is sorted too: the counts come only then.
                coverage: model.isWhole ? .everyBill : billsStore.hasFullManifestCoverage ? .loading : coverage,
                onRetry: {
                    Task { await BillsSearchView.loadEveryBill(billsStore, historyWindow: appState.sessionBillboardHistoryWindow, coverage: $coverage) }
                },
                houseLists: { _ in
                    HouseListRows { model.isWhole ? model.list(of: $0, limit: 0).total : nil } link: { week, row in
                        NavigationLink { HouseListScreen(model: model, week: week) } label: { row }
                    }
                }
            ) { congress, group in
                BillStageGroupScreen(model: model, congress: congress, group: group)
            }
            .padding(.horizontal, BillsSearchLayout.gutter)
            .padding(.top, BillboardStyle.Space.l)
            .padding(.bottom, BillboardStyle.Space.xxl)
        }
        .background(BillboardColors.background.ignoresSafeArea())
        .navigationTitle(Self.title)
        .navigationBarTitleDisplayMode(.inline)
        .glassNavigationBar()
        .modifier(BillStagesLoading(model: model, coverage: $coverage))
    }
}

/// A Congress in the menu of Where bills stand, with how many bills each group of the stage table has.
struct BillStagesCongress {
    /// 119 for the 119th.
    let number: Int
    let hasEnded: Bool
    /// Nil until every bill is in: the bills on the phone alone give too low a count.
    let counts: [String: Int]?

    /// "119th Congress".
    var title: String { "\(SpokenForm.ordinal(number)) Congress" }
}

/// What Where bills stand shows: the menu of Congresses, the notice while every bill isn't in, the House's lists and the
/// groups. Without the stores, so Browse shows the counts of the public index the same way.
struct BillStagesContent<HouseRows: View, RowLink: View>: View {
    /// The newest first, at least one.
    let congresses: [BillStagesCongress]
    @Binding var pickedCongress: Int?
    let coverage: BillsSearch.Coverage
    let onRetry: () -> Void
    /// The House's lists (`HouseListRows`), for the Congress in office only.
    @ViewBuilder let houseLists: (_ congress: BillStagesCongress) -> HouseRows
    /// The link around the row of a group of the shown Congress, which opens its bills.
    @ViewBuilder let link: (_ congress: BillStagesCongress, _ group: UserAPIContractsV1.BillStageGroupEntry, _ row: RollLinkRow) -> RowLink

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
            if let congress = congresses.first(where: { $0.number == pickedCongress }) ?? congresses.first {
                RecordMenuField(
                    label: "Congress",
                    selection: Binding(get: { congress.number }, set: { pickedCongress = $0 }),
                    options: congresses.map { .init(value: $0.number, title: $0.title) },
                    showsLabel: false,
                    identifier: "billStages.congress"
                )

                BillsSearchCoverageNotice(coverage: coverage, loadingText: BillStagesScreen.loadingText, onRetry: onRetry)

                if !congress.hasEnded { houseLists(congress) }

                groups(of: congress)
            }
        }
    }

    private func groups(of congress: BillStagesCongress) -> some View {
        RollSheet {
            RollRows(UserAPIContractsV1.billStageTable.groups(hasEnded: congress.hasEnded).map(Row.init)) { _, row in
                let count = congress.counts?[row.group.group]
                link(congress, row.group, RollLinkRow(
                    title: row.group.title,
                    subtitle: row.group.meaning,
                    figure: count.map { BillsSearchView.figure($0) },
                    spokenFigure: count.map { BillsSearchList.spokenCount($0) }
                ))
                .buttonStyle(RowButtonStyle())
                .accessibilityIdentifier("billStages.group.\(row.group.group)")
            }
        }
    }

    private struct Row: Identifiable {
        let group: UserAPIContractsV1.BillStageGroupEntry
        var id: String { group.group }
    }
}

extension BillStagesContent {
    /// Each group opens `destination`, on a stack that doesn't go by values.
    init<Destination: View>(
        congresses: [BillStagesCongress],
        pickedCongress: Binding<Int?>,
        coverage: BillsSearch.Coverage,
        onRetry: @escaping () -> Void,
        @ViewBuilder houseLists: @escaping (_ congress: BillStagesCongress) -> HouseRows = { _ in EmptyView() },
        @ViewBuilder destination: @escaping (_ congress: Int, _ group: UserAPIContractsV1.BillStageGroupEntry) -> Destination
    ) where RowLink == NavigationLink<RollLinkRow, Destination> {
        self.init(congresses: congresses, pickedCongress: pickedCongress, coverage: coverage, onRetry: onRetry, houseLists: houseLists) { congress, group, row in
            NavigationLink { destination(congress.number, group) } label: { row }
        }
    }
}

// MARK: - A group's bills

/// The bills of one group, each with the day of its latest step.
struct BillStageGroupScreen: View {
    static let emptyTitle = "No bills here yet."

    @ObservedObject var model: BillStagesModel
    let congress: Int
    let group: UserAPIContractsV1.BillStageGroupEntry

    var body: some View {
        BillStagesListPage(model: model, title: group.title, sentence: group.meaning) { limit in
            model.list(of: group.group, congress: congress, limit: limit)
        }
    }
}

/// The page of a list that Where bills stand opens, 50 bills at a time, as Search's Passed list looks
/// (`BillCollectionList`). Opened before every bill is in, it shows the ones already on the phone, with no count and without
/// saying that there are none.
struct BillStagesListPage: View {
    @ObservedObject var model: BillStagesModel
    let title: String
    /// The bar's title, for a list whose own is too long for it.
    var barTitle: String?
    /// What the list holds.
    let sentence: String
    /// The list's first `limit` bills.
    let list: (_ limit: Int) -> BillStagesModel.BillList

    @EnvironmentObject private var billsStore: BillsStore
    @EnvironmentObject private var appState: AppState
    @State private var coverage: BillsSearch.Coverage = .loading
    @State private var limit = BillsSearchView.resultPageSize

    var body: some View {
        let list = list(limit)
        let bills = billsStore.bills(ofRows: list.rows)
        let latestSteps = list.latestSteps.map { Dictionary(zip(bills.map(\.id), $0), uniquingKeysWith: { first, _ in first }) }
        ScrollView {
            BillCollectionList(
                title: title,
                sentence: sentence,
                emptyTitle: BillStageGroupScreen.emptyTitle,
                showMoreIdentifier: "billStages.showMore",
                bills: bills,
                total: list.total,
                limit: limit,
                coverage: list.isWhole ? .everyBill : billsStore.hasFullManifestCoverage ? .loading : coverage,
                loadingText: BillStagesScreen.loadingText,
                onRetry: {
                    Task { await BillsSearchView.loadEveryBill(billsStore, historyWindow: appState.sessionBillboardHistoryWindow, coverage: $coverage) }
                },
                onShowMore: { limit += BillsSearchView.resultPageSize }
            ) { BillCollectionRow(bill: $0) }
            .padding(.horizontal, BillsSearchLayout.gutter)
            .padding(.top, BillboardStyle.Space.l)
            .padding(.bottom, BillboardStyle.Space.xxl)
            // A companion group's entry shows both numbers.
            .environment(\.billCardCompanions, BillCompanionDisplay.lookup(for: bills, in: billsStore))
            .environment(\.billCardLatestSteps, latestSteps)
        }
        .background(BillboardColors.background.ignoresSafeArea())
        .navigationTitle(barTitle ?? title)
        .navigationBarTitleDisplayMode(.inline)
        .glassNavigationBar()
        .modifier(BillStagesLoading(model: model, coverage: $coverage))
    }
}

// MARK: - Sorting the store's bills

/// Loads every bill and keeps `model` sorted from them while a screen of Where bills stand shows. Each screen needs its
/// own: the tasks of the one under it end when it is covered.
private struct BillStagesLoading: ViewModifier {
    let model: BillStagesModel
    @Binding var coverage: BillsSearch.Coverage

    @EnvironmentObject private var billsStore: BillsStore
    @EnvironmentObject private var appState: AppState

    func body(content: Content) -> some View {
        content
            .task(id: billsStore.hasFullManifestCoverage) {
                await BillsSearchView.loadEveryBill(billsStore, historyWindow: appState.sessionBillboardHistoryWindow, coverage: $coverage)
            }
            .task(id: BillStagesModel.Source(billsStore)) {
                await model.sort(billsStore)
            }
    }
}

/// The store's bill list sorted for Where bills stand and the lists it opens, off the main actor: there are about
/// 20,000 bills. They are sorted again only when the list changes, never after a vote.
@MainActor
final class BillStagesModel: ObservableObject {
    /// What the lists are made from.
    struct Source: Equatable {
        /// `BillsStore.SearchVersion.manifest`.
        let manifest: Int
        let companions: CompanionGroupIndex
        let isEveryBill: Bool
        /// It changes when a Congress ends, which moves that Congress's bills to other groups.
        let currentCongress: Int

        init(_ store: BillsStore) {
            manifest = store.searchVersion.manifest
            companions = store.companionGroupIndex
            isEveryBill = store.hasFullManifestCoverage
            currentCongress = CongressCalendar.currentCongress()
        }
    }

    private struct Sorted {
        let source: Source
        /// The rows the places in `lists` are of: the store's may have changed since.
        let rows: [BillsStore.ManifestEntry]
        let lists: BillStageLists
        /// Where each bill is in `rows`, by its plain guid.
        let positions: [String: Int]
    }

    @Published private var sorted: Sorted?

    /// Whether every bill was in to sort, so what shows is whole. So is a full list without stages, which has no counts.
    var isWhole: Bool { sorted?.source.isEveryBill ?? false }

    /// The Congresses in the menu: the ones with bills, and the one in office until the bills are sorted.
    var congresses: [BillStagesCongress] {
        guard let sorted, !sorted.lists.congresses.isEmpty else {
            return [BillStagesCongress(number: CongressCalendar.currentCongress(), hasEnded: false, counts: nil)]
        }
        return sorted.lists.congresses.map {
            BillStagesCongress(number: $0.number, hasEnded: $0.hasEnded, counts: isWhole ? $0.counts : nil)
        }
    }

    /// The first bills of a group, or of one of the House's lists.
    struct BillList {
        var rows: [BillsStore.ManifestEntry] = []
        /// The day each of `rows` is sorted by (`BillStageLists.Place.latestStep`). Nil for the House's lists, which have an
        /// order of their own.
        var latestSteps: [String]?
        /// How many bills the list has.
        var total = 0
        /// Whether every bill was in to sort.
        var isWhole = false
    }

    /// The first `limit` bills of a group. Nothing, and not whole, for a group its Congress does not have: before the
    /// bills are sorted, or when the Congress ended with the list open.
    func list(of group: String, congress: Int, limit: Int) -> BillList {
        guard let sorted, let places = sorted.lists.congresses.first(where: { $0.number == congress })?.groups[group] else {
            return BillList()
        }
        let shown = places.prefix(limit)
        return BillList(rows: shown.map { sorted.rows[$0.position] }, latestSteps: shown.map(\.latestStep), total: places.count, isWhole: isWhole)
    }

    /// The first `limit` of the bills of the House's list for a week that the phone has. None when the list no longer counts
    /// (`week` is nil).
    func list(of week: HouseLists.Week?, limit: Int) -> BillList {
        guard let sorted, let week else { return BillList(isWhole: isWhole) }
        let positions = week.bills(companions: sorted.source.companions) { sorted.positions[$0] }
        return BillList(rows: positions.prefix(limit).map { sorted.rows[$0] }, total: positions.count, isWhole: isWhole)
    }

    /// Sorts the store's bills when they are not the ones sorted last. The lists stay as they are meanwhile.
    func sort(_ store: BillsStore) async {
        let source = Source(store)
        guard source != sorted?.source else { return }
        let rows = store.manifestRows
        let now = CongressCalendar.now()
        let (lists, positions) = await Task.detached(priority: .userInitiated) {
            let guids = rows.enumerated().compactMap { position, row in CompanionGroupIndex.plainGuid(row.item.guid).map { ($0, position) } }
            return (
                BillStageLists(rows.lazy.map(\.placeholderBill), companions: source.companions, now: now),
                Dictionary(guids, uniquingKeysWith: { first, _ in first })
            )
        }.value
        guard !Task.isCancelled else { return }
        sorted = Sorted(source: source, rows: rows, lists: lists, positions: positions)
    }
}
