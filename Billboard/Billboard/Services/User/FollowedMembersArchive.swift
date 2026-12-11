import Foundation

/// The members each account follows, as the members list last named them, kept on this device (REL-46 A4; project
/// decision of 2026-11-23, a device archive for names). From January 3, 2027 the list names the 120th Congress, and a followed
/// member who left Congress is in it no more: their entry here keeps the name, so Members you follow can say who left
/// ("Jane Doe is no longer in Congress."). A new device, or one whose archive was never filled, shows the count without
/// names.
///
/// Each entry holds the bioguide ID, name, party, chamber, state and district. The archive is upsert only: when the
/// members list and the follows are both known, the followed members the list names are added or updated
/// (`upserting`), and the entries of followed members it no longer names are kept. An entry goes only when that member
/// is unfollowed (`removing`), and the whole archive goes at sign-out (`UserLocalDataPurge`).
///
/// One `DiskJSONCache` file holds every account's entries by user ID, so the sign-out that does not know the account
/// can still remove them all.
enum FollowedMembersArchive {
    struct Entry: Codable, Equatable, Hashable, Sendable {
        let bioguideId: String
        let name: String
        let party: String?
        let chamber: String?
        let state: String?
        let district: String?

        init(bioguideId: String, name: String, party: String?, chamber: String?, state: String?, district: String?) {
            self.bioguideId = bioguideId
            self.name = name
            self.party = party
            self.chamber = chamber
            self.state = state
            self.district = district
        }

        init(_ member: CongressMemberManifestItem) {
            self.init(
                bioguideId: member.id,
                name: member.name,
                party: member.party,
                chamber: member.chamber,
                state: member.state,
                district: member.district
            )
        }

        /// The member's UUID, as the profile stores a follow (`UUID.deterministic(from:)` of the bioguide ID).
        var memberID: UUID { UUID.deterministic(from: bioguideId) }
    }

    static let storageKey = "FollowedMembersArchive.v1"

    // MARK: - Merging (pure)

    /// `entries` with each followed member that `manifest` lists added, or updated to the list's name, party,
    /// chamber, state and district. Entries the list does not name are kept, followed or not; nothing is removed.
    /// Sorted in roster order (last name, then first name), so the result does not depend on the order of the follows.
    static func upserting(
        _ entries: [Entry],
        followedIDs: Set<UUID>,
        manifest: [CongressMemberManifestItem]
    ) -> [Entry] {
        guard !followedIDs.isEmpty, !manifest.isEmpty else { return entries }
        var byID = Dictionary(entries.map { ($0.memberID, $0) }, uniquingKeysWith: { first, _ in first })
        for member in manifest {
            let memberID = UUID.deterministic(from: member.id)
            guard followedIDs.contains(memberID), member.id.trimmedNonEmpty != nil else { continue }
            byID[memberID] = Entry(member)
        }
        return sorted(Array(byID.values))
    }

    /// `entries` without the members in `memberIDs`: they were unfollowed.
    static func removing(_ memberIDs: Set<UUID>, from entries: [Entry]) -> [Entry] {
        guard !memberIDs.isEmpty else { return entries }
        return entries.filter { !memberIDs.contains($0.memberID) }
    }

    /// Each member's bioguide ID in `manifest`, else in `entries` (a member who left Congress is in the list no more):
    /// what an unfollow names when the profile does not know the stored value (a profile cached before 1.3).
    static func manifestIDs(
        for memberIDs: Set<UUID>,
        manifest: [CongressMemberManifestItem],
        entries: [Entry]
    ) -> [UUID: String] {
        var ids: [UUID: String] = [:]
        for entry in entries where memberIDs.contains(entry.memberID) {
            ids[entry.memberID] = entry.bioguideId
        }
        for member in manifest {
            let memberID = UUID.deterministic(from: member.id)
            if memberIDs.contains(memberID) { ids[memberID] = member.id }
        }
        return ids
    }

    private static func sorted(_ entries: [Entry]) -> [Entry] {
        entries
            .map { (entry: $0, key: CongressMemberNameSortKey(name: $0.name)) }
            .sorted { ($0.key, $0.entry.bioguideId) < ($1.key, $1.entry.bioguideId) }
            .map(\.entry)
    }

    // MARK: - Storage

    /// The account's entries, in roster order; empty when it has none or the file cannot be read.
    static func entries(userId: String) -> [Entry] {
        guard let userId = userId.trimmedNonEmpty else { return [] }
        return readAll()[userId] ?? []
    }

    /// Replaces the account's entries; an empty list removes the account, and the file when no account is left.
    static func store(_ entries: [Entry], userId: String) {
        guard let userId = userId.trimmedNonEmpty else { return }
        var all = readAll()
        all[userId] = entries.isEmpty ? nil : entries
        writeAll(all)
    }

    /// Removes the account's entries (sign-out).
    static func remove(userId: String) {
        store([], userId: userId)
    }

    /// Removes every account's entries (a sign-out that does not know the account).
    static func removeAll() {
        DiskJSONCache.removeData(forKey: storageKey)
    }

    private static func readAll() -> [String: [Entry]] {
        guard let data = DiskJSONCache.data(forKey: storageKey) else { return [:] }
        do {
            return try JSONDecoder.usingDefaultKeys().decode([String: [Entry]].self, from: data)
        } catch {
            AppLog.decodingFailure(error, decoding: [String: [Entry]].self, label: "FollowedMembersArchive", logger: AppLog.store)
            return [:]
        }
    }

    private static func writeAll(_ all: [String: [Entry]]) {
        guard !all.isEmpty else {
            removeAll()
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(all) else { return }
        DiskJSONCache.store(data, forKey: storageKey)
    }
}
