import Foundation

struct CongressMember: Identifiable, Hashable {
    let id: UUID
    let name: String
    let state: String
    /// Two-letter postal code when known (e.g. "VA"); `state` may hold the full name.
    let stateCode: String?
    let chamber: String // e.g. "House", "Senate"

    // Enriched profile (from processed congress member payload)
    let imageUrl: URL?
    let sponsoredLegislationCount: Int?
    let cosponsoredLegislationCount: Int?
    let currentCongressBillsSupportedCount: Int?
    /// BillBoard's own counts of the 119th Congress bills it tracks that this member sponsored or
    /// cosponsored. Nil when the payload does not carry them.
    let trackedSponsoredCount: Int?
    let trackedSupportedCount: Int?
    /// BillBoard's counts for the Congress the server says they cover (REL-46): the newest Congress the member has
    /// counts in, else the 119th. When the member's own payload has no counts (its stats could not be read), these
    /// are the members list's. Nil from services before REL-46 and when neither has counts; the page then falls back
    /// to the 119th Congress counts above.
    let currentCongressCounts: TrackedCongressCounts?

    // Profile
    let biography: String
    let party: PoliticalParty
    let district: String? // House only (e.g. "CA-12")

    // Service: nil when the source doesn't say (the members list, a record with no terms), never a guess.
    let termsServed: Int?
    let serviceStartYear: Int?

    init(
        id: UUID,
        name: String,
        state: String,
        stateCode: String? = nil,
        chamber: String,
        imageUrl: URL? = nil,
        sponsoredLegislationCount: Int? = nil,
        cosponsoredLegislationCount: Int? = nil,
        currentCongressBillsSupportedCount: Int? = nil,
        trackedSponsoredCount: Int? = nil,
        trackedSupportedCount: Int? = nil,
        currentCongressCounts: TrackedCongressCounts? = nil,
        biography: String = "",
        party: PoliticalParty = .independent,
        district: String? = nil,
        termsServed: Int? = nil,
        serviceStartYear: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.state = state
        self.stateCode = stateCode
        self.chamber = chamber
        self.imageUrl = imageUrl
        self.sponsoredLegislationCount = sponsoredLegislationCount
        self.cosponsoredLegislationCount = cosponsoredLegislationCount
        self.currentCongressBillsSupportedCount = currentCongressBillsSupportedCount
        self.trackedSponsoredCount = trackedSponsoredCount
        self.trackedSupportedCount = trackedSupportedCount
        self.currentCongressCounts = currentCongressCounts
        self.biography = biography
        self.party = party
        self.district = district
        self.termsServed = termsServed
        self.serviceStartYear = serviceStartYear
    }

    var chamberDisplayName: String {
        CongressMember.displayChamberName(chamber)
    }

    /// Career totals reported by Congress.gov (`sponsoredLegislation.count` / `cosponsoredLegislation.count`). The labels
    /// are in sentence case, as the ledger prints them (UX-39h, approved 2026-12-12).
    var careerActivityRows: [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = []
        if let sponsoredLegislationCount {
            rows.append((label: "Proposed legislation", value: "\(sponsoredLegislationCount)"))
        }
        if let cosponsoredLegislationCount {
            rows.append((label: "Supported legislation", value: "\(cosponsoredLegislationCount)"))
        }
        return rows
    }

    /// The Congress the Tracked by Billboard counts cover, which their labels and their caption both name: the
    /// server's `currentCongressCounts.congress`, else the 119th, the Congress the older count fields cover. Never
    /// computed from the date (a project decision, 2026-11-23).
    var trackedCongress: Int {
        currentCongressCounts?.congress ?? TrackedCongressCounts.fieldsCongress
    }

