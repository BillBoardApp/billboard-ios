import Foundation

/// The Bills list and the collections derived with it. `BillBoardTab` recomputes them off
/// the main actor whenever the bills, votes, dismissals (skips), profile or history window change.
struct BillBoardDerivedCollections: Sendable {
    let snapshot: BillboardQueueSnapshot
    let voteIdentityIndex: UpdatesDerivation.VoteIdentityIndex
    let liveBoardItems: [BillBoardItem]
    let watchList: [Bill]
    let votedRecent: [Bill]
    let passedSubscribed: [Bill]
    /// The list is the starter feed (spec D 2.5.4): ordered for it. Every list is capped (`BillsListCap`).
    var isStarterFeed: Bool = false

    static let empty = BillBoardDerivedCollections(
        snapshot: BillboardQueueSnapshot(pendingBills: []),
        voteIdentityIndex: UpdatesDerivation.VoteIdentityIndex(votedGuids: [], votedIdentityKeys: []),
        liveBoardItems: [],
        watchList: [],
        votedRecent: [],
        passedSubscribed: []
    )

    struct Input: Sendable {
        let bills: [Bill]
        let dismissedBillIDs: Set<UUID>
        let userProfile: UserProfile
        let historyWindow: BillboardHistoryWindow
        let voteStatesByBillID: [String: VoteState]
        /// `BillsStore.companionGroupIndex` (APPF-23). With groups, Home shows one card per group; empty
        /// (the default) keeps one card per bill.
        var companions: CompanionGroupIndex = .empty
        /// `FeatureFlags.starterFeed`; tests switch it.
        var starterFeedEnabled: Bool = FeatureFlags.starterFeed
        /// Guids whose vote row is an Abstain (`BillVoteStore.abstainedGuids`). The list leaves those bills
        /// out as it leaves out a Yea or a Nay, also where bill detail did not dismiss them on this device
        /// (another phone, a reinstall, a push that put the bill back). The Skipped list leaves them out too:
        /// an Abstain is not a skip.
        var abstainedGuids: Set<String> = []
    }

    nonisolated static func derive(from input: Input) -> BillBoardDerivedCollections {
        let bills = input.bills
        let dismissedBillIDs = input.dismissedBillIDs
        let userProfile = input.userProfile
        let historyWindow = input.historyWindow
        let voteStatesByBillID = input.voteStatesByBillID
        let companions = input.companions

        #if DEBUG
        let startedAt = CFAbsoluteTimeGetCurrent()
        #endif

        let voteLookup = Self.voteLookup(for: voteStatesByBillID)
        let voteIndex = UpdatesDerivation.voteIdentityIndex(
            for: bills,
            voteLookup: voteLookup,
            companions: companions,
            abstainedGuids: input.abstainedGuids
        )
        let snapshot = BillboardQueueDerivation.snapshot(
            bills: bills,
            dismissedBillIDs: dismissedBillIDs,
            userProfile: userProfile,
            historyWindow: historyWindow,
            voteIndex: voteIndex,
            voteLookup: voteLookup,
            starterFeedEnabled: input.starterFeedEnabled
        )
        let isStarterFeed = StarterFeed.isActive(for: userProfile, isEnabled: input.starterFeedEnabled)
        let liveBoardItems = Self.listItems(
            cards: snapshot.pendingBills,
            bills: bills,
            companions: companions,
            profile: userProfile,
            isStarterFeed: isStarterFeed,
            historyWindow: historyWindow
        )
        let pendingBills = liveBoardItems.map(\.bill)
        let watchList = companions.collapsed(bills.filter { $0.userWatched }).sorted { a, b in
            let da = a.lastVotedAt ?? Date.distantPast
            let db = b.lastVotedAt ?? Date.distantPast
            return da > db
        }
        let thirtyDaysAgo = Calendar.current.date(byAdding: .day, value: -30, to: Date())
        let votedRecent = companions.collapsed(bills.filter { bill in
            guard UpdatesDerivation.isUserVoted(
                bill,
                voteIndex: voteIndex,
                voteLookup: voteLookup
            ) else {
                return false
            }
            if let last = bill.lastVotedAt, let cutoff = thirtyDaysAgo {
                return last >= cutoff
            }
            return false
        }).sorted { a, b in
            let da = a.lastVotedAt ?? Date.distantPast
            let db = b.lastVotedAt ?? Date.distantPast
            return da > db
        }
        let passedSubscribed = Self.passedSubscribed(bills: bills, profile: userProfile, companions: companions)
        let next = BillBoardDerivedCollections(
            snapshot: BillboardQueueSnapshot(pendingBills: pendingBills),
            voteIdentityIndex: voteIndex,
            liveBoardItems: liveBoardItems,
            watchList: watchList,
            votedRecent: votedRecent,
            passedSubscribed: passedSubscribed,
            isStarterFeed: isStarterFeed
        )

        #if DEBUG
        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1_000)
        if elapsedMs >= 50 {
            HomePerfTimeline.mark(
                "home_derived_collections_recalculated",
                detail: "bills=\(bills.count) queue=\(liveBoardItems.count) watch=\(watchList.count) voted=\(votedRecent.count) passed=\(passedSubscribed.count) elapsedMs=\(elapsedMs)"
            )
        }
        #endif

