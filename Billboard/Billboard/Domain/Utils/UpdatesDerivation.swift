import Foundation

/// The Bills list's open cards. What the badge counts is the stamps of the cards the list shows (`BillsListBadge`).
struct BillboardQueueSnapshot: Sendable {
    let pendingBills: [Bill]
}

/// The Bills list's sliding cap (UX-38, approved 2026-11-23; the starter feed's since spec D 2.5.4): at most 15 cards
/// for each week of the window the list shows, counted after votes, skips and companion groups, so a vote or a skip
/// brings the next card in and "Show one more week" makes room for 15 more. The Bills badge counts only cards inside it.
/// The list says nothing about the cards past it.
nonisolated enum BillsListCap {
    /// The cards a week of the window holds.
    static let cardsPerWeek = 15

    /// The most cards the list shows for `window`: 15 per week, a part week counted as a whole one (10 days hold 30).
    static func limit(for window: BillboardHistoryWindow) -> Int {
        let weeks = max(1, (window.rawValue + 6) / 7)
        return cardsPerWeek * weeks
    }
}

/// The starter feed (spec D 2.5.4): when the profile follows no topics and no life areas (followed
/// members do not count), the Bills list shows new bills instead of an empty list (bills that passed one chamber
/// first, then in the news, followed members' bills, the newest, and ceremonial resolutions last; never by vote count,
/// INT-11), within the list's cap (`BillsListCap`).
nonisolated enum StarterFeed {
    /// True when `profile` gets the starter feed: a signed-in profile (a non-empty id; the
    /// placeholder used before the profile loads keeps the topic feed) that follows no topics and no
    /// life areas, with `FeatureFlags.starterFeed` on.
    static func isActive(for profile: UserProfile, isEnabled: Bool = FeatureFlags.starterFeed) -> Bool {
        guard isEnabled else { return false }
        guard !profile.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !profile.subscribedSubCategories.contains(where: isMeaningful)
            && !profile.subscribedLifeAreas.contains(where: isMeaningful)
    }

    /// Starter eligibility (the window and vote checks are the queue's): every bill with an active
    /// priority ("In the news"), plus every bill the bill-type setting allows.
    static func isEligible(_ bill: Bill, profile: UserProfile) -> Bool {
        bill.hasActivePriority || bill.matchesContentPreferences(profile.effectiveSelectedBillContentTypes)
    }

    private static func isMeaningful(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum BillboardQueueDerivation {
    /// The pending bills for the Bills list: in the history window (the row's `storedAt`), not voted (Yea or Nay,
    /// `UpdatesDerivation.isUserVoted`), not abstained on (`isUserAbstained`, by the same rules), not skipped, open
    /// (`isOpen`: of the Congress in office, `currentCongress`, since an earlier Congress's bills are past bills,
    /// REL-46; and not decided, `BillStatus.isDecided`, unless Passed by one chamber only, UX-38), and eligible for the
    /// profile (topics, life areas and members it follows, or an active priority; for a profile that follows no topics
    /// or life areas, the starter feed's eligibility). A bill that passed one chamber follows the same rules as every
    /// other bill: it stays while its row is inside the window. The list's order (passed a chamber, then in the news,
    /// then newest, ceremonial resolutions last) and its cap (`BillsListCap`) are applied by
    /// `BillBoardDerivedCollections.listItems`.
    nonisolated static func snapshot(
        bills: [Bill],
        dismissedBillIDs: Set<UUID>,
        userProfile: UserProfile,
        historyWindow: BillboardHistoryWindow,
        voteIndex: UpdatesDerivation.VoteIdentityIndex,
        voteLookup: (String) -> VoteState,
        starterFeedEnabled: Bool = FeatureFlags.starterFeed,
        currentCongress: Int = CongressCalendar.currentCongress()
    ) -> BillboardQueueSnapshot {
        let recencyCutoff = Date(timeIntervalSinceNow: -historyWindow.timeInterval)
        let isEligible = eligibility(for: userProfile, starterFeedEnabled: starterFeedEnabled)
        if !voteIndex.companions.isEmpty {
            return withoutActuallyEscaping(voteLookup) { voteLookup in
                groupedSnapshot(bills: bills, filter: QueueFilter(
                    dismissedBillIDs: dismissedBillIDs,
                    isEligible: isEligible,
                    recencyCutoff: recencyCutoff,
                    voteIndex: voteIndex,
                    voteLookup: voteLookup,
                    currentCongress: currentCongress
                ))
            }
        }

        var pendingBills: [Bill] = []

        for bill in bills {
            guard let storedAt = FlexibleISO8601.parse(bill.storedAt), storedAt >= recencyCutoff else {
                continue
            }
            guard !UpdatesDerivation.isUserVoted(bill, voteIndex: voteIndex, voteLookup: voteLookup) else {
                continue
            }
            guard !dismissedBillIDs.contains(bill.id) else { continue }
            guard isEligible(bill) else { continue }
            guard isOpen(bill, currentCongress: currentCongress) else { continue }
            guard !UpdatesDerivation.isUserAbstained(bill, voteIndex: voteIndex) else { continue }

            pendingBills.append(bill)
        }

        return BillboardQueueSnapshot(pendingBills: pendingBills)
    }

    /// Whether `bill` is still open to the Bills list: of the Congress in office (`currentCongress`; an earlier
    /// Congress's bills are closed whatever their status, REL-46, checked first), and not decided (Passed, Became law
    /// or Failed: `BillStatus.isDecided`) unless it is a Passed bill that has passed only one chamber and is not vetoed
    /// (`Bill.passedOneChamberOnly`, UX-38, approved 2026-11-23). A Passed bill whose row has no passage days stays
    /// closed, as before.
    nonisolated static func isOpen(_ bill: Bill, currentCongress: Int) -> Bool {
        if bill.isFromEarlierCongress(than: currentCongress) { return false }
        return !bill.billStatus.isDecided || bill.passedOneChamberOnly != nil
    }

    /// Whether a bill may be on the Bills list for `profile`: the topic feed's check
    /// (`matchesPriorityAwareFeedEligibility`), or the starter feed's when it applies.
    nonisolated static func eligibility(
        for profile: UserProfile,
        starterFeedEnabled: Bool = FeatureFlags.starterFeed
    ) -> @Sendable (Bill) -> Bool {
        if StarterFeed.isActive(for: profile, isEnabled: starterFeedEnabled) {
            return { StarterFeed.isEligible($0, profile: profile) }
        }
        return { $0.matchesPriorityAwareFeedEligibility(profile) }
    }

    /// The queue's checks, for the grouped queue.
    nonisolated private struct QueueFilter {
        let dismissedBillIDs: Set<UUID>
        let isEligible: (Bill) -> Bool
        let recencyCutoff: Date
        let voteIndex: UpdatesDerivation.VoteIdentityIndex
        let voteLookup: (String) -> VoteState
        /// The Congress in office: an earlier Congress's bills are closed (REL-46).
        let currentCongress: Int

        func isRecent(_ bill: Bill) -> Bool {
            guard let storedAt = FlexibleISO8601.parse(bill.storedAt) else { return false }
            return storedAt >= recencyCutoff
        }

        func isVoted(_ bill: Bill) -> Bool {
            UpdatesDerivation.isUserVoted(bill, voteIndex: voteIndex, voteLookup: voteLookup)
        }

        func isAbstained(_ bill: Bill) -> Bool {
            UpdatesDerivation.isUserAbstained(bill, voteIndex: voteIndex)
        }

        /// Of a Congress that has ended (REL-46), whatever its status, or Passed, Became law (Finalized, REL-44) or
        /// Failed, except a Passed bill that has passed only one chamber (UX-38): see `isOpen`. A group shares its
        /// Congress, so all its members close together.
        func isClosed(_ bill: Bill) -> Bool {
            !BillboardQueueDerivation.isOpen(bill, currentCongress: currentCongress)
        }

        /// A bill in no group, checked as without groups.
        func queues(_ bill: Bill) -> Bool {
            isRecent(bill)
                && !isVoted(bill)
                && !dismissedBillIDs.contains(bill.id)
                && isEligible(bill)
                && !isClosed(bill)
                && !isAbstained(bill)
        }

        /// A group's card, or nil when the group is not queued. A group is shown when any member is in the history
        /// window, and hidden when any member is voted, abstained on or dismissed, or every member is closed
        /// (`isClosed`: decided, except Passed by one chamber only). A member that passed only one chamber is closed too
        /// when another member went further (`Bill.wentPastOneChamber`: became law, vetoed, or Passed by both chambers):
        /// the group has no congressional vote left (UX-38, approved 2026-11-23), so it does not come back as a card
        /// stamped BECAME LAW, VETOED or PASSED. A New or Updated member still opens such a group, as before.
        ///
        /// The card is an open member's bill: the primary's when it is open and among `members` (the store adds each
        /// visible bill's partner), else the first recent open member's, else the first open member's. So a closed
        /// House bill does not hide its open Senate companion, just as a closed Senate bill does not hide its open
        /// House companion.
        func card(for group: BillCompanionGroup, members: [Bill], companions: CompanionGroupIndex) -> Bill? {
            let memberIDs = Set(members.map(\.id)).union(group.memberBillIDs)
            guard members.contains(where: isRecent),
                  !members.contains(where: isVoted),
                  dismissedBillIDs.isDisjoint(with: memberIDs),
                  members.contains(where: isEligible),
                  !members.contains(where: isAbstained) else { return nil }
            let groupWentFurther = members.contains(where: \.wentPastOneChamber)
            let open = members.filter { !isClosed($0) && !(groupWentFurther && $0.passedOneChamberOnly != nil) }
            return open.first(where: { companions.memberGuid(for: $0) == group.primaryGuid })
                ?? open.first(where: isRecent)
                ?? open.first
        }
    }

    /// The queue with one card per companion group (APPF-23); bills in no group are filtered as
    /// without groups.
    nonisolated private static func groupedSnapshot(bills: [Bill], filter: QueueFilter) -> BillboardQueueSnapshot {
        let companions = filter.voteIndex.companions
        var order: [String] = []
        var membersByKey: [String: [Bill]] = [:]
        for bill in bills {
            let key = companions.groupKey(for: bill)
            if membersByKey[key] == nil { order.append(key) }
            membersByKey[key, default: []].append(bill)
        }

        var pendingBills: [Bill] = []
        for key in order {
            guard let members = membersByKey[key], let first = members.first else { continue }
            if let group = companions.group(for: first) {
                if let card = filter.card(for: group, members: members, companions: companions) {
                    pendingBills.append(card)
                }
            } else {
                pendingBills.append(contentsOf: members.filter(filter.queues))
            }
        }

        return BillboardQueueSnapshot(pendingBills: pendingBills)
    }

    /// The Bills badge, for any feed: the cards the list shows (`BillBoardDerivedCollections.listItems`, inside its cap,
    /// `BillsListCap`) that carry a stamp it counts (`BillsListBadge`): NEW on a bill introduced inside
    /// `newStampWindow`, the history-window setting, UPDATED, or passed a chamber (PASSED HOUSE, or a group's lead that
    /// passed one), never on a ceremonial resolution (UX-29 and UX-38, approved 2026-11-23).
    /// `historyWindow` is the list's window, which the session may have widened; it also sets the cap.
    nonisolated static func badgeCount(
        bills: [Bill],
        dismissedBillIDs: Set<UUID>,
        userProfile: UserProfile,
        historyWindow: BillboardHistoryWindow,
        voteIndex: UpdatesDerivation.VoteIdentityIndex,
        voteLookup: (String) -> VoteState,
        starterFeedEnabled: Bool = FeatureFlags.starterFeed,
        newStampWindow: BillboardHistoryWindow = .default,
        now: Date = CongressCalendar.now()
    ) -> Int {
        let queue = snapshot(
            bills: bills,
            dismissedBillIDs: dismissedBillIDs,
            userProfile: userProfile,
            historyWindow: historyWindow,
            voteIndex: voteIndex,
            voteLookup: voteLookup,
            starterFeedEnabled: starterFeedEnabled
        )
        let items = BillBoardDerivedCollections.listItems(
            cards: queue.pendingBills,
            bills: bills,
            companions: voteIndex.companions,
            profile: userProfile,
            isStarterFeed: StarterFeed.isActive(for: userProfile, isEnabled: starterFeedEnabled),
            historyWindow: historyWindow
        )
        return BillsListBadge.count(items, newWindow: newStampWindow, now: now)
    }
}

enum UpdatesDerivation {
    struct VoteIdentityIndex: Sendable {
        let votedGuids: Set<String>
        let votedIdentityKeys: Set<String>
        /// The companion groups (APPF-23) the index was built with. A vote on any member marks every
        /// member voted, and the queue shows one card per group. Empty: today's per-bill behaviour.
        var companions: CompanionGroupIndex = .empty
        /// The bills the person holds an Abstain on, by guid and by bill, with every member of their companion groups.
        /// Kept apart from the votes, because an Abstain is no Yea or Nay: only the queue reads them
        /// (`isUserAbstained`), never a voted list.
        var abstainedGuids: Set<String> = []
        var abstainedIdentityKeys: Set<String> = []
    }

    /// The bill a vote belongs to: its `BillsStore.BillIdentityKey` (congress, normalized type and
    /// number, taken from the guid when a field is missing), or nil when that is unknown.
    ///
    /// APPF-24 (R1): this used to be congress plus number, which ignored the type, so a vote on
    /// H.R. 4500 also hid S. 4500; and it fell back to the generated title, which distinct bills share.
    nonisolated static func logicalVoteIdentityKey(for bill: Bill) -> String? {
        BillsStore.billIdentityKey(
            congress: bill.congress,
            billType: bill.billType,
            billID: bill.billID,
            guid: bill.guid
        )?.stringValue
    }

    nonisolated static func hasDirectUserVote(
        _ bill: Bill,
        voteLookup: (String) -> VoteState
    ) -> Bool {
        if bill.userVoted { return true }
        if bill.userVote?.countsAsVote == true { return true }
        guard let guid = bill.guid?.trimmingCharacters(in: .whitespacesAndNewlines), !guid.isEmpty else {
            return false
        }
        return voteLookup(guid).countsAsVote
    }

    /// The votes in `bills`, by guid and by bill. With `companions`, a vote on one member of a group
    /// counts for every member (the group shows as voted when any member has a counted vote).
    /// `abstainedGuids` (`BillVoteStore.abstainedGuids`) are the Abstains the queue leaves out by the same rules.
    nonisolated static func voteIdentityIndex(
        for bills: [Bill],
        voteLookup: (String) -> VoteState,
        companions: CompanionGroupIndex = .empty,
        abstainedGuids: Set<String> = []
    ) -> VoteIdentityIndex {
        var votedGuids = Set<String>()
        var votedIdentityKeys = Set<String>()

        for bill in bills {
            guard hasDirectUserVote(bill, voteLookup: voteLookup) else { continue }
            if let guid = bill.guid?.trimmingCharacters(in: .whitespacesAndNewlines), !guid.isEmpty {
                votedGuids.insert(guid)
            }
            if let key = logicalVoteIdentityKey(for: bill) {
                votedIdentityKeys.insert(key)
            }
            if let group = companions.group(for: bill) {
                for member in group.memberGuids {
                    votedGuids.insert(member)
                    if let key = CompanionGroupIndex.identityKey(forGUID: member) {
                        votedIdentityKeys.insert(key.stringValue)
                    }
                }
            }
        }

        var index = VoteIdentityIndex(votedGuids: votedGuids, votedIdentityKeys: votedIdentityKeys, companions: companions)
        for abstainedGuid in abstainedGuids {
            for guid in [abstainedGuid] + (companions.group(forGUID: abstainedGuid)?.memberGuids ?? []) {
                index.abstainedGuids.insert(guid)
                if let key = CompanionGroupIndex.identityKey(forGUID: guid) {
                    index.abstainedIdentityKeys.insert(key.stringValue)
                }
            }
        }
        return index
    }

    nonisolated static func isUserVoted(
        _ bill: Bill,
        voteIndex: VoteIdentityIndex,
        voteLookup: (String) -> VoteState
    ) -> Bool {
        if hasDirectUserVote(bill, voteLookup: voteLookup) { return true }
        if let guid = bill.guid?.trimmingCharacters(in: .whitespacesAndNewlines), !guid.isEmpty,
           voteIndex.votedGuids.contains(guid) {
            return true
        }

        if let key = logicalVoteIdentityKey(for: bill), voteIndex.votedIdentityKeys.contains(key) {
            return true
        }

        // A member voted from another screen (its bill is not in `bills`): the vote store knows it.
        guard let group = voteIndex.companions.group(for: bill) else { return false }
        return group.memberGuids.contains { voteLookup($0).countsAsVote }
    }

    /// True when the person holds an Abstain on `bill` or on a member of its companion group (`voteIndex`): the queue
    /// leaves the bill out as it leaves out a voted one. The queue asks it last, since it costs a key per bill.
    nonisolated static func isUserAbstained(_ bill: Bill, voteIndex: VoteIdentityIndex) -> Bool {
        guard !voteIndex.abstainedGuids.isEmpty else { return false }
        if let guid = bill.guid?.trimmingCharacters(in: .whitespacesAndNewlines), voteIndex.abstainedGuids.contains(guid) {
            return true
        }
        return logicalVoteIdentityKey(for: bill).map(voteIndex.abstainedIdentityKeys.contains) ?? false
    }
}
