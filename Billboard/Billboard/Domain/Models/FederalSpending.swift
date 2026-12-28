import Foundation

/// What the federal government spent in one finished fiscal year, as `GET /federal-spending` answers it: public figures,
/// the same for everyone. Two blocks, each with its own total, year and source, which are never mixed. A block whose
/// parts do not add up to its total is nil, so the page leaves it out rather than show it wrong.
///
/// Kept on the device as the last answer (`FederalSpendingStore`), so the page works offline.
nonisolated struct FederalSpending: Codable, Equatable, Sendable {
    /// A yearly spending law that covers an area.
    struct Law: Codable, Equatable, Identifiable, Sendable {
        /// The plain guid of the bill that became the law: the bill page its row opens.
        let billGuid: String
        let title: String
        /// Which of the yearly spending bills inside the law cover the area: "Energy and Water Development".
        let parts: [String]

        var id: String { billGuid }
    }

    struct Area: Codable, Equatable, Identifiable, Sendable {
        /// What sets most of an area's money. The server works it out; the app never does.
        enum SetBy: String, Codable, Sendable {
            /// The spending bills Congress passes each year.
            case yearlyBills
            /// Laws that stay in place until Congress changes them.
            case lastingLaws
            /// A large part each.
            case both
        }

        /// The server's own name for money that comes back to the government as a whole rather than to one area.
        static let moneyThatComesBackID = "offsettingReceipts"

        let id: String
        let name: String
        /// What Treasury calls the area: "National Defense".
        let sourceName: String
        /// Below zero when the area took in more than it spent.
        let amountCents: Int
        let laws: [Law]
        /// Nil when the server does not say, or says something this version of the app does not know.
        let setBy: SetBy?

        /// Whether the area has a share of each dollar to name: what was spent on it, or the money that comes back,
        /// which is subtracted. Any other area below zero took in more than it spent, so no part of a dollar went there.
        var hasShare: Bool { amountCents >= 0 || id == Self.moneyThatComesBackID }
    }

    struct Source: Codable, Equatable, Sendable {
        let publisher: String
        let title: String
    }

    /// The year and the source of the areas' `setBy`. The year can be earlier than the amounts'.
    struct AreasSetBy: Codable, Equatable, Sendable {
        let fiscalYear: Int
        let source: Source
    }

    /// Where the year's money went, by area, in the server's order: largest first, those below zero last.
    struct Year: Codable, Equatable, Sendable {
        let fiscalYear: Int
        let totalCents: Int
        let areas: [Area]
        /// Nil when the server sends none. No area says who sets its money then.
        let areasSetBy: AreasSetBy?
        let source: Source
    }

    /// Who sets the money, often for an earlier year than the areas'.
    struct WhoDecides: Codable, Equatable, Sendable {
        let fiscalYear: Int
        let totalCents: Int
        let yearlyBillsCents: Int
        let lastingLawsCents: Int
        let interestCents: Int
        let source: Source
    }

    let year: Year?
    let whoDecides: WhoDecides?
}

extension FederalSpending {
    /// The answer's blocks that add up, or nil when neither does.
    init?(dto: UserAPIContractsV1.FederalSpending) {
        self.init(year: Year(dto: dto), whoDecides: dto.whoDecides.flatMap(WhoDecides.init(dto:)))
        if year == nil, whoDecides == nil { return nil }
    }
}

extension FederalSpending.Source {
    init(dto: UserAPIContractsV1.FederalSpendingSource) {
        self.init(publisher: dto.publisher, title: dto.title)
    }
}

extension FederalSpending.Year {
    /// Nil unless the areas add up to the total, each listed once.
    init?(dto: UserAPIContractsV1.FederalSpending) {
        guard SpendingShare.addsUp(dto.areas.map(\.amountCents), to: dto.totalCents),
              Set(dto.areas.map(\.id)).count == dto.areas.count else { return nil }
        let titles = Dictionary(dto.laws.map { ($0.billGuid, $0.title) }) { first, _ in first }
        self.init(
            fiscalYear: dto.fiscalYear,
            totalCents: dto.totalCents,
            areas: dto.areas.map { area in
                FederalSpending.Area(
                    id: area.id,
                    name: area.name,
                    sourceName: area.sourceName,
                    amountCents: area.amountCents,
                    laws: area.laws.compactMap { law in
                        titles[law.billGuid].map { .init(billGuid: law.billGuid, title: $0, parts: law.parts) }
                    },
                    setBy: area.setBy.flatMap(FederalSpending.Area.SetBy.init(rawValue:))
                )
            },
            areasSetBy: dto.areasSetBy.map { .init(fiscalYear: $0.fiscalYear, source: .init(dto: $0.source)) },
            source: .init(dto: dto.source)
        )
    }

    /// The areas with a row of their own on the first page.
    private static let leadingAreaCount = 7

    private var spentAreas: [FederalSpending.Area] { areas.filter { $0.amountCents >= 0 } }

    /// The largest areas, each with a row on the first page. Everything else never stands for one area alone.
    var leadingAreas: [FederalSpending.Area] {
        let spent = spentAreas
        return spent.count > Self.leadingAreaCount + 1 ? Array(spent.prefix(Self.leadingAreaCount)) : spent
    }

    /// The areas Everything else opens.
    var smallerAreas: [FederalSpending.Area] { Array(spentAreas.dropFirst(leadingAreas.count)) }

    /// The areas that took in more than they spent, which are subtracted from the rest.
    var areasBelowZero: [FederalSpending.Area] { areas.filter { $0.amountCents < 0 } }

    var smallerAreasCents: Int { smallerAreas.reduce(0) { $0 + $1.amountCents } }

    /// The longest bar, which sets the one scale every bar is drawn on.
    var longestBarCents: Int { max(leadingAreas.map(\.amountCents).max() ?? 0, smallerAreasCents) }

    func share(_ amountCents: Int) -> SpendingShare {
        SpendingShare(amountCents: amountCents, totalCents: totalCents)
    }
}

extension FederalSpending.WhoDecides {
    /// Nil unless the three shares add up to their own total, none of them below zero.
    init?(dto: UserAPIContractsV1.FederalSpendingWhoDecides) {
        let parts = [dto.yearlyBillsCents, dto.lastingLawsCents, dto.interestCents]
        guard SpendingShare.addsUp(parts, to: dto.totalCents), parts.allSatisfy({ $0 >= 0 }) else { return nil }
        self.init(
            fiscalYear: dto.fiscalYear,
            totalCents: dto.totalCents,
            yearlyBillsCents: dto.yearlyBillsCents,
            lastingLawsCents: dto.lastingLawsCents,
            interestCents: dto.interestCents,
            source: .init(dto: dto.source)
        )
    }

    var yearlyBills: SpendingShare { .init(amountCents: yearlyBillsCents, totalCents: totalCents) }
    var lastingLaws: SpendingShare { .init(amountCents: lastingLawsCents, totalCents: totalCents) }
    var interest: SpendingShare { .init(amountCents: interestCents, totalCents: totalCents) }
}
