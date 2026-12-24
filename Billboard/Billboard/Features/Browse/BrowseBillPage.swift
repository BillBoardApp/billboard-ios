import SwiftUI

/// One bill for someone without an account: the signed-in page's own sections in their order, read-only.
///
/// Left out, because each needs an account: the vote buttons, Your vote, Watch, the results (a line says why) and the
/// user's own members. Left out for now: In Congress, the two blocks of a pair of identical bills, which reads the
/// signed-in stores. How Congress voted reads both bills of a pair here too.
struct BrowseBillPage: View {
    let guid: String
    @ObservedObject var store: BrowseStore

    @State private var load: BrowseStore.BillLoad?
    @State private var attempt = 0

    var body: some View {
        Group {
            switch load {
            case .ready(let bill):
                BrowseBillDocument(content: bill)
            case .notFound:
                BillDetailMissingBillView(content: .notFound, retry: retry)
            case .failed(let message):
                BillDetailMissingBillView(content: .failed(message), retry: retry)
            case .closed:
                BillDetailLoadErrorView(title: BrowseCopy.closed, message: "", retry: retry)
            case .cancelled, nil:
                BillDetailLoadingView()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .glassNavigationBar()
        .task(id: attempt) {
            let last = load
            // Once: coming back to the page keeps what was read.
            if case .ready = last { return }
            load = nil
            if case .closed = last { await store.load() }
            load = await store.bill(guid)
        }
    }

    private func retry() {
        attempt += 1
    }
}

/// The page's document (`BrowseBillPage`).
struct BrowseBillDocument: View {
    let content: BrowseBill

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// Where the bill's title ends: the bar shows "Bill" once it has scrolled under it.
    @State private var titleBottom: CGFloat = 0

    private var bill: Bill { content.bill }

    /// The section right under the front matter's double rule, which draws no rule of its own.
    private enum LeadSection {
        case sponsor, whyItMatters, breakdown, results
    }

    private var leadSection: LeadSection {
        if BillSponsorSection.isShown(for: bill, isReadOnly: true) { return .sponsor }
        if BillSoWhatSection.isShown(for: bill) { return .whyItMatters }
        if bill.billBreakdown?.hasContent == true || !bill.summary.isEmpty { return .breakdown }
        return .results
    }

    /// The signed-in page's front matter, with a pair's date as its card has it.
    static func frontMatter(of content: BrowseBill) -> BillFrontMatter.Content {
        var front = BillFrontMatter.Content(bill: content.bill, companion: content.companion)
        front.lastUpdated = content.changedOn
        return front
    }

    var body: some View {
        let lead = leadSection
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                BillFrontMatter(Self.frontMatter(of: content)) { titleBottom = $0 }
                BillSponsorSection(bill: bill, showsRule: lead != .sponsor, isReadOnly: true)
                BillSoWhatSection(bill: bill, showsRule: lead != .whyItMatters)
                if let breakdown = bill.billBreakdown, breakdown.hasContent {
                    BillBreakdownSection(breakdown: breakdown, showsRule: lead != .breakdown, aiNote: ReportProblem.BillReference(bill: bill))
                } else if !bill.summary.isEmpty {
                    BillSummarySection(summary: bill.summary, showsRule: lead != .breakdown, aiNote: ReportProblem.BillReference(bill: bill))
                }
                BrowseResultsClosedSection(showsRule: lead != .results)
                BillOfficialVotesSection(bill: bill, userStateCode: "", userDistrictValue: "", companions: content.others, isReadOnly: true)
                BillCommitteesSection(bill: bill)
                BillActionsSection(bill: bill)
                BillLinkSection(bill: bill)
            }
            .padding(.bottom, BillboardStyle.Space.s)
            .coordinateSpace(.named(BillFrontMatter.pageSpace))
        }
        .modifier(DocumentInlineTitle(title: BillDetail.inlineTitle, titleBottom: titleBottom))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let shareURL {
                    shareButton(shareURL)
                }
            }
        }
        .background(BillboardColors.document.ignoresSafeArea())
        .accessibilityIdentifier("browse.bill")
    }

    /// A pair of identical bills is shared by the House bill, as on the signed-in page.
    private var shareURL: URL? {
        content.shareGuid.flatMap { BillShareURLBuilder.shareURL(forBillGuid: $0) }
    }

    private func shareButton(_ url: URL) -> some View {
        ShareLink(item: url, subject: Text(bill.title), message: Text("Take a look at this bill on Billboard.")) {
            Image(systemName: "square.and.arrow.up")
                .foregroundStyleIfSet(DocumentToolbarGlyph.color(
                    dark: colorScheme == .dark,
                    increaseContrast: colorSchemeContrast == .increased,
                    reduceTransparency: reduceTransparency
                ))
        }
        .accessibilityLabel("Share bill")
        .documentToolbarLargeContent("Share bill", systemImage: "square.and.arrow.up")
    }
}

/// Where the signed-in page has Results: why there are none to see.
struct BrowseResultsClosedSection: View {
    var showsRule = true

    var body: some View {
        RecordSection(VoteResultsFormatting.sectionTitle, showsRule: showsRule) {
            Text(BrowseCopy.resultsClosed)
                .textRole(.body)
                .foregroundStyle(BillboardColors.secondaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("browse.resultsClosed")
        }
    }
}
