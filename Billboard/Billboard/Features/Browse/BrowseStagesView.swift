import SwiftUI

/// The row that opens Where bills stand, in Browse and on its Search screen. The caller shows it only while the public
/// files have stages (`BrowseStore.stageCongresses`).
struct BrowseStagesEntry: View {
    let identifier: String

    var body: some View {
        RollSheet {
            NavigationLink(value: SignedOutRoute.billStages) {
                RollLinkRow(title: BillStagesScreen.title)
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityIdentifier(identifier)
        }
    }
}

/// Where bills stand without an account: the signed-in screen's own content (`BillStagesContent`) with the counts of the
/// public index, so they are there at once, before any large file is downloaded.
struct BrowseStagesScreen: View {
    @ObservedObject var store: BrowseStore
    @State private var pickedCongress: Int?

    var body: some View {
        BrowseStagesPage(title: BillStagesScreen.title, isClosed: store.isClosed, load: store.loadIfNeeded, retry: retry) {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
                if let problem = store.problem {
                    BrowseNotice(text: problem, onRetry: retry)
                }
                if store.stageCongresses.isEmpty {
                    // The files lost their stages with the screen open.
                    RecordNotice(.nothingYet, title: "Nothing here yet")
                } else {
                    BillStagesContent(
                        congresses: store.stageCongresses,
                        pickedCongress: $pickedCongress,
                        coverage: .everyBill,
                        onRetry: retry,
                        houseLists: { congress in
                            HouseListRows { store.count(of: BrowseHouseList(congress: congress.number, week: $0)) } link: { week, row in
                                NavigationLink(value: SignedOutRoute.houseList(BrowseHouseList(congress: congress.number, week: week))) { row }
                            }
                        }
                    ) { congress, group, row in
                        NavigationLink(value: SignedOutRoute.billStageGroup(
                            BrowseStageGroup(congress: congress.number, hasEnded: congress.hasEnded, group: group)
                        )) { row }
                    }
                }
            }
        }
        // Going back from a list leads to the groups it was opened from, also when a new Congress got its first bills
        // meanwhile. Until a list is opened, or a Congress picked, the newest one shows.
        .onDisappear { pickedCongress = pickedCongress ?? store.stageCongresses.first?.number }
    }

    private func retry() {
        Task { await store.load() }
    }
}

/// The bills of one group, each with the day of its latest step.
struct BrowseStageGroupScreen: View {
    /// The list as its row had it when it was tapped.
    let list: BrowseStageGroup
    @ObservedObject var store: BrowseStore

    var body: some View {
        BrowseStagesListPage(tapped: list, store: store, title: { $0.group.title }, sentence: { $0.group.meaning }) { list, stages, limit in
            let places = stages.groups[list.group.group] ?? []
            let shown = places.prefix(limit)
            let bills = shown.map { stages.bills.bills[$0.position] }
            let latestSteps = Dictionary(zip(bills.map(\.id), shown.map(\.latestStep)), uniquingKeysWith: { first, _ in first })
            return .init(bills: bills, latestSteps: latestSteps, total: places.count)
        }
    }

    /// The card on `bill`, with the day the list is sorted by, if it goes by one. Its stamp goes by the list's word on whether
    /// the Congress has ended, not by the phone's clock.
    static func content(of bill: Bill, in stages: BrowseStages, latestStep: String?) -> BillSlipContent {
        let now = CongressCalendar.time(whenCongress: stages.source.congress, hasEnded: stages.source.hasEnded)
        var content = BrowseBillCards.content(of: stages.bills.card(for: bill, now: now), now: now)
        content.latestStep = latestStep
        return content
    }
}

/// The bills of one of the House's lists, in its order, with their usual dates. What shows is the list as it is now, and
/// nothing once it no longer counts.
struct BrowseHouseListScreen: View {
    let list: BrowseHouseList
    @ObservedObject var store: BrowseStore

    @Environment(\.houseLists) private var houseLists

    var body: some View {
        let current = houseLists.weeks().first { $0.id == list.week.id }
        BrowseStagesListPage(
            tapped: list, store: store, title: { _ in (current ?? list.week).title() }, barTitle: BillStagesScreen.title, sentence: { _ in HouseLists.meaning }
        ) { _, stages, limit in
            let bills = current.map(stages.bills(of:)) ?? []
            return .init(bills: Array(bills.prefix(limit)), latestSteps: nil, total: bills.count)
        }
    }
}