    /// BillBoard's own counters: bills of `trackedCongress` it tracks that this member sponsored or
    /// cosponsored, "Sponsored in 120th Congress". `currentCongressCounts` gives both rows, zeros
    /// included. Without it the 119th Congress fields do, and payloads without the tracked counts
    /// (services before APPF-03) still show the supported count from
    /// `currentCongressBillsSupportedCount`. Empty when the member has no counts, and the page then has
    /// no Tracked by Billboard section.
    var trackedActivityRows: [(label: String, value: String)] {
        let congress = SpokenForm.ordinal(trackedCongress)
        if let currentCongressCounts {
            return [
                (label: "Sponsored in \(congress) Congress", value: "\(currentCongressCounts.sponsored)"),
                (label: "Supported in \(congress) Congress", value: "\(currentCongressCounts.supported)")
            ]
        }
        var rows: [(label: String, value: String)] = []
        if let trackedSponsoredCount {
            rows.append((label: "Sponsored in \(congress) Congress", value: "\(trackedSponsoredCount)"))
        }
        if let supported = trackedSupportedCount ?? currentCongressBillsSupportedCount {
            rows.append((label: "Supported in \(congress) Congress", value: "\(supported)"))
        }
        return rows
    }

    /// House district for display, e.g. "VA-11" or "AK At-Large". Nil when there is no district.
    var districtLabel: String? {
        CongressMember.districtLabel(state: stateCode ?? state, district: district)
    }

    static func displayChamberName(_ chamber: String) -> String {
        switch chamber {
        case "House":
            return "House of Representatives"
        default:
            return chamber
        }
    }

    /// Formats a House district as the state code plus the number without a leading zero ("VA-11",
    /// "VA-1", as the frames and every affiliation line write it: `CongressMemberLabel.seat`,
    /// `VoteResultsFormatting.districtLabel`), or "AK At-Large" for at-large seats. The state prefix is
    /// only added when `state` is a two-letter code. Returns nil when there is no district.
    static func districtLabel(state: String?, district: String?) -> String? {
        guard let rawDistrict = district?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawDistrict.isEmpty else { return nil }

        let upperState = state?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        let stateCode = (upperState.count == 2 && upperState.allSatisfy(\.isLetter)) ? upperState : ""

        guard let normalized = DistrictNormalization.normalize(rawDistrict, userState: stateCode) else { return nil }

        if normalized == "AT-LARGE" {
            return stateCode.isEmpty ? "At-Large" : "\(stateCode) At-Large"
        }

        let districtPart = Int(normalized).map(String.init) ?? rawDistrict
        return stateCode.isEmpty ? districtPart : "\(stateCode)-\(districtPart)"
    }
}

/// A member's tracked counts for one Congress, as the server sends them in `currentCongressCounts`
/// (REL-46): the newest Congress the member has counts in, else the 119th. Clients label the counts
/// with `congress`, never with a Congress computed from the date. Codable for the members manifest's
/// disk cache.
nonisolated struct TrackedCongressCounts: Codable, Hashable, Sendable {
    /// The Congress the older count fields (`trackedSponsoredCount`, `trackedSupportedCount`,
    /// `currentCongressBillsSupportedCount`) always cover.
    static let fieldsCongress = 119

    /// The Congress the counts cover, such as 120.
    let congress: Int
    /// Bills of that Congress that BillBoard tracks and this member sponsored.
    let sponsored: Int
    /// Bills of that Congress that BillBoard tracks and this member cosponsored.
    let supported: Int

    init(congress: Int, sponsored: Int, supported: Int) {
        self.congress = congress
        self.sponsored = sponsored
        self.supported = supported
    }

    init(dto: UserAPIContractsV1.CongressMemberCongressCounts) {
        self.init(congress: dto.congress, sponsored: dto.sponsored, supported: dto.supported)
    }
}

// MARK: - The member's record (UX-39d)

