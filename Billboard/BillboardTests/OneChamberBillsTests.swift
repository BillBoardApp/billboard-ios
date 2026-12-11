import SwiftUI
import XCTest
@testable import Billboard

/// UX-38 (approved 2026-11-23): bills, joint and concurrent resolutions that have passed exactly one chamber (the
/// manifest's `passedHouseOn` / `passedSenateOn`), are not vetoed and are of the Congress in office come back to the
/// Bills list, for the same follows as every other bill and while their row is inside the window. The list runs in
/// plain tiers (passed a chamber, then in the news, then newest; ceremonial resolutions last) under a sliding cap of 15
/// cards per week of the shown window, and the badge counts only cards inside it. Such a bill is stamped PASSED HOUSE
/// or PASSED SENATE ("Passed the House"), and a group led by one "S. 456 PASSED SENATE" ("Senate bill 456 passed the
/// Senate"), on every slip and the bill page.
@MainActor
final class OneChamberBillsTests: XCTestCase {
    private static let primary = "BILLS-119hr900"
    private static let senate = "BILLS-119s456"
    private static let group = BillCompanionGroup(primaryGuid: primary, memberGuids: [primary, senate], relationship: "identical")

    /// The clock the slips and the badge read (`CongressCalendar.now()`, pinned for the tests in the 119th Congress).
    private let now = CongressCalendar.now()

    private static let jordan = BillSlipContent.Sponsor(name: "Jordan Ellis", party: .republican, chamber: .house, stateCode: "TX", district: "7")
    private static let jordanSentence = "Sponsor: Representative Jordan Ellis, Republican, Texas's 7th district"

    /// A profile that follows Energy (the topic feed).
    private let reader = UserProfile.placeholder().updating(id: "user-1", subscribedSubCategories: ["Energy"])
    /// A profile that follows nothing (the starter feed).
    private let starter = UserProfile.placeholder().updating(id: "user-1")

    /// Facts for a bill introduced `introduced` Eastern days before `now` (nil: not known), passed by the House and the
    /// Senate as given.
    private func facts(
        introduced days: Int? = 60,
        house: Bool = false,
        senate: Bool = false,
        ceremonial: Bool = false
    ) -> BillsManifestItem.Facts {
        BillsManifestItem.Facts(
            isCommemorative: ceremonial ? true : nil,
            introducedDate: days.map { EasternDay.key(daysBefore: $0, now) },
            passedHouseOn: house ? "2026-11-18" : nil,
            passedSenateOn: senate ? "2026-11-19" : nil
        )
    }

