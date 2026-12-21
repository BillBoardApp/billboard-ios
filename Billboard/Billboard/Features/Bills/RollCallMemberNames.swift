import Foundation

// MARK: - Members' names on a roll call
//
// A roll call names its members its own way: the Senate's "Kaine (D-VA)", the House's "Walkinshaw, James". The bill
// page shows, and VoiceOver reads, the member's name as the Congress tab writes it, "Tim Kaine". Display only: the bill
// keeps the roll call's name, and How Congress voted's list is still ordered by it, which is by last name.

/// The names that one chamber's roll call shows, worked out once for the whole list.
///
/// A member in the members manifest has the manifest's name, as every member row on the Congress tab. For one it does
/// not have (they left Congress, or it has not loaded), or whose ID may be a successor's (`manifestName`), the roll
/// call's name is tidied (`RollCallName`): "Kaine", "James Walkinshaw". A tidied name that another member on the roll
/// call shares keeps its party and state, so two senators named Scott read "Scott (R-FL)" and "Scott (R-SC)".
struct RollCallMemberNames {
    /// By upper-cased bioguide ID.
    private let names: [String: String]

    /// - Parameters:
    ///   - members: every member on the chamber's roll call, not only the ones shown.
    ///   - date: the day of the roll call, as it gives it (`OfficialChamberVote.actionDate`).
    ///   - manifest: the members manifest by upper-cased bioguide ID.
    init(_ members: [Bill.OfficialVoteMember], date: String?, manifest: [String: CongressMemberManifestItem]) {
        var names: [String: String] = [:]
        var tidied: [String: RollCallName] = [:]
        for member in members {
            let id = member.bioguideId.uppercased()
            if let name = manifest[id].flatMap({ Self.manifestName(of: $0, onRollCallOf: date) }) {
                names[id] = name
            } else {
                tidied[id] = RollCallName(member.displayName)
            }
        }
        // Only a party and state can be kept, so without any (every House name) nobody needs comparing.
        let holders = tidied.values.contains { $0.affiliation != nil } ? Self.holders(of: members) : [:]
        for (id, name) in tidied {
            let isShared = holders[Self.key(name.isLastNameOnly ? name.lastName : name.name), default: []].count > 1
            names[id] = isShared ? name.withAffiliation : name.name
        }
        self.names = names
    }

    /// The name for `member`'s row, printed and spoken.
    func name(of member: Bill.OfficialVoteMember) -> String {
        names[member.bioguideId.uppercased()] ?? RollCallName(member.displayName).name
    }

    /// The members manifest's name for `item` on a roll call of `date`. Nil when it is blank, and for a senator in
    /// `firstDays` when the roll call is from before they took their seat (the vote is their predecessor's) or has no
    /// date to tell by: the roll call's own name is true of either.
    static func manifestName(of item: CongressMemberManifestItem, onRollCallOf date: String?) -> String? {
        if let firstDay = firstDays[item.id.uppercased()] {
            guard let held = FlexibleISO8601.parse(date), let seated = FlexibleISO8601.parse(firstDay),
                  held >= seated else { return nil }
        }
        return item.name.trimmedNonEmpty
    }

    /// The first day in the Senate, by upper-cased bioguide ID, of each senator who followed one of the same last name
    /// from the same state.
    ///
    /// The Senate's roll calls carry no bioguide IDs, so the server finds each senator's by last name and state among
    /// today's senators, and a predecessor's vote gets the successor's ID. The members manifest does not say when a
    /// senator took their seat, so the app cannot tell in general. The House's roll calls carry the members' own IDs.
    private static let firstDays = [
        // Darline Graham, sworn in on July 14, 2026, to finish Lindsey Graham's term (R-SC).
        "G000608": "2026-07-14"
    ]

    /// Who on the roll call has each last name and each whole name, whether or not the manifest has them.
    private static func holders(of members: [Bill.OfficialVoteMember]) -> [String: Set<String>] {
        var holders: [String: Set<String>] = [:]
        for member in members {
            let name = RollCallName(member.displayName)
            for key in [key(name.lastName), key(name.name)] {
                holders[key, default: []].insert(member.bioguideId.uppercased())
            }
        }
        return holders
    }

