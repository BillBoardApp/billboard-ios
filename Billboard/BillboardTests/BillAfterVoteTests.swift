import XCTest
@testable import Billboard

/// What happens next (UX-41 concept 1, `AfterVoteSummary`): the latest action, the person's members on this bill's roll
/// calls under their own vote, the chamber lines and the promise. It reads each chamber as How Congress voted shows it,
/// never says a chamber has no recorded vote unless it knows (a companion's roll call, a member not loaded, an action
/// that mentions a roll call, a passage known only from the President, a full page of actions), never prints "Not
/// voting" for a member missing from a roll call, picks the same members as How Congress voted, and is the same after
/// Yea, Nay and Abstain but for the "You" row.
@MainActor
final class BillAfterVoteTests: XCTestCase {
    /// December 15, 2026: the 119th Congress is in office.
    private nonisolated static let before120th = Date(timeIntervalSince1970: 1_797_354_000)
    /// January 10, 2027: the 120th Congress is in office, and 119th bills stay open.
    private nonisolated static let after120th = Date(timeIntervalSince1970: 1_799_600_400)
    private static let locale = Locale(identifier: "en_US")
    private static let newYork = TimeZone(identifier: "America/New_York")!

    // MARK: - Fixtures

    private static func member(_ id: String, _ name: String, _ party: String, _ state: String, _ district: String?, _ position: String) -> Bill.OfficialVoteMember {
        Bill.OfficialVoteMember(bioguideId: id, displayName: name, party: party, state: state, district: district, votePosition: position)
    }

    private static func rollCall(
        _ members: [Bill.OfficialVoteMember],
        date: String = "2026-10-13"
    ) -> Bill.OfficialChamberVote {
        let yea = members.filter { CongressMemberVoteRow.position($0.votePosition).choice == .yea }.count
        return Bill.OfficialChamberVote(
            yea: yea, nay: members.count - yea, present: 0, notVoting: 0, totalCounted: members.count,
            actionCode: nil, actionDate: date, resultText: "Passed", memberDataAvailable: true,
            members: members
        )
    }

    private static func action(_ date: String, _ text: String, code: String? = nil, type: String = "Floor") -> Bill.BillAction {
        Bill.BillAction(actionCode: code, actionDate: date, text: text, type: type, sourceSystem: nil, committees: nil)
    }

    private static let introduced = [
        action("2026-10-09", "Referred to the House Committee on Energy and Commerce.", type: "IntroReferral"),
        action("2026-10-09", "Introduced in House.", type: "IntroReferral")
    ]

    private static func bill(
        _ guid: String = "BILLS-119hr1234",
        house: [Bill.OfficialVoteMember]? = nil,
        senate: [Bill.OfficialVoteMember]? = nil,
        senateDate: String = "2026-10-13",
        actions: [Bill.BillAction]? = nil
    ) -> Bill {
        let votes = house == nil && senate == nil ? nil : Bill.OfficialVotesBreakdown(
            house: house.map { rollCall($0) },
            senate: senate.map { rollCall($0, date: senateDate) },
            lastSyncedAt: nil,
            source: nil,
            completeness: nil
        )
        return Bill(
            id: UUID.deterministic(from: guid),
            title: "Clean Energy Reporting Act",
            category: "Energy",
            soWhat: "",
            link: "https://www.govinfo.gov/app/details/\(guid)ih",
            actions: actions ?? introduced,
            billStatus: .new,
            guid: guid,
            userVoted: false,
            officialVotes: votes,
            isProcessedDetailHydrated: true
        )
    }

