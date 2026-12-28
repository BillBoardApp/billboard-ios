import SwiftUI

/// "Where federal money goes", under How Congress works: what each dollar of a finished fiscal year was spent on, who
/// decides it, and the sources. An area opens its own page, and Everything else opens the smaller ones. Every name,
/// amount and law is the server's; the app rounds and formats (`SpendingShare`). It compares no years and no parties,
/// and never says whether money is well spent.
struct FederalSpendingView: View {
    @StateObject private var store: FederalSpendingStore

    init() {
        _store = StateObject(wrappedValue: FederalSpendingStore())
    }

    /// With a given store (tests give one with a fake service).
    init(store: @autoclosure @escaping () -> FederalSpendingStore) {
        _store = StateObject(wrappedValue: store())
    }

    var body: some View {
        FederalSpendingDocument(title: FederalSpendingCopy.title, docket: nil) {
            FederalSpendingPageContent(state: store.state) {
                Task { await store.refresh() }
            }
        }
        .task { await store.load() }
        .refreshable { await store.refresh() }
    }
}

/// The scrolling document every spending page is.
private struct FederalSpendingDocument<Content: View>: View {
    let title: String
    let docket: String?
    @ViewBuilder let content: Content

    var body: some View {
        CongressDocumentScroll(title: title, docket: docket) { content }
            .background(BillboardColors.document.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .glassNavigationBar()
    }
}

/// The first page under its title: the loading line, COULDN'T LOAD with Try again, or the figures.
struct FederalSpendingPageContent: View {
    let state: FederalSpendingStore.State
    let onRetry: () -> Void

    private typealias Copy = FederalSpendingCopy

    var body: some View {
        switch state {
        case .loading:
            RecordSection(nil, showsRule: false) {
                CongressLoadingLine(text: Copy.loading)
            }
        case .failed(let message):
            RecordSection(nil, showsRule: false) {
                RecordNotice(
                    .couldNotLoad,
                    title: Copy.couldNotLoadTitle,
                    message: message,
                    action: .init(title: Copy.tryAgain, accessibilityIdentifier: Copy.retryIdentifier, perform: onRetry)
                )
            }
        case .loaded(let spending):
            VStack(alignment: .leading, spacing: 0) {
                if let year = spending.year {
                    RecordSection(nil, showsRule: false) { whereItWent(year) }
                }
                if let whoDecides = spending.whoDecides {
                    RecordSection(Copy.whoDecidesTitle, showsRule: spending.year != nil) { shares(whoDecides) }
                }
                RecordSection(nil) {
                    FederalSpendingNote(Copy.rounded)
                    FederalSpendingNote(Copy.sources(spending))
                }
            }
        }
    }

    @ViewBuilder
    private func whereItWent(_ year: FederalSpending.Year) -> some View {
        FederalSpendingBody(Copy.intro(year))
        FederalSpendingNote(Copy.governmentYear)
        RollSheet {
            RollRows(year.leadingAreas) { _, area in
                FederalSpendingAreaLink(area: area, year: year)
            }
            if !year.smallerAreas.isEmpty {
                HairlineRule()
                NavigationLink {
                    FederalSpendingSmallerAreasView(year: year)
                } label: {
                    FederalSpendingRow(title: Copy.everythingElse, amountCents: year.smallerAreasCents, year: year)
                }
                .buttonStyle(RowButtonStyle())
                .accessibilityIdentifier(Copy.everythingElseIdentifier)
            }
            ForEach(year.areasBelowZero) { area in
                HairlineRule()
                FederalSpendingAreaLink(area: area, year: year)
            }
        }
        if year.areasBelowZero.contains(where: { $0.id == FederalSpending.Area.moneyThatComesBackID }) {
            FederalSpendingNote(Copy.moneyThatComesBack)
        }
    }

    @ViewBuilder
    private func shares(_ whoDecides: FederalSpending.WhoDecides) -> some View {
        let spoken = Copy.whoDecides(whoDecides, spoken: true)
        ForEach(Array(Copy.whoDecides(whoDecides).enumerated()), id: \.offset) { index, line in
            FederalSpendingBody(line)
                .accessibilityLabel(spoken[index])
        }
        FederalSpendingNote(Copy.whoDecidesYear(whoDecides.fiscalYear))
    }
}

/// Everything else: the smaller areas, their bars on the first page's scale.
struct FederalSpendingSmallerAreasView: View {
    let year: FederalSpending.Year

