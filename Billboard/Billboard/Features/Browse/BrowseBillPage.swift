import SwiftUI

/// One bill for someone without an account: the signed-in page's own sections in their order, read-only.
///
/// The vote panel, Watch and the topic's Follow are here, and tapping any of them says that it needs an account: nothing is
/// cast or switched on. Left out: Your vote, the results (a line says why) and the user's own members. Left out for now: In
/// Congress, the two blocks of a pair of identical bills, which reads the signed-in stores. How Congress voted reads both
/// bills of a pair here too.
struct BrowseBillPage: View {
    let guid: String
    @ObservedObject var store: BrowseStore
    /// Yea, Nay, Abstain, Watch or Follow was tapped.
    let onNeedsAccount: () -> Void
    /// The bill is here, or there is no such bill.
    let onAnswered: () -> Void

    @State private var load: BrowseStore.BillLoad?
    @State private var attempt = 0

    var body: some View {
        Group {
            switch load {
            case .ready(let bill):
                BrowseBillDocument(content: bill, onNeedsAccount: onNeedsAccount)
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
            let answer = await store.bill(guid)
            load = answer
            switch answer {
            case .ready, .notFound: onAnswered()
            case .failed, .closed, .cancelled: break
            }
        }
    }

    private func retry() {
        attempt += 1
    }
}

/// The page's document (`BrowseBillPage`).
struct BrowseBillDocument: View {
    let content: BrowseBill
    let onNeedsAccount: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// Where the bill's title ends: the bar shows "Bill" once it has scrolled under it.
    @State private var titleBottom: CGFloat = 0

    private var bill: Bill { content.bill }

    /// The section right under the front matter's double rule, which draws no rule of its own.
    private enum LeadSection {
        case sponsor, whyItMatters, breakdown, watch
    }

    private var leadSection: LeadSection {
        if BillSponsorSection.isShown(for: bill, isReadOnly: true) { return .sponsor }
        if BillSoWhatSection.isShown(for: bill) { return .whyItMatters }
        if bill.billBreakdown?.hasContent == true || !bill.summary.isEmpty { return .breakdown }
        return .watch
    }

    /// The bill's topic, if it is one an account can follow.
    private var topic: String? {
        bill.subCategory.flatMap { TopicPickerModel.group(ofTopic: $0) == nil ? nil : $0 }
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
                BillFrontMatter(Self.frontMatter(of: content), guids: [bill.guid].compactMap { $0 } + content.others.map(\.guid)) {
                    titleBottom = $0
                }
                BillSponsorSection(bill: bill, showsRule: lead != .sponsor, isReadOnly: true)
                BillSoWhatSection(bill: bill, showsRule: lead != .whyItMatters)
                if let breakdown = bill.billBreakdown, breakdown.hasContent {
                    BillBreakdownSection(breakdown: breakdown, showsRule: lead != .breakdown, aiNote: ReportProblem.BillReference(bill: bill))
                } else if !bill.summary.isEmpty {
                    BillSummarySection(summary: bill.summary, showsRule: lead != .breakdown, aiNote: ReportProblem.BillReference(bill: bill))
                }
                BrowseWatchSection(topic: topic, showsRule: lead != .watch, onNeedsAccount: onNeedsAccount)
                BrowseResultsClosedSection()
                BillOfficialVotesSection(bill: bill, userStateCode: "", userDistrictValue: "", companions: content.others, isReadOnly: true)
                BillCommitteesSection(bill: bill)
                BillActionsSection(bill: bill)
                BillLinkSection(bill: bill)
            }
            .padding(.bottom, BillboardStyle.Space.s)
            .coordinateSpace(.named(BillFrontMatter.pageSpace))
        }
        .modifier(DocumentInlineTitle(title: BillDetail.inlineTitle, titleBottom: titleBottom))
        .modifier(BrowseVotePanel(onNeedsAccount: onNeedsAccount))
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

/// The signed-in page's vote panel, in its place at the bottom of the page. No vote is held or read, and every button only
/// says that voting needs an account.
private struct BrowseVotePanel: ViewModifier {
    let onNeedsAccount: () -> Void

    /// The page's bottom safe area without the panel, as `BillDetail` measures it.
    @State private var safeAreaBottom: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                BillVoteBar(
                    model: BillVoteBarModel(mode: .full, choice: nil),
                    onVote: { _ in onNeedsAccount() },
                    onVoteButton: onNeedsAccount,
                    onChange: {},
                    onCollapse: {}
                )
                .padding(.horizontal, BillVoteBar.sideMargin)
                .padding(.bottom, BillDetail.panelBottomPadding(safeAreaBottom: safeAreaBottom))
            }
            .overlay(alignment: .bottom) {
                PanelRimTapGuard(safeAreaBottom: safeAreaBottom)
            }
            .background {
                Color.clear
                    .ignoresSafeArea(.keyboard)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.safeAreaInsets.bottom
                    } action: { bottom in
                        safeAreaBottom = bottom
                    }
                    .accessibilityHidden(true)
            }
    }
}

/// Where the signed-in page has its Watch row (Your vote): Watch, and Follow for the bill's topic. Buttons, not the
/// signed-in switch: nothing can be on without an account.
struct BrowseWatchSection: View {
    let topic: String?
    var showsRule = true
    let onNeedsAccount: () -> Void

    static let watchTitle = "Watch"

    var body: some View {
        RecordSection(nil, showsRule: showsRule) {
            BrowseWatchRow(
                button: Self.watchTitle,
                spoken: "\(BillWatchCopy.rowTitle). \(BillWatchCopy.rowSubtitle)",
                identifier: "browse.watch",
                action: onNeedsAccount
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(BillWatchCopy.rowTitle)
                        .textRole(.body)
                        .foregroundStyle(BillboardColors.primaryText)
                    Text(BillWatchCopy.rowSubtitle)
                        .textRole(.caption)
                        .foregroundStyle(BillboardColors.dimText)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let topic {
                DottedRule()
                let follow = CongressFollowToolbarButton.title(isFollowing: false)
                BrowseWatchRow(button: follow, spoken: "\(follow) \(topic)", identifier: "browse.follow", action: onNeedsAccount) {
                    IndexTag(.topic(topic))
                }
            }
        }
    }
}

/// What a button is about, and the button, under it at the accessibility text sizes. VoiceOver stops once, on the button,
/// which says both.
private struct BrowseWatchRow<Subject: View>: View {
    let button: String
    let spoken: String
    let identifier: String
    let action: () -> Void
    @ViewBuilder let subject: Subject

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: BillboardStyle.Space.s))
            : AnyLayout(HStackLayout(spacing: BillboardStyle.Space.m))
        layout {
            subject
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            Button(button, action: action)
                .buttonStyle(BillboardButtonStyle(kind: .secondary))
                .accessibilityLabel(spoken)
                .accessibilityInputLabels([button, spoken])
                .accessibilityIdentifier(identifier)
        }
    }
}

/// Where the signed-in page has Results: why there are none to see.
struct BrowseResultsClosedSection: View {
    var body: some View {
        RecordSection(VoteResultsFormatting.sectionTitle) {
            Text(BrowseCopy.resultsClosed)
                .textRole(.body)
                .foregroundStyle(BillboardColors.secondaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("browse.resultsClosed")
        }
    }
}
