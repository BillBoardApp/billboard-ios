import Foundation

/// Badge counts for the tab bar: the stamped cards on the Bills tab and what is new on Updates. `TabsBar` computes them
/// off the main actor from a snapshot of its stores. The Bills badge counts the cards the list shows that carry NEW
/// (introduced inside the history-window setting), UPDATED, or passed a chamber (PASSED HOUSE, a group lead's "S. 456
/// PASSED SENATE" or PASSED), never a ceremonial resolution's (UX-29 and UX-38, `BillsListBadge`), for any feed (the
/// topic feed, or the starter feed for a profile that follows no topics or life areas, spec D 2.5.4) only among the
/// cards inside the list's cap (`BillsListCap`): the same ones the list shows.
nonisolated enum TabBadgeCalculator {
    struct Snapshot: Sendable {
        let activeManifestBills: [Bill]
        let dismissedBillIDs: Set<UUID>
        let userProfile: UserProfile
        /// Recent actions' rows not seen on Updates and not cleared (`RecentActionsStore.unseenRowCount`).
        let unseenRecentActionCount: Int
        /// 1 for an unread Weekly Brief from Sunday 10 AM to Monday midnight, New York time, else 0
        /// (`WeeklyDigestStore.unreadDigestCount(digest:now:)`).
        let unreadDigestCount: Int
        let historyWindow: BillboardHistoryWindow
        let voteStatesByBillID: [String: VoteState]
        /// `BillsStore.companionGroupIndex` (APPF-23). With groups the Home badge counts one per
        /// group card. Empty: per bill.
        var companions: CompanionGroupIndex = .empty
        /// Guids whose vote row is an Abstain (`BillVoteStore.abstainedGuids`): off the list, so off its badge.
        var abstainedGuids: Set<String> = []
        /// The history-window setting, never the session-widened `historyWindow`: NEW counts only on a bill
        /// introduced inside it, as the slips stamp it (UX-29).
        var newStampWindow: BillboardHistoryWindow = .default
    }

    struct Counts: Sendable {
        let home: Int
        let updates: Int
    }

    static func counts(for snapshot: Snapshot) -> Counts {
        #if DEBUG
        let startedAt = CFAbsoluteTimeGetCurrent()
        #endif

        let homeBadgeCount = computeHomeBadgeCount(for: snapshot)
        let updatesBadgeCount = computeUpdatesBadgeCount(for: snapshot)

        #if DEBUG
        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1_000)
        if elapsedMs >= 40 {
            HomePerfTimeline.mark(
                "tab_badges_recalculated",
                detail: "home=\(homeBadgeCount) updates=\(updatesBadgeCount) manifest=\(snapshot.activeManifestBills.count) " +
                    "elapsedMs=\(elapsedMs)"
            )
        }
        #endif

        return Counts(home: homeBadgeCount, updates: updatesBadgeCount)
    }

    private static func voteLookup(for voteStatesByBillID: [String: VoteState]) -> @Sendable (String) -> VoteState {
        { guid in
            let cleaned = guid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return .unknown }
            return voteStatesByBillID[cleaned] ?? .unknown
        }
    }

    /// The Bills badge, through `BillboardQueueDerivation.badgeCount`, which builds the list's cards (each feed's
    /// eligibility and order, and the cap for the list's window) exactly as `BillBoardDerivedCollections` does.
    private static func computeHomeBadgeCount(for snapshot: Snapshot) -> Int {
        let bills = snapshot.activeManifestBills
        let voteLookup = voteLookup(for: snapshot.voteStatesByBillID)
        let voteIndex = UpdatesDerivation.voteIdentityIndex(
            for: bills,
            voteLookup: voteLookup,
            companions: snapshot.companions,
            abstainedGuids: snapshot.abstainedGuids
        )

        return BillboardQueueDerivation.badgeCount(
            bills: bills,
            dismissedBillIDs: snapshot.dismissedBillIDs,
            userProfile: snapshot.userProfile,
            historyWindow: snapshot.historyWindow,
            voteIndex: voteIndex,
            voteLookup: voteLookup,
            newStampWindow: snapshot.newStampWindow
        )
    }

    /// The Updates badge (UX-35, approved 2026-11-23): Recent actions' rows not seen since Updates was last opened and
    /// not cleared, plus 1 for an unread Weekly Brief on Sunday from 10 AM and on Monday, New York time. Nothing else
    /// counts: not the bills that passed or failed on the topics followed, and not the alerts kept from pushes.
    private static func computeUpdatesBadgeCount(for snapshot: Snapshot) -> Int {
        max(0, snapshot.unseenRecentActionCount) + max(0, snapshot.unreadDigestCount)
    }
}