    var body: some View {
        FederalSpendingDocument(title: FederalSpendingCopy.everythingElse, docket: FederalSpendingCopy.fiscalYear(year.fiscalYear)) {
            FederalSpendingSmallerAreasContent(year: year)
        }
    }
}

struct FederalSpendingSmallerAreasContent: View {
    let year: FederalSpending.Year

    var body: some View {
        RecordSection(nil, showsRule: false) {
            FederalSpendingAmount(share: year.share(year.smallerAreasCents))
            RollSheet {
                RollRows(year.smallerAreas) { _, area in
                    FederalSpendingAreaLink(area: area, year: year)
                }
            }
            FederalSpendingNote(FederalSpendingCopy.rounded)
        }
    }
}

/// An area's page: its amount and share, Treasury's own name for it when that differs, what sets most of its money when
/// the server says, and the yearly spending laws that cover it. An area with no law listed has no such section: the
/// server lists only laws that were checked, so none listed does not mean there is none.
struct FederalSpendingAreaView: View {
    let area: FederalSpending.Area
    let year: FederalSpending.Year

    var body: some View {
        FederalSpendingDocument(title: area.name, docket: FederalSpendingCopy.fiscalYear(year.fiscalYear)) {
            FederalSpendingAreaContent(area: area, year: year)
        }
    }
}

struct FederalSpendingAreaContent: View {
    let area: FederalSpending.Area
    let year: FederalSpending.Year

    private typealias Copy = FederalSpendingCopy

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RecordSection(nil, showsRule: false) {
                FederalSpendingAmount(share: year.share(area.amountCents), namesShare: area.hasShare)
                if let note = Copy.note(on: area, fiscalYear: year.fiscalYear) {
                    FederalSpendingBody(note)
                }
                if let sourceName = Copy.sourceName(of: area) {
                    FederalSpendingNote(sourceName)
                }
                if let setBy = area.setBy, let areasSetBy = year.areasSetBy {
                    FederalSpendingBody(Copy.setBy(setBy))
                    FederalSpendingNote(Copy.setByYear(areasSetBy.fiscalYear))
                }
            }
            if !area.laws.isEmpty {
                RecordSection(Copy.lawsTitle) {
                    RollSheet {
                        RollRows(area.laws) { _, law in
                            NavigationLink {
                                // By its guid, as a member's record opens a bill, so a law the Bills tab has not loaded
                                // opens too.
                                CongressMemberRecordSections.billDestination(guid: law.billGuid)
                            } label: {
                                FederalSpendingRow(law: law)
                            }
                            .buttonStyle(RowButtonStyle())
                            .accessibilityIdentifier(Copy.lawIdentifier(law.billGuid))
                        }
                    }
                    FederalSpendingNote(Copy.lawsNote)
                }
            }
        }
    }
}

// MARK: - Parts

/// An area's row, which opens its page.
private struct FederalSpendingAreaLink: View {
    let area: FederalSpending.Area
    let year: FederalSpending.Year

    var body: some View {
        NavigationLink {
            FederalSpendingAreaView(area: area, year: year)
        } label: {
            FederalSpendingRow(area: area, year: year)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityIdentifier(FederalSpendingCopy.areaIdentifier(area.id))
    }
}

/// A row that opens a page: a name, the lines under it, an area's bar, and the chevron. At accessibility sizes the
/// chevron goes under the words, beside the bar, so a long name has the row's whole width. One VoiceOver element; the
/// bar is decoration, since the words say the share.
struct FederalSpendingRow: View {
    private let title: String
    private let lines: [String]
    /// How much of the bar's room the bar takes; nil has no bar.
    private let barFraction: Double?
    private let accessibilityText: String

    private init(title: String, lines: [String], barFraction: Double?, accessibilityText: String) {
        self.title = title
        self.lines = lines
        self.barFraction = barFraction
        self.accessibilityText = accessibilityText
    }