/// A member's latest roll-call vote on a bill in Billboard, in one chamber, as `GET /congress-member-record` sends
/// it: public facts as Congress records them, never a user's vote.
struct MemberRecordVote: Identifiable, Equatable {
    /// The bill's plain guid, such as BILLS-119hr1234.
    let guid: String
    /// The bill's Congress, such as 119; nil when the record's is not a number.
    let congress: Int?
    /// "H.R. 1234"; the guid when the bill type is not one Billboard knows.
    let number: String
    /// The bill's title in the bills manifest; nil when the bill has no manifest row yet.
    let title: String?
    /// "House" or "Senate": the chamber whose roll call this is.
    let chamber: String
    /// "Yea", "Nay", "Present" or "Not Voting", as Congress records it.
    let position: String
    /// The roll call's day as Congress records it, "2026-03-04" (Washington's day, with no time or zone). The page
    /// shows it exactly as sent: it is never read as a date, so no time zone can move it.
    let votedOn: String
    /// What the roll call was on, as Congress words it; nil when Congress gave none.
    let actionText: String?

    /// A member who moved chambers has one row per chamber on a bill.
    var id: String { "\(guid)#\(chamber)" }

    /// The member's Yea or Nay, the positions "voted alike" compares (UX-18, approved 2026-11-23); nil for Present and Not voting.
    var comparableVote: VoteType? {
        switch position.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "yea": return .yea
        case "nay": return .nay
        default: return nil
        }
    }

    init(
        guid: String,
        congress: Int?,
        number: String,
        title: String?,
        chamber: String,
        position: String,
        votedOn: String,
        actionText: String?
    ) {
        self.guid = guid
        self.congress = congress
        self.number = number
        self.title = title
        self.chamber = chamber
        self.position = position
        self.votedOn = votedOn
        self.actionText = actionText
    }

    init(dto: UserAPIContractsV1.CongressMemberRecordVote) {
        self.init(
            guid: dto.billGuid,
            congress: Int(dto.congress) ?? BillDisplayFormatting.congress(fromGuid: dto.billGuid),
            number: BillDisplayFormatting.officialBillNumber(billType: dto.billType, billNumber: dto.billNumber, guid: dto.billGuid)
                ?? dto.billGuid,
            title: dto.title?.trimmedNonEmpty,
            chamber: dto.chamber,
            position: dto.position,
            votedOn: dto.votedOn,
            actionText: dto.actionText?.trimmedNonEmpty
        )
    }
}

/// A bill in Billboard a member sponsored (not cosponsored), as `GET /congress-member-record` sends it on the first
/// page, with its status from the bills manifest.
struct MemberRecordBill: Identifiable, Equatable {
    /// The bill's plain guid, such as BILLS-119hr1234.
    let guid: String
    /// The bill's Congress, such as 120: Their bills is labelled by it (approved 2026-11-23).
    let congress: Int?
    /// "hr", "s", "hjres" and so on, for the ended-Congress stamp.
    let typeCode: String?
    /// "H.R. 1234"; the guid when the bill type is not one Billboard knows.
    let number: String
    let title: String?
    /// Nil when the manifest has no status for it (no manifest row yet, or one the app does not know): no stamp.
    let status: BillStatus?
    /// The bill's veto stands.
    let vetoed: Bool
    /// The days the bill passed the House and the Senate, when the server sends them
    /// (`BillsStore.oneChamberPassage(forGUID:typeCode:passedHouseOn:passedSenateOn:)`). Nil from an older server.
    var passedHouseOn: String? = nil
    var passedSenateOn: String? = nil

    var id: String { guid }

    init(
        guid: String,
        congress: Int?,
        typeCode: String?,
        number: String,
        title: String?,
        status: BillStatus?,
        vetoed: Bool,
        passedHouseOn: String? = nil,
        passedSenateOn: String? = nil
    ) {
        self.guid = guid
        self.congress = congress
        self.typeCode = typeCode
        self.number = number
        self.title = title
        self.status = status
        self.vetoed = vetoed
        self.passedHouseOn = passedHouseOn
        self.passedSenateOn = passedSenateOn
    }