    private static func manifestMember(_ id: String, _ name: String, chamber: String, state: String, district: Int? = nil, party: String) throws -> CongressMemberManifestItem {
        let district = district.map { #","district":\#($0)"# } ?? ""
        let json = #"{"bioguideId":"\#(id)","name":"\#(name)","chamber":"\#(chamber)","state":"\#(state)","party":"\#(party)"\#(district)}"#
        return try JSONDecoder().decode(CongressMemberManifestItem.self, from: Data(json.utf8))
    }

    /// The 119th Congress's roster, in roster order: Texas's senators Riley Hart and Avery Stone, TX-7's Jordan Ellis,
    /// TX-8's Morgan Fry; Alaska's, DC's delegate and Puerto Rico's member; an Ohio senator.
    private static func roster119() throws -> [CongressMemberManifestItem] {
        [
            try manifestMember("A000001", "Quinn Alder", chamber: "Senate", state: "AK", party: "R"),
            try manifestMember("A000002", "Drew Birch", chamber: "Senate", state: "AK", party: "R"),
            try manifestMember("A000003", "Sky Cedar", chamber: "House of Representatives", state: "AK", district: 0, party: "R"),
            try manifestMember("E000001", "Jordan Ellis", chamber: "House of Representatives", state: "TX", district: 7, party: "R"),
            try manifestMember("E000002", "Morgan Fry", chamber: "House of Representatives", state: "TX", district: 8, party: "D"),
            try manifestMember("T000011", "Riley Hart", chamber: "Senate", state: "TX", party: "R"),
            try manifestMember("M000020", "Casey Moore", chamber: "Senate", state: "OH", party: "D"),
            try manifestMember("N000001", "Lee Norton", chamber: "House of Representatives", state: "DC", party: "D"),
            try manifestMember("P000001", "Rae Palm", chamber: "House of Representatives", state: "PR", district: 98, party: "R"),
            try manifestMember("T000010", "Avery Stone", chamber: "Senate", state: "TX", party: "R")
        ]
    }

    /// The 120th Congress's roster: Jordan Ellis won Riley Hart's Senate seat, and after redistricting Morgan Fry sits
    /// for TX-7.
    private static func roster120() throws -> [CongressMemberManifestItem] {
        [
            try manifestMember("E000001", "Jordan Ellis", chamber: "Senate", state: "TX", party: "R"),
            try manifestMember("E000002", "Morgan Fry", chamber: "House of Representatives", state: "TX", district: 7, party: "D"),
            try manifestMember("T000010", "Avery Stone", chamber: "Senate", state: "TX", party: "R")
        ]
    }

    /// Named as the House's roll calls name them, last name first.
    private static let houseRows = [
        member("E000001", "Ellis, Jordan", "R", "TX", "7", "Yea"),
        member("E000002", "Fry, Morgan", "D", "TX", "8", "Nay"),
        member("A000003", "Cedar, Sky", "R", "AK", "0", "Nay"),
        member("N000001", "Norton, Lee", "D", "DC", nil, "Present"),
        member("P000001", "Palm, Rae", "R", "PR", "98", "Yea")
    ]

    /// Named as the Senate's roll calls name them: the last name, the party and the state.
    private static let senateRows = [
        member("T000010", "Stone (R-TX)", "R", "TX", nil, "Yea"),
        member("T000011", "Hart (R-TX)", "R", "TX", nil, "No"),
        member("A000001", "Alder (R-AK)", "R", "AK", nil, "Yea"),
        member("A000002", "Birch (R-AK)", "R", "AK", nil, "Not Voting"),
        member("M000020", "Moore (D-OH)", "D", "OH", nil, "Yea")
    ]

    private func summary(
        _ bill: Bill,
        vote: VoteChoice = .yea,
        state: String = "TX",
        district: String = "7",
        manifest: [CongressMemberManifestItem]? = nil,
        representatives: AfterVoteSummary.Representatives? = nil,
        companions: [BillOfficialVotesSection.Companion] = [],
        block: BillWatchNotificationBlock? = nil,
        isWatching: Bool = false,
        isVoteSaved: Bool = true,
        now: Date = BillAfterVoteTests.before120th
    ) throws -> AfterVoteSummary {
        let known = AfterVoteSummary.Representatives.known(state: state, district: district, manifest: try manifest ?? Self.roster119())
        return AfterVoteSummary(
            bill: bill,
            vote: vote,
            representatives: representatives ?? known,
            companions: companions,
            block: block,
            isWatching: isWatching,
            isVoteSaved: isVoteSaved,
            now: now,
            locale: Self.locale,
            timeZone: Self.newYork
        )
    }

    /// The names the rows print.
    private func names(_ summary: AfterVoteSummary) -> [String] {
        summary.representatives?.members.map(\.name) ?? []
    }

    // MARK: - The words

    func testTheWords() {
        XCTAssertEqual(AfterVoteCopy.title, "What happens next")
        XCTAssertEqual(AfterVoteCopy.latestActionLabel, "Latest action")
        XCTAssertEqual(AfterVoteCopy.representativesTitle, "Your representatives")
        XCTAssertEqual(AfterVoteCopy.you, "You")
        XCTAssertEqual(VoteChoice.allCases.map(AfterVoteCopy.youAccessibilityLabel), ["You, Yea.", "You, Nay.", "You, Abstain."])
        XCTAssertEqual(AfterVoteCopy.noRecordedVote(in: .house), "The House hasn't held a recorded vote on this bill.")
        XCTAssertEqual(AfterVoteCopy.noRecordedVote(in: .senate), "The Senate hasn't held a recorded vote on this bill.")
        XCTAssertEqual(AfterVoteCopy.noRecordedVoteYet, "Congress hasn't held a recorded vote on this bill yet.")
        XCTAssertEqual(
            AfterVoteCopy.passedWithoutRecordedVote(in: .house),
            "The House passed it without a recorded vote, so there are no member votes."
        )
        XCTAssertEqual(
            AfterVoteCopy.passedWithoutRecordedVote(in: .senate),
            "The Senate passed it without a recorded vote, so there are no member votes."
        )
        XCTAssertEqual(AfterVoteCopy.addAddress, "Add your address in Profile to see how your representatives voted.")
        XCTAssertEqual(AfterVoteCopy.voterPromise, "You'll get notified when Congress acts on it.")
    }

    /// The lines How Congress voted shares with this block (a project decision of 2026-12-21): how a chamber passed or
    /// voted down a measure without a recorded vote, "agreed to" for a simple or concurrent resolution, a companion's
    /// number in place of "it", and the lines for a vote that is not in yet, not known, or not held.
    func testTheChamberWords() {
        XCTAssertEqual(
            AfterVoteCopy.passedWithoutRecordedVote(in: .senate, method: .unanimousConsent),
            "The Senate passed it by unanimous consent, so there are no member votes."
        )
        XCTAssertEqual(
            AfterVoteCopy.passedWithoutRecordedVote(in: .house, method: .voiceVote),
            "The House passed it by voice vote, so there are no member votes."
        )
        XCTAssertEqual(
            AfterVoteCopy.passedWithoutRecordedVote(in: .house, measure: .resolution, method: .unanimousConsent),
            "The House agreed to it by unanimous consent, so there are no member votes."
        )
        XCTAssertEqual(
            AfterVoteCopy.passedWithoutRecordedVote(in: .senate, measure: .resolution, method: .voiceVote),
            "The Senate agreed to it by voice vote, so there are no member votes."
        )
        XCTAssertEqual(
            AfterVoteCopy.passedWithoutRecordedVote(in: .senate, measure: .resolution),
            "The Senate agreed to it without a recorded vote, so there are no member votes."
        )
        XCTAssertEqual(
            AfterVoteCopy.passedWithoutRecordedVote(in: .senate, method: .unanimousConsent, companion: "S. 1874"),
            "The Senate passed S. 1874 by unanimous consent, so there are no member votes."
        )
        XCTAssertEqual(
            AfterVoteCopy.failedWithoutRecordedVote(in: .house, method: .voiceVote),
            "The House voted it down by voice vote, so there are no member votes."
        )
        XCTAssertEqual(
            AfterVoteCopy.failedWithoutRecordedVote(in: .senate),
            "The Senate voted it down without a recorded vote, so there are no member votes."
        )
        XCTAssertEqual(
            AfterVoteCopy.failedWithoutRecordedVote(in: .senate, method: .unanimousConsent),
            "The Senate voted it down without a recorded vote, so there are no member votes.",
            "a measure is never voted down by unanimous consent"
        )
        XCTAssertEqual(
            AfterVoteCopy.failedWithoutRecordedVote(in: .house, method: .voiceVote, companion: "H.R. 900"),
            "The House voted down H.R. 900 by voice vote, so there are no member votes.",
            "a companion's number after the verb"
        )
        XCTAssertEqual(AfterVoteCopy.recordedVotePending(in: .senate), "The Senate held a recorded vote on it. The member votes aren't in yet.")
        XCTAssertEqual(
            AfterVoteCopy.recordedVotePending(in: .senate, companion: "S. 1874"),
            "The Senate held a recorded vote on S. 1874. The member votes aren't in yet."
        )
        XCTAssertEqual(AfterVoteCopy.voteNotKnown(in: .house), "The House's vote on this bill isn't in yet.")
        XCTAssertEqual(AfterVoteCopy.voteNotKnown(in: .senate, companion: "S. 1874"), "The Senate's vote on S. 1874 isn't in yet.")
        XCTAssertEqual(AfterVoteCopy.notVotedYet(in: .house), "The House hasn't voted on it yet.")
        XCTAssertEqual(AfterVoteCopy.didNotVote(in: .senate, congress: 119), "The Senate didn't vote on it in the 119th Congress.")
        XCTAssertEqual(AfterVoteCopy.didNotVote(in: .house, congress: 121), "The House didn't vote on it in the 121st Congress.")
        XCTAssertEqual(AfterVoteCopy.didNotVote(in: .house, congress: nil), "The House didn't vote on it before the Congress ended.")
        XCTAssertEqual(AfterVoteCopy.companionVote("S. 1874"), "Vote on S. 1874")

        // "passed" for a bill and a joint resolution, "agreed to" for a simple or concurrent resolution.
        let kinds = ["hr", "s", "hjres", "sjres", "hres", "sres", "hconres", "sconres", nil].map { AfterVoteCopy.Measure(typeCode: $0) }
        XCTAssertEqual(kinds, [.bill, .bill, .bill, .bill, .resolution, .resolution, .resolution, .resolution, .bill])

        // The page test checks by substring that none of these words is on the page.
        let lines = [CongressChamber.house, .senate].flatMap { chamber in
            [
                AfterVoteCopy.notVotedYet(in: chamber), AfterVoteCopy.didNotVote(in: chamber, congress: 119),
                AfterVoteCopy.voteNotKnown(in: chamber), AfterVoteCopy.recordedVotePending(in: chamber),
                AfterVoteCopy.failedWithoutRecordedVote(in: chamber, method: .voiceVote),
                AfterVoteCopy.failedWithoutRecordedVote(in: chamber, companion: "S. 1874"),
                AfterVoteCopy.passedWithoutRecordedVote(in: chamber, method: .unanimousConsent, companion: "S. 1874")
            ]
        }
        for line in lines {
            for gone in ["Not voted yet", "Vote saved", "Watch for changes", "Compare with Congress"] {
                XCTAssertFalse(line.contains(gone), "\(gone) in \(line)")
            }
        }
    }

    // MARK: - Latest action

    func testTheLatestActionIsCongresssOwnWordsWithTheShortDate() throws {
        let bill = Self.bill(actions: [Self.action("2026-10-27", "Subcommittee hearings held.", type: "Committee")] + Self.introduced)
        let latest = try XCTUnwrap(try summary(bill).latestAction)
        XCTAssertEqual(latest.text, "Subcommittee hearings held.")
        XCTAssertEqual(latest.date, "Oct 27")
        XCTAssertEqual(latest.accessibilityLabel, "Latest action: Subcommittee hearings held. October 27.")

        let lastYear = Self.bill(actions: [Self.action("2025-12-30", "Introduced in House.", type: "IntroReferral")])
        XCTAssertEqual(try summary(lastYear).latestAction?.date, "Dec 30, 2025", "another year carries its year")

        XCTAssertNil(try summary(Self.bill(actions: [])).latestAction, "no action, no row")
    }

    // MARK: - Chamber lines

    func testNoRollCallSaysCongressHasntHeldOne() throws {
        let result = try summary(Self.bill())
        XCTAssertEqual(result.chamberLines, ["Congress hasn't held a recorded vote on this bill yet."])
        XCTAssertEqual(result.representatives?.you, .yea)
        XCTAssertEqual(names(result), [], "no roll call, no member rows")
    }

    func testAHouseRollCallOnly() throws {
        let result = try summary(Self.bill(house: Self.houseRows))
        XCTAssertEqual(result.chamberLines, ["The Senate hasn't held a recorded vote on this bill."])
        XCTAssertEqual(names(result), ["Jordan Ellis"], "the senators have no roll call to be on")
    }

    func testBothChambersListTheSenatorsInRosterOrderThenTheHouseMember() throws {
        let result = try summary(Self.bill(house: Self.houseRows, senate: Self.senateRows))
        XCTAssertEqual(result.chamberLines, [])
        XCTAssertEqual(names(result), ["Riley Hart", "Avery Stone", "Jordan Ellis"])
        XCTAssertEqual(result.representatives?.members.map(\.position.word), ["Nay", "Yea", "Yea"], "No is Nay")
        XCTAssertEqual(result.representatives?.members.map(\.chamber), [.senate, .senate, .house])
    }

    /// A passage with no roll call says so per chamber, and how, as How Congress voted says it: by voice vote, by
    /// unanimous consent (the House's "without objection" too), or, when the passage action does not say, without a
    /// recorded vote. A passage whose words mention a roll call that the bill does not carry yet gets no line, never
    /// "without a recorded vote".
    func testAVoiceVotePassageSaysThereAreNoMemberVotes() throws {
        let voice = Self.action(
            "2026-10-20",
            "Passed/agreed to in House: On motion to suspend the rules and pass the bill Agreed to by voice vote.",
            code: EndedCongress.housePassageCode
        )
        let byVoice = try summary(Self.bill(actions: [voice] + Self.introduced))
        XCTAssertEqual(byVoice.chamberLines, [
            "The House passed it by voice vote, so there are no member votes.",
            "The Senate hasn't held a recorded vote on this bill."
        ])
        XCTAssertEqual(names(byVoice), [])

        let consent = Self.action("2026-10-22", "Passed Senate without amendment by Unanimous Consent.", code: EndedCongress.senatePassageCode)
        let senateByConsent = try summary(Self.bill(house: Self.houseRows, actions: [consent] + Self.introduced))
        XCTAssertEqual(senateByConsent.chamberLines, ["The Senate passed it by unanimous consent, so there are no member votes."])
        XCTAssertEqual(names(senateByConsent), ["Jordan Ellis"])

        let withoutObjection = Self.action("2026-12-16", "Passed House: On passage Passed without objection.", code: EndedCongress.housePassageCode)
        XCTAssertEqual(try summary(Self.bill(senate: Self.senateRows, actions: [withoutObjection] + Self.introduced)).chamberLines, [
            "The House passed it by unanimous consent, so there are no member votes."
        ])
        let unstated = Self.action("2026-10-22", "Passed/agreed to in Senate: Passed Senate without amendment.", code: EndedCongress.senatePassageCode)
        XCTAssertEqual(try summary(Self.bill(house: Self.houseRows, actions: [unstated] + Self.introduced)).chamberLines, [
            "The Senate passed it without a recorded vote, so there are no member votes."
        ])

        let notCaughtUp = Self.action(
            "2026-10-20",
            "Passed/agreed to in House: On passage Passed by the Yeas and Nays: 231 - 196 (Roll no. 123).",
            code: EndedCongress.housePassageCode
        )
        XCTAssertEqual(
            try summary(Self.bill(actions: [notCaughtUp] + Self.introduced)).chamberLines,
            ["The Senate hasn't held a recorded vote on this bill."],
            "the House's roll call is not on the bill yet: no House line"
        )
        let senateRecord = Self.action("2026-10-22", "Passed Senate with an amendment by Yea-Nay Vote. 52 - 47. Record Vote Number: 45.")
        XCTAssertEqual(try summary(Self.bill(house: Self.houseRows, actions: [senateRecord] + Self.introduced)).chamberLines, [])
    }

    /// A House floor action often does not name the House, and the app gets no action's source system: "(Roll no. …)"
    /// is the House's roll call and "Record Vote Number" the Senate's, whatever chamber the words name. Until the roll
    /// call is on the bill, that chamber gets no line.
    func testARollCallInAnActionThatNamesNoChamberGetsNoLine() throws {
        let failedSuspension = Self.action(
            "2026-10-20",
            "On motion to suspend the rules and pass the bill Failed by the Yeas and Nays: (2/3 required): 250 - 170 (Roll no. 150).",
            code: "H37300"
        )
        XCTAssertEqual(
            try summary(Self.bill(actions: [failedSuspension] + Self.introduced)).chamberLines,
            ["The Senate hasn't held a recorded vote on this bill."],
            "the House's roll call is not on the bill yet: no House line"
        )
        let agreeingToTheSenateAmendment = Self.action(
            "2026-10-24",
            "On motion that the House agree to the Senate amendment Agreed to by the Yeas and Nays: 300 - 100 (Roll no. 200)."
        )
        XCTAssertEqual(
            try summary(Self.bill(senate: Self.senateRows, actions: [agreeingToTheSenateAmendment] + Self.introduced)).chamberLines,
            [],
            "a House roll call that names the Senate"
        )
        let cloture = Self.action("2026-10-22", "Cloture motion on the motion to proceed invoked by Yea-Nay Vote. 60 - 38. Record Vote Number: 99.")
        XCTAssertEqual(
            try summary(Self.bill(house: Self.houseRows, actions: [cloture] + Self.introduced)).chamberLines,
            [],
            "the Senate's record vote is not on the bill yet: no Senate line"
        )

        XCTAssertEqual(AfterVoteSummary.recordedVoteChambers(of: failedSuspension), [.house])
        XCTAssertEqual(AfterVoteSummary.recordedVoteChambers(of: agreeingToTheSenateAmendment), [.house])
        XCTAssertEqual(AfterVoteSummary.recordedVoteChambers(of: cloture), [.senate])
        XCTAssertEqual(AfterVoteSummary.recordedVoteChambers(of: Self.action("2026-10-25", "Motion to reconsider laid on the table Agreed to without objection.")), [])
    }

    /// Other words for a recorded vote (the yeas and nays, a recorded vote) count for the chamber whose action it is,
    /// never for a chamber it only names: H.R. 5334's House floor action on "the Senate amendments" is the House's (a
    /// House code), a Senate action (no code) the Senate's, a Library of Congress passage or failure its chamber's, and
    /// any other Library of Congress action each chamber it names. A committee's own vote is no chamber's.
    func testAnotherWordForARecordedVoteCountsForTheChamberWhoseActionItIs() {
        XCTAssertEqual(AfterVoteSummary.recordedVoteChambers(of: Self.postponedOnTheSenateAmendments), [.house])
        XCTAssertEqual(
            AfterVoteSummary.recordedVoteChambers(of: Self.action("2026-10-25", "House and Senate conferees agreed by recorded vote.")),
            [.senate],
            "a Senate action, whatever chambers it names"
        )
        XCTAssertEqual(
            AfterVoteSummary.recordedVoteChambers(of: Self.action("2026-10-25", "House and Senate conferees agreed by recorded vote.", code: "20800")),
            [.house, .senate],
            "a Library of Congress action that names both"
        )
        XCTAssertEqual(
            AfterVoteSummary.recordedVoteChambers(of: Self.action("2026-12-16", "Failed of passage/not agreed to in House: On agreeing to the resolution Failed by recorded vote.", code: EndedCongress.houseFailureCode)),
            [.house]
        )
        XCTAssertEqual(
            AfterVoteSummary.recordedVoteChambers(of: Self.action("2026-03-25", "Ordered to be Reported in the Nature of a Substitute by the Yeas and Nays: 43 - 0.", code: "H19000", type: "Committee")),
            [],
            "H.R. 5334's committee vote"
        )
    }

    /// H.R. 5334's House floor action of 2026-09-16, word for word (dated here as H.R. 2306's day on the Senate
    /// amendment): the House put the Senate amendments to a voice vote, and a member demanded the yeas and nays.
    private static let postponedOnTheSenateAmendments = action(
        "2026-12-16",
        "POSTPONED PROCEEDINGS - At the conclusion of debate on H.R. 5334, the Chair put the question on agreeing to the Senate amendments and by voice vote, announced the ayes had prevailed. Mr. Meeks demanded the yeas and nays and the Chair postponed further proceedings until a time to be announced.",
        code: "H8D000"
    )

    /// A chamber's passage reads how it passed from its passage action, whatever another action says of a recorded
    /// vote: H.R. 2306's actions (the Senate passed it with an amendment by unanimous consent, the House passed it and
    /// then took up the Senate amendment by voice vote) with H.R. 5334's demand for the yeas and nays on the Senate
    /// amendments added. The Senate is still "by unanimous consent", never a recorded vote not in yet.
    func testARecordedVoteOnTheSenateAmendmentDoesNotHideHowTheSenatePassedIt() throws {
        let hr2306 = [
            Self.postponedOnTheSenateAmendments,
            Self.action("2026-12-16", "On motion that the House suspend the rules and agree to the Senate amendment Agreed to by voice vote. (text: CR H7302-7303)", code: "H41610", type: "ResolvingDifferences"),
            Self.action("2026-12-10", "Message on Senate action sent to the House."),
            Self.action("2026-12-10", "Passed Senate with an amendment by Unanimous Consent. (consideration: CR S6117; text: CR S6117)"),
            Self.action("2026-12-10", "Passed/agreed to in Senate: Passed Senate with an amendment by Unanimous Consent.", code: EndedCongress.senatePassageCode),
            Self.action("2025-12-10", "Received in the Senate.", type: "IntroReferral"),
            Self.action("2025-12-09", "Motion to reconsider laid on the table Agreed to without objection.", code: "H38310"),
            Self.action("2025-12-09", "On motion to suspend the rules and pass the bill, as amended Agreed to by voice vote. (text: CR H5083-5084)", code: "H37300"),
            Self.action("2025-12-09", "Passed/agreed to in House: On motion to suspend the rules and pass the bill, as amended Agreed to by voice vote. (text: CR H5083-5084)", code: EndedCongress.housePassageCode),
            Self.action("2025-09-17", "Ordered to be Reported (Amended) by Unanimous Consent.", code: "H19000", type: "Committee"),
            Self.action("2025-03-24", "Introduced in House", code: "1000", type: "IntroReferral")
        ]
        let bill = Self.bill("BILLS-119hr2306", actions: hr2306)
        XCTAssertEqual(AfterVoteSummary.evidence(of: .senate, on: bill), .passedWithoutRecordedVote(.unanimousConsent))
        XCTAssertEqual(AfterVoteSummary.evidence(of: .house, on: bill), .passedWithoutRecordedVote(.voiceVote))
        XCTAssertEqual(try summary(bill).chamberLines, [
            "The House passed it by voice vote, so there are no member votes.",
            "The Senate passed it by unanimous consent, so there are no member votes."
        ])
    }

    /// A bill that reached the President, or was vetoed, passed both chambers (`EndedCongress.actionsShowPassage`), but
    /// only a chamber's passage action says how: without it the chamber gets no line, never "without a recorded vote".
    /// H.R. 2280 stores only its introduction, its referrals and "Presented to President.".
    func testABillThatReachedThePresidentWithoutItsPassageActionsGetsNoLine() throws {
        let presented = Self.action("2026-12-18", "Presented to President.", code: "28000", type: "President")
        XCTAssertEqual(try summary(Self.bill(house: Self.houseRows, actions: [presented] + Self.introduced)).chamberLines, [])
        XCTAssertEqual(try summary(Self.bill(actions: [presented] + Self.introduced)).chamberLines, [])
        let vetoed = Self.action("2026-12-18", "Vetoed by President.", type: "Veto")
        XCTAssertEqual(try summary(Self.bill(house: Self.houseRows, actions: [vetoed] + Self.introduced)).chamberLines, [])

        let senateByVoice = Self.action("2026-12-11", "Passed/agreed to in Senate: Passed Senate with an amendment by Voice Vote.", code: EndedCongress.senatePassageCode)
        XCTAssertEqual(
            try summary(Self.bill(house: Self.houseRows, actions: [presented, senateByVoice] + Self.introduced)).chamberLines,
            ["The Senate passed it by voice vote, so there are no member votes."],
            "the passage action is stored"
        )
    }

    /// A simple resolution goes through its own chamber only, also when only its type says so ("house-resolution", the
    /// manifest's word, with no guid to read).
    func testASimpleResolutionHasOneChamber() throws {
        XCTAssertEqual(try summary(Self.bill("BILLS-119hres50")).chamberLines, ["The House hasn't held a recorded vote on this bill."])
        XCTAssertEqual(try summary(Self.bill("BILLS-119sres12")).chamberLines, ["The Senate hasn't held a recorded vote on this bill."])
        XCTAssertEqual(try summary(Self.bill("BILLS-119hconres3")).chamberLines, ["Congress hasn't held a recorded vote on this bill yet."])

        var typedOnly = Self.bill("BILLS-119hres50")
        typedOnly.guid = nil
        typedOnly.billType = "house-resolution"
        typedOnly.billID = "50"
        XCTAssertEqual(AfterVoteSummary.chambers(of: [typedOnly]), [.house])
        typedOnly.billType = "senate-resolution"
        XCTAssertEqual(AfterVoteSummary.chambers(of: [typedOnly]), [.senate])
        typedOnly.billType = nil
        XCTAssertEqual(AfterVoteSummary.chambers(of: [typedOnly]), [.house, .senate], "not known: both")
    }

    /// A simple or concurrent resolution is agreed to: H.Res. 1703 by voice vote, S.Res. 300 by unanimous consent, as
    /// Congress.gov words them.
    func testAResolutionIsAgreedTo() throws {
        let hres1703 = [
            Self.action("2026-12-16", "Motion to reconsider laid on the table Agreed to without objection.", code: "H38310"),
            Self.action("2026-12-16", "On motion to suspend the rules and agree to the resolution Agreed to by voice vote. (text: CR H7295)", code: "H37300"),
            Self.action("2026-12-16", "Passed/agreed to in House: On motion to suspend the rules and agree to the resolution Agreed to by voice vote.", code: "8000"),
            Self.action("2026-12-16", "Considered under suspension of the rules. (consideration: CR H7295-7296)", code: "H30000")
        ]
        XCTAssertEqual(try summary(Self.bill("BILLS-119hres1703", actions: hres1703)).chamberLines, [
            "The House agreed to it by voice vote, so there are no member votes."
        ])
        let sres300 = [
            Self.action("2025-06-24", "Submitted in the Senate, considered, and agreed to without amendment and with a preamble by Unanimous Consent. (consideration: CR S3520; text: CR S3518-3519)"),
            Self.action("2025-06-24", "Passed/agreed to in Senate: Submitted in the Senate, considered, and agreed to without amendment and with a preamble by Unanimous Consent.", code: "17000"),
            Self.action("2025-06-24", "Introduced in Senate", code: "10000", type: "IntroReferral")
        ]
        XCTAssertEqual(try summary(Self.bill("BILLS-119sres300", actions: sres300)).chamberLines, [
            "The Senate agreed to it by unanimous consent, so there are no member votes."
        ])
    }

    // MARK: - How a chamber passed it

    /// How a chamber passed or voted down a measure without a recorded vote is read from its passage (or failure)
    /// action alone: the Library of Congress's coded action and the chamber's own same-day words that it quotes. Real
    /// Congress.gov texts, with the traps beside them: "Considered by unanimous consent.", "Measure laid before Senate by
    /// unanimous consent." and "Ordered to be Reported ... by Unanimous Consent." are not passages, nor is "Motion to
    /// reconsider laid on the table Agreed to without objection." (H38310) on the day of a voice vote.
    func testThePassageMethodIsReadFromThePassageActionOnly() {
        // H.R. 5419: the House by voice vote; "without objection" twice the same day, and a committee's consent.
        let hr5419 = [
            Self.action("2026-03-04", "Received in the Senate and Read twice and referred to the Committee on Energy and Natural Resources.", type: "IntroReferral"),
            Self.action("2026-03-03", "The title of the measure was amended. Agreed to without objection.", code: "H38800"),
            Self.action("2026-03-03", "Motion to reconsider laid on the table Agreed to without objection.", code: "H38310"),
            Self.action("2026-03-03", "On motion to suspend the rules and pass the bill, as amended Agreed to by voice vote. (text: CR H2352)", code: "H37300"),
            Self.action("2026-03-03", "Passed/agreed to in House: On motion to suspend the rules and pass the bill, as amended Agreed to by voice vote. (text: CR H2352)", code: "8000"),
            Self.action("2026-03-03", "Considered under suspension of the rules. (consideration: CR H2352-2353)", code: "H30000"),
            Self.action("2026-02-11", "Ordered to be Reported in the Nature of a Substitute (Amended) by Unanimous Consent.", code: "H19000", type: "Committee")
        ]
        XCTAssertEqual(AfterVoteSummary.evidence(of: .house, on: Self.bill(actions: hr5419)), .passedWithoutRecordedVote(.voiceVote))
        XCTAssertEqual(AfterVoteSummary.evidence(of: .senate, on: Self.bill(actions: hr5419)), .none, "referred, not passed")
        XCTAssertEqual(AfterVoteSummary.outcomeTexts(code: EndedCongress.housePassageCode, in: .house, hr5419), [
            "Passed/agreed to in House: On motion to suspend the rules and pass the bill, as amended Agreed to by voice vote. (text: CR H2352)",
            "On motion to suspend the rules and pass the bill, as amended Agreed to by voice vote. (text: CR H2352)"
        ], "the coded action and the House's own words, nothing else")

        // H.J.Res. 223: the House "without objection" (its unanimous consent) after "Considered by unanimous consent.".
        let hjres223 = [
            Self.action("2026-12-20", "Passed Senate without amendment by Unanimous Consent."),
            Self.action("2026-12-20", "Passed Senate: Passed Senate without amendment by Unanimous Consent.", code: "17000"),
            Self.action("2026-12-16", "Motion to reconsider laid on the table Agreed to without objection.", code: "H38310"),
            Self.action("2026-12-16", "On passage Passed without objection. (text: CR H7515)", code: "H37100"),
            Self.action("2026-12-16", "Passed House: On passage Passed without objection.", code: "8000"),
            Self.action("2026-12-16", "Mr. Smith (NE) asked unanimous consent to discharge from committee and consider.", code: "H30200"),
            Self.action("2026-12-16", "Considered by unanimous consent. (consideration: CR H7515)", code: "H30000")
        ]
        XCTAssertEqual(AfterVoteSummary.evidence(of: .house, on: Self.bill(actions: hjres223)), .passedWithoutRecordedVote(.unanimousConsent))
        XCTAssertEqual(AfterVoteSummary.evidence(of: .senate, on: Self.bill(actions: hjres223)), .passedWithoutRecordedVote(.unanimousConsent))

        // H.R. 9237: the Senate by voice vote the day the measure was laid before it by unanimous consent.
        let hr9237 = [
            Self.action("2026-12-11", "Passed Senate with an amendment by Voice Vote."),
            Self.action("2026-12-11", "Passed/agreed to in Senate: Passed Senate with an amendment by Voice Vote.", code: "17000"),
            Self.action("2026-12-11", "Measure laid before Senate by unanimous consent. (consideration: CR S6394-6398)"),
            Self.action("2026-11-11", "Motion to reconsider laid on the table Agreed to without objection.", code: "H38310"),
            Self.action("2026-11-11", "On passage Passed by voice vote.", code: "H37100"),
            Self.action("2026-11-11", "Passed/agreed to in House: On passage Passed by voice vote.", code: "8000")
        ]
        XCTAssertEqual(AfterVoteSummary.evidence(of: .senate, on: Self.bill(actions: hr9237)), .passedWithoutRecordedVote(.voiceVote))
        XCTAssertEqual(AfterVoteSummary.evidence(of: .house, on: Self.bill(actions: hr9237)), .passedWithoutRecordedVote(.voiceVote))

        // "without objection" is the House's word for unanimous consent only.
        let senateWithoutObjection = [Self.action("2026-12-11", "Passed/agreed to in Senate: Passed Senate without objection.", code: "17000")]
        XCTAssertEqual(AfterVoteSummary.evidence(of: .senate, on: Self.bill(actions: senateWithoutObjection)), .passedWithoutRecordedVote(.unstated))

        // A passage known only from the President or a veto says nothing of how: its action is not stored.
        let presented = [Self.action("2026-12-18", "Presented to President.", code: "28000", type: "President")]
        XCTAssertEqual(AfterVoteSummary.evidence(of: .house, on: Self.bill(actions: presented)), .passageNotStored)
        XCTAssertEqual(AfterVoteSummary.evidence(of: .senate, on: Self.bill(actions: presented)), .passageNotStored)
        let cloture = Self.action("2026-12-10", "Cloture motion on the motion to proceed invoked by Yea-Nay Vote. 60 - 38. Record Vote Number: 99.")
        XCTAssertEqual(AfterVoteSummary.evidence(of: .senate, on: Self.bill(actions: presented + [cloture])), .recordedVotePending, "a Senate record vote")
        XCTAssertEqual(AfterVoteSummary.evidence(of: .house, on: Self.bill(actions: Self.introduced)), .none)

        // A passage whose own words name a recorded vote: not in yet, never "without a recorded vote".
        let byRollCall = [Self.action("2026-12-16", "Passed/agreed to in House: On passage Passed by recorded vote: 220 - 207.", code: EndedCongress.housePassageCode)]
        XCTAssertEqual(AfterVoteSummary.evidence(of: .house, on: Self.bill(actions: byRollCall)), .recordedVotePending)

        // Non-passage actions alone are never a passage, whatever they say.
        let traps = [
            Self.action("2026-12-16", "Motion to reconsider laid on the table Agreed to without objection.", code: "H38310"),
            Self.action("2026-12-16", "Considered by unanimous consent. (consideration: CR H7515)", code: "H30000"),
            Self.action("2026-12-11", "Measure laid before Senate by unanimous consent. (consideration: CR S6394-6398)")
        ]
        XCTAssertEqual(AfterVoteSummary.evidence(of: .house, on: Self.bill(actions: traps)), .none)
        XCTAssertEqual(AfterVoteSummary.evidence(of: .senate, on: Self.bill(actions: traps)), .none)

        // A failure: by voice vote, or in words that do not say; with a roll call named, a recorded vote.
        let failedByVoice = [
            Self.action("2026-12-16", "On motion to suspend the rules and pass the bill Failed by voice vote.", code: "H37300"),
            Self.action("2026-12-16", "Failed of passage/not agreed to in House On motion to suspend the rules and pass the bill Failed by voice vote.", code: "9000")
        ]
        XCTAssertEqual(AfterVoteSummary.outcomeTexts(code: EndedCongress.houseFailureCode, in: .house, failedByVoice).count, 2)
        XCTAssertEqual(AfterVoteSummary.evidence(of: .house, on: Self.bill(actions: failedByVoice)), .failedWithoutRecordedVote(.voiceVote))
        let senateFailed = [Self.action("2026-12-16", "Failed of passage in Senate.", code: "18000")]
        XCTAssertEqual(AfterVoteSummary.evidence(of: .senate, on: Self.bill(actions: senateFailed)), .failedWithoutRecordedVote(.unstated))
        let failedByRollCall = [
            Self.action(
                "2026-12-16",
                "Failed of passage/not agreed to in House On motion to suspend the rules and pass the bill, as amended Failed by the Yeas and Nays: (2/3 required): 117 - 301 (Roll no. 371).",
                code: "9000"
            )
        ]
        XCTAssertEqual(AfterVoteSummary.evidence(of: .house, on: Self.bill(actions: failedByRollCall)), .recordedVotePending)
        XCTAssertEqual(AfterVoteSummary.evidence(of: .house, on: Self.bill(house: Self.houseRows, actions: failedByRollCall)), .rollCall)
    }

    // MARK: - Members

    /// A member who did not vote reads "Not voting"; one missing from the roll call (sworn in later) has no row.
    func testAMemberWhoDidNotVoteAndOneMissingFromTheList() throws {
        let house = [Self.member("E000001", "Ellis, Jordan", "R", "TX", "7", "Not Voting")]
        let senate = [Self.member("T000010", "Stone (R-TX)", "R", "TX", nil, "Nay")]
        let result = try summary(Self.bill(house: house, senate: senate))
        XCTAssertEqual(names(result), ["Avery Stone", "Jordan Ellis"], "Riley Hart is not on the Senate's list")
        XCTAssertEqual(result.representatives?.members.map(\.position.word), ["Nay", "Not voting"])
        XCTAssertNil(result.representatives?.members.last?.position.choice, "Not voting is a plain word")

        let noMembers = Bill.OfficialChamberVote(
            yea: 231, nay: 196, present: 0, notVoting: 0, totalCounted: 427,
            actionCode: nil, actionDate: "2026-10-12", resultText: "Passed", memberDataAvailable: false, members: []
        )
        var countsOnly = Self.bill()
        countsOnly.officialVotes = Bill.OfficialVotesBreakdown(house: noMembers, senate: nil, lastSyncedAt: nil, source: nil, completeness: "none")
        let waiting = try summary(countsOnly)
        XCTAssertEqual(names(waiting), [], "no member rows yet: never a false Not voting")
        XCTAssertEqual(waiting.chamberLines, ["The Senate hasn't held a recorded vote on this bill."], "the House voted")
    }

    /// The rows name the members as the members manifest and the Congress tab do, printed and spoken, whatever the roll
    /// call calls them; the roll call's own name stays on the vote it came with.
    func testTheMembersAreNamedAsTheCongressTabNamesThem() throws {
        let result = try summary(Self.bill(house: Self.houseRows, senate: Self.senateRows))
        let rows = try XCTUnwrap(result.representatives?.members)
        XCTAssertEqual(rows.map(\.name), ["Riley Hart", "Avery Stone", "Jordan Ellis"])
        XCTAssertEqual(rows.map(\.member.displayName), ["Hart (R-TX)", "Stone (R-TX)", "Ellis, Jordan"], "the data is unchanged")
        for row in rows {
            XCTAssertTrue(row.accessibilityLabel.contains(" \(row.name), Republican, "), row.accessibilityLabel)
            XCTAssertFalse(row.accessibilityLabel.contains(row.member.displayName), row.accessibilityLabel)
        }

        // A manifest entry with a blank name falls back to the roll call's, tidied.
        let blank = [
            try Self.manifestMember("E000001", " ", chamber: "House of Representatives", state: "TX", district: 7, party: "R")
        ]
        XCTAssertEqual(names(try summary(Self.bill(house: Self.houseRows), manifest: blank)), ["Jordan Ellis"])
    }

    /// Darline Graham took Lindsey Graham's seat on July 14, 2026, and the server gives her ID to some of his votes: on
    /// a roll call from before that day the row does not print or read her name.
    func testASuccessorsNameIsNotGivenToTheirPredecessorsVote() throws {
        let manifest = [
            try Self.manifestMember("G000608", "Darline Graham", chamber: "Senate", state: "SC", party: "R"),
            try Self.manifestMember("S001184", "Tim Scott", chamber: "Senate", state: "SC", party: "R")
        ]
        let senate = [
            Self.member("G000608", "Graham (R-SC)", "R", "SC", nil, "Yea"),
            Self.member("S001184", "Scott (R-SC)", "R", "SC", nil, "Yea")
        ]
        func labels(_ date: String) throws -> [String]? {
            try summary(Self.bill(senate: senate, senateDate: date), state: "SC", district: "1", manifest: manifest)
                .representatives?.members.map(\.accessibilityLabel)
        }
        let rest = "Republican, South Carolina, Yea"
        XCTAssertEqual(try labels("2025-10-08T11:29:00.000Z"), ["Senator Graham, \(rest)", "Senator Tim Scott, \(rest)"])
        XCTAssertEqual(try labels("2026-07-30T11:30:00.000Z"), ["Senator Darline Graham, \(rest)", "Senator Tim Scott, \(rest)"])
    }

    /// An at-large seat, DC's delegate and a territory's member, picked as the Congress tab picks them.
    func testAnAtLargeSeatDCsDelegateAndATerritoryMember() throws {
        let bill = Self.bill(house: Self.houseRows, senate: Self.senateRows)
        let alaska = try summary(bill, state: "AK", district: "At-Large")
        XCTAssertEqual(names(alaska), ["Quinn Alder", "Drew Birch", "Sky Cedar"])
        XCTAssertEqual(alaska.representatives?.members.map(\.position.word), ["Yea", "Not voting", "Nay"])
        let dc = try summary(bill, state: "DC", district: "At-Large")
        XCTAssertEqual(names(dc), ["Lee Norton"], "no senators")
        XCTAssertEqual(dc.representatives?.members.first?.position.word, "Present")
        XCTAssertEqual(names(try summary(bill, state: "PR", district: "At-Large")), ["Rae Palm"], "a territory's member")
    }

    func testNoAddressAsksForOne() throws {
        let bill = Self.bill(house: Self.houseRows, senate: Self.senateRows)
        for result in [try summary(bill, representatives: .noAddress), try summary(bill, state: " ", district: "")] {
            let part = try XCTUnwrap(result.representatives)
            XCTAssertTrue(part.asksForAddress)
            XCTAssertEqual(part.you, .yea)
            XCTAssertEqual(part.members, [])
        }
        XCTAssertFalse(try summary(bill).representatives?.asksForAddress ?? true)
    }

    /// While the profile or the members manifest has not loaded, Your representatives is left out: never a false "no
    /// vote" for members not known yet. The chamber lines stand.
    func testNothingAboutMembersWhileTheManifestHasNotLoaded() throws {
        for result in [try summary(Self.bill(house: Self.houseRows), representatives: .notLoaded), try summary(Self.bill(house: Self.houseRows), manifest: [])] {
            XCTAssertNil(result.representatives)
            XCTAssertEqual(result.chamberLines, ["The Senate hasn't held a recorded vote on this bill."])
        }
    }

    // MARK: - Companion groups

    private static func s456(_ bill: Bill?) -> [BillOfficialVotesSection.Companion] {
        [BillOfficialVotesSection.Companion(guid: "BILLS-119s456", bill: bill)]
    }

    /// A companion group whose Senate roll call is on the S. bill: the senators' votes come from it and no Senate line
    /// shows. While the S. bill is not loaded the Senate gets no line and no rows.
    func testACompanionGroupsSenateRollCallOnTheSBill() throws {
        let house = Self.bill(house: Self.houseRows)
        let senateBill = Self.bill("BILLS-119s456", senate: Self.senateRows)
        let loaded = try summary(house, companions: Self.s456(senateBill))
        XCTAssertEqual(loaded.chamberLines, [])
        XCTAssertEqual(names(loaded), ["Riley Hart", "Avery Stone", "Jordan Ellis"])

        let notLoaded = try summary(house, companions: Self.s456(nil))
        XCTAssertEqual(notLoaded.chamberLines, [], "never a false Senate line")
        XCTAssertEqual(names(notLoaded), ["Jordan Ellis"])

        let noSenateVote = try summary(house, companions: Self.s456(Self.bill("BILLS-119s456")))
        XCTAssertEqual(noSenateVote.chamberLines, ["The Senate hasn't held a recorded vote on this bill."], "both members read")

        let neither = try summary(Self.bill(), companions: Self.s456(nil))
        XCTAssertEqual(neither.chamberLines, [], "no line for either chamber while a member is not loaded")
    }

    /// A passage known only from a companion is the companion's, named as How Congress voted names it: H.R. 9360 (the
    /// House by voice vote; the Senate only received it) and S. 2765, its identical bill, which the Senate passed by
    /// unanimous consent, as Congress.gov stores them. Never "The Senate passed it".
    func testACompanionsPassageNamesTheCompanion() throws {
        let hr9360 = Self.bill("BILLS-119hr9360", actions: [
            Self.action("2026-09-15", "Received in the Senate and Read twice and referred to the Committee on Homeland Security and Governmental Affairs.", type: "IntroReferral"),
            Self.action("2026-09-14", "Motion to reconsider laid on the table Agreed to without objection.", code: "H38310"),
            Self.action("2026-09-14", "On motion to suspend the rules and pass the bill, as amended Agreed to by voice vote. (text: CR H5545)", code: "H37300"),
            Self.action("2026-09-14", "Passed/agreed to in House: On motion to suspend the rules and pass the bill, as amended Agreed to by voice vote.", code: "8000"),
            Self.action("2026-09-14", "DEBATE - The House proceeded with forty minutes of debate on H.R. 9360.", code: "H8D000"),
            Self.action("2026-06-24", "Ordered to be Reported (Amended) by Voice Vote.", code: "H19000", type: "Committee"),
            Self.action("2026-06-18", "Introduced in House", code: "1000", type: "IntroReferral")
        ])
        let s2765 = Self.bill("BILLS-119s2765", actions: [
            Self.action("2026-12-15", "Held at the desk.", code: "H15000"),
            Self.action("2026-12-15", "Received in the House.", code: "H14000"),
            Self.action("2026-12-15", "Message on Senate action sent to the House."),
            Self.action("2026-12-15", "Passed Senate without amendment by Unanimous Consent. (consideration: CR S6519-6520; text: CR S6520)"),
            Self.action("2026-12-15", "Passed/agreed to in Senate: Passed Senate without amendment by Unanimous Consent.", code: "17000"),
            Self.action("2026-12-15", "Senate Committee on Homeland Security and Governmental Affairs discharged by Unanimous Consent.", type: "Discharge"),
            Self.action("2025-09-10", "Introduced in Senate", code: "10000", type: "IntroReferral")
        ])
        let companions = [BillOfficialVotesSection.Companion(guid: "BILLS-119s2765", bill: s2765)]
        let lines = [
            "The House passed it by voice vote, so there are no member votes.",
            "The Senate passed S. 2765 by unanimous consent, so there are no member votes."
        ]
        XCTAssertEqual(try summary(hr9360, companions: companions).chamberLines, lines)
        let section = BillOfficialVotesSection.entries(for: hr9360, companions: companions, now: Self.before120th).compactMap { entry in
            if case .line(let line) = entry { return line.text }
            return nil
        }
        XCTAssertEqual(section, lines, "How Congress voted's words")
    }

    /// This bill's own record wins, as in How Congress voted: a Senate that passed this bill by voice vote says so even
    /// when the companion holds a Senate roll call, and lists no senators from that roll call.
    func testThisBillsOwnPassageWinsOverACompanionsRollCall() throws {
        let byVoice = Self.action("2026-10-22", "Passed/agreed to in Senate: Passed Senate with an amendment by Voice Vote.", code: EndedCongress.senatePassageCode)
        let bill = Self.bill(house: Self.houseRows, actions: [byVoice] + Self.introduced)
        let result = try summary(bill, companions: Self.s456(Self.bill("BILLS-119s456", senate: Self.senateRows)))
        XCTAssertEqual(result.chamberLines, ["The Senate passed it by voice vote, so there are no member votes."])
        XCTAssertEqual(names(result), ["Jordan Ellis"], "no member votes from the companion's roll call")
    }

    /// A bill that stores a full page of actions (250) with nothing of the Senate's: How Congress voted says the
    /// Senate's vote is not in yet, so this block says nothing of it, never "hasn't held a recorded vote".
    func testAFullPageOfActionsGetsNoLine() throws {
        let filler = (0..<BillOfficialVotesSection.storedActionsPage).map { index in
            Self.action("2026-10-11", "Committee consideration \(index).", type: "Committee")
        }
        XCTAssertEqual(try summary(Self.bill(house: Self.houseRows, actions: filler)).chamberLines, [])
        XCTAssertEqual(try summary(Self.bill(house: Self.houseRows, actions: Array(filler.dropFirst()))).chamberLines, [
            "The Senate hasn't held a recorded vote on this bill."
        ], "249 actions")
    }

    /// A House resolution goes through the House only, also with a Senate resolution companion: no Senate line, as How
    /// Congress voted shows no Senate block.
    func testAHouseResolutionWithASenateCompanionHasNoSenateLine() throws {
        let consent = Self.action("2026-12-11", "Passed/agreed to in Senate: Resolution agreed to in Senate without amendment by Unanimous Consent.", code: EndedCongress.senatePassageCode)
        let companions = [BillOfficialVotesSection.Companion(guid: "BILLS-119sres34", bill: Self.bill("BILLS-119sres34", actions: [consent]))]
        XCTAssertEqual(try summary(Self.bill("BILLS-119hres50"), companions: companions).chamberLines, [
            "The House hasn't held a recorded vote on this bill."
        ])
    }

    // MARK: - Ended Congress

    /// A 119th bill after January 3, 2027 (still votable, approved 2026-11-23): no promise and no "yet" line, the per-chamber lines
    /// stay, and members by How Congress voted's seat rule.
    func testAnEndedCongressBillDropsThePromiseAndTheYetLine() throws {
        let noVotes = try summary(Self.bill(), now: Self.after120th)
        XCTAssertEqual(noVotes.chamberLines, [
            "The House hasn't held a recorded vote on this bill.",
            "The Senate hasn't held a recorded vote on this bill."
        ])
        XCTAssertNil(noVotes.promise)
        XCTAssertNotNil(try summary(Self.bill(), now: Self.before120th).promise)

        // Jordan Ellis is a senator now (his House row is not his seat), and Morgan Fry voted for TX-8.
        let house = [
            Self.member("E000001", "Ellis, Jordan", "R", "TX", "7", "Yea"),
            Self.member("E000002", "Fry, Morgan", "D", "TX", "8", "Nay")
        ]
        let senate = [Self.member("T000010", "Stone (R-TX)", "R", "TX", nil, "Yea")]
        let after = try summary(Self.bill(house: house, senate: senate), manifest: try Self.roster120(), now: Self.after120th)
        XCTAssertEqual(names(after), ["Avery Stone"])
    }

    /// The seat rule, the promise and the "yet" line read one test for an ended Congress, How Congress voted's
    /// (`YourMembersOnRollCalls`), also on the morning of January 3 and without an address.
    func testOneRuleSaysTheCongressHasEnded() throws {
        let times: [(String, Date)] = [
            ("December 15, 2026", Self.before120th),
            ("January 2, 2027, evening", Date(timeIntervalSince1970: 1_798_930_800)),
            ("January 3, 2027, 6 am", Date(timeIntervalSince1970: 1_798_974_000)),
            ("January 3, 2027, 1 pm", Date(timeIntervalSince1970: 1_798_999_200)),
            ("January 10, 2027", Self.after120th)
        ]
        for (name, now) in times {
            let ended = YourMembersOnRollCalls(state: "TX", district: "7", manifest: try Self.roster119(), billCongress: 119, now: now)
                .isFromEndedCongress
            let known: [AfterVoteSummary.Representatives?] = [nil, .noAddress, .notLoaded]
            for representatives in known {
                let result = try summary(Self.bill(), representatives: representatives, now: now)
                XCTAssertEqual(result.promise == nil, ended, "\(name), \(String(describing: representatives)): the promise")
                XCTAssertEqual(
                    result.chamberLines.contains("Congress hasn't held a recorded vote on this bill yet."),
                    !ended,
                    "\(name), \(String(describing: representatives)): the yet line"
                )
            }
        }
    }

    // MARK: - The promise

    func testThePromiseForEachBlockHiddenWhenWatchedAndWhileUnsaved() throws {
        let bill = Self.bill(house: Self.houseRows)
        let cases: [(BillWatchNotificationBlock?, String)] = [
            (nil, "You'll get notified when Congress acts on it."),
            (.permissionOff, "Notifications are off in iOS Settings. Turn them on there to get notified when Congress acts on it."),
            (.permissionNotAsked, "Billboard needs your permission before it can send notifications. Turn them on in Profile, under Settings."),
            (.notificationsOff, "Notifications are off in Billboard. Turn them on in Profile, under Settings, to get notified when Congress acts on it."),
            (.actionsInCongressOff, "Actions in Congress notifications are off in Billboard. Turn them on in Profile, under Settings, to get notified when Congress acts on it.")
        ]
        for (block, words) in cases {
            XCTAssertEqual(try summary(bill, block: block).promise, words, "\(String(describing: block))")
            XCTAssertNil(try summary(bill, block: block, isWatching: true).promise, "watched: the Watch row says it")
            XCTAssertNil(try summary(bill, block: block, isVoteSaved: false).promise, "not saved yet (APPF-30)")
        }
    }

    // MARK: - Neutrality and VoiceOver

    /// The block is the same after Yea, Nay and Abstain; only the "You" row follows the vote.
    func testTheSameBlockAfterYeaNayAndAbstain() throws {
        let bill = Self.bill(house: Self.houseRows, senate: Self.senateRows)
        let results = try VoteChoice.allCases.map { try summary(bill, vote: $0) }
        XCTAssertEqual(results.map { $0.representatives?.you }, [.yea, .nay, .abstain])
        for result in results.dropFirst() {
            XCTAssertEqual(result.latestAction, results[0].latestAction)
            XCTAssertEqual(result.chamberLines, results[0].chamberLines)
            XCTAssertEqual(result.promise, results[0].promise)
            XCTAssertEqual(result.representatives?.members, results[0].representatives?.members)
            XCTAssertEqual(result.representatives?.asksForAddress, results[0].representatives?.asksForAddress)
        }
    }

    /// Members are read in the one spoken form with no "your senator" or "your representative": the subhead says whose
    /// they are.
    func testMemberLinesCarryNoYourRoleWords() throws {
        let result = try summary(Self.bill(house: Self.houseRows, senate: Self.senateRows))
        let labels = try XCTUnwrap(result.representatives?.members.map(\.accessibilityLabel))
        XCTAssertEqual(labels, [
            "Senator Riley Hart, Republican, Texas, Nay",
            "Senator Avery Stone, Republican, Texas, Yea",
            "Representative Jordan Ellis, Republican, Texas's 7th district, Yea"
        ])
        for label in labels {
            XCTAssertFalse(label.contains("your senator") || label.contains("your representative"), label)
        }
        XCTAssertEqual(result.representatives?.members.map(\.affiliation), ["R · Senate · TX", "R · Senate · TX", "R · House · TX-7"])
    }

    /// How Congress voted's tags and the block pick the same members, from `YourMemberRole` and
    /// `CongressTabModel.representatives`, for a numbered district, an at-large seat, DC and a territory, during the
    /// bill's Congress and after it.
    func testHowCongressVotedAndTheBlockPickTheSameRepresentatives() throws {
        let seats: [(String, String)] = [("TX", "7"), ("TX", "8"), ("AK", "At-Large"), ("DC", "At-Large"), ("PR", "98"), ("OH", "")]
        let bill = Self.bill(house: Self.houseRows, senate: Self.senateRows)
        for (manifest, now) in [(try Self.roster119(), Self.before120th), (try Self.roster120(), Self.after120th)] {
            for (state, district) in seats {
                let yours = YourMembersOnRollCalls(state: state, district: district, manifest: manifest, billCongress: 119, now: now)
                let tagged = Set(yours.roles(of: Self.houseRows, in: .house).keys).union(yours.roles(of: Self.senateRows, in: .senate).keys)
                let picked = Set(try summary(bill, state: state, district: district, manifest: manifest, now: now).representatives?.members.map(\.id) ?? [])
                XCTAssertEqual(picked, tagged, "\(state)-\(district) at \(now)")
            }
        }
    }
}
