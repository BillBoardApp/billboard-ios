import SwiftUI

/// Search without an account: every bill of every Congress the public files hold, found the way the signed-in Search finds
/// them (`BillsSearch`), and by Congress's short titles. The large files are downloaded when this screen opens, not before.
/// What someone searches for never leaves the phone.
struct BrowseSearchView: View {
    @ObservedObject var store: BrowseStore

    @State private var searchText: String
    @State private var query: BillsSearch.Query?
    @State private var results: [Bill] = []
    @State private var visibleCount = BillsSearchView.resultPageSize
    @FocusState private var isFieldFocused: Bool

    /// `searchText` starts the field with a search (render tests); the app opens it empty.
    init(store: BrowseStore, searchText: String = "") {
        self.store = store
        _searchText = State(initialValue: searchText)
    }

    /// What the results follow: the words, and the bills loaded so far.
    private struct Lookup: Equatable {
        let text: String
        let bills: UUID?
    }

    private var bills: BrowseBills? { store.everyBill ?? store.recent }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BillsSearchLayout.headToContent) {
                if store.isClosed {
                    BrowseNotice(text: BrowseCopy.closed, onRetry: retry)
                } else {
                    if query != nil {
                        if results.isEmpty {
                            SectionHeader("Search results")
                        } else {
                            BillsSearchResultsHeader(total: results.count, shown: min(results.count, visibleCount))
                        }
                    }
                    // Over the loading line, which goes away while someone reaches for the row.
                    if query == nil, !store.stageCongresses.isEmpty {
                        BrowseStagesEntry(identifier: "browse.search.billStages")
                    }
                    BillsSearchCoverageNotice(coverage: store.coverage, onRetry: retry)
                    if let query {
                        if let bills, !results.isEmpty {
                            BrowseBillCards(bills: results, list: bills, visibleCount: $visibleCount)
                        } else if store.coverage != .loading {
                            BillsSearchNoResults(query: query, coverage: store.coverage)
                        }
                    }
                }
            }
            .padding(.horizontal, BillsSearchLayout.gutter)
            .padding(.top, BillboardStyle.Space.l)
            .padding(.bottom, BillboardStyle.Space.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(BillboardColors.background.ignoresSafeArea())
        .navigationTitle("Search bills")
        .navigationBarTitleDisplayMode(.inline)
        .glassNavigationBar()
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: BillsSearchView.searchPrompt)
        .searchFocused($isFieldFocused)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled(true)
        .task(id: Lookup(text: searchText, bills: bills?.id)) { await lookUp() }
        .task { await store.loadEveryBill() }
        .onAppear {
            // People come here to search, so the keyboard is up at once. Not on the way back from a bill they searched for.
            if searchText.isEmpty { isFieldFocused = true }
        }
    }

    private func retry() {
        Task { await store.loadEveryBill(isRetry: true) }
    }

    /// Follows the field once typing pauses, as the signed-in Search does, and the bills as they come in.
    private func lookUp() async {
        guard let typed = BillsSearch.Query(searchText) else {
            query = nil
            results = []
            return
        }
        if typed != query {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            visibleCount = BillsSearchView.resultPageSize
        }
        results = bills?.matches(typed) ?? []
        query = typed
    }
}
