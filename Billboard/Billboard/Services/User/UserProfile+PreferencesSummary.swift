import Foundation

extension UserProfile {
    func applying(_ summary: PreferencesSummary) -> UserProfile {
        updating(
            subscribedSubCategories: summary.subscribedSubCategories,
            subscribedLifeAreas: summary.subscribedLifeAreas,
            subscribedMemberIDs: summary.subscribedMemberIDs,
            watchedBillGUIDs: summary.watchedBillGUIDs,
            selectedBillContentTypes: summary.selectedBillContentTypes,
            memberPreferenceValues: summary.memberPreferenceValues
        )
    }

    /// This profile with legacy topic names (LLM-10) replaced by their current names, de-duplicated and
    /// sorted as `PreferencesInterpreter.summarize` sorts them; returns `self` when it follows none. For a
    /// profile restored from the disk cache, which an older build may have written with old names, so the
    /// topic picker and the Bills matching see current names before the preferences refresh lands.
    func canonicalizingTopics() -> UserProfile {
        guard subscribedSubCategories.contains(where: SubscriptionsConfig.isLegacyTopic) else { return self }
        let topics = SubscriptionsConfig.canonicalTopics(subscribedSubCategories)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return updating(subscribedSubCategories: topics)
    }

    // MARK: - Followed members' stored values (REL-46 A4)

    /// The values one `DELETE /preferences` names to unfollow `memberIDs`, in UUID order: for each, what its rows
    /// store, else its id in `manifestIDs`, else its UUID string (`PreferencesMutations.congressMemberDeleteValues`).
    func congressMemberDeleteValues(for memberIDs: Set<UUID>, manifestIDs: [UUID: String]) -> [String] {
        memberIDs
            .sorted { $0.uuidString < $1.uuidString }
            .flatMap { memberID in
                PreferencesMutations.congressMemberDeleteValues(
                    storedValues: memberPreferenceValues[memberID] ?? [],
                    manifestId: manifestIDs[memberID],
                    uuid: memberID
                )
            }
    }

    /// This profile with `manifestIds` noted as what their members' rows store: a follow just saved them.
    func rememberingMemberPreferenceValues(_ manifestIds: [String]) -> UserProfile {
        var values = memberPreferenceValues
        for manifestId in manifestIds {
            let memberID = UUID.deterministic(from: manifestId)
            values[memberID] = Array(Set(values[memberID] ?? []).union([manifestId])).sorted()
        }
        return updating(memberPreferenceValues: values)
    }

    /// This profile without the stored values of `memberIDs`: their unfollow saved.
    func forgettingMemberPreferenceValues(_ memberIDs: Set<UUID>) -> UserProfile {
        updating(memberPreferenceValues: memberPreferenceValues.filter { !memberIDs.contains($0.key) })
    }
}