/// A list of Where bills stand, 50 bills at a time, as the signed-in one looks (`BillCollectionList`), each opening its
/// read-only page. Its Congress's file, which is large, is downloaded when the list opens, not before.
///
/// The count in its head is of the bills it holds, so it is right for what is on the screen. The server counts anew every
/// time, but writes a Congress's file at most every 6 hours, so the row's own count can be a few bills off; the row takes
/// this list's count over (`BrowseStore.stageCongresses`), so the two agree on the way back.
private struct BrowseStagesListPage<List: BrowseStagesList>: View {
    struct Listed {
        /// The first bills of the list.
        var bills: [Bill] = []
        /// The day of each bill's latest step, on a list that goes by it.
        var latestSteps: [UUID: String]?
        /// How many bills the list has.
        var total = 0
    }

    /// The list as its row had it when it was tapped.
    let tapped: List
    @ObservedObject var store: BrowseStore
    let title: (List) -> String
    /// The bar's title, for a list whose own is too long for it.
    var barTitle: String?
    /// What the list holds.
    let sentence: (List) -> String
    /// The first `limit` bills of the list that shows.
    let listed: (_ list: List, _ stages: BrowseStages, _ limit: Int) -> Listed

    @State private var coverage: BillsSearch.Coverage = .loading
    @State private var limit = BillsSearchView.resultPageSize
    /// How often the list was loaded: when it opened, and each time someone came back to it.
    @State private var loads = 0

    /// The list that shows: the one that was tapped, and when someone comes back to it, the one its bills are in by then.
    private var list: List { loads > 1 ? store.current(tapped) : tapped }

    var body: some View {
        let list = list
        let stages = store.stages(for: list)
        let listed = stages.map { listed(list, $0, limit) } ?? Listed()
        BrowseStagesPage(title: barTitle ?? title(list), isClosed: store.isClosed, load: { await load() }, retry: retry) {
            BillCollectionList(
                title: title(list),
                sentence: sentence(list),
                emptyTitle: BillStageGroupScreen.emptyTitle,
                showMoreIdentifier: "billStages.showMore",
                bills: listed.bills,
                total: listed.total,
                limit: limit,
                coverage: coverage(of: stages),
                loadingText: BillStagesScreen.loadingText,
                onRetry: retry,
                onShowMore: { limit += BillsSearchView.resultPageSize }
            ) { bill in
                if let stages {
                    let latestStep = listed.latestSteps.map { $0[bill.id] ?? "" }
                    BrowseBillCard(content: BrowseStageGroupScreen.content(of: bill, in: stages, latestStep: latestStep), guid: bill.guid)
                }
            }
        }
    }

    private func retry() {
        Task { await load(isRetry: true) }
    }

    private func load(isRetry: Bool = false) async {
        loads += 1
        // A list that is whole stays as it is while a newer one comes in, such as on the way back from a bill.
        if isRetry || coverage != .everyBill { coverage = .loading }
        if let result = await store.loadStages(for: tapped, isRetry: isRetry, isBack: loads > 1) { coverage = result }
    }

    /// The bills can be gone though the last load brought every one: browsing was switched off meanwhile, or the Congress
    /// ended. The list is then loading, and doesn't say that it has none.
    private func coverage(of stages: BrowseStages?) -> BillsSearch.Coverage {
        guard let stages else { return coverage == .everyBill ? .loading : coverage }
        return store.isNewest(stages) ? .everyBill : coverage
    }
}

/// The page both screens are on, as the signed-in ones look. It loads each time it shows, and when someone comes back to
/// the app: the counts and the bills may have moved on, or browsing been switched off.
private struct BrowseStagesPage<Content: View>: View {
    let title: String
    let isClosed: Bool
    let load: () async -> Void
    let retry: () -> Void
    @ViewBuilder let content: Content

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            Group {
                if isClosed {
                    BrowseNotice(text: BrowseCopy.closed, onRetry: retry)
                } else {
                    content
                }
            }
            .padding(.horizontal, BillsSearchLayout.gutter)
            .padding(.top, BillboardStyle.Space.l)
            .padding(.bottom, BillboardStyle.Space.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(BillboardColors.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .glassNavigationBar()
        .task { await load() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await load() }
        }
    }
}