        return next
    }

    /// Bills that passed or became law (Finalized, REL-44) on topics, life areas or members `profile`
    /// follows (or with an active priority), one entry per companion group, newest first (`boardSortDate`, as on
    /// the Bills list): the Passed list in Search bills and its count. A group stands where its newest bill does.
    /// Bills of the same moment keep the order of `bills`.
    nonisolated static func passedSubscribed(bills: [Bill], profile: UserProfile, companions: CompanionGroupIndex) -> [Bill] {
        var passed: [BillsStore.PassedBill] = []
        for bill in bills where bill.billStatus.isPassedOutcome && bill.matchesPriorityAwareSubscription(profile) {
            passed.append(BillsStore.PassedBill(position: passed.count, date: bill.boardSortDate, bill: bill))
        }
        return passedList(of: passed, companions: companions)
    }

    /// `passed` in the order of `passedSubscribed`, one entry per companion group.
    nonisolated static func passedList(of passed: [BillsStore.PassedBill], companions: CompanionGroupIndex) -> [Bill] {
        companions.collapsed(passed.sorted(by: BillsStore.PassedBill.isListedBefore).map(\.bill))
    }

    /// The Bills list's cards in its order and inside its cap: Home order (`boardItems`) in the plain tiers
    /// (`plainTiers`), or for the starter feed its order (`starterFeedItems`), then at most
    /// `BillsListCap.limit(for: historyWindow)` cards, so the cut takes the ceremonial resolutions first. `historyWindow`
    /// is the window the list shows (the session may have widened it). The list and the badge
    /// (`BillboardQueueDerivation.badgeCount`) both take their cards from here, so the badge counts the cards the list
    /// shows.
    nonisolated static func listItems(
        cards: [Bill],
        bills: [Bill],
        companions: CompanionGroupIndex,
        profile: UserProfile,
        isStarterFeed: Bool,
        historyWindow: BillboardHistoryWindow
    ) -> [BillBoardItem] {
        let ranked = boardItems(cards: cards, bills: bills, companions: companions)
        let ordered = isStarterFeed ? starterFeedItems(ranked, profile: profile) : plainTiers(ranked)
        return Array(ordered.prefix(BillsListCap.limit(for: historyWindow)))
    }

    /// `items`, in Home order, in the Bills list's plain tiers (UX-38 and UX-29, approved 2026-11-23): the cards that
    /// passed a chamber (`BillBoardItem.passedChamber`) first, then every other card, which Home order already puts in
    /// the news first and then newest, and the ceremonial resolutions (`Bill.isCeremonial`, the card's bill) last, even
    /// one that passed a chamber or is in the news. Each tier keeps Home order. Never by vote count (INT-11) and never
    /// by party.
    nonisolated static func plainTiers(_ items: [BillBoardItem]) -> [BillBoardItem] {
        var passed: [BillBoardItem] = []
        var plain: [BillBoardItem] = []
        var ceremonial: [BillBoardItem] = []
        for item in items {
            if item.bill.isCeremonial {
                ceremonial.append(item)
            } else if item.passedChamber != nil {
                passed.append(item)
            } else {
                plain.append(item)
            }
        }
        return passed + plain + ceremonial
    }

    /// Home items for the queue's cards in Home order. Without groups: one per bill, ranked by
    /// `rankBillsForBoard`. With groups: see `groupedBoardItems`. The Bills list puts them in its tiers
    /// (`listItems`).
    nonisolated static func boardItems(cards: [Bill], bills: [Bill], companions: CompanionGroupIndex) -> [BillBoardItem] {
        guard companions.isEmpty else {
            return groupedBoardItems(cards: cards, bills: bills, companions: companions)
        }
        return rankBillsForBoard(cards).map { bill in
            BillBoardItem(
                id: bill.id,
                bill: bill,
                date: bill.boardSortDate,
                type: Self.boardItemType(for: bill)
            )
        }
    }

    /// Home items for the queue's cards (one per group or ungrouped bill), in Home order: priority when
    /// any member has one (the lowest rank), then the latest member date, then title and guid
    /// (`CompanionRankValues`); never the vote count (INT-11). A group's item carries its members and
    /// status lead; its date is the latest member's.
    nonisolated static func groupedBoardItems(
        cards: [Bill],
        bills: [Bill],
        companions: CompanionGroupIndex
    ) -> [BillBoardItem] {
        var membersByPrimary: [String: [Bill]] = [:]
        for bill in bills {
            guard let group = companions.group(for: bill) else { continue }
            membersByPrimary[group.primaryGuid, default: []].append(bill)
        }

        let ranked = cards.map { card -> (values: CompanionRankValues, bill: Bill) in
            guard let group = companions.group(for: card) else {
                return (CompanionRankValues(bills: [card]), card)
            }
            return (companions.rankValues(for: card, memberBills: membersByPrimary[group.primaryGuid] ?? []), card)
        }
        .sorted(by: CompanionRankValues.ranksBefore)

        return ranked.map { entry in
            let card = entry.bill
            var item = BillBoardItem(
                id: card.id,
                bill: card,
                date: entry.values.sortDate,
                type: Self.boardItemType(for: card)
            )
            if let group = companions.group(for: card) {
                let loaded = membersByPrimary[group.primaryGuid] ?? []
                item.companionGroup = group
                item.memberBills = companions.memberBills(of: group, in: loaded + [card])
                item.statusLead = companions.statusLead(for: group, memberBills: loaded + [card])
            }
            return item
        }
    }

    /// The starter feed's order (spec D 2.5.4) from Home-ranked items: the cards that passed a chamber first, as on
    /// every Bills list (UX-38, `plainTiers`), then bills with an active priority, then bills by members the profile
    /// follows (sponsor or cosponsor, any member of a group), then the rest, and the ceremonial resolutions last (UX-29),
    /// each part in Home order. The list's cap (`listItems`) then keeps the first cards, so a ceremonial resolution
    /// shows only when fewer other cards fill the list.
    nonisolated static func starterFeedItems(_ items: [BillBoardItem], profile: UserProfile) -> [BillBoardItem] {
        func bills(of item: BillBoardItem) -> [Bill] {
            item.memberBills.isEmpty ? [item.bill] : item.memberBills
        }
        var passed: [BillBoardItem] = []
        var priority: [BillBoardItem] = []
        var followedMember: [BillBoardItem] = []
        var rest: [BillBoardItem] = []
        var ceremonial: [BillBoardItem] = []
        for item in items {
            let itemBills = bills(of: item)
            if item.bill.isCeremonial {
                ceremonial.append(item)
            } else if item.passedChamber != nil {
                passed.append(item)
            } else if itemBills.contains(where: \.hasActivePriority) {
                priority.append(item)
            } else if itemBills.contains(where: { $0.matchesSubscribedMembers(profile) }) {
                followedMember.append(item)
            } else {
                rest.append(item)
            }
        }
        return passed + priority + followedMember + rest + ceremonial
    }

    /// Bills the user skipped that would be back on the Bills list if put back (the Skipped tile in
    /// Search bills, spec D 2.1.2): cards of the loaded window that are hidden only by a dismissal,
    /// in Home order in the Bills list's plain tiers (`plainTiers`), without the list's cap. A card the user abstained on
    /// (`Input.abstainedGuids`) is not a skip and is left out, as the list leaves it out.
    nonisolated static func skippedItems(from input: Input) -> [BillBoardItem] {
        guard !input.dismissedBillIDs.isEmpty else { return [] }
        let voteLookup = Self.voteLookup(for: input.voteStatesByBillID)
        let voteIndex = UpdatesDerivation.voteIdentityIndex(
            for: input.bills,
            voteLookup: voteLookup,
            companions: input.companions,
            abstainedGuids: input.abstainedGuids
        )
        let undismissed = BillboardQueueDerivation.snapshot(
            bills: input.bills,
            dismissedBillIDs: [],
            userProfile: input.userProfile,
            historyWindow: input.historyWindow,
            voteIndex: voteIndex,
            voteLookup: voteLookup,
            starterFeedEnabled: input.starterFeedEnabled
        )
        let items = plainTiers(boardItems(cards: undismissed.pendingBills, bills: input.bills, companions: input.companions))
        return items.filter { item in
            var ids: Set<UUID> = [item.id, item.bill.id]
            ids.formUnion(item.memberBills.map(\.id))
            if let group = item.companionGroup {
                ids.formUnion(group.memberBillIDs)
            }
            return !input.dismissedBillIDs.isDisjoint(with: ids)
        }
    }

    nonisolated static func voteLookup(for voteStatesByBillID: [String: VoteState]) -> @Sendable (String) -> VoteState {
        { guid in
            let cleaned = guid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return .unknown }
            return voteStatesByBillID[cleaned] ?? .unknown
        }
    }

    /// A decided bill (Passed, Became law or Failed) is a `.passed` item, an updated one asks for a new
    /// vote. The only decided card the list shows is a bill that passed one chamber (UX-38). Every item's bill opens
    /// with the vote bar (`BillDetail.Mode(opening:)`).
    nonisolated static func boardItemType(for bill: Bill) -> BillBoardItem.ItemType {
        switch bill.billStatus {
        case .passed, .finalized, .failed:
            return .passed
        case .updated:
            return .updated
        case .new:
            return .bill
        }
    }
}

