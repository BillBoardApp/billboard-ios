import Foundation

/// Bills order (INT-11): an active priority ("In the news") first, then the priority rank, then the newest
/// (`storedAt`), then title and guid. Never by vote count: other users' votes show only in a bill's Results,
/// after the user votes or abstains on it.
nonisolated func rankBillsForBoard(_ bills: [Bill], now: Date = Date()) -> [Bill] {
    bills
        .map { (key: BillBoardRankingKey(bill: $0, now: now), bill: $0) }
        .sorted { $0.key.isOrdered(before: $1.key) }
        .map(\.bill)
}

private struct BillBoardRankingKey {
    let hasActivePriority: Bool
    let prioritySortRank: Int
    let boardSortDate: Date
    let title: String
    let guid: String

    nonisolated init(bill: Bill, now: Date = Date()) {
        let priorityExpiration = FlexibleISO8601.parse(bill.priorityExpiresAt)
        let priorityRank = bill.priorityRank ?? 0
        hasActivePriority = bill.isPriority && (priorityExpiration.map { $0 > now } ?? true)
        prioritySortRank = hasActivePriority && priorityRank > 0 ? priorityRank : Int.max
        boardSortDate = FlexibleISO8601.parse(bill.storedAt) ?? bill.lastVotedAt ?? .distantPast
        title = bill.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guid = bill.guid ?? ""
    }

    nonisolated func isOrdered(before other: BillBoardRankingKey) -> Bool {
        if hasActivePriority != other.hasActivePriority {
            return hasActivePriority
        }

        if prioritySortRank != other.prioritySortRank {
            return prioritySortRank < other.prioritySortRank
        }

        if boardSortDate != other.boardSortDate {
            return boardSortDate > other.boardSortDate
        }

        let titleComparison = title.localizedCaseInsensitiveCompare(other.title)
        if titleComparison != .orderedSame {
            return titleComparison == .orderedAscending
        }

        return guid < other.guid
    }
}

enum BillStatus: String, Codable, Sendable {
    case new = "New"
    case updated = "Updated"
    case passed = "Passed"
    case failed = "Failed"
    case finalized = "Finalized"
}

extension BillStatus {
    /// Congress has decided the bill: Passed, Became law (`Finalized`, REL-44) or Failed. A decided
    /// bill is not on the Bills list, except a Passed bill that has passed only one chamber (UX-38,
    /// `BillboardQueueDerivation.isOpen`); an Updates row stamps it (UX-35).
    nonisolated var isDecided: Bool {
        switch self {
        case .passed, .finalized, .failed:
            return true
        case .new, .updated:
            return false
        }
    }

    /// Passed, or became law (`Finalized`): the outcomes listed with passed bills (the Passed tile in
    /// Search bills and its count).
    nonisolated var isPassedOutcome: Bool {
        self == .passed || self == .finalized
    }

    /// What a vetoed bill shows and reads in place of its status word (project decision 2026-11-19): the
    /// VETOED stamp and the companion chip ("Vetoed · H.R. 10").
    nonisolated static let vetoedLabel = "Vetoed"

    /// The status as the app shows and reads it out: "Became law" for `Finalized` (the server's word
    /// is kept for the wire), else the status itself ("New", "Updated", "Passed", "Failed").
    nonisolated var displayLabel: String {
        switch self {
        case .finalized:
            return "Became law"
        case .new, .updated, .passed, .failed:
            return rawValue
        }
    }
}

enum UserVote: String, Codable, Sendable {
    case yea = "Yea"
    case nay = "Nay"
    case abstain = "Abstain"

    nonisolated var countsAsVote: Bool {
        switch self {
        case .yea, .nay:
            return true
        case .abstain:
            return false
        }
    }
}

struct BillBreakdown: Codable, Hashable, Sendable {
    let who: String?
    let what: String?
    let how: String?
    let when: String?
    let `where`: String?
    let why: String?

