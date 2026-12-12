import XCTest
@testable import Billboard

/// REL-44: the server marks a bill that became law `Finalized`. The app treats it as a decided outcome,
/// like Passed: off the Bills list, stamped BECAME LAW on an Updates row (UX-35), whose row counts in the
/// Updates badge like any other, in the Passed list, a `.passed` item on Bills that opens with the vote bar
/// (a Civic Record project decision of 2026-10-17), and shown as "Became law", in the Weekly Brief too.
@MainActor
final class FinalizedStatusTests: XCTestCase {
    private static let house = "BILLS-119hjres131"
    private static let senate = "BILLS-119sjres91"
    private static let group = BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")
    private let companions = CompanionGroupIndex(groups: [FinalizedStatusTests.group])
    private let noVotes: (String) -> VoteState = { _ in .unknown }

    /// A recent bill with an active priority, so it matches the placeholder profile's feed and
    /// subscriptions without topics.
    private func bill(_ guid: String, _ status: BillStatus, hoursAgo: Double = 1, lastVotedAt: Date? = nil) -> Bill {
        Bill(
            id: UUID.deterministic(from: guid),
            title: "Bill \(guid)",
            category: "Other",
            soWhat: "",
            storedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hoursAgo * 60 * 60)),
            billStatus: status,
            guid: guid,
            userVoted: false,
            lastVotedAt: lastVotedAt,
            isPriority: true,
            // Introduced today: a New bill carries NEW, so the Bills badge counts it (UX-29).
            manifestFacts: BillsManifestItem.Facts(introducedDate: EasternDay.key(for: CongressCalendar.now()))
        )
    }

    private func queue(_ bills: [Bill], companions: CompanionGroupIndex = .empty) -> BillboardQueueSnapshot {
        BillboardQueueDerivation.snapshot(
            bills: bills,
            dismissedBillIDs: [],
            userProfile: .placeholder(),
            historyWindow: .oneWeek,
            voteIndex: UpdatesDerivation.voteIdentityIndex(for: bills, voteLookup: noVotes, companions: companions),
            voteLookup: noVotes,
            starterFeedEnabled: false
        )
    }

    private func badge(_ bills: [Bill], companions: CompanionGroupIndex = .empty) -> Int {
        BillboardQueueDerivation.badgeCount(
            bills: bills,
            dismissedBillIDs: [],
            userProfile: .placeholder(),
            historyWindow: .oneWeek,
            voteIndex: UpdatesDerivation.voteIdentityIndex(for: bills, voteLookup: noVotes, companions: companions),
            voteLookup: noVotes,
            starterFeedEnabled: false
        )
    }

    // MARK: - The status

    func testFinalizedIsADecidedPassedOutcomeShownAsBecameLaw() {
        XCTAssertEqual(BillStatus(rawValue: "Finalized"), .finalized, "the wire value is unchanged")
        XCTAssertEqual(BillStatus.finalized.displayLabel, "Became law")
        XCTAssertEqual(BillStatus.passed.displayLabel, "Passed")
        XCTAssertEqual(BillStatus.failed.displayLabel, "Failed")
        XCTAssertEqual(BillStatus.new.displayLabel, "New")
        XCTAssertEqual(BillStatus.updated.displayLabel, "Updated")

        XCTAssertEqual([BillStatus.new, .updated, .passed, .finalized, .failed].filter(\.isDecided), [.passed, .finalized, .failed])
        XCTAssertEqual([BillStatus.new, .updated, .passed, .finalized, .failed].filter(\.isPassedOutcome), [.passed, .finalized])
    }

    func testAStoredFinalizedStatusIsNeverLoweredToPassed() {
        XCTAssertEqual(BillsStore.preferredBillStatus(incoming: .passed, existing: .finalized), .finalized)
        XCTAssertEqual(BillsStore.preferredBillStatus(incoming: .finalized, existing: .passed), .finalized)
    }

    // MARK: 1. The Bills list (Home queue)

    func testALawIsNotQueuedWithoutGroups() {
        let law = bill("BILLS-119hr1", .finalized)
        let passed = bill("BILLS-119hr2", .passed)
        let open = bill("BILLS-119hr3", .new)

        let snapshot = queue([law, passed, open])

        XCTAssertEqual(snapshot.pendingBills.map(\.guid), ["BILLS-119hr3"])
        XCTAssertEqual(badge([law, passed, open]), 1)
    }

    /// A Passed bill that has passed only the House is still open (UX-38, approved 2026-11-23): it is listed and counts as
    /// PASSED HOUSE, while the Passed bill whose row says nothing of its passage, and the law, stay off.
    func testAPassedBillThatPassedOneChamberIsQueuedWithoutGroups() {
        let law = bill("BILLS-119hr1", .finalized)
        let passed = bill("BILLS-119hr2", .passed)
        let open = bill("BILLS-119hr3", .new)
        var oneChamber = bill("BILLS-119hr4", .passed)
        oneChamber.manifestFacts = BillsManifestItem.Facts(introducedDate: "2026-09-02", passedHouseOn: "2026-11-18")

        let snapshot = queue([law, passed, open, oneChamber])

        XCTAssertEqual(snapshot.pendingBills.map(\.guid), ["BILLS-119hr3", "BILLS-119hr4"])
        XCTAssertEqual(badge([law, passed, open, oneChamber]), 2)
    }

    func testALawInNoGroupIsNotQueuedWithGroups() {
        // With a companion index the queue takes the grouped path; a bill in no group is checked on its own.
        let law = bill("BILLS-119hr1", .finalized)
        let open = bill("BILLS-119hr3", .updated)

        let snapshot = queue([law, open], companions: companions)

        XCTAssertEqual(snapshot.pendingBills.map(\.guid), ["BILLS-119hr3"])
    }

    func testAGroupWhoseMembersAreDecidedIsHiddenAndALawDoesNotHideAnOpenMember() {
        let bothDecided = queue([bill(Self.house, .finalized), bill(Self.senate, .passed)], companions: companions)
        XCTAssertEqual(bothDecided.pendingBills.map(\.guid), [], "every member is decided")

        let lawAndOpen = queue([bill(Self.house, .finalized), bill(Self.senate, .new)], companions: companions)
        XCTAssertEqual(lawAndOpen.pendingBills.map(\.guid), [Self.senate], "the card is the open member's")
    }

    // MARK: 2. An Updates row (UX-35)

    func testAnUpdatesRowStampsALawBecameLaw() throws {
        let law = RecentActionsStoreTests.row("r1", guid: "BILLS-119hr1", number: "H.R. 1", status: .finalized, actionText: "Became Public Law No: 119-58")
        XCTAssertEqual(UpdatesBillRow(item: law).docketLine.accessibilityText, "House bill 1. Became law.")

        // The server never sends a veto with a law; were it to, the law stands (`Bill.isVetoed`).
        let json = #"""
        {"generatedAt":"2026-11-25T15:04:05.000Z","windowDays":30,"items":[{"id":"BILLS-119hr1#2026-11-20#aaaa",
        "billGuid":"BILLS-119hr1","congress":"119","billType":"hr","billNumber":"1","officialNumber":"H.R. 1",
        "title":"A bill","billStatus":"Finalized","vetoed":true,"action":{"date":"2026-11-20","text":"Became law",
        "billGuid":"BILLS-119hr1","officialNumber":"H.R. 1"},"watched":true}]}
        """#
        let decoded = try XCTUnwrap(RecentActionsService.decode(Data(json.utf8)).first)
        XCTAssertEqual(decoded.billStatus, .finalized)
        XCTAssertFalse(decoded.vetoed)
        XCTAssertEqual(UpdatesBillRow(item: decoded).docketLine.accessibilityText, "House bill 1. Became law.")
    }

    // MARK: 3. The Updates badge

    /// The Updates badge counts Recent actions' rows (UX-35): a row about a law counts like any other until Updates
    /// shows it.
    func testTheUpdatesBadgeCountsALawsRow() async throws {
        let suite = "finalized-badge-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let rows = [
            RecentActionsStoreTests.row("r1", guid: "BILLS-119hr1", number: "H.R. 1", status: .finalized, actionText: "Became Public Law No: 119-58"),
            RecentActionsStoreTests.row("r2", guid: "BILLS-119hr2", number: "H.R. 2", status: .passed),
            RecentActionsStoreTests.row("r3", guid: "BILLS-119hr3", number: "H.R. 3", status: .new, actionText: "Referred to committee")
        ]
        // An account whose seen rows were saved before, so this list is not its first (UX-35).
        RecentActionsStoreTests.saveSeenRows([], scope: suite, defaults: defaults)
        let store = RecentActionsStore(scope: suite, defaults: defaults, service: FakeRecentActionsService(rows: rows))
        await store.refresh()
        XCTAssertEqual(store.unseenRowCount, 3)

        store.markAllSeen()
        XCTAssertEqual(store.unseenRowCount, 0)
    }

    // MARK: 4. Passed in your subscriptions (Search bills' Passed list, a row in Your lists)

    func testThePassedListListsALaw() {
        let now = Date()
        let law = bill("BILLS-119hr1", .finalized, lastVotedAt: now)
        let passed = bill("BILLS-119hr2", .passed, lastVotedAt: now.addingTimeInterval(-60))
        let failed = bill("BILLS-119hr3", .failed)
        let bills = [passed, law, failed]

        let listed = BillBoardDerivedCollections.passedSubscribed(bills: bills, profile: .placeholder(), companions: .empty)
        XCTAssertEqual(listed.map(\.guid), ["BILLS-119hr1", "BILLS-119hr2"])

        let derived = BillBoardDerivedCollections.derive(from: BillBoardDerivedCollections.Input(
            bills: bills,
            dismissedBillIDs: [],
            userProfile: .placeholder(),
            historyWindow: .oneWeek,
            voteStatesByBillID: [:],
            starterFeedEnabled: false
        ))
        XCTAssertEqual(derived.passedSubscribed.map(\.guid), ["BILLS-119hr1", "BILLS-119hr2"])
    }

    func testThePassedListShowsOneEntryForAGroupThatBecameLaw() {
        let listed = BillBoardDerivedCollections.passedSubscribed(
            bills: [bill(Self.senate, .finalized), bill(Self.house, .finalized)],
            profile: .placeholder(),
            companions: companions
        )

        XCTAssertEqual(listed.map(\.guid), [Self.house])
    }

    // MARK: 5. The board item type

    func testALawIsADecidedItemThatOpensWithTheVoteBar() {
        let law = bill("BILLS-119hr1", .finalized)

        guard case .passed = BillBoardDerivedCollections.boardItemType(for: law) else {
            return XCTFail("a law is a decided item, like a passed bill")
        }
        let item = BillBoardDerivedCollections.boardItems(cards: [law], bills: [law], companions: .empty).first
        guard let item, case .passed = item.type else { return XCTFail("the Bills item is a decided item") }
        XCTAssertEqual(item.skipTarget, .closedBill(law.id))
        XCTAssertEqual(BillDetail.Mode(opening: item.type), .full, "voting stays open on a law (a project decision of 2026-10-17)")
        guard case .updated = BillBoardDerivedCollections.boardItemType(for: bill("BILLS-119hr2", .updated)) else {
            return XCTFail("updated")
        }
        guard case .bill = BillBoardDerivedCollections.boardItemType(for: bill("BILLS-119hr3", .new)) else {
            return XCTFail("new")
        }
    }

    // MARK: Companion groups: the status lead

    func testTheStatusLeadSaysBecameLaw() {
        let primaryLaw = companions.statusLead(for: Self.group, memberBills: [bill(Self.house, .finalized), bill(Self.senate, .passed)])
        XCTAssertEqual(primaryLaw.status, .finalized)
        XCTAssertEqual(primaryLaw.label, "Became law")

        let partnerLaw = companions.statusLead(for: Self.group, memberBills: [bill(Self.house, .passed), bill(Self.senate, .finalized)])
        XCTAssertEqual(partnerLaw.guid, Self.senate)
        XCTAssertEqual(partnerLaw.label, "Became law · S.J.Res. 91")

        let passedPartner = companions.statusLead(for: Self.group, memberBills: [bill(Self.house, .new), bill(Self.senate, .passed)])
        XCTAssertEqual(passedPartner.label, "Passed · S.J.Res. 91", "the Passed label rule is unchanged")

        // A law outranks a vetoed partner (project decision 2026-11-19: Finalized 5, vetoed 4).
        var vetoed = bill(Self.house, .failed)
        vetoed.vetoed = true
        let lawOverVeto = companions.statusLead(for: Self.group, memberBills: [vetoed, bill(Self.senate, .finalized, hoursAgo: 10)])
        XCTAssertEqual(lawOverVeto.guid, Self.senate)
        XCTAssertFalse(lawOverVeto.vetoed)
        XCTAssertEqual(lawOverVeto.label, "Became law · S.J.Res. 91")
    }

    // MARK: 6. The Weekly Brief's state words

    func testTheBriefsStateWordsMatchTheBillCards() {
        XCTAssertEqual(WeeklyDigestItem.BillState.finalized.title, "Became law")
        XCTAssertEqual(WeeklyDigestItem.BillState.passed.title, "Passed")
        XCTAssertEqual(WeeklyDigestItem.BillState.failed.title, "Failed")
    }
}
