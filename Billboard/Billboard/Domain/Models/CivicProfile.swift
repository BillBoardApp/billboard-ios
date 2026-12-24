import Foundation

/// The titles over the six themes' end words, one constant each, so a title is reworded in one place (project decision
/// of 2026-12-21).
enum CivicProfileThemeTitle {
    static let individualVsCommunity = "Responsibility"
    static let localVsFederal = "Who decides"
    static let freeMarketVsRegulated = "Business rules"
    static let traditionalVsProgressive = "Institutions"
    static let interventionistVsRestrained = "Foreign policy"
    static let privacyVsSecurity = "Personal data"
}

/// A profile's score on one theme as the app shows it: how far it is from the center, a whole number from 0 to 10, and
/// which of the theme's two words it is toward (project decision of 2026-12-24). 0 is the center and has no side.
///
/// This type alone turns a position into a score, so the number, the length of the bar and what VoiceOver says cannot
/// disagree. There is no plus or minus: neither side is better.
struct CivicProfileThemeScore: Equatable {
    /// The side of the center a score is on, as the theme is shown: its left word or its right word.
    enum Side {
        case left
        case right
    }

    /// The distance at either word.
    static let maximum = 10

    /// 0 at the center to 10 at a word.
    let distance: Int
    /// Nil at a distance of 0 and only there.
    let side: Side?

    /// The score at a position between the words, 0 at the left one and 1 at the right one
    /// (`CivicProfileResponse.position(for:)`). A position past either word counts as that word.
    init(position: Double) {
        let offset = min(max(position, 0), 1) - 0.5
        let exact = abs(offset) * 2 * Double(Self.maximum)
        // 0.425 and 0.575 are as far from the center, but as binary fractions one comes out just under 1.5 and the other
        // just over it. Dropping that noise first keeps the two sides alike.
        let cleaned = (exact * 1_000_000_000).rounded() / 1_000_000_000
        distance = Int(cleaned.rounded())
        if distance == 0 {
            side = nil
        } else {
            side = offset > 0 ? .right : .left
        }
    }
}

/// The six themes of the Civic Profile chart.
/// Each is a spectrum between two positions. The server scores a profile on it from 0 to 1 (the wire value); the app
/// shows it between a word on the left and a word on the right, under a title, as a distance from the center toward one
/// of them (`CivicProfileThemeScore`).
///
/// This type alone decides which word stands on which side. The sides of four themes were swapped by a project decision
/// of 2026-12-21, for display only: the wire keys and values, the contract and the server are unchanged. So a wire value
/// is never shown as it is: `position(forWireValue:)` turns it into a place between the left and right words, and only
/// `CivicProfileResponse.position(for:)` calls it, for the scores that the bars and the words alike are drawn from.
enum CivicProfileAxis: String, CaseIterable, Codable, Hashable {
    case individualVsCommunity
    case localVsFederal
    case freeMarketVsRegulated
    case traditionalVsProgressive
    case interventionistVsRestrained
    case privacyVsSecurity

    /// What the theme is about, over its end words: "Responsibility".
    var title: String {
        switch self {
        case .individualVsCommunity: return CivicProfileThemeTitle.individualVsCommunity
        case .localVsFederal: return CivicProfileThemeTitle.localVsFederal
        case .freeMarketVsRegulated: return CivicProfileThemeTitle.freeMarketVsRegulated
        case .traditionalVsProgressive: return CivicProfileThemeTitle.traditionalVsProgressive
        case .interventionistVsRestrained: return CivicProfileThemeTitle.interventionistVsRestrained
        case .privacyVsSecurity: return CivicProfileThemeTitle.privacyVsSecurity
        }
    }

    /// The word on the left.
    var leftLabel: String {
        areSidesSwapped ? wireHighLabel : wireLowLabel
    }

    /// The word on the right.
    var rightLabel: String {
        areSidesSwapped ? wireLowLabel : wireHighLabel
    }