    init(dto: UserAPIContractsV1.CongressMemberRecordBill) {
        self.init(
            guid: dto.billGuid,
            congress: Int(dto.congress) ?? BillDisplayFormatting.congress(fromGuid: dto.billGuid),
            typeCode: BillDisplayFormatting.billTypeCode(billType: dto.billType, billNumber: dto.billNumber, guid: dto.billGuid),
            number: BillDisplayFormatting.officialBillNumber(billType: dto.billType, billNumber: dto.billNumber, guid: dto.billGuid)
                ?? dto.billGuid,
            title: dto.title?.trimmedNonEmpty,
            status: dto.billStatus.flatMap(BillStatus.init(rawValue:)),
            vetoed: dto.vetoed == true,
            passedHouseOn: dto.passedHouseOn?.trimmedNonEmpty,
            passedSenateOn: dto.passedSenateOn?.trimmedNonEmpty
        )
    }

    /// The Congress the stamp says the bill ended with ("ENDED WITH THE 119TH CONGRESS", REL-46), or nil: a New or
    /// Updated bill of a Congress that has ended, by the rule every bill slip uses (`EndedCongress.stampCongress`).
    func endedCongress(at now: Date = CongressCalendar.now()) -> Int? {
        guard let status else { return nil }
        let record = EndedCongress.Record(
            congress: congress,
            typeCode: typeCode,
            status: status,
            isVetoed: vetoed && status != .finalized,
            titles: title ?? ""
        )
        return EndedCongress.stampCongress(for: record, at: now)
    }
}

/// Orders member names the way rosters do: by last name, then first name.
///
/// Member payloads carry only a display name ("Tim Kaine", occasionally "Kaine, Tim"), so the
/// last name is inferred: generational suffixes ("Jr.", "III") are ignored and surname particles
/// stay with the surname ("Van Hollen", "De La Cruz"). Two-word surnames without a particle
/// ("Wasserman Schultz") sort under their final word.
struct CongressMemberNameSortKey: Comparable {
    let lastName: String
    let givenNames: String
    let fullName: String

    init(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        fullName = trimmed

        var working = trimmed
        // Drop a trailing ", Jr." style suffix before checking for "Last, First" order.
        if let comma = working.lastIndex(of: ","),
           Self.isGenerationalSuffix(String(working[working.index(after: comma)...])) {
            working = String(working[..<comma])
        }

        if let comma = working.firstIndex(of: ",") {
            lastName = working[..<comma].trimmingCharacters(in: .whitespaces)
            givenNames = working[working.index(after: comma)...].trimmingCharacters(in: .whitespaces)
            return
        }

        var tokens = working.split(whereSeparator: \.isWhitespace).map(String.init)
        while tokens.count > 1, let last = tokens.last, Self.isGenerationalSuffix(last) {
            tokens.removeLast()
        }

        guard tokens.count > 1 else {
            lastName = working
            givenNames = ""
            return
        }

        var surnameStart = tokens.count - 1
        while surnameStart > 1, Self.surnameParticles.contains(tokens[surnameStart - 1].lowercased()) {
            surnameStart -= 1
        }

        lastName = tokens[surnameStart...].joined(separator: " ")
        givenNames = tokens[..<surnameStart].joined(separator: " ")
    }

    static func < (lhs: CongressMemberNameSortKey, rhs: CongressMemberNameSortKey) -> Bool {
        let pairs = [
            (lhs.lastName, rhs.lastName),
            (lhs.givenNames, rhs.givenNames),
            (lhs.fullName, rhs.fullName)
        ]
        for (left, right) in pairs {
            let result = left.localizedCaseInsensitiveCompare(right)
            if result != .orderedSame { return result == .orderedAscending }
        }
        return false
    }

    private static let generationalSuffixes: Set<String> = ["jr", "sr", "ii", "iii", "iv"]
    private static let surnameParticles: Set<String> = ["da", "de", "del", "della", "der", "di", "du", "la", "le", "van", "von"]

    /// "Jr.", "Sr", "III": a whole token, with or without its full stop.
    static func isGenerationalSuffix(_ token: String) -> Bool {
        let cleaned = token
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
            .lowercased()
        return generationalSuffixes.contains(cleaned)
    }
}
