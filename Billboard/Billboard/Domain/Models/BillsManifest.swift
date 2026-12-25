import Foundation

// Nonisolated so the manifest can be decoded, merged and cached off the main actor.
nonisolated struct BillsManifest: Codable, Sendable {
    let generatedAt: String?
    let count: Int?
    let bills: [BillsManifestItem]
}

nonisolated struct BillsManifestItem: Codable, Hashable, Sendable {
    let guid: String
    let congress: String?
    let billType: String?
    let billID: String?
    let updatedAt: String?
    let subCategories: [String]
    let lifeAreas: [String]
    let sponsors: [String]
    let cosponsors: [String]
    let isPriority: Bool?
    let priorityRank: Int?
    let priorityReason: String?
    let priorityExpiresAt: String?
    let title: String
    let billStatus: String?
    /// True when the bill's veto stands (project decision 2026-11-19); nil otherwise. The server sends it
    /// only as true, beside an unchanged `billStatus`.
    let vetoed: Bool?
    /// What the row says of the bill beyond its status (UX-29, UX-38). Every field is optional, so a manifest from a
    /// server before them, or a copy cached before them, decodes with none (`Facts.empty`). Each bill the row stands
    /// for keeps them as `Bill.manifestFacts` (`BillsStore.placeholderBill(from:)`, `applyingManifestRowFacts`): the
    /// ceremonial flag and the introduction day decide a slip's tag, its NEW stamp and its place on the Bills list.
    let facts: Facts
    let civicProfile: [String: Double]?

    /// The bill facts the server adds to each manifest row (server PR S1), as it sends them: the ceremonial flag only
    /// as true, the days as YYYY-MM-DD. They come from one processed bill, so the cache and the store keep or replace
    /// them as one set. In a manifest they are read and written as fields of the item, not as an object of their own;
    /// a bill (`Bill.manifestFacts`) keeps them as one object in the bills cache.
    nonisolated struct Facts: Codable, Hashable, Sendable {
        /// True for a ceremonial resolution (one that designates a day or week, or recognizes, honors or
        /// congratulates someone); nil otherwise.
        let isCommemorative: Bool?
        /// The day the bill was introduced.
        let introducedDate: String?
        /// The day the House passed it (action code 8000), whatever its status says now.
        let passedHouseOn: String?
        /// The day the Senate passed it (action code 17000), whatever its status says now.
        let passedSenateOn: String?
        /// Congress's latest action on it.
        let latestAction: LatestAction?
        /// How far the bill got, as the server works it out: a stage of the shared table
        /// (`UserAPIContractsV1.billStageTable`), or one this version does not know. Nil from a server before stages.
        let stage: String?
        /// The day it got there.
        let stageOn: String?
        /// The last day a chamber took the bill up or voted on it.
        let lastFloorOn: String?

        nonisolated struct LatestAction: Codable, Hashable, Sendable {
            let actionDate: String
            /// Congress.gov's text; nil when the action has none.
            let text: String?

            nonisolated init(actionDate: String, text: String? = nil) {
                self.actionDate = actionDate
                self.text = text
            }

            /// A text that is not a string reads as none.
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                actionDate = try container.decode(String.self, forKey: .actionDate)
                text = (try? container.decodeIfPresent(String.self, forKey: .text)) ?? nil
            }
        }

        /// No facts: a row from a server before S1, or a copy cached before it. Not `none`, which would read as
        /// `Optional.none` wherever a `Facts?` is compared.
        static let empty = Facts()

        nonisolated init(
            isCommemorative: Bool? = nil,
            introducedDate: String? = nil,
            passedHouseOn: String? = nil,
            passedSenateOn: String? = nil,
            latestAction: LatestAction? = nil,
            stage: String? = nil,
            stageOn: String? = nil,
            lastFloorOn: String? = nil
        ) {
            self.isCommemorative = isCommemorative
            self.introducedDate = introducedDate
            self.passedHouseOn = passedHouseOn
            self.passedSenateOn = passedSenateOn
            self.latestAction = latestAction
            self.stage = stage
            self.stageOn = stageOn
            self.lastFloorOn = lastFloorOn
        }

        /// The facts with their strings trimmed: an empty one, a latest action without a day and a flag that is not
        /// true read as none.
        var canonical: Facts {
            let action = latestAction.flatMap { action -> LatestAction? in
                guard let day = Self.trimmedOrNil(action.actionDate) else { return nil }
                return LatestAction(actionDate: day, text: Self.trimmedOrNil(action.text))
            }
            return Facts(
                isCommemorative: isCommemorative == true ? true : nil,
                introducedDate: Self.trimmedOrNil(introducedDate),
                passedHouseOn: Self.trimmedOrNil(passedHouseOn),
                passedSenateOn: Self.trimmedOrNil(passedSenateOn),
                latestAction: action,
                stage: Self.trimmedOrNil(stage),
                stageOn: Self.trimmedOrNil(stageOn),
                lastFloorOn: Self.trimmedOrNil(lastFloorOn)
            )
        }

        /// A bill's cached facts are display-only, like the item's own: a value of the wrong type reads as absent, the
        /// flag only as true, and a value that is not an object at all as none, so a cached bill never fails to decode
        /// over them.
        init(from decoder: Decoder) throws {
            guard let container = try? decoder.container(keyedBy: CodingKeys.self) else {
                self.init()
                return
            }
            self.init(
                isCommemorative: (try? container.decodeIfPresent(Bool.self, forKey: .isCommemorative)) == true ? true : nil,
                introducedDate: (try? container.decodeIfPresent(String.self, forKey: .introducedDate)) ?? nil,
                passedHouseOn: (try? container.decodeIfPresent(String.self, forKey: .passedHouseOn)) ?? nil,
                passedSenateOn: (try? container.decodeIfPresent(String.self, forKey: .passedSenateOn)) ?? nil,
                latestAction: (try? container.decodeIfPresent(LatestAction.self, forKey: .latestAction)) ?? nil,
                stage: (try? container.decodeIfPresent(String.self, forKey: .stage)) ?? nil,
                stageOn: (try? container.decodeIfPresent(String.self, forKey: .stageOn)) ?? nil,
                lastFloorOn: (try? container.decodeIfPresent(String.self, forKey: .lastFloorOn)) ?? nil
            )
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(isCommemorative, forKey: .isCommemorative)
            try container.encodeIfPresent(introducedDate, forKey: .introducedDate)
            try container.encodeIfPresent(passedHouseOn, forKey: .passedHouseOn)
            try container.encodeIfPresent(passedSenateOn, forKey: .passedSenateOn)
            try container.encodeIfPresent(latestAction, forKey: .latestAction)
            try container.encodeIfPresent(stage, forKey: .stage)
            try container.encodeIfPresent(stageOn, forKey: .stageOn)
            try container.encodeIfPresent(lastFloorOn, forKey: .lastFloorOn)
        }

        private enum CodingKeys: String, CodingKey {
            case isCommemorative
            case introducedDate
            case passedHouseOn
            case passedSenateOn
            case latestAction
            case stage
            case stageOn
            case lastFloorOn
        }

        /// How many facts are present, for the cache's choice between two copies of one date.
        var presentCount: Int {
            (isCommemorative == true ? 1 : 0)
                + (introducedDate == nil ? 0 : 1)
                + (passedHouseOn == nil ? 0 : 1)
                + (passedSenateOn == nil ? 0 : 1)
                + (latestAction == nil ? 0 : 1)
                + (stage == nil ? 0 : 1)
                + (stageOn == nil ? 0 : 1)
                + (lastFloorOn == nil ? 0 : 1)
        }

        private static func trimmedOrNil(_ value: String?) -> String? {
            guard let cleaned = value?.trimmingCharacters(in: .whitespacesAndNewlines), !cleaned.isEmpty else { return nil }
            return cleaned
        }
    }

    nonisolated init(
        guid: String,
        congress: String?,
        billType: String?,
        billID: String?,
        updatedAt: String? = nil,
        subCategories: [String],
        lifeAreas: [String],
        sponsors: [String],
        cosponsors: [String],
        isPriority: Bool? = nil,
        priorityRank: Int? = nil,
        priorityReason: String? = nil,
        priorityExpiresAt: String? = nil,
        title: String,
        billStatus: String? = nil,
        vetoed: Bool? = nil,
        facts: Facts = .empty,
        civicProfile: [String: Double]? = nil
    ) {
        self.guid = guid
        self.congress = congress
        self.billType = billType
        self.billID = billID
        self.updatedAt = updatedAt
        self.subCategories = subCategories
        self.lifeAreas = lifeAreas
        self.sponsors = sponsors
        self.cosponsors = cosponsors
        self.isPriority = isPriority
        self.priorityRank = priorityRank
        self.priorityReason = priorityReason
        self.priorityExpiresAt = priorityExpiresAt
        self.title = title
        self.billStatus = billStatus
        self.vetoed = vetoed
        self.facts = facts
        self.civicProfile = civicProfile
    }

    /// This item with `facts` in place of its own.
    func replacingFacts(_ facts: Facts) -> BillsManifestItem {
        BillsManifestItem(
            guid: guid,
            congress: congress,
            billType: billType,
            billID: billID,
            updatedAt: updatedAt,
            subCategories: subCategories,
            lifeAreas: lifeAreas,
            sponsors: sponsors,
            cosponsors: cosponsors,
            isPriority: isPriority,
            priorityRank: priorityRank,
            priorityReason: priorityReason,
            priorityExpiresAt: priorityExpiresAt,
            title: title,
            billStatus: billStatus,
            vetoed: vetoed,
            facts: facts,
            civicProfile: civicProfile
        )
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DecodingKeys.self)

        guid = try container.decode(String.self, forKey: .guid)
        congress = try container.decodeIfPresent(String.self, forKey: .congress)

        // Server-side uses query key `type`, but manifest may emit `billType` or `bill_type`.
        let billTypeCamel = try container.decodeIfPresent(String.self, forKey: .billType)
        let billTypeType = try container.decodeIfPresent(String.self, forKey: .type)
        let billTypeSnake = try container.decodeIfPresent(String.self, forKey: .billTypeSnake)
        billType = billTypeCamel ?? billTypeType ?? billTypeSnake

        // Server-side uses query key `bill_id`, but manifest may emit `billID` or `billId`.
        let billIdUpper = try container.decodeIfPresent(String.self, forKey: .billID)
        let billIdLower = try container.decodeIfPresent(String.self, forKey: .billId)
        let billIdSnake = try container.decodeIfPresent(String.self, forKey: .billIdSnake)
        billID = billIdUpper ?? billIdLower ?? billIdSnake
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)

        subCategories = (try container.decodeIfPresent([String].self, forKey: .subCategories)) ?? []
        lifeAreas = (try container.decodeIfPresent([String].self, forKey: .lifeAreas)) ?? []
        sponsors = (try container.decodeIfPresent([String].self, forKey: .sponsors)) ?? []
        cosponsors = (try container.decodeIfPresent([String].self, forKey: .cosponsors)) ?? []
        // `voteCount` (other users' votes) is not read: no longer sent (INT-11), and ignored when an old
        // server or cache file still has it.
        isPriority = try container.decodeIfPresent(Bool.self, forKey: .isPriority)
        priorityRank = try container.decodeIfPresent(Int.self, forKey: .priorityRank)
        priorityReason = try container.decodeIfPresent(String.self, forKey: .priorityReason)
        priorityExpiresAt = try container.decodeIfPresent(String.self, forKey: .priorityExpiresAt)
        title = (try container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        billStatus = try container.decodeIfPresent(String.self, forKey: .billStatus)
        // A display-only flag never fails the whole manifest: a value that is not a boolean reads as absent,
        // and so does false (the server sends only true).
        vetoed = (try? container.decodeIfPresent(Bool.self, forKey: .vetoed)) == true ? true : nil
        // The facts are display-only too: in a cached copy, a value of the wrong type reads as absent, so it never fails
        // the copy. A network or snapshot manifest is decoded
        // through `UserAPIContractsV1.BillsManifest`, whose synthesized decoding fails on one; there
        // `BillsService.decodeManifest` drops the malformed facts and decodes again.
        facts = Facts(
            isCommemorative: (try? container.decodeIfPresent(Bool.self, forKey: .isCommemorative)) == true ? true : nil,
            introducedDate: (try? container.decodeIfPresent(String.self, forKey: .introducedDate)) ?? nil,
            passedHouseOn: (try? container.decodeIfPresent(String.self, forKey: .passedHouseOn)) ?? nil,
            passedSenateOn: (try? container.decodeIfPresent(String.self, forKey: .passedSenateOn)) ?? nil,
            latestAction: (try? container.decodeIfPresent(Facts.LatestAction.self, forKey: .latestAction)) ?? nil,
            stage: (try? container.decodeIfPresent(String.self, forKey: .stage)) ?? nil,
            stageOn: (try? container.decodeIfPresent(String.self, forKey: .stageOn)) ?? nil,
            lastFloorOn: (try? container.decodeIfPresent(String.self, forKey: .lastFloorOn)) ?? nil
        )
        civicProfile = try container.decodeIfPresent([String: Double].self, forKey: .civicProfile)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(guid, forKey: .guid)
        try container.encodeIfPresent(congress, forKey: .congress)
        try container.encodeIfPresent(billType, forKey: .billType)
        try container.encodeIfPresent(billID, forKey: .billID)
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
        try container.encode(subCategories, forKey: .subCategories)
        try container.encode(lifeAreas, forKey: .lifeAreas)
        try container.encode(sponsors, forKey: .sponsors)
        try container.encode(cosponsors, forKey: .cosponsors)
        try container.encodeIfPresent(isPriority, forKey: .isPriority)
        try container.encodeIfPresent(priorityRank, forKey: .priorityRank)
        try container.encodeIfPresent(priorityReason, forKey: .priorityReason)
        try container.encodeIfPresent(priorityExpiresAt, forKey: .priorityExpiresAt)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(billStatus, forKey: .billStatus)
        try container.encodeIfPresent(vetoed, forKey: .vetoed)
        try container.encodeIfPresent(facts.isCommemorative, forKey: .isCommemorative)
        try container.encodeIfPresent(facts.introducedDate, forKey: .introducedDate)
        try container.encodeIfPresent(facts.passedHouseOn, forKey: .passedHouseOn)
        try container.encodeIfPresent(facts.passedSenateOn, forKey: .passedSenateOn)
        try container.encodeIfPresent(facts.latestAction, forKey: .latestAction)
        try container.encodeIfPresent(facts.stage, forKey: .stage)
        try container.encodeIfPresent(facts.stageOn, forKey: .stageOn)
        try container.encodeIfPresent(facts.lastFloorOn, forKey: .lastFloorOn)
        try container.encodeIfPresent(civicProfile, forKey: .civicProfile)
    }

    private enum CodingKeys: String, CodingKey {
        case guid
        case congress
        case billType
        case billID
        case updatedAt
        case subCategories
        case lifeAreas
        case sponsors
        case cosponsors
        case isPriority
        case priorityRank
        case priorityReason
        case priorityExpiresAt
        case title
        case billStatus
        case vetoed
        case isCommemorative
        case introducedDate
        case passedHouseOn
        case passedSenateOn
        case latestAction
        case stage
        case stageOn
        case lastFloorOn
        case civicProfile
    }

    private enum DecodingKeys: String, CodingKey {
        case guid
        case congress
        case billType
        case billTypeSnake = "bill_type"
        case type
        case billID
        case billId
        case billIdSnake = "bill_id"
        case updatedAt
        case subCategories
        case lifeAreas
        case sponsors
        case cosponsors
        case isPriority
        case priorityRank
        case priorityReason
        case priorityExpiresAt
        case title
        case billStatus
        case vetoed
        case isCommemorative
        case introducedDate
        case passedHouseOn
        case passedSenateOn
        case latestAction
        case stage
        case stageOn
        case lastFloorOn
        case civicProfile
    }
}