    /// The word on a side of the center.
    func label(on side: CivicProfileThemeScore.Side) -> String {
        switch side {
        case .left: return leftLabel
        case .right: return rightLabel
        }
    }

    /// Both words in the order they are shown, under the title in a table: "Shared / Individual".
    var endWords: String {
        "\(leftLabel) / \(rightLabel)"
    }

    /// The theme's line in the chart explanation: "Responsibility: Shared or Individual". A comma sets the two words apart
    /// where one of them has its own "or": "Who decides: Federal, or State or local".
    var explanation: String {
        let hasOwnOr = [leftLabel, rightLabel].contains { $0.contains(" or ") }
        return "\(title): \(leftLabel)\(hasOwnOr ? "," : "") or \(rightLabel)"
    }

    /// Where a wire value sits between the words as they are shown: 0 at the left word, 1 at the right word. The center
    /// stays the center.
    func position(forWireValue value: Double) -> Double {
        areSidesSwapped ? 1 - value : value
    }

    /// Whether the theme is shown the other way round from the wire (project decision of 2026-12-21).
    private var areSidesSwapped: Bool {
        switch self {
        case .individualVsCommunity, .localVsFederal, .freeMarketVsRegulated, .traditionalVsProgressive: return true
        case .interventionistVsRestrained, .privacyVsSecurity: return false
        }
    }

    /// The words at the wire's low end (a value of 0). Private: what is shown is `leftLabel` and `rightLabel`.
    ///
    /// Five themes' words were made plainer by a project decision of 2026-12-22, so that both ends read as fair. Each
    /// says what the server scores at that end; the sides, the scores and the wire keys did not change.
    private var wireLowLabel: String {
        switch self {
        case .individualVsCommunity: return "Individual"
        case .localVsFederal: return "State or local"
        case .freeMarketVsRegulated: return "Fewer rules"
        // UX-40 L4a: the rubric's own meaning (keeps or restores existing institutions and practices), not a
        // partisan-coded word. The wire key `traditionalVsProgressive` stays.
        case .traditionalVsProgressive: return "Keep as is"
        case .interventionistVsRestrained: return "Less involved"
        case .privacyVsSecurity: return "Keep it private"
        }
    }

    /// The words at the wire's high end (a value of 1).
    private var wireHighLabel: String {
        switch self {
        case .individualVsCommunity: return "Shared"
        case .localVsFederal: return "Federal"
        case .freeMarketVsRegulated: return "More rules"
        // UX-40 L4a: the rubric's own meaning (changes or modernizes them).
        case .traditionalVsProgressive: return "Change"
        case .interventionistVsRestrained: return "More involved"
        // Not "Security", which could be read as keeping data safe, the opposite of what this end measures.
        case .privacyVsSecurity: return "Share it for safety"
        }
    }
}

struct CivicProfileAxisCoverage: Codable, Equatable {
    let evidenceCount: Int
    let weightedEvidence: Double
    let isReady: Bool
}

struct CivicProfileEvidenceWeights: Codable, Equatable {
    let voteYea: Double
    let voteNay: Double
    let sponsor: Double
    let cosponsor: Double
}

struct CivicProfileDiagnostics: Codable, Equatable {
    let rollingWindow: Int
    let evidenceWeights: CivicProfileEvidenceWeights
    let weightedEvidenceUsed: Double
    let totalWeightedEvidenceWithProfile: Double
    let minWeightedEvidenceRequired: Double
    let minAxisWeightedEvidenceRequired: Double
    let minAxesRequired: Int
    let axesWithSufficientSignal: Int
    let axisCoverage: [String: CivicProfileAxisCoverage]
    let readinessReasons: [String]
    let latestEvidenceAt: String?
}

struct CivicProfileEvidenceItem: Codable, Equatable, Identifiable {
    var id: String { "\(billGuid)-\(evidenceType)-\(occurredAt)" }