    /// An amount of the year's spending: its share of each dollar and its bar.
    init(title: String, amountCents: Int, year: FederalSpending.Year) {
        let share = year.share(amountCents)
        self.init(
            title: title,
            lines: [FederalSpendingCopy.ofEveryDollar(share)],
            barFraction: share.barFraction(longestCents: year.longestBarCents),
            accessibilityText: SpokenSentences.sentence("\(title): \(FederalSpendingCopy.ofEveryDollar(share, spoken: true))")
        )
    }

    /// An area: its share, or that it took in more than it spent.
    init(area: FederalSpending.Area, year: FederalSpending.Year) {
        guard area.hasShare else {
            let note = FederalSpendingCopy.tookInMore(fiscalYear: year.fiscalYear)
            self.init(title: area.name, lines: [note], barFraction: nil, accessibilityText: "\(area.name): \(note)")
            return
        }
        self.init(title: area.name, amountCents: area.amountCents, year: year)
    }

    /// A law, with the parts of it that cover the area.
    init(law: FederalSpending.Law) {
        self.init(
            title: law.title,
            lines: law.parts,
            barFraction: nil,
            accessibilityText: SpokenSentences.join([law.title] + law.parts)
        )
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// How far the words run into the row's trailing inset at accessibility sizes: "Appropriations," in a law's title is a
    /// little wider than the row between its insets on a 375 pt phone.
    static let wordsOverhang: CGFloat = 6

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
                    words
                        .padding(.trailing, -Self.wordsOverhang)
                    HStack(alignment: .center, spacing: RollRowInsets.gap) {
                        if let barFraction {
                            FederalSpendingBar(fraction: barFraction)
                        } else {
                            Spacer(minLength: 0)
                        }
                        RowChevron()
                    }
                }
            } else {
                HStack(alignment: .center, spacing: RollRowInsets.gap) {
                    VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
                        words
                        if let barFraction {
                            FederalSpendingBar(fraction: barFraction)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    RowChevron()
                }
            }
        }
        .padding(RollRowInsets.standard)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .textRole(.name)
                .foregroundStyle(BillboardColors.primaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .textRole(.caption)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A plain bar from the leading edge, in the colour of the app's progress fills: never a vote or party colour. As tall as
/// a tally's bar, with square ends.
struct FederalSpendingBar: View {
    let fraction: Double

    /// The smallest amounts still show.
    static let minimumWidth: CGFloat = 2

    var body: some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(BillboardColors.controlOn)
                .frame(width: max(Self.minimumWidth, geometry.size.width * fraction))
        }
        .frame(height: TallySplitBar.height)
        .accessibilityHidden(true)
    }
}

/// The amount in dollars and its share, at the head of an area's page. One VoiceOver element.
private struct FederalSpendingAmount: View {
    let share: SpendingShare
    /// False for an area with no share to name (`FederalSpending.Area.hasShare`).
    var namesShare = true

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
            Text(SpendingShare.money(share.amountCents))
                .textRole(.figureLarge)
                .foregroundStyle(BillboardColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            if namesShare {
                FederalSpendingBody(FederalSpendingCopy.ofEveryDollar(share))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FederalSpendingCopy.spokenAmount(share, namesShare: namesShare))
    }
}