    private func bill(
        _ guid: String,
        title: String = "Rural Broadband Access Act",
        status: BillStatus = .new,
        facts: BillsManifestItem.Facts? = nil,
        hoursAgo: Double = 1,
        storedAt: String? = nil,
        isPriority: Bool = false,
        topic: String = "Energy",
        sponsor: UUID? = nil,
        vetoed: Bool? = nil
    ) -> Bill {
        let locator = BillsService.deriveLocator(from: guid)
        return Bill(
            id: UUID.deterministic(from: guid),
            title: title,
            category: "Other",
            subCategory: topic,
            soWhat: "",
            storedAt: storedAt ?? ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hoursAgo * 60 * 60)),
            billStatus: status,
            vetoed: vetoed,
            guid: guid,
            congress: locator?.congress,
            billType: locator?.billType,
            billID: locator?.billID,
            sponsorMemberID: sponsor,
            userVoted: false,
            isPriority: isPriority,
            manifestFacts: facts ?? self.facts()
        )
    }

    /// A Passed bill that has passed only the chamber its type starts in.
    private func passed(_ guid: String, hoursAgo: Double = 1, isPriority: Bool = false, topic: String = "Energy") -> Bill {
        let senateBill = BillsService.deriveLocator(from: guid)?.billType.hasPrefix("s") == true
        return bill(guid, status: .passed, facts: facts(house: !senateBill, senate: senateBill), hoursAgo: hoursAgo, isPriority: isPriority, topic: topic)
    }

    private func input(
        _ bills: [Bill],
        profile: UserProfile,
        dismissed: Set<UUID> = [],
        votes: [String: VoteState] = [:],
        companions: CompanionGroupIndex = .empty,
        historyWindow: BillboardHistoryWindow = .oneWeek
    ) -> BillBoardDerivedCollections.Input {
        BillBoardDerivedCollections.Input(
            bills: bills,
            dismissedBillIDs: dismissed,
            userProfile: profile,
            historyWindow: historyWindow,
            voteStatesByBillID: votes,
            companions: companions,
            starterFeedEnabled: true
        )
    }

    private func derive(
        _ bills: [Bill],
        profile: UserProfile,
        dismissed: Set<UUID> = [],
        votes: [String: VoteState] = [:],
        companions: CompanionGroupIndex = .empty,
        historyWindow: BillboardHistoryWindow = .oneWeek
    ) -> BillBoardDerivedCollections {
        BillBoardDerivedCollections.derive(from: input(
            bills, profile: profile, dismissed: dismissed, votes: votes, companions: companions, historyWindow: historyWindow
        ))
    }

    private func guids(_ derived: BillBoardDerivedCollections) -> [String] {
        derived.liveBoardItems.compactMap(\.bill.guid)
    }

    private func homeBadge(
        _ bills: [Bill],
        profile: UserProfile,
        companions: CompanionGroupIndex = .empty,
        historyWindow: BillboardHistoryWindow = .oneWeek
    ) -> Int {
        TabBadgeCalculator.counts(for: TabBadgeCalculator.Snapshot(
            activeManifestBills: bills,
            dismissedBillIDs: [],
            userProfile: profile,
            unseenRecentActionCount: 0,
            unreadDigestCount: 0,
            historyWindow: historyWindow,
            voteStatesByBillID: [:],
            companions: companions,
            newStampWindow: .oneWeek
        )).home
    }

    /// An index whose one group holds none of the bills tested, so the queue takes its grouped path, where a bill in no
    /// group is checked on its own.
    private let unrelatedGroups = CompanionGroupIndex(groups: [
        BillCompanionGroup(primaryGuid: "BILLS-119hr7777", memberGuids: ["BILLS-119hr7777", "BILLS-119s7777"], relationship: "identical")
    ])

    // MARK: - (a) Which bills passed one chamber

    /// Every bill type against every pair of passage days: a House bill, joint or concurrent resolution with the House's
    /// day alone passed the House only, a Senate one with the Senate's day alone the Senate only; the second chamber's
    /// day means both passed it, and a simple resolution is never counted.
    func testOneChamberPassageTruthTable() {
        let houseOrigin = ["hr", "hjres", "hconres"]
        let senateOrigin = ["s", "sjres", "sconres"]
        for type in houseOrigin + senateOrigin + ["hres", "sres"] {
            for (house, senate) in [(false, false), (true, false), (false, true), (true, true)] {
                let expected: PassedChamber?
                if houseOrigin.contains(type) {
                    expected = house && !senate ? .house : nil
                } else if senateOrigin.contains(type) {
                    expected = senate && !house ? .senate : nil
                } else {
                    expected = nil
                }
                let rowFacts = facts(house: house, senate: senate)
                let message = "\(type) house=\(house) senate=\(senate)"
                XCTAssertEqual(BillsManifestItem.Facts.oneChamberPassage(typeCode: type, facts: rowFacts), expected, message)
                let passedBill = bill("BILLS-119\(type)5", status: .passed, facts: rowFacts)
                XCTAssertEqual(passedBill.oneChamberPassage, expected, message)
                XCTAssertEqual(passedBill.passedOneChamberOnly, expected, message)
            }
        }

        // A Senate bill with only the House's day passed both chambers (the Senate passed it first).
        XCTAssertNil(bill("BILLS-119s5", status: .passed, facts: facts(house: true)).passedOneChamberOnly)
        XCTAssertNil(bill("BILLS-119hr5", status: .passed, facts: facts(senate: true)).passedOneChamberOnly)
        // Vetoed: never back on the list.
        XCTAssertNil(bill("BILLS-119hr5", status: .passed, facts: facts(house: true), vetoed: true).passedOneChamberOnly)
        // No days, no facts, or a blank day: nothing passed as far as the app knows.
        XCTAssertNil(bill("BILLS-119hr5", status: .passed, facts: facts()).passedOneChamberOnly)
        XCTAssertNil(BillsManifestItem.Facts.oneChamberPassage(typeCode: "hr", facts: nil))
        XCTAssertNil(BillsManifestItem.Facts.oneChamberPassage(typeCode: "hr", facts: BillsManifestItem.Facts(passedHouseOn: "  ")))
        XCTAssertNil(BillsManifestItem.Facts.oneChamberPassage(typeCode: nil, facts: facts(house: true)), "an unknown type")
        // Only a Passed bill: a New, Updated, Failed or law's passage day leaves it as it was.
        for status in [BillStatus.new, .updated, .failed, .finalized] {
            let other = bill("BILLS-119hr5", status: status, facts: facts(house: true))
            XCTAssertEqual(other.oneChamberPassage, .house, "\(status)")
            XCTAssertNil(other.passedOneChamberOnly, "\(status)")
        }
    }

    // MARK: - (b) Back on Bills, for the same follows as every other bill

    func testABillThatPassedOneChamberComesBackToTheList() throws {
        let member = UUID()
        let house = passed("BILLS-119hr10", hoursAgo: 2)
        let senate = passed("BILLS-119s20", hoursAgo: 3)
        let open = bill("BILLS-119hr30", hoursAgo: 1)
        let byMember = bill("BILLS-119sjres40", status: .passed, facts: facts(senate: true), hoursAgo: 4, topic: "Housing", sponsor: member)
        let bills = [house, senate, open, byMember]
        let profile = reader.updating(subscribedMemberIDs: [member])

        for companions in [CompanionGroupIndex.empty, unrelatedGroups] {
            let derived = derive(bills, profile: profile, companions: companions)
            XCTAssertEqual(
                guids(derived),
                ["BILLS-119hr10", "BILLS-119s20", "BILLS-119sjres40", "BILLS-119hr30"],
                "passed a chamber first, then the newest"
            )
            let first = try XCTUnwrap(derived.liveBoardItems.first)
            guard case .passed = first.type else { return XCTFail("a Passed bill's card is a .passed item") }
            XCTAssertEqual(first.passedChamber, .house)
            XCTAssertEqual(first.skipTarget, .closedBill(house.id), "a skip keeps its watch (UX-47)")
            XCTAssertEqual(derived.liveBoardItems[1].passedChamber, .senate)
        }
        // Without the followed member, the member's Housing bill is not on the topic feed.
        XCTAssertFalse(guids(derive(bills, profile: reader)).contains("BILLS-119sjres40"))
    }

    func testABillThatPassedOneChamberComesBackInItsGroup() throws {
        let companions = CompanionGroupIndex(groups: [Self.group])
        // The primary is New; its Senate companion passed the Senate.
        let ledBySenate = [bill(Self.primary, hoursAgo: 1), passed(Self.senate, hoursAgo: 3)]
        let card = try XCTUnwrap(derive(ledBySenate, profile: reader, companions: companions).liveBoardItems.first)
        XCTAssertEqual(card.bill.guid, Self.primary, "the open primary is the card")
        XCTAssertEqual(card.statusLead?.guid, Self.senate)
        XCTAssertEqual(card.statusLead?.passedChamber, .senate)
        XCTAssertEqual(card.passedChamber, .senate)

        // The primary passed the House, its companion is not loaded: the primary's own card.
        let alone = try XCTUnwrap(derive([passed(Self.primary)], profile: reader, companions: companions).liveBoardItems.first)
        XCTAssertEqual(alone.bill.guid, Self.primary)
        XCTAssertEqual(alone.companionGroup, Self.group)
        XCTAssertEqual(alone.passedChamber, .house)
        XCTAssertEqual(
            StatusStamp.Kind.docket(DocketStampInputs(bill: alone.bill, lead: alone.statusLead, newWindow: .oneWeek, now: now)),
            .passedChamber(.house),
            "the primary leads, so the stamp names no member"
        )

        // Both members passed both chambers: no open member, no card.
        let bothDone = [
            bill(Self.primary, status: .passed, facts: facts(house: true, senate: true)),
            bill(Self.senate, status: .passed, facts: facts(house: true, senate: true))
        ]
        XCTAssertTrue(derive(bothDone, profile: reader, companions: companions).liveBoardItems.isEmpty)
        // A vote on either member hides the group.
        XCTAssertTrue(derive(ledBySenate, profile: reader, votes: [Self.senate: .voted(.yea)], companions: companions).liveBoardItems.isEmpty)
    }

    func testWhichBillsThatPassedOneChamberStayOff() {
        let listed = passed("BILLS-119hr1")
        let notFollowed = passed("BILLS-119hr2", topic: "Housing")
        let voted = passed("BILLS-119hr3")
        let skipped = passed("BILLS-119hr4")
        let outsideTheWindow = passed("BILLS-119hr5", hoursAgo: 10 * 24)
        let passedBoth = bill("BILLS-119hr6", status: .passed, facts: facts(house: true, senate: true))
        let agreedTo = bill("BILLS-119hres7", status: .passed, facts: facts(house: true))
        let vetoed = bill("BILLS-119hr8", status: .passed, facts: facts(house: true), vetoed: true)
        let noDays = bill("BILLS-119hr9", status: .passed, facts: facts())
        let bills = [listed, notFollowed, voted, skipped, outsideTheWindow, passedBoth, agreedTo, vetoed, noDays]
        let votes: [String: VoteState] = ["BILLS-119hr3": .voted(.nay)]

        for companions in [CompanionGroupIndex.empty, unrelatedGroups] {
            let derived = derive(bills, profile: reader, dismissed: [skipped.id], votes: votes, companions: companions)
            XCTAssertEqual(guids(derived), ["BILLS-119hr1"])

            // The skipped one is in Skipped, and putting it back returns it to the list.
            let skippedItems = BillBoardDerivedCollections.skippedItems(from: input(
                bills, profile: reader, dismissed: [skipped.id], votes: votes, companions: companions
            ))
            XCTAssertEqual(skippedItems.compactMap(\.bill.guid), ["BILLS-119hr4"])
            XCTAssertEqual(
                Set(guids(derive(bills, profile: reader, votes: votes, companions: companions))),
                ["BILLS-119hr1", "BILLS-119hr4"],
                "put back"
            )
        }
    }

    // MARK: - (d) Plain tiers

    /// Passed a chamber (in the news, then newest), then in the news, then the newest, then ceremonial resolutions,
    /// even one that passed the House and is in the news; on either feed, whatever order the bills come in.
    func testTheListRunsInPlainTiers() {
        let passedInTheNews = passed("BILLS-119hr1", hoursAgo: 9, isPriority: true)
        let passedNewest = passed("BILLS-119s2", hoursAgo: 1)
        let inTheNews = bill("BILLS-119hr3", hoursAgo: 6, isPriority: true)
        let newest = bill("BILLS-119hr4", hoursAgo: 0.5)
        let older = bill("BILLS-119hr5", hoursAgo: 8)
        let ceremonial = bill(
            "BILLS-119hconres6",
            title: "Recognizing a centennial",
            status: .passed,
            facts: facts(house: true, ceremonial: true),
            hoursAgo: 0.2,
            isPriority: true
        )
        let bills = [older, ceremonial, newest, inTheNews, passedNewest, passedInTheNews]
        let expected = ["BILLS-119hr1", "BILLS-119s2", "BILLS-119hr3", "BILLS-119hr4", "BILLS-119hr5", "BILLS-119hconres6"]

        for profile in [reader, starter] {
            for order in [bills, Array(bills.reversed()), [bills[3], bills[0], bills[5], bills[2], bills[4], bills[1]]] {
                XCTAssertEqual(guids(derive(order, profile: profile)), expected, profile.subscribedSubCategories.description)
            }
        }
        XCTAssertEqual(ceremonial.passedOneChamberOnly, .house, "precondition: the resolution passed the House")
    }

    /// A group's card ranks in the passed tier through its lead: "S. 456 PASSED SENATE" while the card's bill, H.R. 900,
    /// is New.
    func testAGroupCardRanksAsPassedThroughItsLead() throws {
        let companions = CompanionGroupIndex(groups: [Self.group])
        let bills = [
            bill("BILLS-119hr3", facts: facts(introduced: 1), hoursAgo: 0.5, isPriority: true),
            bill("BILLS-119hr4", facts: facts(introduced: 1), hoursAgo: 0.2),
            bill(Self.primary, facts: facts(introduced: 2), hoursAgo: 5),
            passed(Self.senate, hoursAgo: 7)
        ]
        let derived = derive(bills, profile: reader, companions: companions)
        XCTAssertEqual(guids(derived), [Self.primary, "BILLS-119hr3", "BILLS-119hr4"])
        let card = try XCTUnwrap(derived.liveBoardItems.first)
        XCTAssertEqual(card.bill.billStatus, .new)
        let stamp = try XCTUnwrap(StatusStamp.Kind.docket(DocketStampInputs(bill: card.bill, lead: card.statusLead, newWindow: .oneWeek, now: now)))
        XCTAssertEqual(stamp, .companionLead(number: "S. 456", status: .passed, passedChamber: .senate))
        XCTAssertEqual(stamp.word, "S. 456 Passed Senate")
        XCTAssertEqual(derived.listBadge(), 3, "the group card, the bill in the news and the newest, all stamped")
    }

    // MARK: - (e) The sliding cap

    func testTheCapIs15CardsPerWeekOfTheShownWindow() {
        XCTAssertEqual(BillsListCap.cardsPerWeek, 15)
        XCTAssertEqual(BillsListCap.limit(for: .oneWeek), 15)
        XCTAssertEqual(BillsListCap.limit(for: .twoWeeks), 30)
        XCTAssertEqual(BillsListCap.limit(for: .fourWeeks), 60)
        XCTAssertEqual(BillsListCap.limit(for: BillboardHistoryWindow(rawValue: 10)), 30, "a part week counts as a week")
        XCTAssertEqual(BillsListCap.limit(for: .maxExpanded), 15 * 52)

        // 20 eligible topic-feed bills: one week shows 15, two weeks every one.
        let twenty = (1...20).map { bill("BILLS-119hr\($0)", facts: facts(introduced: 1), hoursAgo: Double($0)) }
        let oneWeek = derive(twenty, profile: reader)
        XCTAssertEqual(oneWeek.liveBoardItems.count, 15)
        XCTAssertEqual(oneWeek.snapshot.pendingBills.count, 15, "the list's bills are the capped list")
        XCTAssertEqual(oneWeek.liveBoardItems.last?.bill.guid, "BILLS-119hr15")
        XCTAssertEqual(derive(twenty, profile: reader, historyWindow: .twoWeeks).liveBoardItems.count, 20)

        // 35 over two weeks: two weeks show 30, one week the 15 newest of those inside it.
        let thirtyFive = (1...35).map { bill("BILLS-119hr\($0)", facts: facts(introduced: 1), hoursAgo: Double($0) * 8) }
        XCTAssertEqual(derive(thirtyFive, profile: reader, historyWindow: .twoWeeks).liveBoardItems.count, 30)
        XCTAssertEqual(derive(thirtyFive, profile: reader).liveBoardItems.count, 15)
    }

    func testAVoteOrASkipBringsTheNextCardIn() {
        let twenty = (1...20).map { bill("BILLS-119hr\($0)", facts: facts(introduced: 1), hoursAgo: Double($0)) }
        let afterVote = derive(twenty, profile: reader, votes: ["BILLS-119hr1": .voted(.yea)])
        XCTAssertEqual(afterVote.liveBoardItems.count, 15)
        XCTAssertEqual(afterVote.liveBoardItems.last?.bill.guid, "BILLS-119hr16")
        let afterSkip = derive(twenty, profile: reader, dismissed: [twenty[1].id])
        XCTAssertEqual(afterSkip.liveBoardItems.count, 15)
        XCTAssertEqual(afterSkip.liveBoardItems.last?.bill.guid, "BILLS-119hr16")
        XCTAssertFalse(afterSkip.liveBoardItems.contains { $0.bill.guid == "BILLS-119hr2" })
        // The Skipped list is never capped.
        let skippedAll = BillBoardDerivedCollections.skippedItems(from: input(twenty, profile: reader, dismissed: Set(twenty.map(\.id))))
        XCTAssertEqual(skippedAll.count, 20)
    }

    func testTheCapCutsCeremonialResolutionsFirst() {
        let plain = (1...15).map { bill("BILLS-119hr\($0)", facts: facts(introduced: 1), hoursAgo: Double($0) + 1) }
        let resolutions = [
            bill("BILLS-119hres1", facts: facts(introduced: 0, ceremonial: true), hoursAgo: 0.5, isPriority: true),
            bill("BILLS-119hconres2", status: .passed, facts: facts(house: true, ceremonial: true), hoursAgo: 0.4)
        ]
        let derived = derive(plain + resolutions, profile: reader)
        XCTAssertEqual(derived.liveBoardItems.count, 15)
        XCTAssertFalse(derived.liveBoardItems.contains { $0.bill.isCeremonial })
        XCTAssertEqual(derived.listBadge(), 15)
        XCTAssertEqual(guids(derive(plain + resolutions, profile: reader, historyWindow: .twoWeeks)).suffix(2), ["BILLS-119hres1", "BILLS-119hconres2"])
    }

    // MARK: - (f) The badge

    /// PASSED HOUSE, UPDATED and NEW (introduced inside the setting) count, only inside the cap; a ceremonial
    /// resolution never does, even one that passed the House.
    func testTheBadgeCountsPassedUpdatedAndNewOnlyInsideTheCap() {
        let stamped = [
            passed("BILLS-119hr1", hoursAgo: 30),
            bill("BILLS-119hr2", status: .updated, hoursAgo: 1),
            bill("BILLS-119hr3", facts: facts(introduced: 2), hoursAgo: 2)
        ]
        // Thirteen New bills introduced before the setting: cards without a stamp.
        let unstamped = (4...16).map { bill("BILLS-119hr\($0)", facts: facts(introduced: 60), hoursAgo: Double($0)) }
        let beyondTheCap = bill("BILLS-119hr17", status: .updated, hoursAgo: 100)
        let ceremonial = bill("BILLS-119hconres18", status: .passed, facts: facts(house: true, ceremonial: true), hoursAgo: 0.5)
        let bills = stamped + unstamped + [beyondTheCap, ceremonial]

        for profile in [reader, starter] {
            let oneWeek = derive(bills, profile: profile)
            XCTAssertEqual(oneWeek.liveBoardItems.count, 15)
            XCTAssertEqual(oneWeek.liveBoardItems.first?.bill.guid, "BILLS-119hr1", "PASSED HOUSE leads")
            XCTAssertEqual(oneWeek.listBadge(), 3, "PASSED HOUSE, UPDATED and NEW; H.R. 17's UPDATED is past the cap")
            XCTAssertEqual(homeBadge(bills, profile: profile), 3)

            let twoWeeks = derive(bills, profile: profile, historyWindow: .twoWeeks)
            XCTAssertEqual(twoWeeks.liveBoardItems.count, 18)
            XCTAssertEqual(twoWeeks.liveBoardItems.last?.bill.guid, "BILLS-119hconres18")
            XCTAssertEqual(twoWeeks.listBadge(), 4, "H.R. 17 inside the cap now; never the ceremonial resolution")
            XCTAssertEqual(homeBadge(bills, profile: profile, historyWindow: .twoWeeks), 4)
        }
        XCTAssertTrue(StatusStamp.Kind.passedChamber(.house).countsOnBillsBadge)
        XCTAssertTrue(StatusStamp.Kind.passedChamber(.senate).countsOnBillsBadge)
        XCTAssertTrue(StatusStamp.Kind.companionLead(number: "S. 456", status: .passed, passedChamber: .senate).countsOnBillsBadge)
    }

    /// The tab badge counts the cards the list shows, for the topic and the starter feeds, with groups, in either window.
    func testTheTabBadgeCountsTheListsCardsWithGroups() {
        let companions = CompanionGroupIndex(groups: [Self.group])
        let bills = [bill(Self.primary, facts: facts(introduced: 60), hoursAgo: 3), passed(Self.senate, hoursAgo: 40)]
            + (1...20).map { bill("BILLS-119hr\($0)", facts: facts(introduced: $0 % 2 == 0 ? 1 : 60), hoursAgo: Double($0)) }
        for profile in [reader, starter] {
            for window in [BillboardHistoryWindow.oneWeek, .twoWeeks] {
                let derived = derive(bills, profile: profile, companions: companions, historyWindow: window)
                XCTAssertEqual(derived.liveBoardItems.first?.bill.guid, Self.primary, "the group led by S. 456 PASSED SENATE leads")
                XCTAssertEqual(homeBadge(bills, profile: profile, companions: companions, historyWindow: window), derived.listBadge())
            }
            XCTAssertEqual(derive(bills, profile: profile, companions: companions).listBadge(), 8, "the group and 7 NEW of the 14 others")
            XCTAssertEqual(derive(bills, profile: profile, companions: companions, historyWindow: .twoWeeks).listBadge(), 11)
        }
    }

    // MARK: - (g) The words

    func testTheStampsWords() {
        XCTAssertEqual(StatusStamp.Kind.passedChamber(.house).word, "Passed House")
        XCTAssertEqual(StatusStamp.Kind.passedChamber(.house).spokenWord, "Passed the House")
        XCTAssertEqual(StatusStamp.Kind.passedChamber(.senate).word, "Passed Senate")
        XCTAssertEqual(StatusStamp.Kind.passedChamber(.senate).spokenWord, "Passed the Senate")
        let lead = StatusStamp.Kind.companionLead(number: "S. 456", status: .passed, passedChamber: .senate)
        XCTAssertEqual(lead.word, "S. 456 Passed Senate")
        XCTAssertEqual(lead.spokenWord, "Senate bill 456 passed the Senate")
        XCTAssertEqual(lead.color, BillboardColors.statusPassed)
        XCTAssertFalse(lead.isDoubleRuled)
        // A lead that passed both chambers, or is vetoed, reads as before.
        XCTAssertEqual(StatusStamp.Kind.companionLead(number: "S. 456", status: .passed).spokenWord, "Senate bill 456 passed")
        XCTAssertEqual(StatusStamp.Kind.companionLead(number: "S. 456", status: .finalized).spokenWord, "Senate bill 456 became law")

        // The stamp's order: VETOED and ENDED over the passage; the passage only on Passed.
        XCTAssertEqual(StatusStamp.Kind.docket(status: .passed, passedChamber: .house), .passedChamber(.house))
        XCTAssertEqual(StatusStamp.Kind.docket(status: .passed, vetoed: true, passedChamber: .house), .vetoed)
        XCTAssertEqual(StatusStamp.Kind.docket(status: .updated, passedChamber: .house), .updated)
        XCTAssertEqual(StatusStamp.Kind.docket(status: .new, endedCongress: 119, passedChamber: .house), .ended(congress: 119))
        XCTAssertEqual(
            StatusStamp.Kind.docket(status: .passed, companionLead: "S. 456", passedChamber: .senate),
            .companionLead(number: "S. 456", status: .passed, passedChamber: .senate)
        )

        XCTAssertEqual(DocketLine(number: "H.R. 77", status: .passed, passedChamber: .house).accessibilityText, "House bill 77. Passed the House.")
    }

    func testTheSlipAndTheBillPageReadThePassage() throws {
        let broadband = bill("BILLS-119hr77", status: .passed, facts: facts(house: true), storedAt: "2026-10-14T15:00:00Z")
        let content = BillSlipContent(bill: broadband, profile: reader, sponsor: Self.jordan, now: now)
        XCTAssertEqual(content.stamp, .passedChamber(.house))
        let sentence = content.accessibilityLabel(
            now: now,
            locale: Locale(identifier: "en_US"),
            timeZone: try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        )
        XCTAssertEqual(
            sentence,
            "Rural Broadband Access Act. House bill 77. Passed the House. Topic: Energy. \(Self.jordanSentence). Last updated October 14."
        )

        // A group's slip reads its lead's passage.
        let lead = CompanionStatusLead(guid: Self.senate, status: .passed, passedChamber: .senate, isPrimary: false, billNumber: "S. 456")
        let groupSlip = BillSlipContent(
            bill: bill(Self.primary), profile: reader, companion: BillCompanionDisplay(group: Self.group, statusLead: lead), now: now
        )
        XCTAssertEqual(groupSlip.stamp, .companionLead(number: "S. 456", status: .passed, passedChamber: .senate))

        // The bill page: its front matter and the In Congress member rows.
        func docket(_ content: BillFrontMatter.Content) -> String? {
            let host = AccessibilityTreeText.Host(BillFrontMatter(content))
            defer { host.close() }
            return host.label(ofIdentifier: BillFrontMatter.numberIdentifier)
        }
        XCTAssertEqual(docket(BillFrontMatter.Content(bill: broadband, now: now)), "House bill 77. Passed the House.")
        XCTAssertEqual(
            docket(BillFrontMatter.Content(bill: bill(Self.primary), companion: BillCompanionDisplay(group: Self.group, statusLead: lead), now: now)),
            "House bill 900 and Senate bill 456. Senate bill 456 passed the Senate."
        )
        let bare = BillFrontMatter.Content(numbers: [], status: .passed, passedChamber: .senate, title: "A bill with no number")
        XCTAssertEqual(bare.stamp, .passedChamber(.senate), "no number: the stamp alone")
        let memberRow = AccessibilityTreeText.text(of: BillCompanionMemberRow(
            memberGuid: Self.senate, bill: passed(Self.senate), isHydrated: false, isUnavailable: false, newWindow: .oneWeek, now: now
        ))
        XCTAssertTrue(memberRow.contains("Senate bill 456. Passed the Senate"), memberRow)
    }

    // MARK: - (h) The list line

    func testTheListLineSaysTheOrder() {
        XCTAssertEqual(BillBoardListLine(windowTitle: "1 week").printed, "Last 1 week · Passed a chamber, in the news, then newest")
        XCTAssertEqual(
            BillBoardListLine(windowTitle: "1 week").spoken,
            "Bills from the last 1 week. Bills that passed the House or Senate first, then bills in the news, then the newest. Ceremonial resolutions last."
        )
        XCTAssertEqual(BillBoardListLine(windowTitle: "2 weeks").printed, "Last 2 weeks · Passed a chamber, in the news, then newest")
        XCTAssertEqual(
            BillBoardListLine(windowTitle: "2 weeks").spoken,
            "Bills from the last 2 weeks. Bills that passed the House or Senate first, then bills in the news, then the newest. Ceremonial resolutions last."
        )
        XCTAssertEqual(
            AccessibilityTreeText.strings(of: BillBoardListLine(windowTitle: BillboardHistoryWindow.twoWeeks.title)),
            ["Bills from the last 2 weeks. Bills that passed the House or Senate first, then bills in the news, then the newest. Ceremonial resolutions last."]
        )
    }

    // MARK: - (i) The tour's first card

    /// The tour opens the list's first card (`TabsBar.openFirstBillsCard` derives it as here): a bill that passed one
    /// chamber, which opens with Yea, Nay and Abstain.
    func testTheToursFirstCardCanBeABillThatPassedOneChamber() throws {
        let bills = [bill("BILLS-119hr1", hoursAgo: 0.5, isPriority: true), passed("BILLS-119s2", hoursAgo: 30)]
        let first = try XCTUnwrap(derive(bills, profile: reader).liveBoardItems.first)
        XCTAssertEqual(first.bill.guid, "BILLS-119s2")
        XCTAssertEqual(BillDetail.Mode(opening: first.type), .full)
    }
}