    let billGuid: String
    let title: String?
    let evidenceType: String
    let votePosition: String?
    let occurredAt: String
    let weight: Double
    let axes: [String]
    let civicProfile: [String: Double]
}

/// Response from `GET /civic-profile`.
struct CivicProfileResponse: Codable, Equatable {
    /// Axis values normalized to 0..1, as sent (`position(for:)` is what is shown). An axis without enough evidence is
    /// absent (the server omits axes below its per-axis evidence floor); treat a missing axis as "not enough data".
    let axes: [String: Double]
    /// Number of non-abstain votes used for computation.
    let votesUsed: Int
    /// Total votes that have civic profile data attached.
    let totalVotesWithProfile: Int
    /// Member-only: sponsored bills used for congress member civic profiles.
    let sponsoredBillsUsed: Int?
    /// Member-only: cosponsored bills used for congress member civic profiles.
    let cosponsoredBillsUsed: Int?
    /// Member-only: total evidence items used for congress member civic profiles.
    let totalEvidenceUsed: Int?
    /// Member-only: total evidence items available for congress member civic profiles.
    let totalEvidenceWithProfile: Int?
    /// Member-only: minimum evidence items required before the chart is shown.
    let minEvidenceRequired: Int?
    /// Minimum votes required before the chart is shown.
    let minVotesRequired: Int
    /// Whether the user has enough votes to display the chart.
    let isReady: Bool
    /// Member-only: scoring diagnostics and readiness thresholds.
    let diagnostics: CivicProfileDiagnostics?
    /// Member-only: most recent evidence items used by the chart.
    let evidence: [CivicProfileEvidenceItem]
    /// UX-32, additive (GET /civic-profile only; nil from a server before UX-32, for a member, and in `.empty`):
    /// what holds a locked profile, "votes" or "themes"; null when ready. Kept as sent: the contract asks clients
    /// to read any value other than "themes" as the vote lock (`isLockedByThemes`).
    let lockedBy: String?
    /// UX-32: themes with `minThemeVotes` of the user's votes, the themes in `axes`.
    let themesReady: Int?
    /// UX-32: themes at `minThemeVotes` the profile needs to unlock (3).
    let minThemesRequired: Int?
    /// UX-32: votes on bills scored on a theme before the theme gets a score (8).
    let minThemeVotes: Int?
    /// UX-40 L4, additive (GET /civic-profile only; the contract's `UserCivicProfileThemeVotes`): your Yea and Nay
    /// votes on bills scored on each theme, in the same window as `votesUsed`, zeros included. A bill scored on two
    /// themes counts for each, so the counts can add up to more than `votesUsed`. Nil from a server without it, for a
    /// member, and in `.empty`: the bars then hide the count line. Only whole numbers of 0 or more are kept.
    let themeVotes: [String: Int]?

    private enum CodingKeys: String, CodingKey {
        case axes
        case votesUsed
        case totalVotesWithProfile
        case sponsoredBillsUsed
        case cosponsoredBillsUsed
        case totalEvidenceUsed
        case totalEvidenceWithProfile
        case minEvidenceRequired
        case minVotesRequired
        case isReady
        case diagnostics
        case evidence
        case lockedBy
        case themesReady
        case minThemesRequired
        case minThemeVotes
        case themeVotes
    }