/// A sentence in the page's text.
private struct FederalSpendingBody: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .textRole(.body)
            .foregroundStyle(BillboardColors.primaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A sentence that explains the figures around it.
private struct FederalSpendingNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .textRole(.caption)
            .foregroundStyle(BillboardColors.secondaryText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Words

/// The spending pages' words. They state amounts and who sets them, and nothing about whether money is well spent.
enum FederalSpendingCopy {
    static let title = "Where federal money goes"
    static let rowSubtitle = "What each dollar is spent on"
    static let governmentYear = "The government's year runs from October 1 to September 30."
    static let everythingElse = "Everything else"
    static let moneyThatComesBack = "Some money comes back to the government, such as what agencies pay toward workers' retirement. It is subtracted from spending, so the areas add up to a little more than a dollar."
    static let whoDecidesTitle = "Who decides"
    static let lawsTitle = "Yearly spending laws that cover this area"
    static let lawsNote = "One spending law can cover many areas. Some money is spent years after a law passes."
    static let rounded = "Numbers are rounded, so they may not add up exactly."
    static let couldNotLoadTitle = "Couldn't load spending"
    static let tryAgain = "Try again"
    static let loading = "Loading details…"

    static func intro(_ year: FederalSpending.Year) -> String {
        "In fiscal \(year.fiscalYear), the federal government spent \(SpendingShare.money(year.totalCents)). Here is where each dollar went."
    }

    /// The line under an area's name on its page, which says the year its amount is for.
    static func fiscalYear(_ year: Int) -> String {
        "Fiscal \(year)"
    }

    /// "About 23¢" and "Less than 1¢", the same for money that comes back; `spoken` says "cents".
    private static func cents(_ share: SpendingShare, spoken: Bool) -> String {
        guard let count = share.centsOfADollar?.magnitude else { return spoken ? "Less than 1 cent" : "Less than 1¢" }
        return "About \(count)\(spoken ? (count == 1 ? " cent" : " cents") : "¢")"
    }

    /// "About 23¢ of every dollar", and "Subtracts about 2¢ from every dollar" for money that comes back, so it never
    /// reads as money spent (project decision, 2026-12-27).
    static func ofEveryDollar(_ share: SpendingShare, spoken: Bool = false) -> String {
        let words = cents(share, spoken: spoken)
        return share.amountCents < 0 ? "Subtracts \(words.lowercased()) from every dollar" : "\(words) of every dollar"
    }

    /// "$1.7 trillion. About 23 cents of every dollar."
    static func spokenAmount(_ share: SpendingShare, namesShare: Bool = true) -> String {
        let amount = SpendingShare.money(share.amountCents).replacingOccurrences(of: "\u{2212}", with: "minus ")
        return SpokenSentences.join([amount, namesShare ? ofEveryDollar(share, spoken: true) : nil])
    }

    /// The three shares, one sentence each.
    static func whoDecides(_ whoDecides: FederalSpending.WhoDecides, spoken: Bool = false) -> [String] {
        [
            "\(cents(whoDecides.yearlyBills, spoken: spoken)) is set in spending bills Congress passes each year.",
            "\(cents(whoDecides.lastingLaws, spoken: spoken)) is set by laws that stay in place until Congress changes them, such as Social Security and Medicare.",
            "\(cents(whoDecides.interest, spoken: spoken)) is interest on money the government borrowed."
        ]
    }

    static func whoDecidesYear(_ fiscalYear: Int) -> String {
        "These three shares are for fiscal \(fiscalYear)."
    }

    /// What an amount below zero means; nil for any other.
    static func note(on area: FederalSpending.Area, fiscalYear: Int) -> String? {
        guard area.amountCents < 0 else { return nil }
        return area.hasShare ? moneyThatComesBack : tookInMore(fiscalYear: fiscalYear)
    }

    static func tookInMore(fiscalYear: Int) -> String {
        "This area took in more than it spent in fiscal \(fiscalYear)."
    }

    /// What sets most of an area's money.
    static func setBy(_ setBy: FederalSpending.Area.SetBy) -> String {
        switch setBy {
        case .yearlyBills: "Most of this money is set each year in spending bills."
        case .lastingLaws: "Most of this money is set by laws that stay in place."
        case .both: "Yearly bills and lasting laws both set this money."
        }
    }

    static func setByYear(_ fiscalYear: Int) -> String {
        "Based on fiscal \(fiscalYear)."
    }

    /// Treasury's own name for the area, or nil when the app shows it already.
    static func sourceName(of area: FederalSpending.Area) -> String? {
        area.sourceName == area.name ? nil : "Treasury calls this area \(area.sourceName)."
    }

    /// The sources of the blocks the page shows, each with its own period.
    static func sources(_ spending: FederalSpending) -> String {
        let year = spending.year.map { "\($0.source.publisher), \($0.source.title)." }
        let whoDecides = spending.whoDecides.map { "\($0.source.publisher), fiscal \($0.fiscalYear)." }
        let areasSetBy = spending.year?.areasSetBy.map { "\($0.source.publisher), fiscal \($0.fiscalYear)." }
        return "Sources: " + [year, whoDecides, areasSetBy].compactMap { $0 }.joined(separator: " ")
    }

    static let retryIdentifier = "congress.spending.retry"
    static let everythingElseIdentifier = "congress.spending.everythingElse"

    static func areaIdentifier(_ id: String) -> String { "congress.spending.area.\(id)" }
    static func lawIdentifier(_ billGuid: String) -> String { "congress.spending.law.\(billGuid)" }
}