nonisolated extension BillsManifestItem {
    init(dto: UserAPIContractsV1.BillsManifestItem) {
        self.init(
            guid: dto.guid,
            congress: dto.congress,
            billType: dto.billType,
            billID: dto.billNumber,
            updatedAt: dto.updatedAt,
            subCategories: dto.subCategories ?? [],
            lifeAreas: dto.lifeAreas ?? [],
            sponsors: dto.sponsors ?? [],
            cosponsors: dto.cosponsors ?? [],
            isPriority: dto.isPriority,
            priorityRank: dto.priorityRank,
            priorityReason: dto.priorityReason,
            priorityExpiresAt: dto.priorityExpiresAt,
            title: dto.title ?? "",
            billStatus: dto.billStatus,
            vetoed: dto.vetoed == true ? true : nil,
            facts: Facts(
                isCommemorative: dto.isCommemorative == true ? true : nil,
                introducedDate: dto.introducedDate,
                passedHouseOn: dto.passedHouseOn,
                passedSenateOn: dto.passedSenateOn,
                latestAction: dto.latestAction.map { Facts.LatestAction(actionDate: $0.actionDate, text: $0.text) },
                stage: dto.stage,
                stageOn: dto.stageOn,
                lastFloorOn: dto.lastFloorOn
            ),
            civicProfile: dto.civicProfile
        )
    }
}