    /// A name to compare: "Luján" and "LUJAN" are one.
    private static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// One name as a roll call writes it, tidied: a party and state in brackets at the end come off ("Kaine (D-VA)" is
/// "Kaine"), and "Last, First" is turned round ("Walkinshaw, James" is "James Walkinshaw"), with a generational suffix
/// kept at the end as the members manifest writes it ("Bishop, Sanford D., Jr." is "Sanford D. Bishop, Jr."). A form it
/// does not know is left as the roll call has it.
struct RollCallName {
    /// First name first, without the party and state.
    let name: String
    /// The last name, without a suffix: "Bishop". A name with no comma may be a last name of several words ("Cortez
    /// Masto (D-NV)"), so all of it counts.
    let lastName: String
    /// The roll call gives no first name, as the Senate's never does.
    let isLastNameOnly: Bool
    /// The party and state that came off, in their brackets: "(D-VA)", or "(NJ)" for a state alone.
    let affiliation: String?

    /// The name with the party and state that came off, as the roll call writes a senator: "Scott (R-FL)".
    var withAffiliation: String {
        [name, affiliation].compactMap { $0 }.joined(separator: " ")
    }

    init(_ rollCallName: String) {
        let raw = rollCallName.trimmed
        let (bare, affiliation) = Self.splittingAffiliation(raw)
        let parts = bare.split(separator: ",", omittingEmptySubsequences: false).map { String($0).trimmed }
        let last = parts.first ?? ""
        lastName = Self.splittingSuffix(last).name

        // "Bishop, Sanford D., Jr.", or "Bishop, Sanford D. Jr.": the suffix is a part of its own, or ends the first
        // names.
        var rest = Array(parts.dropFirst())
        if rest.count == 1, let suffix = Self.splittingSuffix(rest[0]).suffix {
            rest = [Self.splittingSuffix(rest[0]).name, suffix]
        }
        let suffixes = rest.filter { CongressMemberNameSortKey.isGenerationalSuffix($0) }
        let firstNames = rest.filter { !CongressMemberNameSortKey.isGenerationalSuffix($0) }

        // Not a form this knows: an empty part, more parts than a name has, or brackets that are not a party and state.
        guard !parts.contains(""), suffixes.count <= 1, firstNames.count <= 1, !bare.hasSuffix(")") else {
            name = raw
            isLastNameOnly = false
            self.affiliation = nil
            return
        }
        let direct = (firstNames + [last]).joined(separator: " ")
        name = suffixes.first.map { direct + Self.separator(before: $0) + $0 } ?? direct
        isLastNameOnly = firstNames.isEmpty
        self.affiliation = affiliation
    }

    /// "Kaine (D-VA)" is "Kaine" and "(D-VA)"; "Smith (NJ)" is "Smith" and "(NJ)". Only a postal code counts as the
    /// state, so any other brackets stay on the name.
    private static func splittingAffiliation(_ raw: String) -> (name: String, affiliation: String?) {
        guard raw.hasSuffix(")"), let open = raw.lastIndex(of: "("),
              let name = String(raw[..<open]).trimmedNonEmpty else { return (raw, nil) }
        let codes = raw[raw.index(after: open)...].dropLast().split(separator: "-", omittingEmptySubsequences: false)
        guard let state = codes.last, codes.count <= 2,
              codes.allSatisfy({ (1...3).contains($0.count) && $0.allSatisfy(\.isUppercase) }),
              USStateNames.name(forPostalCode: String(state)) != nil else { return (raw, nil) }
        return (name, String(raw[open...]))
    }

    /// "Sanford D. Jr." is "Sanford D." and "Jr."; a suffix alone is not split.
    private static func splittingSuffix(_ words: String) -> (name: String, suffix: String?) {
        guard let space = words.lastIndex(where: \.isWhitespace) else { return (words, nil) }
        let last = String(words[words.index(after: space)...])
        guard CongressMemberNameSortKey.isGenerationalSuffix(last) else { return (words, nil) }
        return (String(words[..<space]).trimmed, last)
    }

    /// The manifest writes "Donald S. Beyer, Jr."; a numeral ("II", "III", "IV") takes no comma.
    private static func separator(before suffix: String) -> String {
        suffix.lowercased().hasPrefix("i") ? " " : ", "
    }
}