    init(
        axes: [String: Double],
        votesUsed: Int,
        totalVotesWithProfile: Int,
        sponsoredBillsUsed: Int? = nil,
        cosponsoredBillsUsed: Int? = nil,
        totalEvidenceUsed: Int? = nil,
        totalEvidenceWithProfile: Int? = nil,
        minEvidenceRequired: Int? = nil,
        minVotesRequired: Int,
        isReady: Bool,
        diagnostics: CivicProfileDiagnostics? = nil,
        evidence: [CivicProfileEvidenceItem] = [],
        lockedBy: String? = nil,
        themesReady: Int? = nil,
        minThemesRequired: Int? = nil,
        minThemeVotes: Int? = nil,
        themeVotes: [String: Int]? = nil
    ) {
        self.axes = axes
        self.votesUsed = votesUsed
        self.totalVotesWithProfile = totalVotesWithProfile
        self.sponsoredBillsUsed = sponsoredBillsUsed
        self.cosponsoredBillsUsed = cosponsoredBillsUsed
        self.totalEvidenceUsed = totalEvidenceUsed
        self.totalEvidenceWithProfile = totalEvidenceWithProfile
        self.minEvidenceRequired = minEvidenceRequired
        self.minVotesRequired = minVotesRequired
        self.isReady = isReady
        self.diagnostics = diagnostics
        self.evidence = evidence
        self.lockedBy = lockedBy
        self.themesReady = themesReady
        self.minThemesRequired = minThemesRequired
        self.minThemeVotes = minThemeVotes
        self.themeVotes = themeVotes
    }

