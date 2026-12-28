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

    /// A Passed bill that both chambers passed, waiting for the President.
    private func passedBoth(_ guid: String, hoursAgo: Double = 1) -> Bill {
        bill(guid, status: .passed, facts: facts(house: true, senate: true), hoursAgo: hoursAgo)
    }

    /// A manifest row for `guid`, updated `daysAgo` days ago.
    private func row(_ guid: String, status: String = "Passed", daysAgo: Double = 1, facts: BillsManifestItem.Facts = .empty) -> BillsManifestItem {
        let locator = BillsService.deriveLocator(from: guid)
        return BillsManifestItem(
            guid: guid,
            congress: locator?.congress,
            billType: locator?.billType,
            billID: locator?.billID,
            updatedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-daysAgo * 24 * 60 * 60)),
            subCategories: ["Energy"],
            lifeAreas: [],
            sponsors: [],
            cosponsors: [],
            title: "A bill",
            billStatus: status,
            facts: facts
        )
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

    /// A member that passed only its own chamber does not bring its group back when the other member went further: it
    /// became law, was vetoed, or passed both chambers. The group has no congressional vote left, so no card stamped
    /// BECAME LAW, VETOED or PASSED comes back, and the badge stays at 0. Either member may be the one that passed one
    /// chamber, and the other one's row is the later, which puts the group inside the window.
    func testAGroupWhoseOtherMemberWentFurtherStaysOff() throws {
        let companions = CompanionGroupIndex(groups: [Self.group])
        let wentFurther: [(label: String, bill: (String) -> Bill)] = [
            ("became law", { self.bill($0, status: .finalized, facts: self.facts(house: true, senate: true)) }),
            ("vetoed", { self.bill($0, status: .passed, facts: self.facts(house: true, senate: true), vetoed: true) }),
            ("passed both chambers", { self.passedBoth($0) })
        ]
        for further in wentFurther {
            for (oneChamber, other) in [(Self.primary, Self.senate), (Self.senate, Self.primary)] {
                let bills = [passed(oneChamber, hoursAgo: 30), further.bill(other)]
                XCTAssertTrue(bills[1].wentPastOneChamber, further.label)
                for profile in [reader, starter] {
                    XCTAssertEqual(guids(derive(bills, profile: profile, companions: companions)), [], "\(other) \(further.label)")
                    XCTAssertEqual(homeBadge(bills, profile: profile, companions: companions), 0, "\(other) \(further.label)")
                }
            }
        }

        // Each member passed only its own chamber: neither went further, so the group is open.
        let eachOwn = [passed(Self.primary, hoursAgo: 30), passed(Self.senate)]
        XCTAssertEqual(guids(derive(eachOwn, profile: reader, companions: companions)), [Self.primary])
        // A member that failed is not further: its companion that passed its own chamber still opens the group.
        let failed = [bill(Self.primary, status: .failed), passed(Self.senate, hoursAgo: 30)]
        XCTAssertEqual(guids(derive(failed, profile: reader, companions: companions)), [Self.senate])
        // A New or Updated member still opens the group, as before; the card reads its lead's PASSED.
        let updated = [bill(Self.primary, status: .updated), passedBoth(Self.senate, hoursAgo: 3)]
        let card = try XCTUnwrap(derive(updated, profile: reader, companions: companions).liveBoardItems.first)
        XCTAssertEqual(card.bill.guid, Self.primary)
        XCTAssertEqual(card.statusLead?.guid, Self.senate)
        XCTAssertNil(card.passedChamber)
    }

    /// A lead that passed only its own chamber ties at Passed with an identical bill that passed both chambers, and
    /// wins the tie when its row is stored later. It then reads plain PASSED, not PASSED HOUSE, since its identical
    /// bill waits for the President; the lead stays the one the server's Weekly Brief ranking picks.
    func testALeadThatPassedOneChamberReadsPassedWhenItsIdenticalBillPassedBoth() {
        let companions = CompanionGroupIndex(groups: [Self.group])
        func stamp(_ card: Bill, _ lead: CompanionStatusLead) -> StatusStamp.Kind? {
            StatusStamp.Kind.docket(DocketStampInputs(bill: card, lead: lead, newWindow: .oneWeek, now: now))
        }

        // The primary passed only the House, stored later than the Senate bill that passed both chambers.
        let primaryBills = [passed(Self.primary, hoursAgo: 1), passedBoth(Self.senate, hoursAgo: 30)]
        let primaryLeads = companions.statusLead(for: Self.group, memberBills: primaryBills, now: now)
        XCTAssertEqual(primaryLeads.guid, Self.primary, "the later row wins the tie")
        XCTAssertNil(primaryLeads.passedChamber)
        XCTAssertEqual(stamp(primaryBills[0], primaryLeads), .passed)

        // The Senate bill passed only the Senate, stored later than the primary that passed both chambers.
        let senateBills = [passedBoth(Self.primary, hoursAgo: 30), passed(Self.senate, hoursAgo: 1)]
        let senateLeads = companions.statusLead(for: Self.group, memberBills: senateBills, now: now)
        XCTAssertEqual(senateLeads.guid, Self.senate)
        XCTAssertNil(senateLeads.passedChamber)
        XCTAssertEqual(stamp(senateBills[0], senateLeads), .companionLead(number: "S. 456", status: .passed))

        // Each passed only its own chamber: the lead reads its passage, as before.
        let eachOwn = companions.statusLead(for: Self.group, memberBills: [passed(Self.primary, hoursAgo: 30), passed(Self.senate, hoursAgo: 1)], now: now)
        XCTAssertEqual(eachOwn.guid, Self.senate)
        XCTAssertEqual(eachOwn.passedChamber, .senate)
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

    // MARK: - (j) Their bills, the Weekly Brief and Updates

    /// The store answers the one chamber that passed a bill by guid from its manifest row, for a bill outside the
    /// window and for a text-version guid too; else from a loaded copy of the bill; nil when both chambers passed it,
    /// for a simple resolution, and when nothing says.
    func testTheStoreAnswersABillsPassageByGuid() async throws {
        let scope = "one-chamber-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let service = FakeBillsService()
        service.cachedManifest = []
        service.manifestResults = [.success([
            row("BILLS-119hr77", daysAgo: 200, facts: facts(house: true)),
            row(Self.senate, facts: facts(senate: true)),
            row("BILLS-119hr6", facts: facts(house: true, senate: true)),
            row("BILLS-119hres7", facts: facts(house: true)),
            row("BILLS-119hr9", facts: facts())
        ])]
        let store = BillsStore(bills: [], cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        await store.load(loadFullManifest: true, historyWindow: .oneWeek)
        XCTAssertNil(store.bill(forGUID: "BILLS-119hr77"), "precondition: the row is outside the window, so no bill is held")

        XCTAssertEqual(store.oneChamberPassage(forGUID: "BILLS-119hr77"), .house)
        XCTAssertEqual(store.oneChamberPassage(forGUID: " BILLS-119hr77eh "), .house, "a text version stands for its bill")
        XCTAssertEqual(store.oneChamberPassage(forGUID: Self.senate), .senate)
        XCTAssertNil(store.oneChamberPassage(forGUID: "BILLS-119hr6"), "both chambers passed it")
        XCTAssertNil(store.oneChamberPassage(forGUID: "BILLS-119hres7"), "a simple resolution")
        XCTAssertNil(store.oneChamberPassage(forGUID: "BILLS-119hr9"), "its row has no passage day")
        XCTAssertNil(store.oneChamberPassage(forGUID: "BILLS-119hr1"), "no row")
        XCTAssertNil(store.oneChamberPassage(forGUID: ""))
        await settleBillsCache(scope: scope)

        let held = BillsStore(bills: [passed(Self.senate)], service: FakeBillsService(), preferencesService: FakePreferencesService())
        XCTAssertEqual(held.oneChamberPassage(forGUID: Self.senate), .senate, "a loaded copy says it")
    }

    /// Their bills on a member's page, the Weekly Brief's bills and Updates rows stamp PASSED HOUSE as the slips do
    /// ("everywhere a status shows"), read "Passed the House". VETOED stands over it, and without a known passage the
    /// stamp reads PASSED as before.
    func testTheirBillsTheBriefAndUpdatesReadThePassage() {
        func recordBill(vetoed: Bool = false) -> MemberRecordBill {
            MemberRecordBill(
                guid: "BILLS-119hr12", congress: 119, typeCode: "hr", number: "H.R. 12", title: "Extends a school meals program", status: .passed, vetoed: vetoed
            )
        }
        XCTAssertEqual(
            CongressMemberRecordBillRow(bill: recordBill(), now: now, passedChamber: .house).accessibilityLabel,
            "House bill 12, Extends a school meals program. Passed the House."
        )
        XCTAssertEqual(CongressMemberRecordBillRow(bill: recordBill(), now: now).accessibilityLabel, "House bill 12, Extends a school meals program. Passed.")
        XCTAssertEqual(
            CongressMemberRecordBillRow(bill: recordBill(vetoed: true), now: now, passedChamber: .house).accessibilityLabel,
            "House bill 12, Extends a school meals program. Vetoed."
        )

        let item = WeeklyDigestItem(
            id: "bill|77",
            kind: .bill,
            title: "Rural Broadband Access Act",
            eyebrow: "Passed Nov 18",
            summary: "Passed the House.",
            detail: nil,
            reason: nil,
            accent: .attention,
            billState: .passed,
            billGuid: "BILLS-119hr77",
            primaryMemberBioguideID: nil
        )
        let briefItem = WeeklyBriefItemView(item: item, now: now, passedChamber: .house).accessibilityText
        XCTAssertTrue(briefItem.contains("House bill 77. Passed the House. "), briefItem)
        XCTAssertTrue(WeeklyBriefItemView(item: item, now: now).accessibilityText.contains("House bill 77. Passed. "))

        // The brief's page asks the passage by the item's guid.
        let digest = WeeklyDigest(
            id: "2026-11-15",
            title: "Your week in Congress",
            summary: "One bill.",
            weekStart: now.addingTimeInterval(-6 * 24 * 60 * 60),
            weekEnd: now,
            publishedAt: now,
            source: .remote,
            isRead: false,
            stats: [],
            sections: [WeeklyDigestSection(kind: .needsAttention, title: "Needs Your Attention", subtitle: nil, items: [item])]
        )
        let page = AccessibilityTreeText.text(
            of: NavigationStack { WeeklyBriefDocument(digest: digest, oneChamberPassage: { $0 == "BILLS-119hr77" ? .house : nil }) },
            size: CGSize(width: 390, height: 3000)
        )
        XCTAssertTrue(page.contains("House bill 77. Passed the House. "), page)

        let updatesRow = RecentActionsStoreTests.row("r1", actionText: "Received in the Senate")
        let stamped = UpdatesBillRow(item: updatesRow, passedChamber: .house, now: now)
        XCTAssertEqual(stamped.docketLine.accessibilityText, "House bill 77. Passed the House.")
        XCTAssertTrue(stamped.accessibilityText.hasPrefix("Rural Broadband Access Act. House bill 77. Passed the House. Received in the Senate"))
        XCTAssertEqual(UpdatesBillRow(item: updatesRow, now: now).docketLine.accessibilityText, "House bill 77. Passed.")
        let vetoedRow = RecentActionsStoreTests.row("r2", vetoed: true, actionText: "Vetoed by President")
        XCTAssertEqual(UpdatesBillRow(item: vetoedRow, passedChamber: .house, now: now).docketLine.accessibilityText, "House bill 77. Vetoed.")
    }

    // MARK: - (k) Rows that carry their own passage days

    /// `GET /recent-actions` rows and a member's sponsored bills decode the two passage days, and a row without them
    /// (an older server) decodes as before. The kept Updates list keeps them.
    func testUpdatesAndTheirBillsRowsCarryThePassageDays() throws {
        func action(_ extra: String) throws -> RecentAction {
            let json = #"{"id":"r1","billGuid":"BILLS-119hr77","congress":"119","billType":"hr","billNumber":"77","# +
                #""officialNumber":"H.R. 77","title":"Rural Broadband Access Act","billStatus":"Passed","# + extra +
                #""action":{"date":"2026-11-19","text":"Passed the House","billGuid":"BILLS-119hr77","officialNumber":"H.R. 77"},"watched":true}"#
            let dto = try JSONDecoder().decode(UserAPIContractsV1.RecentActionItem.self, from: Data(json.utf8))
            return try XCTUnwrap(RecentAction(dto: dto))
        }
        let dated = try action(#""passedHouseOn":"2026-11-19","passedSenateOn":"2026-11-30","#)
        XCTAssertEqual(dated.passedHouseOn, "2026-11-19")
        XCTAssertEqual(dated.passedSenateOn, "2026-11-30")
        XCTAssertEqual(try JSONDecoder().decode(RecentAction.self, from: JSONEncoder().encode(dated)), dated)
        let old = try action("")
        XCTAssertNil(old.passedHouseOn)
        XCTAssertNil(old.passedSenateOn)

        let json = #"{"billGuid":"BILLS-119s456","congress":"119","billType":"s","billNumber":"456","passedSenateOn":"2026-11-19"}"#
        let bill = MemberRecordBill(dto: try JSONDecoder().decode(UserAPIContractsV1.CongressMemberRecordBill.self, from: Data(json.utf8)))
        XCTAssertNil(bill.passedHouseOn)
        XCTAssertEqual(bill.passedSenateOn, "2026-11-19")
    }

    /// The row's days come first, so the stamp is right before the bill list loads; with neither day the store answers
    /// as before. Both chambers by either source reads plain PASSED, and loading the list never takes that back.
    func testARowsPassageDaysComeBeforeTheStoresLookup() async throws {
        let scope = "one-chamber-row-days-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let service = FakeBillsService()
        service.cachedManifest = []
        service.manifestResults = [.success([
            row("BILLS-119hr77", facts: facts(house: true)),
            row("BILLS-119hr6", facts: facts(house: true, senate: true)),
            row("BILLS-119hr8", facts: facts(senate: true)),
            row("BILLS-119hr9", facts: facts())
        ])]
        let store = BillsStore(bills: [], cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        func passage(_ number: Int, house: Bool = false, senate: Bool = false) -> PassedChamber? {
            store.oneChamberPassage(
                forGUID: "BILLS-119hr\(number)",
                typeCode: "hr",
                passedHouseOn: house ? "2026-11-18" : nil,
                passedSenateOn: senate ? "2026-11-19" : nil
            )
        }

        XCTAssertEqual(passage(77, house: true), .house, "before the list loads")
        XCTAssertNil(passage(6, house: true, senate: true), "both days on the row")
        XCTAssertNil(passage(77), "no days and no list yet")

        await store.load(loadFullManifest: true, historyWindow: .oneWeek)
        XCTAssertEqual(passage(77, house: true), .house, "the list agrees")
        XCTAssertEqual(passage(77), .house, "no days: the lookup")
        XCTAssertNil(passage(6, house: true), "the list says both passed it")
        XCTAssertNil(passage(8, house: true), "the row and the list each have one chamber")
        XCTAssertNil(passage(77, house: true, senate: true), "the row says both, an older list does not")
        XCTAssertEqual(passage(9, house: true), .house, "the list's row has no day")
        XCTAssertEqual(passage(1, house: true), .house, "no list row")
        XCTAssertNil(passage(6), "no days: the lookup says both")
        await settleBillsCache(scope: scope)

        // No list at all, only a loaded copy of the bill.
        func passageOfSenateBill(heldAs held: Bill) -> PassedChamber? {
            BillsStore(bills: [held], service: FakeBillsService(), preferencesService: FakePreferencesService())
                .oneChamberPassage(forGUID: Self.senate, typeCode: "s", passedHouseOn: nil, passedSenateOn: "2026-11-20")
        }
        XCTAssertNil(passageOfSenateBill(heldAs: passedBoth(Self.senate)), "the loaded copy says both passed it")
        XCTAssertNil(
            passageOfSenateBill(heldAs: bill(Self.senate, status: .passed, facts: facts(house: true))),
            "the row and the loaded copy each have one chamber"
        )
        XCTAssertEqual(passageOfSenateBill(heldAs: passed(Self.senate)), .senate, "the loaded copy agrees")
        XCTAssertEqual(passageOfSenateBill(heldAs: bill(Self.senate, status: .passed)), .senate, "the loaded copy has no day")
    }
}
