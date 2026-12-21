import XCTest
@testable import Billboard

/// Which bills a vote hides from the Home queue and the Bills badge. APPF-24 (R1): the vote identity is the
/// bill's `BillsStore.BillIdentityKey` (congress, type, number), so a vote on H.R. 4500 no longer hides
/// S. 4500, and there is no title fallback. With companion groups (APPF-23) a vote on one member hides
/// every member. An Abstain hides a bill by the same rules, and counts nowhere as a Yea or Nay.
///
/// The Updates badge counts Recent actions' unseen rows and the Sunday brief (UX-35): `UpdatesBadgeTests`.
@MainActor
final class UpdatesDerivationTests: XCTestCase {
    private func bill(
        _ guid: String?,
        title: String = "Protecting Veterans Act",
        status: BillStatus = .new,
        congress: String? = "119",
        type: String?,
        number: String?,
        userVote: UserVote? = nil,
        hoursAgo: Double = 1
    ) -> Bill {
        // Introduced today: a New bill carries NEW, so the Bills badge counts it (UX-29).
        Bill(
            id: UUID.deterministic(from: guid ?? title + (type ?? "") + (number ?? "")),
            title: title,
            category: "Other",
            soWhat: "",
            storedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hoursAgo * 60 * 60)),
            billStatus: status,
            guid: guid,
            congress: congress,
            billType: type,
            billID: number,
            userVoted: userVote?.countsAsVote == true,
            userVote: userVote,
            isPriority: true,
            manifestFacts: BillsManifestItem.Facts(introducedDate: EasternDay.key(for: CongressCalendar.now()))
        )
    }

    private let noVotes: (String) -> VoteState = { _ in .unknown }

    // MARK: - Identity key (R1)

    func testIdentityKeyUsesTheBillTypeAndNeverTheTitle() {
        let house = bill("BILLS-119hr4500", type: "hr", number: "4500")
        let senate = bill("BILLS-119s4500", type: "s", number: "4500")
        let slug = bill("BILLS-119hr4500ih", type: "house-bill", number: "04500")
        let guidOnly = bill("BILLS-119hr4500", congress: nil, type: nil, number: nil)
        let untyped = bill(nil, type: nil, number: "4500")

        XCTAssertEqual(UpdatesDerivation.logicalVoteIdentityKey(for: house), "119|hr|4500")
        XCTAssertNotEqual(UpdatesDerivation.logicalVoteIdentityKey(for: house), UpdatesDerivation.logicalVoteIdentityKey(for: senate))
        XCTAssertEqual(UpdatesDerivation.logicalVoteIdentityKey(for: slug), "119|hr|4500", "a legacy text-version item is the same bill")
        XCTAssertEqual(UpdatesDerivation.logicalVoteIdentityKey(for: guidOnly), "119|hr|4500", "missing fields come from the guid")
        XCTAssertNil(UpdatesDerivation.logicalVoteIdentityKey(for: untyped), "no title fallback")
    }

    func testVoteOnHR4500NoLongerHidesS4500() {
        let house = bill("BILLS-119hr4500", type: "hr", number: "4500", userVote: .yea)
        let senate = bill("BILLS-119s4500", type: "s", number: "4500")
        let index = UpdatesDerivation.voteIdentityIndex(for: [house, senate], voteLookup: noVotes)

        XCTAssertTrue(UpdatesDerivation.isUserVoted(house, voteIndex: index, voteLookup: noVotes))
        XCTAssertFalse(UpdatesDerivation.isUserVoted(senate, voteIndex: index, voteLookup: noVotes))

        let queue = BillboardQueueDerivation.snapshot(
            bills: [house, senate],
            dismissedBillIDs: [],
            userProfile: .placeholder(),
            historyWindow: .oneWeek,
            voteIndex: index,
            voteLookup: noVotes
        )
        XCTAssertEqual(queue.pendingBills.map(\.guid), ["BILLS-119s4500"])
    }

    func testBillsSharingATitleWithoutIdentityAreNotHiddenByEachOther() {
        let voted = bill(nil, title: "Same Title", congress: "119", type: nil, number: nil, userVote: .nay)
        let other = bill(nil, title: "same title ", congress: "119", type: nil, number: "12")
        let index = UpdatesDerivation.voteIdentityIndex(for: [voted, other], voteLookup: noVotes)

        XCTAssertFalse(UpdatesDerivation.isUserVoted(other, voteIndex: index, voteLookup: noVotes))
    }

    func testVoteOnALegacyTextVersionGuidHidesThePlainBill() {
        let legacy = bill("BILLS-119hr6512ih", type: "house-bill", number: "6512", userVote: .yea)
        let current = bill("BILLS-119hr6512", type: "hr", number: "6512")
        let index = UpdatesDerivation.voteIdentityIndex(for: [legacy, current], voteLookup: noVotes)

        XCTAssertTrue(UpdatesDerivation.isUserVoted(current, voteIndex: index, voteLookup: noVotes))
    }

    // MARK: - Companion groups

    private let companions = CompanionGroupIndex(groups: [
        BillCompanionGroup(primaryGuid: "BILLS-119hr900", memberGuids: ["BILLS-119hr900", "BILLS-119s456"], relationship: "identical")
    ])

    func testAVoteKnownOnlyToTheVoteStoreHidesTheGroup() {
        // The Senate bill is not in the list; its vote is in the vote store.
        let house = bill("BILLS-119hr900", type: "hr", number: "900")
        let lookup: (String) -> VoteState = { $0 == "BILLS-119s456" ? .voted(.nay) : .unknown }
        let index = UpdatesDerivation.voteIdentityIndex(for: [house], voteLookup: lookup, companions: companions)

        XCTAssertTrue(UpdatesDerivation.isUserVoted(house, voteIndex: index, voteLookup: lookup))
        let withoutGroups = UpdatesDerivation.voteIdentityIndex(for: [house], voteLookup: lookup)
        XCTAssertFalse(UpdatesDerivation.isUserVoted(house, voteIndex: withoutGroups, voteLookup: lookup))
    }

    func testGroupedQueueCountsOneCardPerGroup() {
        let bills = [
            bill("BILLS-119hr900", type: "hr", number: "900"),
            bill("BILLS-119s456", status: .updated, type: "s", number: "456"),
            bill("BILLS-119hr1", status: .updated, type: "hr", number: "1")
        ]
        let index = UpdatesDerivation.voteIdentityIndex(for: bills, voteLookup: noVotes, companions: companions)

        let queue = BillboardQueueDerivation.snapshot(
            bills: bills,
            dismissedBillIDs: [],
            userProfile: .placeholder(),
            historyWindow: .oneWeek,
            voteIndex: index,
            voteLookup: noVotes
        )

        XCTAssertEqual(queue.pendingBills.map(\.guid), ["BILLS-119hr900", "BILLS-119hr1"])
        let badge = BillboardQueueDerivation.badgeCount(
            bills: bills,
            dismissedBillIDs: [],
            userProfile: .placeholder(),
            historyWindow: .oneWeek,
            voteIndex: index,
            voteLookup: noVotes
        )
        XCTAssertEqual(badge, 2, "one per card: the group's S. 456 UPDATED lead, and H.R. 1 UPDATED")
    }

    // MARK: - Closed members (the card is an open member)

    private func queue(
        _ bills: [Bill],
        votes: [String: VoteState] = [:],
        abstained: Set<String> = [],
        groups: CompanionGroupIndex? = nil
    ) -> [String?] {
        let lookup: (String) -> VoteState = { votes[$0] ?? .unknown }
        let index = UpdatesDerivation.voteIdentityIndex(
            for: bills,
            voteLookup: lookup,
            companions: groups ?? companions,
            abstainedGuids: abstained
        )
        return BillboardQueueDerivation.snapshot(
            bills: bills,
            dismissedBillIDs: [],
            userProfile: .placeholder(),
            historyWindow: .oneWeek,
            voteIndex: index,
            voteLookup: lookup
        ).pendingBills.map(\.guid)
    }

    func testAClosedHouseMemberDoesNotHideItsOpenSenateCompanion() {
        let monthAgo = 30.0 * 24
        // The House bill passed a month ago (loaded as the partner); the Senate bill is new this week.
        let houseClosed = bill("BILLS-119hr900", status: .passed, type: "hr", number: "900", hoursAgo: monthAgo)
        let senateOpen = bill("BILLS-119s456", type: "s", number: "456")
        XCTAssertEqual(queue([senateOpen, houseClosed]), ["BILLS-119s456"], "the open Senate bill is the card")
        XCTAssertEqual(queue([senateOpen]), ["BILLS-119s456"])

        // The reverse: the Senate bill passed this week and the open House bill is the partner.
        let houseOpen = bill("BILLS-119hr900", type: "hr", number: "900", hoursAgo: monthAgo)
        let senateClosed = bill("BILLS-119s456", status: .passed, type: "s", number: "456")
        XCTAssertEqual(queue([senateClosed, houseOpen]), ["BILLS-119hr900"])

        // Symmetric when the closed member is the one in the window.
        let houseClosedRecent = bill("BILLS-119hr900", status: .failed, type: "hr", number: "900")
        let senateOpenOld = bill("BILLS-119s456", type: "s", number: "456", hoursAgo: monthAgo)
        XCTAssertEqual(queue([houseClosedRecent, senateOpenOld]), ["BILLS-119s456"])

        // Every member closed: no card; a vote on any member still hides the group.
        XCTAssertEqual(queue([houseClosed, senateClosed]), [])
        XCTAssertEqual(queue([senateOpen, houseClosed], votes: ["BILLS-119hr900": .voted(.nay)]), [])

        // Without groups each bill stands alone: the closed House bill is not queued.
        XCTAssertEqual(queue([senateOpen, houseClosed], groups: .empty), ["BILLS-119s456"])
        XCTAssertEqual(queue([houseClosedRecent, senateOpenOld], groups: .empty), [])
    }

    // MARK: - Abstains (off the list by the same rules as a Yea or Nay)

    func testAnAbstainHidesItsBillByGuidAndByIdentityOnly() {
        let house = bill("BILLS-119hr4500", type: "hr", number: "4500")
        let senate = bill("BILLS-119s4500", type: "s", number: "4500")
        let withoutGuid = bill(nil, type: "hr", number: "4500")
        let bills = [house, senate, withoutGuid]
        // The vote store publishes a held Abstain as not voted, so the votes alone keep the bill on the list.
        let published = ["BILLS-119hr4500": VoteState.notVoted]
        XCTAssertEqual(queue(bills, votes: published, groups: .empty).count, 3, "precondition: by the votes alone all three are listed")

        for groups in [CompanionGroupIndex.empty, companions] {
            XCTAssertEqual(
                queue(bills, votes: published, abstained: ["BILLS-119hr4500"], groups: groups),
                ["BILLS-119s4500"],
                "the same bill without a guid goes too; S. 4500 is another bill"
            )
            XCTAssertEqual(
                queue(bills, abstained: ["BILLS-119hr4500ih"], groups: groups),
                ["BILLS-119s4500"],
                "a row under a legacy text-version guid is the same bill"
            )
            XCTAssertEqual(queue(bills, abstained: ["BILLS-119hr1"], groups: groups).count, 3, "an Abstain on another bill hides none")
        }
    }

    func testAnAbstainOnOneMemberHidesTheWholeGroup() {
        let house = bill("BILLS-119hr900", type: "hr", number: "900")
        let senate = bill("BILLS-119s456", type: "s", number: "456")
        let other = bill("BILLS-119hr1", type: "hr", number: "1")

        for guid in ["BILLS-119hr900", "BILLS-119s456", "BILLS-119s456is"] {
            XCTAssertEqual(queue([house, senate, other], abstained: [guid]), ["BILLS-119hr1"], guid)
        }
        XCTAssertEqual(queue([house, other], abstained: ["BILLS-119s456"]), ["BILLS-119hr1"], "the Senate bill is not in the list")
        XCTAssertEqual(
            queue([house, senate, other], abstained: ["BILLS-119s456"], groups: .empty),
            ["BILLS-119hr900", "BILLS-119hr1"],
            "without groups: per bill"
        )
    }

    /// The voted lists (`votedRecent`, Search's Voted) read the same index: an Abstain never puts a bill there.
    func testAnAbstainIsNoVoteInTheIndex() {
        let house = bill("BILLS-119hr900", type: "hr", number: "900")
        let index = UpdatesDerivation.voteIdentityIndex(
            for: [house],
            voteLookup: noVotes,
            companions: companions,
            abstainedGuids: ["BILLS-119hr900"]
        )

        XCTAssertTrue(UpdatesDerivation.isUserAbstained(house, voteIndex: index))
        XCTAssertFalse(UpdatesDerivation.isUserVoted(house, voteIndex: index, voteLookup: noVotes))
        XCTAssertEqual(index.votedGuids, [])
        XCTAssertEqual(index.votedIdentityKeys, [])
    }

    // MARK: - Votes read from the server, and "updated" pushes

    /// The Bills list, its badge and the Skipped list as the stores hold them now, with `dismissed` bills.
    private func billsTab(
        _ store: BillsStore,
        _ voteStore: BillVoteStore,
        dismissed: Set<UUID> = []
    ) -> (listed: Set<String?>, badge: Int, skipped: [String?]) {
        let input = BillBoardDerivedCollections.Input(
            bills: store.bills,
            dismissedBillIDs: dismissed,
            userProfile: .placeholder(),
            historyWindow: .oneWeek,
            voteStatesByBillID: voteStore.statesByBillId,
            abstainedGuids: voteStore.abstainedGuids
        )
        let badge = TabBadgeCalculator.counts(for: badgeSnapshot(
            bills: store.bills,
            votes: voteStore.statesByBillId,
            abstained: voteStore.abstainedGuids,
            dismissed: dismissed,
            groups: .empty
        )).home
        return (
            Set(BillBoardDerivedCollections.derive(from: input).liveBoardItems.map(\.bill.guid)),
            badge,
            BillBoardDerivedCollections.skippedItems(from: input).map(\.bill.guid)
        )
    }

    /// An "updated" push for `guid`, as the router handles one that arrives in the app, or its tap.
    @discardableResult
    private func pushUpdated(_ guid: String, _ store: BillsStore, _ voteStore: BillVoteStore, readState: AppReadState) -> [String] {
        PushDeepLinkRouter.clearVotesForUpdatedPush(
            guids: [guid],
            notificationType: "updated",
            billsStore: store,
            readState: readState,
            voteStore: voteStore
        )
    }

    private func emptyReadState() -> AppReadState {
        AppReadState(scope: .user("updates-derivation-tests"), store: InMemoryReadStateStore())
    }

    /// A reinstall or a second phone: bill detail reads the person's vote from the server, and nothing was dismissed on
    /// this device. The card leaves the list and the badge, and is no skip. An "updated" push brings it back; opening it
    /// reads the old row again and it leaves, without a new vote. An Abstain goes through all of it as a Yea does.
    func testAVoteReadFromTheServerTakesTheBillOffTheListAndAnUpdatedPushBringsItBackUntilItIsOpened() async {
        for vote in [VoteType.abstain, .yea] {
            let voted = bill("BILLS-119hr1", type: "hr", number: "1")
            let open = bill("BILLS-119hr2", type: "hr", number: "2")
            let votes = FakeBillVotesService()
            votes.singleResult = .success(.voted(.init(vote: vote, votedAt: Date(timeIntervalSinceNow: -3600))))
            let (store, voteStore, scope) = await makeCompanionStore(bills: [voted, open], groups: [], votes: votes)
            var tab = billsTab(store, voteStore)
            XCTAssertEqual(tab.listed, ["BILLS-119hr1", "BILLS-119hr2"], "precondition: this phone does not know the row: \(vote)")
            XCTAssertEqual(tab.badge, 2, "\(vote)")

            await voteStore.fetchVoteIfNeeded(for: "BILLS-119hr1") // opening the bill

            XCTAssertEqual(voteStore.vote(for: "BILLS-119hr1"), vote == .abstain ? .notVoted : .voted(.yea), "an Abstain is no Yea or Nay")
            tab = billsTab(store, voteStore)
            XCTAssertEqual(tab.listed, ["BILLS-119hr2"], "\(vote)")
            XCTAssertEqual(tab.badge, 1, "\(vote)")
            XCTAssertEqual(billsTab(store, voteStore, dismissed: [voted.id]).skipped, [], "a vote, not a skip: \(vote)")

            XCTAssertEqual(pushUpdated("BILLS-119hr1", store, voteStore, readState: emptyReadState()), ["BILLS-119hr1"])

            tab = billsTab(store, voteStore)
            XCTAssertEqual(tab.listed, ["BILLS-119hr1", "BILLS-119hr2"], "the push brings it back: \(vote)")
            XCTAssertEqual(tab.badge, 2, "\(vote)")
            XCTAssertEqual(billsTab(store, voteStore, dismissed: [voted.id]).skipped, ["BILLS-119hr1"], "skipped unopened: \(vote)")

            await voteStore.fetchVoteIfNeeded(for: "BILLS-119hr1") // opening the card the push brought back

            XCTAssertEqual(votes.singleRequests.count, 2, "precondition: the cleared row is read again")
            tab = billsTab(store, voteStore)
            XCTAssertEqual(tab.listed, ["BILLS-119hr2"], "opened, it leaves without a new vote: \(vote)")
            XCTAssertEqual(tab.badge, 1, "\(vote)")
            XCTAssertEqual(billsTab(store, voteStore, dismissed: [voted.id]).skipped, [], "\(vote)")
            _ = scope
        }
    }

    /// The old row could not be read when the card was opened (offline), so the card stays; an Abstain made there then
    /// takes it off.
    func testANewAbstainAfterAnUpdatedPushTakesTheBillOffTheList() async {
        let votes = FakeBillVotesService()
        let (store, voteStore, scope) = await makeCompanionStore(
            bills: [bill("BILLS-119hr1", type: "hr", number: "1"), bill("BILLS-119hr2", type: "hr", number: "2")],
            groups: [],
            votes: votes
        )
        await voteStore.setVote(billId: "BILLS-119hr1", vote: .abstain)
        XCTAssertEqual(billsTab(store, voteStore).listed, ["BILLS-119hr2"], "precondition")
        pushUpdated("BILLS-119hr1", store, voteStore, readState: emptyReadState())
        votes.singleResult = .failure(URLError(.notConnectedToInternet))
        await voteStore.fetchVoteIfNeeded(for: "BILLS-119hr1", reportError: false)
        XCTAssertEqual(billsTab(store, voteStore).listed, ["BILLS-119hr1", "BILLS-119hr2"])
        XCTAssertEqual(billsTab(store, voteStore).badge, 2)

        await voteStore.setVote(billId: "BILLS-119hr1", vote: .abstain)

        XCTAssertEqual(billsTab(store, voteStore).listed, ["BILLS-119hr2"])
        XCTAssertEqual(billsTab(store, voteStore).badge, 1)
        _ = scope
    }

    /// The person abstains after the push came, and taps its notification only later: the tap clears that Abstain and
    /// undoes its dismissal, and the page it opens reads the Abstain again, so the card does not stay on the list.
    func testAnUpdatedPushTappedAfterALaterAbstainLeavesNoCardOnceItsPageIsOpen() async {
        let abstained = bill("BILLS-119hr1", type: "hr", number: "1")
        let votes = FakeBillVotesService()
        let (store, voteStore, scope) = await makeCompanionStore(
            bills: [abstained, bill("BILLS-119hr2", type: "hr", number: "2")],
            groups: [],
            votes: votes
        )
        let readState = emptyReadState()
        await voteStore.setVote(billId: "BILLS-119hr1", vote: .abstain)
        store.dismiss(billID: abstained.id, readState: readState)
        votes.singleResult = .success(.voted(.init(vote: .abstain, votedAt: Date(timeIntervalSinceNow: -60))))

        pushUpdated("BILLS-119hr1", store, voteStore, readState: readState)
        XCTAssertEqual(readState.dismissedBillIDs, [])
        XCTAssertEqual(
            billsTab(store, voteStore, dismissed: readState.dismissedBillIDs).listed,
            ["BILLS-119hr1", "BILLS-119hr2"],
            "precondition: the tap clears the Abstain too"
        )

        await voteStore.fetchVoteIfNeeded(for: "BILLS-119hr1") // the page the tap opens

        let tab = billsTab(store, voteStore, dismissed: readState.dismissedBillIDs)
        XCTAssertEqual(tab.listed, ["BILLS-119hr2"])
        XCTAssertEqual(tab.badge, 1)
        _ = scope
    }

    // MARK: - Tab badges (TabBadgeCalculator)

    private func badgeSnapshot(
        bills: [Bill],
        votes: [String: VoteState] = [:],
        abstained: Set<String> = [],
        dismissed: Set<UUID> = [],
        groups: CompanionGroupIndex
    ) -> TabBadgeCalculator.Snapshot {
        TabBadgeCalculator.Snapshot(
            activeManifestBills: bills,
            dismissedBillIDs: dismissed,
            userProfile: .placeholder(),
            unseenRecentActionCount: 0,
            unreadDigestCount: 0,
            historyWindow: .oneWeek,
            voteStatesByBillID: votes,
            companions: groups,
            abstainedGuids: abstained
        )
    }

    func testHomeBadgeCountsOneCardPerGroupLikeHome() {
        let house = bill("BILLS-119hr900", type: "hr", number: "900")
        let senate = bill("BILLS-119s456", type: "s", number: "456")
        let other = bill("BILLS-119hr1", type: "hr", number: "1")
        let bills = [house, senate, other]

        XCTAssertEqual(TabBadgeCalculator.counts(for: badgeSnapshot(bills: bills, groups: companions)).home, 2, "one per group")
        XCTAssertEqual(TabBadgeCalculator.counts(for: badgeSnapshot(bills: bills, groups: .empty)).home, 3, "without groups: per bill")

        // A vote on the group is written to the House bill only; the Senate bill no longer counts.
        let voted = ["BILLS-119hr900": VoteState.voted(.yea)]
        XCTAssertEqual(TabBadgeCalculator.counts(for: badgeSnapshot(bills: bills, votes: voted, groups: companions)).home, 1)
        XCTAssertEqual(TabBadgeCalculator.counts(for: badgeSnapshot(bills: bills, votes: voted, groups: .empty)).home, 2)

        // An Abstain takes its card off the badge by the same rules.
        let abstained: Set<String> = ["BILLS-119hr900"]
        XCTAssertEqual(TabBadgeCalculator.counts(for: badgeSnapshot(bills: bills, abstained: abstained, groups: companions)).home, 1)
        XCTAssertEqual(TabBadgeCalculator.counts(for: badgeSnapshot(bills: bills, abstained: abstained, groups: .empty)).home, 2)

        // The Senate bill passed this week and the open House bill is its out-of-window partner: Home
        // shows the group's card, so the badge counts it.
        let monthAgo = 30.0 * 24
        let reverse = [
            bill("BILLS-119s456", status: .passed, type: "s", number: "456"),
            bill("BILLS-119hr900", type: "hr", number: "900", hoursAgo: monthAgo)
        ]
        XCTAssertEqual(TabBadgeCalculator.counts(for: badgeSnapshot(bills: reverse, groups: companions)).home, 1)
    }

    // MARK: - Starter feed (spec D 2.5.4) is a Bills-tab rule only

    func testTheStarterFeedWidensTheBillsQueue() {
        let starter = UserProfile.placeholder().updating(id: "user-1")
        var open = bill("BILLS-119hr1", type: "hr", number: "1")
        open.isPriority = false
        var passed = bill("BILLS-119hr2", status: .passed, type: "hr", number: "2")
        passed.isPriority = false
        let bills = [open, passed]
        let index = UpdatesDerivation.voteIdentityIndex(for: bills, voteLookup: noVotes)
        func queue(_ profile: UserProfile, enabled: Bool = true) -> [String?] {
            BillboardQueueDerivation.snapshot(
                bills: bills,
                dismissedBillIDs: [],
                userProfile: profile,
                historyWindow: .oneWeek,
                voteIndex: index,
                voteLookup: noVotes,
                starterFeedEnabled: enabled
            ).pendingBills.map(\.guid)
        }

        XCTAssertEqual(queue(starter), ["BILLS-119hr1"], "a not-in-the-news bill reaches a no-topic profile")
        XCTAssertEqual(queue(starter, enabled: false), [], "R1 rule with the flag off")
        XCTAssertEqual(queue(.placeholder()), [], "the placeholder profile keeps the R1 rule")
    }
}