    static let empty = CivicProfileResponse(
        axes: [:],
        votesUsed: 0,
        totalVotesWithProfile: 0,
        sponsoredBillsUsed: nil,
        cosponsoredBillsUsed: nil,
        totalEvidenceUsed: nil,
        totalEvidenceWithProfile: nil,
        minEvidenceRequired: nil,
        minVotesRequired: 25,
        isReady: false,
        diagnostics: nil,
        evidence: []
    )

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        // Tolerate omitted axes, a `null` axis value, or no `axes` object at all: each simply
        // means that axis has no score yet, never a decode failure or a zero.
        let rawAxes = try container.decodeIfPresent([String: Double?].self, forKey: .axes) ?? [:]
        axes = rawAxes.compactMapValues { value in
            guard let value, value.isFinite else { return nil }
            return value
        }
        votesUsed = try container.decode(Int.self, forKey: .votesUsed)
        totalVotesWithProfile = try container.decode(Int.self, forKey: .totalVotesWithProfile)
        sponsoredBillsUsed = try container.decodeIfPresent(Int.self, forKey: .sponsoredBillsUsed)
        cosponsoredBillsUsed = try container.decodeIfPresent(Int.self, forKey: .cosponsoredBillsUsed)
        totalEvidenceUsed = try container.decodeIfPresent(Int.self, forKey: .totalEvidenceUsed)
        totalEvidenceWithProfile = try container.decodeIfPresent(Int.self, forKey: .totalEvidenceWithProfile)
        minEvidenceRequired = try container.decodeIfPresent(Int.self, forKey: .minEvidenceRequired)
        minVotesRequired = try container.decodeIfPresent(Int.self, forKey: .minVotesRequired)
            ?? minEvidenceRequired
            ?? Self.empty.minVotesRequired
        isReady = try container.decode(Bool.self, forKey: .isReady)
        diagnostics = try container.decodeIfPresent(CivicProfileDiagnostics.self, forKey: .diagnostics)
        evidence = try container.decodeIfPresent([CivicProfileEvidenceItem].self, forKey: .evidence) ?? []
        // UX-32's fields only explain a locked profile, so one the app cannot read (absent from an older server, or
        // a type it does not expect) is left out rather than failing the whole profile.
        lockedBy = try? container.decodeIfPresent(String.self, forKey: .lockedBy)
        themesReady = try? container.decodeIfPresent(Int.self, forKey: .themesReady)
        minThemesRequired = try? container.decodeIfPresent(Int.self, forKey: .minThemesRequired)
        minThemeVotes = try? container.decodeIfPresent(Int.self, forKey: .minThemeVotes)
        // UX-40 L4: the counts only add a line under each bar, so what the app cannot read is left out, like UX-32's
        // fields: a count that is not a whole number of 0 or more drops that theme's count, and a field that is not
        // an object (or null) drops the map. Neither fails the profile.
        themeVotes = (try? container.decodeIfPresent([String: ThemeVoteCount].self, forKey: .themeVotes))?
            .map { counts in counts.compactMapValues(\.value) }
    }

    /// One theme's count in `themeVotes` as sent: nil for anything but a whole number of 0 or more.
    private struct ThemeVoteCount: Decodable {
        let value: Int?

        init(from decoder: Decoder) throws {
            let count = try? decoder.singleValueContainer().decode(Int.self)
            value = count.flatMap { $0 >= 0 ? $0 : nil }
        }
    }

    /// UX-32: the server says the profile is held by its themes, not its votes. Any other `lockedBy`, or none, is
    /// the vote lock, as the contract asks.
    var isLockedByThemes: Bool {
        !isReady && lockedBy == "themes"
    }

    /// A theme's value as the server sent it, in the wire's order; nil means the theme does not have enough data.
    /// Never shown as it is: views read `score(for:)`.
    func wireValue(for axis: CivicProfileAxis) -> Double? {
        axes[axis.rawValue]
    }

    /// Where the profile sits on a theme as the app shows it, 0 at its left word and 1 at its right word; nil when the
    /// theme does not have enough data. Views read `score(for:)`, which is made from it.
    func position(for axis: CivicProfileAxis) -> Double? {
        wireValue(for: axis).map(axis.position(forWireValue:))
    }

    /// The profile's score on a theme, the one value its bar, its number and its direction all come from; nil when the
    /// theme does not have enough data, so a missing theme is not drawn as a score at the center.
    func score(for axis: CivicProfileAxis) -> CivicProfileThemeScore? {
        position(for: axis).map { CivicProfileThemeScore(position: $0) }
    }

    /// Axes that have no score yet because there is not enough evidence for them.
    var axesWithoutSignal: [CivicProfileAxis] {
        CivicProfileAxis.allCases.filter { wireValue(for: $0) == nil }
    }

    /// Number of additional votes needed to unlock the chart.
    var votesRemaining: Int {
        max(0, minVotesRequired - votesUsed)
    }

    var evidenceUsed: Int {
        totalEvidenceUsed ?? votesUsed
    }

    var evidenceRequirement: Int {
        minEvidenceRequired ?? minVotesRequired
    }

    var evidenceRemaining: Int {
        max(0, evidenceRequirement - evidenceUsed)
    }

    var weightedEvidenceUsed: Double {
        diagnostics?.weightedEvidenceUsed ?? Double(evidenceUsed)
    }

    var weightedEvidenceRequirement: Double {
        diagnostics?.minWeightedEvidenceRequired ?? Double(evidenceRequirement)
    }

    var weightedEvidenceRemaining: Double {
        max(0, weightedEvidenceRequirement - weightedEvidenceUsed)
    }

    var axesWithSufficientSignal: Int {
        diagnostics?.axesWithSufficientSignal ?? axes.count
    }

    var axesRequirement: Int {
        diagnostics?.minAxesRequired ?? 0
    }

    func coverage(for axis: CivicProfileAxis) -> CivicProfileAxisCoverage? {
        diagnostics?.axisCoverage[axis.rawValue]
    }

    /// UX-40 L4: a member's profile (GET /congress-member-civic-profile, counted in votes and bills), not yours
    /// (GET /civic-profile, counted in votes). Only a member's carries the diagnostics or the sponsored bills.
    var isMemberProfile: Bool {
        diagnostics != nil || sponsoredBillsUsed != nil
    }

    /// UX-40 L4: the count under a theme's bar, a member's votes and bills on it (`axisCoverage[theme].evidenceCount`)
    /// or your votes on it (`themeVotes`); nil when the server sent none, and the bar then has no count line.
    func themeCount(for axis: CivicProfileAxis) -> Int? {
        if isMemberProfile {
            return coverage(for: axis)?.evidenceCount
        }
        return themeVotes?[axis.rawValue]
    }
}