    /// True when at least one field has non-empty content.
    var hasContent: Bool {
        [who, what, how, when, `where`, why].contains { ($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
    }

    /// Flattened searchable text for filtering.
    nonisolated var searchableText: String {
        [who, what, how, when, `where`, why].compactMap { $0 }.joined(separator: " ")
    }
}

struct Bill: Identifiable, Codable, Sendable {
    struct OfficialVoteMember: Codable, Hashable, Sendable, Identifiable {
        var id: String { bioguideId }
        let bioguideId: String
        let displayName: String
        let party: String?
        let state: String?
        let district: String?
        let votePosition: String
    }

    struct OfficialChamberVote: Codable, Hashable, Sendable {
        let yea: Int
        let nay: Int
        let present: Int
        let notVoting: Int
        let totalCounted: Int
        let actionCode: String?
        let actionDate: String?
        let resultText: String?
        let memberDataAvailable: Bool
        let members: [OfficialVoteMember]
    }

    struct OfficialVotesBreakdown: Codable, Hashable, Sendable {
        let house: OfficialChamberVote?
        let senate: OfficialChamberVote?
        let lastSyncedAt: String?
        let source: String?
        let completeness: String?
    }

    /// The sponsor's name and seat as the processed bill lists them (its `sponsorDetails`, REL-46 A3), so the bill can
    /// still name a sponsor the members manifest no longer lists.
    struct SponsorDetail: Codable, Hashable, Sendable {
        /// A Congress.gov bioguide ID, such as D000001.
        let bioguideId: String
        /// First and last name, such as Jane Doe.
        let name: String
        /// The title Congress.gov gives the sponsor on the bill: Rep, Sen, Del or ResComm. Nil when it gives none.
        let title: String?
        /// The party letter: D, R or I. Nil for any other party.
        let party: String?
        /// The two-letter code of the state or territory.
        let state: String?
        /// A House seat in two digits, "00" for an at-large seat or a delegate's. Nil for a senator, and for a House
        /// sponsor whose seat Congress.gov does not give: an unknown seat, not the Senate.
        let district: String?
    }

    let id: UUID
    /// Generated plain-language headline.
    let title: String
    /// The bill's official title (from its text, or Congress's title when the text has none).
    /// Nil for manifest-only bills and for bills processed before it was stored.
    let officialTitle: String?
    let category: String
    let summary: String
    let soWhat: String
    let billBreakdown: BillBreakdown?
    /// Timestamp (ISO-8601 string) for when the processed bill was stored/updated.
    let storedAt: String?
    /// Canonical URL to the bill (from processed-bill payload).
    let link: String?
    /// Congressional actions timeline (from processed-bill payload).
    let actions: [BillAction]
    /// Committee involvement summary (from processed-bill payload).
    let committees: [BillCommittee]
    let lifeAreas: [String]
    let subCategory: String?
    var billStatus: BillStatus
    /// The server's veto flag (project decision 2026-11-19): true when the bill's veto stands, nil otherwise.
    /// The status keeps its value (Passed, or Failed once an override fails), so lists follow it as before;
    /// only the outcome shown changes (`isVetoed`). Optional, so a bill cached without the key decodes.
    var vetoed: Bool?
    /// True when the server sent no status, or one the app does not know, so `billStatus` only defaults to New. Such
    /// a bill gets no ended note or stamp (REL-46), as on the shared-bill page, which holds the note for a status it
    /// does not know. Nil otherwise, and for a bill cached without the key.
    var statusIsUnknown: Bool?
    // Source metadata (used to re-fetch processed bill details on demand)
    var guid: String?
    var congress: String?
    var billType: String?
    var billID: String?
    // Optional attribution for Congress stats (used in Congress info views)
    var sponsorMemberID: UUID?
    /// The sponsor's name and seat from the processed bill (a project decision of 2026-11-23: the processed bill only, not the
    /// manifest), for a sponsor the members manifest does not list. Nil for a bill from a manifest row, for a bill the
    /// server has not rewritten since it began storing them, and for a bill cached without the key.
    var sponsorDetail: SponsorDetail?
    // Sponsor and cosponsor attribution used for followed-member subscriptions.
    var relatedMemberIDs: [UUID]?
    // Chamber outcomes (used in Congress info views)
    var passedHouse: Bool
    var passedSenate: Bool
    var userVoted: Bool
    var userWatched: Bool
    var userVote: UserVote?
    var lastVotedAt: Date?
    // Counts of the local user's own interactions. Bills carry no other users' vote counts (INT-11); an
    // old cached bill that still has `voteCount` decodes, and the key is ignored.
    var userYeaCount: Int
    var userNayCount: Int
    var isPriority: Bool
    var priorityRank: Int?
    var priorityReason: String?
    var priorityExpiresAt: String?
    // Separate official counts for House and Senate (optional)
    var congressHouseYeaCount: Int?
    var congressHouseNayCount: Int?
    var congressSenateYeaCount: Int?
    var congressSenateNayCount: Int?
    var officialVotes: OfficialVotesBreakdown?
    var isProcessedDetailHydrated: Bool?
    /// What the bill's manifest row says of it beyond its status (`BillsManifestItem.Facts`): whether it is a ceremonial
    /// resolution, the day it was introduced, its chamber passages and Congress's latest action. Nil when no manifest
    /// row has been seen for it, as for a bill loaded only from GET /processed-bill, which carries no facts, and a bill
    /// cached before them. The row is the authority: each one seen replaces them (`BillsStore.applyingManifestRowFacts`).
    var manifestFacts: BillsManifestItem.Facts?

    struct BillAction: Codable, Hashable, Sendable {
        let actionCode: String?
        /// Typically yyyy-mm-dd (as returned by the backend).
        let actionDate: String?
        let text: String?
        let type: String?
        let sourceSystem: SourceSystem?
        let committees: [CommitteeRef]?

        struct SourceSystem: Codable, Hashable, Sendable {
            let code: Int?
            let name: String?
        }

        struct CommitteeRef: Codable, Hashable, Sendable {
            let name: String?
            let systemCode: String?
            let url: String?
        }
    }

    struct BillCommittee: Codable, Hashable, Sendable {
        let chamber: String?
        let name: String?
        let systemCode: String?
        let type: String?
        let url: String?
        let activities: [Activity]?

        struct Activity: Codable, Hashable, Sendable {
            let date: String?
            let name: String?
        }
    }

    nonisolated init(
        id: UUID = UUID(),
        title: String,
        officialTitle: String? = nil,
        category: String,
        subCategory: String? = nil,
        summary: String = "",
        soWhat: String,
        billBreakdown: BillBreakdown? = nil,
        storedAt: String? = nil,
        link: String? = nil,
        actions: [BillAction] = [],
        committees: [BillCommittee] = [],
        lifeAreas: [String] = [],
        billStatus: BillStatus,
        vetoed: Bool? = nil,
        statusIsUnknown: Bool? = nil,
        guid: String? = nil,
        congress: String? = nil,
        billType: String? = nil,
        billID: String? = nil,
        sponsorMemberID: UUID? = nil,
        sponsorDetail: SponsorDetail? = nil,
        relatedMemberIDs: [UUID]? = nil,
        passedHouse: Bool = false,
        passedSenate: Bool = false,
        userVoted: Bool,
        userWatched: Bool = false,
        userVote: UserVote? = nil,
        lastVotedAt: Date? = nil,
        userYeaCount: Int = 0,
        userNayCount: Int = 0,
        isPriority: Bool = false,
        priorityRank: Int? = nil,
        priorityReason: String? = nil,
        priorityExpiresAt: String? = nil,
        congressYeaCount: Int? = nil,
        congressNayCount: Int? = nil,
        congressHouseYeaCount: Int? = nil,
        congressHouseNayCount: Int? = nil,
        congressSenateYeaCount: Int? = nil,
        congressSenateNayCount: Int? = nil,
        officialVotes: OfficialVotesBreakdown? = nil,
        isProcessedDetailHydrated: Bool? = nil,
        manifestFacts: BillsManifestItem.Facts? = nil
    ) {
        self.id = id
        self.title = title
        self.officialTitle = officialTitle
        self.subCategory = subCategory
        self.category = category
        self.summary = summary
        self.soWhat = soWhat
        self.billBreakdown = billBreakdown
        self.storedAt = storedAt
        self.link = link
        self.actions = actions
        self.committees = committees
        self.lifeAreas = lifeAreas
        self.billStatus = billStatus
        self.vetoed = vetoed
        self.statusIsUnknown = statusIsUnknown
        self.guid = guid
        self.congress = congress
        self.billType = billType
        self.billID = billID
        self.sponsorMemberID = sponsorMemberID
        self.sponsorDetail = sponsorDetail
        self.relatedMemberIDs = relatedMemberIDs
        self.passedHouse = passedHouse
        self.passedSenate = passedSenate
        self.userVoted = userVoted
        self.userWatched = userWatched
        self.userVote = userVote
        self.lastVotedAt = lastVotedAt
        self.userYeaCount = userYeaCount
        self.userNayCount = userNayCount
        self.isPriority = isPriority
        self.priorityRank = priorityRank
        self.priorityReason = priorityReason
        self.priorityExpiresAt = priorityExpiresAt
        self.officialVotes = officialVotes
        let officialHouse = officialVotes?.house
        let officialSenate = officialVotes?.senate
        // Backwards-compatible mapping: if old aggregated fields are provided, map them to House totals by default
        self.congressHouseYeaCount = congressHouseYeaCount ?? congressYeaCount ?? officialHouse?.yea
        self.congressHouseNayCount = congressHouseNayCount ?? congressNayCount ?? officialHouse?.nay
        self.congressSenateYeaCount = congressSenateYeaCount ?? officialSenate?.yea
        self.congressSenateNayCount = congressSenateNayCount ?? officialSenate?.nay
        self.isProcessedDetailHydrated = isProcessedDetailHydrated
        self.manifestFacts = manifestFacts
    }
}

extension Bill {
    /// The bill says VETOED wherever an outcome is labelled (project decision 2026-11-19): the server's flag
    /// is set and the bill did not become law. A law is never VETOED, so VETOED and BECAME LAW never show
    /// together.
    nonisolated var isVetoed: Bool {
        vetoed == true && billStatus != .finalized
    }

    nonisolated var hasActivePriority: Bool {
        guard isPriority else { return false }
        guard let priorityExpiresAt else { return true }
        guard let expiresAt = FlexibleISO8601.parse(priorityExpiresAt) else { return true }
        return expiresAt > Date()
    }

    nonisolated var prioritySortRank: Int {
        guard hasActivePriority else { return Int.max }
        guard let priorityRank, priorityRank > 0 else { return Int.max }
        return priorityRank
    }

    nonisolated var boardSortDate: Date {
        FlexibleISO8601.parse(storedAt) ?? lastVotedAt ?? .distantPast
    }

    nonisolated var subscriptionMemberIDs: [UUID] {
        var seen = Set<UUID>()
        var ids: [UUID] = []

        if let sponsorMemberID, seen.insert(sponsorMemberID).inserted {
            ids.append(sponsorMemberID)
        }

        for memberID in relatedMemberIDs ?? [] where seen.insert(memberID).inserted {
            ids.append(memberID)
        }

        return ids
    }

    nonisolated func matchesSubscribedMembers(_ profile: UserProfile) -> Bool {
        let followedMemberIDs = Set(profile.subscribedMemberIDs)
        guard !followedMemberIDs.isEmpty else { return false }
        return subscriptionMemberIDs.contains { followedMemberIDs.contains($0) }
    }

    nonisolated func matchesSubscribedInterests(_ profile: UserProfile) -> Bool {
        let userSubCats = Set(profile.subscribedSubCategories.map { $0.lowercased() })
        let userLife = Set(profile.subscribedLifeAreas.map { $0.lowercased() })

        let billTopic = (subCategory ?? category).lowercased()
        let matchesCategory = userSubCats.contains(billTopic)
        let matchesLife = lifeAreas.contains { userLife.contains($0.lowercased()) }
        return matchesCategory || matchesLife || matchesSubscribedMembers(profile)
    }

    nonisolated func matchesPriorityAwareFeedEligibility(_ profile: UserProfile) -> Bool {
        if hasActivePriority { return true }
        guard matchesContentPreferences(profile.effectiveSelectedBillContentTypes) else { return false }
        return matchesSubscribedInterests(profile)
    }

    nonisolated func matchesPriorityAwareSubscription(_ profile: UserProfile) -> Bool {
        if hasActivePriority { return true }
        return matchesSubscribedInterests(profile)
    }

    nonisolated var contentTypePreference: BillContentTypePreference? {
        BillContentTypePreference.from(rawBillType: billType)
    }

    nonisolated func matchesContentPreferences(_ allowed: Set<BillContentTypePreference>) -> Bool {
        BillContentTypePreference.allows(rawBillType: billType, allowed: allowed)
    }
}

// MARK: - Renamed topics (LLM-10)

extension Bill {
    /// This bill with a legacy topic name in `subCategory` or `category` replaced by its current name
    /// (`SubscriptionsConfig.canonicalTopic`); every other field is kept as it is. Returns `self` when
    /// neither carries a legacy name. For bills that skip the processed-bill and manifest mappings, such
    /// as bills decoded from the disk cache (the synthesized `Codable` init keeps the stored labels).
    nonisolated func canonicalizingTopics() -> Bill {
        let canonicalSubCategory = subCategory.map(SubscriptionsConfig.canonicalTopic)
        let canonicalCategory = SubscriptionsConfig.canonicalTopic(category)
        guard canonicalSubCategory != subCategory || canonicalCategory != category else { return self }

        var copy = Bill(
            id: id,
            title: title,
            officialTitle: officialTitle,
            category: canonicalCategory,
            subCategory: canonicalSubCategory,
            summary: summary,
            soWhat: soWhat,
            billBreakdown: billBreakdown,
            storedAt: storedAt,
            link: link,
            actions: actions,
            committees: committees,
            lifeAreas: lifeAreas,
            billStatus: billStatus,
            vetoed: vetoed,
            statusIsUnknown: statusIsUnknown,
            guid: guid,
            congress: congress,
            billType: billType,
            billID: billID,
            sponsorMemberID: sponsorMemberID,
            sponsorDetail: sponsorDetail,
            relatedMemberIDs: relatedMemberIDs,
            passedHouse: passedHouse,
            passedSenate: passedSenate,
            userVoted: userVoted,
            userWatched: userWatched,
            userVote: userVote,
            lastVotedAt: lastVotedAt,
            userYeaCount: userYeaCount,
            userNayCount: userNayCount,
            isPriority: isPriority,
            priorityRank: priorityRank,
            priorityReason: priorityReason,
            priorityExpiresAt: priorityExpiresAt,
            officialVotes: officialVotes,
            isProcessedDetailHydrated: isProcessedDetailHydrated,
            manifestFacts: manifestFacts
        )
        // The init fills missing Congress counts from `officialVotes`; keep the stored ones exactly.
        copy.congressHouseYeaCount = congressHouseYeaCount
        copy.congressHouseNayCount = congressHouseNayCount
        copy.congressSenateYeaCount = congressSenateYeaCount
        copy.congressSenateNayCount = congressSenateNayCount
        return copy
    }
}

// MARK: - Vetoes (project decision 2026-11-19)

extension Bill.BillAction {
    /// A veto (31000, "Vetoed by President.") or pocket veto (30000, "Pocket vetoed by President."), read from the
    /// Library of Congress code, never the text. The House's own line is E30000, a code it also gives "Signed by
    /// President.", so it does not count.
    nonisolated var isVetoAction: Bool {
        Self.vetoActionCodes.contains(trimmedActionCode)
    }

    nonisolated private static let vetoActionCodes: Set<String> = ["31000", "30000"]

    nonisolated private var trimmedActionCode: String {
        (actionCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Processed-bill contract mapping

extension BillBreakdown {
    nonisolated init(dto: UserAPIContractsV1.ProcessedBillBreakdown) {
        self.init(who: dto.who, what: dto.what, how: dto.how, when: dto.when, where: dto.`where`, why: dto.why)
    }
}

extension Bill.BillAction {
    /// The contract lists only the fields the app reads, so `sourceSystem` and `committees` stay nil.
    nonisolated init(dto: UserAPIContractsV1.ProcessedBillAction) {
        self.init(
            actionCode: dto.actionCode,
            actionDate: dto.actionDate,
            text: dto.text,
            type: dto.type,
            sourceSystem: nil,
            committees: nil
        )
    }
}

extension Bill.BillCommittee {
    /// The contract lists only the fields the app reads, so `systemCode`, `type` and `url` stay nil.
    /// `activities` stays nil when the committee has none of its own (only its subcommittees acted),
    /// and an activity's `date` stays nil when Congress.gov gives none (Bills of Interest - Exchange of Letters).
    nonisolated init(dto: UserAPIContractsV1.ProcessedBillCommittee) {
        self.init(
            chamber: dto.chamber,
            name: dto.name,
            systemCode: nil,
            type: nil,
            url: nil,
            activities: dto.activities?.map { Activity(date: $0.date, name: $0.name) }
        )
    }
}

extension Bill.SponsorDetail {
    nonisolated init(dto: UserAPIContractsV1.BillSponsorDetail) {
        self.init(
            bioguideId: dto.bioguideId,
            name: dto.name,
            title: dto.title,
            party: dto.party,
            state: dto.state,
            district: dto.district
        )
    }

    /// The details of the sponsor `sponsorID` (the processed bill's first sponsor) among its `sponsorDetails`, matched
    /// by bioguide ID: the server leaves out a sponsor Congress.gov gives no name, so the lists need not line up. Both
    /// IDs are trimmed: the server reads them from the same Congress.gov field but trims only the details' one, so
    /// only whitespace can tell them apart. Nil when the bill carries no details for them.
    nonisolated static func sponsor(_ sponsorID: String?, in details: [UserAPIContractsV1.BillSponsorDetail]?) -> Bill.SponsorDetail? {
        guard let sponsorID = sponsorID.trimmedNonEmpty,
              let detail = details?.first(where: { $0.bioguideId.trimmedNonEmpty == sponsorID }) else { return nil }
        return Bill.SponsorDetail(dto: detail)
    }

    /// The member ID of the sponsor these details are for, in the form `Bill.sponsorMemberID` takes (the trimmed
    /// bioguide ID), so a bill names a sponsor from its details only when they are its sponsor's.
    nonisolated var memberID: UUID? {
        bioguideId.trimmedNonEmpty.map { UUID.deterministic(from: $0) }
    }
}

extension Bill.OfficialVotesBreakdown {
    nonisolated init(dto: UserAPIContractsV1.OfficialVotesBreakdown) {
        self.init(
            house: dto.house.map(Bill.OfficialChamberVote.init(dto:)),
            senate: dto.senate.map(Bill.OfficialChamberVote.init(dto:)),
            lastSyncedAt: dto.lastSyncedAt,
            source: dto.source,
            completeness: dto.completeness
        )
    }
}

extension Bill.OfficialChamberVote {
    nonisolated init(dto: UserAPIContractsV1.OfficialChamberVote) {
        self.init(
            yea: dto.yea,
            nay: dto.nay,
            present: dto.present,
            notVoting: dto.notVoting,
            totalCounted: dto.totalCounted,
            actionCode: dto.actionCode,
            actionDate: dto.actionDate,
            resultText: dto.resultText,
            memberDataAvailable: dto.memberDataAvailable,
            members: dto.members.map {
                Bill.OfficialVoteMember(
                    bioguideId: $0.bioguideId,
                    displayName: $0.displayName,
                    party: $0.party,
                    state: $0.state,
                    district: $0.district,
                    votePosition: $0.votePosition
                )
            }
        )
    }
}
