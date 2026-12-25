import SwiftUI

/// Browse bills: reading without an account. The bills of the last 4 weeks, the newest change first, Search for every
/// bill, and Where bills stand. A person comes here from Sign in and needs nothing: no account, no place, no permission.
///
/// It is not the tabs. None of their stores is made, and nothing signed in is asked for (`BrowseStore`), so a phone that
/// was signed in before shows nothing of that account. Under the navy bar like the other screens before the tabs.
struct BrowseBillsView: View {
    @ObservedObject var store: BrowseStore
    @State private var visibleCount = BillsSearchView.resultPageSize
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
                BrowseBillsHeader(lastChecked: store.lastChecked, isOld: store.isListOld)

                if store.isClosed {
                    BrowseNotice(text: BrowseCopy.closed, onRetry: retry)
                } else {
                    NavigationLink(value: SignedOutRoute.search) {
                        BillsSearchEntryLabel()
                    }
                    .buttonStyle(RowButtonStyle())
                    .accessibilityLabel("Search bills")
                    .accessibilityIdentifier("browse.searchEntry")
                    if !store.stageCongresses.isEmpty {
                        BrowseStagesEntry(identifier: "browse.billStages")
                    }
                    if let problem = store.problem {
                        BrowseNotice(text: problem, onRetry: retry)
                    }
                    if let bills = store.recent {
                        BrowseBillCards(bills: bills.listed, list: bills, visibleCount: $visibleCount)
                    } else if store.problem == nil {
                        CongressLoadingLine(text: "Getting the latest bills.")
                            .accessibilityIdentifier("browse.loading")
                    }
                }
            }
            .padding(.horizontal, BillsSearchLayout.gutter)
            .padding(.bottom, BillboardStyle.Space.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .refreshable { await store.load() }
        .billboardBackground()
        .preTabBar()
        .navigationTitle(BrowseCopy.title)
        .task { await store.loadIfNeeded() }
        .onChange(of: scenePhase) { _, phase in
            // Back in the app: the list may have moved on, or browsing been switched off.
            guard phase == .active else { return }
            Task { await store.loadIfNeeded() }
        }
    }

    private func retry() {
        Task { await store.load() }
    }
}

/// The title, who wrote the headlines, and how old the list is. The date is a quiet line, as on the bill page, and stands
/// out in ink with a clock when the list is old.
struct BrowseBillsHeader: View {
    let lastChecked: Date?
    var isOld = false

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
            PageTitle(title: BrowseCopy.title)
            VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
                Text(BrowseCopy.aiNote)
                    .textRole(.body)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let lastChecked {
                    listDate(lastChecked)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(BrowseCopy.spokenListDate(lastChecked))
                        .accessibilityIdentifier("browse.listDate")
                }
            }
            // In line with the title, which insets itself.
            .padding(.horizontal, BillboardStyle.Space.xs)
        }
        .padding(.bottom, BillboardStyle.Space.xs)
    }

    @ViewBuilder
    private func listDate(_ date: Date) -> some View {
        let text = BrowseCopy.listDate(date)
        if isOld {
            HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.xs) {
                Image(systemName: "clock")
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .textRole(.subheadline)
            .foregroundStyle(BillboardColors.primaryText)
        } else {
            Text(text)
                .textRole(.docket)
                .foregroundStyle(BillboardColors.dimText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Why there is no list, or none newer: the app's COULDN'T LOAD notice, with Try again.
struct BrowseNotice: View {
    let text: String
    let onRetry: () -> Void

    var body: some View {
        RecordNotice(
            .couldNotLoad,
            title: text,
            action: .init(title: "Try again", accessibilityIdentifier: "browse.retry", perform: onRetry)
        )
    }
}

/// The bills as the app's slips, a page at a time, each opening its read-only page. No topic tags: on a signed-in card they
/// say why the bill is on that person's list.
struct BrowseBillCards: View {
    /// The bill of each slip, from `list`.
    let bills: [Bill]
    let list: BrowseBills
    @Binding var visibleCount: Int

    static func content(of card: BrowseBills.Card, now: Date = CongressCalendar.now()) -> BillSlipContent {
        var content = BillSlipContent(bill: card.bill, profile: .placeholder(), companion: card.companion, now: now)
        content.lastUpdated = card.changedOn
        return content
    }

    var body: some View {
        let shown = bills.prefix(visibleCount)
        LazyVStack(alignment: .leading, spacing: BillsSearchLayout.slipSpacing) {
            ForEach(shown) { bill in
                BrowseBillCard(content: Self.content(of: list.card(for: bill)), guid: bill.guid)
            }
            if shown.count < bills.count {
                Button("Show \(BillsSearchView.moreResultsCount(total: bills.count, shown: shown.count)) more") {
                    visibleCount += BillsSearchView.resultPageSize
                }
                .buttonStyle(BillboardButtonStyle(kind: .secondary, fullWidth: true))
                .accessibilityIdentifier("browse.showMore")
            }
            if bills.isEmpty {
                RecordNotice(.nothingYet, title: "Nothing here yet")
            }
        }
    }
}

/// One slip, opening its bill's read-only page.
struct BrowseBillCard: View {
    let content: BillSlipContent
    let guid: String?

    var body: some View {
        NavigationLink(value: SignedOutRoute.bill(guid: guid ?? "")) {
            BillSlip(content: content)
        }
        .buttonStyle(RowButtonStyle())
    }
}