extension BillBoardDerivedCollections.Input {
    /// The Bills list's inputs as the stores hold them now. The list (`BillBoardTab`) and the tour's first card
    /// (`TabsBar.openFirstBillsCard`) both build them here, so the tour opens the card the list shows first.
    /// `historyWindow` is the list's window (the session may have widened it). The slips read the history-window
    /// setting for NEW themselves (`\.billNewStampWindow`), and the tab badge gets it in its snapshot.
    static func current(
        billsStore: BillsStore,
        readState: AppReadState,
        profile: UserProfile,
        voteStore: BillVoteStore,
        historyWindow: BillboardHistoryWindow
    ) -> Self {
        Self(
            bills: billsStore.activeManifestBills,
            dismissedBillIDs: readState.dismissedBillIDs,
            userProfile: profile,
            historyWindow: historyWindow,
            voteStatesByBillID: voteStore.statesByBillId,
            companions: billsStore.companionGroupIndex,
            abstainedGuids: voteStore.abstainedGuids
        )
    }
}

// MARK: - The Bills badge (UX-29)

/// The Bills badge (UX-29 and UX-38, approved 2026-11-23): the cards on the Bills list, inside its cap, that carry a
/// stamp it counts, NEW on a bill introduced inside the history-window setting, UPDATED, or passed a chamber (PASSED
/// HOUSE, "S. 456 PASSED SENATE", or a group's lead that passed, whichever member is the primary;
/// `StatusStamp.Kind.countsOnBillsBadge`), and never a ceremonial resolution's card. Each card's stamp is its slip's
/// (`DocketStampInputs`, from the card's bill or its group's status lead), so the badge agrees with what the list
/// stamps.
nonisolated enum BillsListBadge {
    /// How many of `items`, the list's cards, the badge counts.
    static func count(_ items: [BillBoardItem], newWindow: BillboardHistoryWindow, now: Date) -> Int {
        items.reduce(0) { total, item in total + (counts(item, newWindow: newWindow, now: now) ? 1 : 0) }
    }

    /// Whether the badge counts `item`.
    static func counts(_ item: BillBoardItem, newWindow: BillboardHistoryWindow, now: Date) -> Bool {
        guard !item.bill.isCeremonial else { return false }
        let inputs = DocketStampInputs(bill: item.bill, lead: item.statusLead, newWindow: newWindow, now: now)
        return StatusStamp.Kind.docket(inputs)?.countsOnBillsBadge == true
    }
}
