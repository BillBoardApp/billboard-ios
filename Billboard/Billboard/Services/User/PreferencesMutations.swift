import Foundation

enum PreferencesMutations {
    static func diffStrings(previous: [String], updated: [String]) -> (toAdd: [String], toRemove: [String]) {
        let previousSet = Set(previous)
        let updatedSet = Set(updated)

        let toAdd = Array(updatedSet.subtracting(previousSet))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let toRemove = Array(previousSet.subtracting(updatedSet))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

        return (toAdd, toRemove)
    }

    static func categoryItems(for topics: [String]) -> [PreferencesItem] {
        topics
            .map { topic in
                let category = SubscriptionsConfig.subcategoryGroups.first(where: { $0.value.contains(topic) })?.key
                return PreferencesItem(subCategory: nil, preference: topic, category: category, type: "Category")
            }
    }

    static func lifeAreaItems(for lifeAreas: [String]) -> [PreferencesItem] {
        lifeAreas.map { life in
            PreferencesItem(subCategory: nil, preference: life, category: nil, type: "Life Area")
        }
    }

    static func congressMemberItemValue(manifestId: String?, uuid: UUID) -> String {
        let cleaned = (manifestId?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        return cleaned ?? uuid.uuidString
    }

    /// The values a DELETE must name to unfollow a member (REL-46 A4): what its preference rows store, each once
    /// (`UserProfile.memberPreferenceValues`: a bioguide ID, or the UUID string an older build wrote), else the
    /// member's id in the members list, else its UUID string (`congressMemberItemValue`). The server deletes the rows
    /// whose stored value it is given, so a follow saved as a UUID string goes only when that string is sent.
    static func congressMemberDeleteValues(storedValues: [String], manifestId: String?, uuid: UUID) -> [String] {
        var seen = Set<String>()
        let stored = storedValues
            .compactMap(\.trimmedNonEmpty)
            .filter { seen.insert($0).inserted }
        return stored.isEmpty ? [congressMemberItemValue(manifestId: manifestId, uuid: uuid)] : stored
    }

    static func congressMemberItems(values: [String]) -> [PreferencesItem] {
        values.map { value in
            PreferencesItem(subCategory: nil, preference: value, category: "Congress", type: "Congress Member")
        }
    }

    static func watchItems(for guids: [String]) -> [PreferencesItem] {
        guids.map { guid in
            PreferencesItem(subCategory: nil, preference: guid, category: "", type: "Watch")
        }
    }

    static func contentTypeItems(for contentTypes: [BillContentTypePreference]) -> [PreferencesItem] {
        contentTypes.map { contentType in
            PreferencesItem(subCategory: nil, preference: contentType.rawValue, category: "", type: "Content Type")
        }
    }
}
