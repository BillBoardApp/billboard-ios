import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// What an account for ages 13 to 17 sees (project decision, 2026-12-23), read on the real screens: nothing asks for a
/// home address, and nothing says that its votes are in results. Then the line on a vote that isn't counted, in an
/// account for people 18 or older. The words are approved word for word, so they are written out here.
@MainActor
final class Ages13To17ScreensTests: XCTestCase {
    private static let resultsLine = "Your votes are saved for you. They aren't counted in these results."
    private static let privacyLine = "Your vote is saved in your account. Other people never see it, and it isn't counted in results."
    private static let reasonsLine = "Choose up to 3 reasons. They're saved for you. You can skip this."
    private static let notCountedLine = "This vote isn't counted in results. To count it, tap Change and vote again. You can keep the same choice."
    private static let adultPrivacyLine = "Your vote is never shown with your name. Others see only combined results."

    // MARK: - The words

    /// The approved words that ask for a state and district, beside the ones that ask for an address.
    func testTheWordsThatAskForALocation() {
        let words = { (ask: LocationAsk) in
            [
                ask.toSeeYourState, ask.toSeeYourDistrict, ask.resultsButtonTitle, ask.toSeeHowRepresentativesVoted,
                ask.toSeeYourRepresentatives, ask.toSeeWhoRepresentsYou, ask.toSeeMembersFromYourState, ask.congressButtonTitle,
                ask.membersNotFound(for: "VA-11"), ask.checkButtonTitle, ask.representativesNotFound
            ]
        }
        XCTAssertEqual(words(.stateAndDistrict), [
            "Choose your state and district in Profile to see your state",
            "Choose your state and district in Profile to see your district",
            "Choose your state and district",
            "Choose your state and district in Profile to see how your representatives voted.",
            "Choose your state and district to see your representatives.",
            "Choose your state and district to see who represents you.",
            "Choose your state and district to see the members from your state.",
            "Choose district",
            "We couldn't find the members for VA-11. Check your district.",
            "Check district",
            "We couldn't find your representatives. Check your district in Profile."
        ])
        XCTAssertEqual(words(.address), [
            "Add your address in Profile to see your state",
            "Add your address in Profile to see your district",
            "Add your address",
            "Add your address in Profile to see how your representatives voted.",
            "Add your address to see your district and representatives.",
            "Add your address to see who represents you.",
            "Add your address to see the members from your state.",
            "Add address",
            "We couldn't find the members for VA-11. Check your address.",
            "Check address",
            "We couldn't find your representatives. Check your address in Profile."
        ])
    }

    /// Results keep their two short prompts over either button.
    func testResultsPromptsForAStateThenADistrict() throws {
        let stats = try VoteResultsFormattingTests.stats(totals: VoteResultsFormattingTests.totals(yea: 40, nay: 20, abstain: 0, yeaPct: 66.7))
        for ask in [LocationAsk.address, .stateAndDistrict] {
            let none = VoteResultsFormatting.summary(for: stats, userStateCode: "", userDistrictValue: "", ask: ask)
            XCTAssertEqual(none.state, .needsAddress(ask.toSeeYourState))
            XCTAssertEqual(VoteResultsFormatting.needsAddressPrompt(ask.toSeeYourState, ask: ask), "See your state and district")
            let stateOnly = VoteResultsFormatting.summary(for: stats, userStateCode: "VA", userDistrictValue: "", ask: ask)
            XCTAssertEqual(stateOnly.district, .needsAddress(ask.toSeeYourDistrict))
            XCTAssertEqual(VoteResultsFormatting.needsAddressPrompt(ask.toSeeYourDistrict, ask: ask), "See your district")
        }
    }

    // MARK: - Where do you vote?

    /// Setup and Profile's editor open on the state and district list. There is no address form and no way to one, no
    /// line about which results count the votes, and the district found has no Verified or Not verified stamp.
    func testTheLocationEditorAsksForAStateAndDistrict() throws {
        for context in [LocationEditorView.Context.setup, .profile] {
            let transport = RecordingTransport()
            transport.responses = [Data(#"{"verified":false,"status":"self_attested","method":"manual_state_district"}"#.utf8)]
            var form = LocationForm()
            form.state = "VA"
            form.district = "11"
            let editor = LocationEditorView(
                context: context,
                congressService: FakeCongressService(),
                onSkip: context == .setup ? {} : nil,
                onSignOut: context == .setup ? {} : nil,
                form: form,
                saveChosenLocation: { _, _ in }
            ) { _ in }
            let user = try loadedUser(isAges13To17: true)
            APIClient.$current.withValue(transport.client) {
                let host = AccessibilityTreeText.Host(NavigationStack { editor }.environmentObject(user), settle: 0.4)
                defer { host.close() }
                let said = host.strings()
                XCTAssertTrue(said.contains("Choose your state and district to see who represents you. We don't ask for your address."), "\(said)")
                XCTAssertTrue(said.contains("Not sure of your district? Find it on house.gov"), "\(said)")
                for identifier in ["location.street", "location.zip", "location.find", "location.chooseDistrict", "location.useAddress"] {
                    XCTAssertNil(host.label(ofIdentifier: identifier), "\(context) \(identifier)")
                }
                assertAsksForNoAddress(said, "\(context)")
                XCTAssertFalse(said.contains("Where do you vote?"), "\(said)")
                XCTAssertEqual(host.traits(of: "Who represents you?")?.contains(.header), context == .setup ? true : nil)
                if context == .setup {
                    XCTAssertEqual(said.firstIndex(of: "Skip for now"), said.firstIndex(of: "You can add this later in Profile.").map { $0 + 1 }, "\(said)")
                }

                XCTAssertTrue(host.activate(identifier: "location.chooseDistrict.continue"), host.text())
                XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "location.success.headline") != nil }), host.text())
                XCTAssertFalse(host.strings().contains { $0.localizedCaseInsensitiveContains("verified") }, host.text())
                assertAsksForNoAddress(host.strings(), "\(context), saved")
            }
            XCTAssertEqual(try transport.requests.filter { $0.path == "district-verification" }.map { try jsonObject($0.body) }, [
                ["state": "VA", "district": "11"]
            ])
        }
    }

    /// The account's answer can come from another phone while the form is open: the address form goes with it.
    func testTheAddressFormClosesWhenTheAccountIsFor13To17() throws {
        let user = try loadedUser()
        let host = AccessibilityTreeText.Host(
            NavigationStack { LocationEditorView(context: .profile, congressService: FakeCongressService()) { _ in } }.environmentObject(user),
            settle: 0.4
        )
        defer { host.close() }
        XCTAssertNotNil(host.label(ofIdentifier: "location.find"), "precondition: \(host.text())")
        try load(user, userId: user.profile.id, isAges13To17: true)
        XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "location.find") == nil }), host.text())
        XCTAssertNotNil(host.label(ofIdentifier: "location.chooseDistrict.continue"), host.text())
        assertAsksForNoAddress(host.strings())
    }

    /// An address looked up just as the account became one for ages 13 to 17: the panel names the district and nothing about
    /// the address, least of all the notice that says the votes count.
    func testTheSavedPanelSaysNothingOfAnAddress() throws {
        for (method, isVerified) in [(DistrictVerificationStatus.methodAddressGeocode, true), (DistrictVerificationStatus.methodAddressCapped, false)] {
            let saved = LocationEditorResult(
                state: "VA", district: "11", method: .address,
                verification: DistrictVerificationStatus(
                    verified: isVerified, status: nil, method: method, verifiedAt: nil, resolved: nil, signals: nil, repsSignalEligible: nil, nextStep: nil
                ),
                representatives: [], followedRepresentatives: false
            )
            for isAges13To17 in [true, false] {
                let said = AccessibilityTreeText.strings(
                    of: NavigationStack {
                        LocationEditorView(context: .profile, congressService: FakeCongressService(), savedResult: saved) { _ in }
                    }.environmentObject(try loadedUser(isAges13To17: isAges13To17)),
                    settle: 0.3
                )
                XCTAssertTrue(said.contains("You're in Virginia's 11th district."), "\(said)")
                let ofAnAddress = said.filter { $0.localizedCaseInsensitiveContains("address") || $0.localizedCaseInsensitiveContains("verified") }
                XCTAssertEqual(ofAnAddress.isEmpty, isAges13To17, "\(method): \(said)")
            }
        }
    }

    /// The address kept on a phone goes when that phone hears that the account is for ages 13 to 17, whichever phone the
    /// answer was given on.
    func testAnAddressKeptOnAnotherPhoneGoes() throws {
        let user = try loadedUser()
        let keychain = KeychainStore(accessibility: .systemDefault)
        let entry = "verification_address_draft.\(user.profile.id)"
        VerificationAddressStore.save(line1: "10 Main St", line2: nil, city: "Fairfax", state: "VA", zip: "22030", userId: user.profile.id)
        addTeardownBlock { keychain.delete(account: entry) }
        try load(user, userId: user.profile.id)
        XCTAssertNotNil(keychain.data(account: entry), "an adult's stays")
        try load(user, userId: user.profile.id, isAges13To17: true)
        XCTAssertNil(keychain.data(account: entry))
    }

    // MARK: - An account whose age could not be read

    /// A sign-in where `GET /me` failed: nothing says who the account is for, so nothing asks for an address. A vote held
    /// from before opens Results here.
    func testNothingAsksForAnAddressBeforeTheAgeIsRead() throws {
        let user = try unreadUser()
        let congress = try congressHost(user)
        assertAsksForNoAddress(congress.strings())
        XCTAssertEqual(congress.label(ofIdentifier: "congress.representatives.addAddress"), "Choose district")
        congress.close()

        let votes = FakeBillVotesService()
        votes.singleResult = .success(.voted(.init(vote: .yea, votedAt: Date())))
        try withBillPage(user, votes: votes) { host in
            XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "bill.results.addAddress") != nil }), host.text())
            assertAsksForNoAddress(host.strings())
            XCTAssertEqual(host.label(ofIdentifier: "bill.results.addAddress"), "Choose your state and district")
        }
    }

    /// The editor reads the age before it shows its form, so an adult gets the address form as always and an account for
    /// ages 13 to 17 never does. When it still can't be read, the state and district list is there.
    func testTheEditorReadsTheAgeBeforeItsForm() throws {
        for (isAges13To17, isOnline) in [(false, true), (true, true), (true, false)] {
            let user = try unreadUser()
            let hold = CancellableGate()
            let client = isOnline ? Self.offline(isAges13To17: isAges13To17, hold: hold) : Self.unreachable
            APIClient.$current.withValue(client) {
                let host = AccessibilityTreeText.Host(
                    NavigationStack { LocationEditorView(context: .profile, congressService: FakeCongressService()) { _ in } }.environmentObject(user),
                    settle: 0.4
                )
                defer { host.close() }
                if isOnline {
                    XCTAssertNil(host.label(ofIdentifier: "location.find"), "nothing is asked yet: \(host.text())")
                    XCTAssertNil(host.label(ofIdentifier: "location.chooseDistrict.continue"), host.text())
                    XCTAssertNotNil(host.label(ofIdentifier: "location.cancel"), host.text())
                    hold.open()
                }
                let form = isAges13To17 ? "location.chooseDistrict.continue" : "location.find"
                XCTAssertTrue(host.run(until: { host.label(ofIdentifier: form) != nil }), host.text())
                if isAges13To17 { assertAsksForNoAddress(host.strings()) }
            }
        }
    }

    private static var unreachable: APIClient {
        APIClient(transport: { _ in throw URLError(.notConnectedToInternet) })
    }

    /// An account whose launch read its follows and nothing else, on a phone with no copy of its age answer.
    private func unreadUser() throws -> UserStore {
        let userId = Self.newUserID()
        forget(userId)
        let user = UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())
        try load(user, userId: userId, client: Self.unreachable)
        XCTAssertTrue(user.isAgeNotRead, "precondition")
        return user
    }

    // MARK: - Congress

    func testTheCongressTabAsksForAStateAndDistrict() throws {
        let requests = LocationEditorRequests()
        defer { requests.stop() }
        let host = try congressHost(try loadedUser(isAges13To17: true))
        defer { host.close() }
        assertAsksForNoAddress(host.strings())
        XCTAssertTrue(host.text().contains("Choose your state and district to see who represents you."), host.text())
        XCTAssertTrue(host.text().contains("Choose your state and district to see the members from your state."), host.text())
        for identifier in ["congress.representatives.addAddress", "congress.search.addAddress"] {
            XCTAssertEqual(host.label(ofIdentifier: identifier), "Choose district")
            XCTAssertTrue(host.activate(identifier: identifier), host.text())
        }
        XCTAssertEqual(requests.count, 2)
    }

    /// A district the list of members doesn't have: the words name the district, and VoiceOver hears it in words.
    func testMembersNotFoundNameTheDistrict() throws {
        let host = try congressHost(try loadedUser(state: "GU", district: "At-Large", isAges13To17: true))
        defer { host.close() }
        assertAsksForNoAddress(host.strings())
        XCTAssertTrue(host.text().contains("We couldn't find the members for Guam's at-large district. Check your district."), host.text())
        XCTAssertEqual(host.label(ofIdentifier: "congress.representatives.checkAddress"), "Check district")
    }

    /// The full list, under Mine. No state "ZZ" is in any list of members, the simulator's own copy of it included.
    func testTheListOfMembersAsksForAStateAndDistrict() throws {
        for (state, district, words) in [
            (nil, nil, "Choose your state and district to see who represents you."),
            ("ZZ", "1", "We couldn't find your representatives. Check your district in Profile.")
        ] as [(String?, String?, String)] {
            let user = try loadedUser(state: state, district: district, isAges13To17: true)
            APIClient.$current.withValue(Self.offline(isAges13To17: true)) {
                let host = AccessibilityTreeText.Host(
                    NavigationStack { CongressMembersDirectoryView(initialSelection: .myReps) }.environmentObject(user),
                    size: CGSize(width: 390, height: 1200),
                    settle: 0.5
                )
                defer { host.close() }
                XCTAssertTrue(host.run(until: { host.text().contains(words) }), host.text())
                assertAsksForNoAddress(host.strings())
                XCTAssertEqual(host.label(ofIdentifier: "congress.directory.addAddress"), state == nil ? "Choose district" : nil)
            }
        }
    }

    // MARK: - Profile

    /// Without a district Profile says what choosing one shows; with one it shows the district alone. The Sunday push goes
    /// only to people 18 or older, so its switch is not there; the other kinds are.
    func testProfileHasNoStampNoAddressAndNoWeeklyBriefSwitch() throws {
        for (state, district) in [(nil, nil), ("VA", "11")] as [(String?, String?)] {
            let host = try profileHost(try loadedUser(state: state, district: district, isAges13To17: true))
            defer { host.close() }
            assertAsksForNoAddress(host.strings())
            XCTAssertEqual(
                host.label(ofIdentifier: "profile.location"),
                state == nil ? "Choose your state and district to see your representatives." : "Virginia's 11th district"
            )
            XCTAssertNil(host.label(ofIdentifier: "profile.notifications.weeklyBrief"), host.text())
            for kind in NotificationKind.allCases where kind != .weeklyBrief {
                XCTAssertNotNil(host.label(ofIdentifier: kind.accessibilityIdentifier), "\(kind)")
            }
        }
    }

    /// An adult's address at its limit, then a change to 13 to 17: the notice says that the votes count, so it goes at
    /// once. Back at 18 or older the status is read again, not remembered.
    func testTheAddressNoticeNeverShowsAt13To17() throws {
        let status = StatusBody()
        let client = APIClient(transport: { request in
            guard await request.path == "district-verification" else { throw URLError(.notConnectedToInternet) }
            return await status.data
        })
        let user = try loadedUser(state: "VA", district: "11")
        try APIClient.$current.withValue(client) {
            let host = try profileHost(user, isActive: true)
            defer { host.close() }
            XCTAssertTrue(host.run(until: { host.text().contains(LocationEditorView.addressCappedMessage) }), "precondition: \(host.text())")
            status.json = #"{"verified":false,"status":"self_attested","method":"manual_state_district"}"#

            try load(user, userId: user.profile.id, state: "VA", district: "11", isAges13To17: true)
            XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "profile.location") == "Virginia's 11th district" }), host.text())
            XCTAssertFalse(host.text().contains(LocationEditorView.addressCappedMessage), host.text())
            assertAsksForNoAddress(host.strings())

            try load(user, userId: user.profile.id, state: "VA", district: "11")
            XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "profile.location")?.hasSuffix("District chosen by you") == true }), host.text())
            XCTAssertFalse(host.text().contains(LocationEditorView.addressCappedMessage), host.text())
        }
    }

    // MARK: - The bill page

    /// The bill page before and after a vote. The line under Results is there from the start, the vote goes out as not
    /// counted, and each prompt for a location opens the same list.
    func testTheBillPage() throws {
        let requests = LocationEditorRequests()
        defer { requests.stop() }
        let votes = FakeBillVotesService()
        try withBillPage(try loadedUser(isAges13To17: true), votes: votes) { host in
            XCTAssertTrue(host.run(until: { host.traits(of: "Vote Yea")?.contains(.notEnabled) == false }), host.text())
            let before = host.strings()
            XCTAssertTrue(before.contains(Self.privacyLine), "\(before)")
            XCTAssertTrue(before.contains(Self.resultsLine), "sealed too: \(before)")
            assertSaysNothingCounts(before)

            XCTAssertTrue(host.activate("Vote Yea", settle: 1.0), host.text())
            XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "bill.results.everyone") != nil }), host.text())
            let after = host.strings()
            XCTAssertTrue(after.contains(Self.reasonsLine), "\(after)")
            let results = try XCTUnwrap(after.firstIndex { $0.hasPrefix("Everyone:") }, "\(after)")
            let line = try XCTUnwrap(after.firstIndex(of: Self.resultsLine), "\(after)")
            let reasons = try XCTUnwrap(after.firstIndex(of: BillVoteReasonsSection.title), "\(after)")
            XCTAssertTrue(results < line && line < reasons, "\(after)")
            assertSaysNothingCounts(after)
            XCTAssertFalse(after.contains(Self.notCountedLine), "it could not be counted by voting again: \(after)")
            XCTAssertEqual(votes.setFeedbackCalls.map(\.countedInResults), [false])

            // Results, the map's own-state side and What happens next.
            assertAsksForNoAddress(after)
            XCTAssertEqual(host.label(ofIdentifier: "bill.results.addAddress"), "Choose your state and district")
            XCTAssertTrue(host.activate(identifier: "bill.results.addAddress"), host.text())
            XCTAssertEqual(
                host.label(ofIdentifier: BillAfterVoteSection.addAddressIdentifier),
                "Choose your state and district in Profile to see how your representatives voted."
            )
            XCTAssertTrue(host.activate(identifier: BillAfterVoteSection.addAddressIdentifier), host.text())
            let level = try XCTUnwrap(Self.segmentedControl(in: host.window), "the map's National / Your state control")
            level.selectedSegmentIndex = 1
            level.sendActions(for: .valueChanged)
            XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "bill.results.mapAddAddress") != nil }), host.text())
            XCTAssertEqual(host.label(ofIdentifier: "bill.results.mapAddAddress"), "Choose your state and district in Profile to see your state")
            XCTAssertTrue(host.activate(identifier: "bill.results.mapAddAddress"), host.text())
            XCTAssertEqual(requests.count, 3)
        }
    }

    /// The same page for an adult keeps today's words, and has neither line.
    func testAnAdultsBillPageIsAsBefore() throws {
        let votes = FakeBillVotesService()
        try withBillPage(try loadedUser(), votes: votes) { host in
            XCTAssertTrue(host.run(until: { host.traits(of: "Vote Yea")?.contains(.notEnabled) == false }), host.text())
            XCTAssertTrue(host.strings().contains(Self.adultPrivacyLine), host.text())
            XCTAssertFalse(host.strings().contains(Self.resultsLine), host.text())
            XCTAssertTrue(host.activate("Vote Yea", settle: 1.0), host.text())
            XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "bill.results.everyone") != nil }), host.text())
            XCTAssertTrue(host.strings().contains(VoteReasonPicker.hint), host.text())
            XCTAssertFalse(host.strings().contains(Self.resultsLine), host.text())
            XCTAssertFalse(host.strings().contains(Self.notCountedLine), host.text())
            XCTAssertEqual(host.label(ofIdentifier: "bill.results.addAddress"), "Add your address")
            XCTAssertEqual(votes.setFeedbackCalls.map(\.countedInResults), [true])

            // The same choice again writes nothing.
            XCTAssertTrue(host.activate("Change your vote", settle: 0.5), host.text())
            XCTAssertTrue(host.activate("Vote Yea, your current vote", settle: 0.5), host.text())
            XCTAssertEqual(votes.setFeedbackCalls.count, 1)
        }
    }

    /// Two bills with one text, voted on differently before they were joined: no words say that a vote counts.
    func testAPairOfBillsSaysNothingCounts() throws {
        let votes = FakeBillVotesService()
        votes.batchResult = .success([
            Self.guid: .voted(.init(vote: .yea, votedAt: Date(), countedInResults: false)),
            Self.pairGuid: .voted(.init(vote: .nay, votedAt: Date(), countedInResults: false))
        ])
        for isAges13To17 in [true, false] {
            try withBillPage(try loadedUser(isAges13To17: isAges13To17), votes: votes, isPair: true) { host in
                XCTAssertTrue(host.run(until: { host.label(ofIdentifier: BillVoteBarModel.summaryIdentifier) != nil }), host.text())
                XCTAssertEqual(host.label(ofIdentifier: "bill.vote.companionCaption"), "These bills have identical text.")
                XCTAssertEqual(host.label(ofIdentifier: "bill.vote.companionConflict"), "Before these were combined you also voted Nay on S. 4102.")
                XCTAssertEqual(host.strings().contains(Self.notCountedLine), !isAges13To17, host.text())
                assertSaysNothingCounts(host.strings())
            }
        }
    }

    // MARK: - A vote that isn't counted, at 18 or older

    /// The bill says that its vote isn't counted, and the same choice can be cast again, which counts: the line goes, and
    /// the same choice then writes nothing, as for any vote.
    func testAnAdultCanCastTheSameVoteAgain() throws {
        let votes = FakeBillVotesService()
        votes.singleResult = .success(.voted(.init(vote: .yea, votedAt: Date(timeIntervalSince1970: 1_760_000_000), countedInResults: false)))
        try withBillPage(try loadedUser(state: "VA", district: "11"), votes: votes) { host in
            XCTAssertTrue(host.run(until: { host.strings().contains(Self.notCountedLine) }), host.text())
            XCTAssertFalse(host.strings().contains(Self.resultsLine), host.text())
            XCTAssertTrue(host.activate("Change your vote", settle: 0.5), host.text())
            XCTAssertTrue(host.activate("Vote Yea, your current vote", settle: 1.0), host.text())
            XCTAssertTrue(host.run(until: { !host.strings().contains(Self.notCountedLine) }), host.text())
            XCTAssertEqual(votes.setFeedbackCalls.map(\.feedback), [.yea])
            XCTAssertEqual(votes.setFeedbackCalls.map(\.countedInResults), [true])

            XCTAssertTrue(host.activate("Change your vote", settle: 0.5), host.text())
            XCTAssertTrue(host.activate("Vote Yea, your current vote", settle: 0.5), host.text())
            XCTAssertEqual(votes.setFeedbackCalls.count, 1, "it counts now, so there is nothing to send")
        }
    }

    /// A vote cast at 17 that never reached the server, on an account that is 18 or older now: Try again sends it as it was
    /// cast, so the line stays, and its reasons are not promised a place in the counts.
    func testTryAgainOnAVoteFrom17IsStillNotCounted() throws {
        let votes = FakeBillVotesService()
        votes.setFeedbackError = URLError(.notConnectedToInternet)
        let voteStore = BillVoteStore(cache: BillVoteCache(config: .init(persistenceKey: nil)), service: votes)
        voteStore.accountVotesMayCount = { false }
        let cast = expectation(description: "the vote failed")
        Task { @MainActor in
            await voteStore.setVote(billId: Self.guid, vote: .yea)
            cast.fulfill()
        }
        wait(for: [cast], timeout: 10)
        votes.setFeedbackError = nil

        try withBillPage(try loadedUser(state: "VA", district: "11"), votes: votes, voteStore: voteStore) { host in
            XCTAssertTrue(host.run(until: { host.strings().contains(Self.notCountedLine) }), host.text())
            XCTAssertTrue(host.activate(identifier: BillVoteBarModel.refusalTryAgainIdentifier, settle: 1.0), host.text())
            XCTAssertTrue(host.run(until: { host.label(ofIdentifier: BillVoteBarModel.refusalIdentifier) == nil }), host.text())
            XCTAssertEqual(votes.setFeedbackCalls.map(\.countedInResults), [false, false])
            XCTAssertTrue(host.strings().contains(Self.notCountedLine), host.text())
            XCTAssertTrue(host.strings().contains(Self.reasonsLine), host.text())
        }
    }

    // MARK: - Drawn

    /// At the largest text on a small phone every new line is whole, inside the gutters, and each control that asks for a
    /// location is at least 44 pt tall.
    func testTheLinesAndControlsFitAtTheLargestText() throws {
        for size in [DynamicTypeSize.large, .accessibility5] {
            for (name, view, controls) in try drawnScreens() where !controls.isEmpty {
                let host = AccessibilityTreeText.Host(view.environment(\.dynamicTypeSize, size), size: CGSize(width: 375, height: 4000), settle: 0.4)
                defer { host.close() }
                for control in controls {
                    let frame = try XCTUnwrap(host.frame(of: control), "\(name) \(size) \(control): \(host.text())")
                    XCTAssertGreaterThanOrEqual(frame.minX, 0, "\(name) \(size) \(control)")
                    XCTAssertLessThanOrEqual(frame.maxX, 375, "\(name) \(size) \(control)")
                    if host.traits(of: control)?.contains(.button) == true {
                        XCTAssertGreaterThanOrEqual(frame.height, 44, "\(name) \(size) \(control)")
                    }
                }
            }
        }
    }

    /// Each new state in light and dark, at the default size and the largest, for review.
    func testTheScreensRender() throws {
        for (styleName, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            for (sizeName, size) in [("default", DynamicTypeSize.large), ("AX5", .accessibility5)] {
                for (name, view, _) in try drawnScreens() {
                    let image = try HostedRender.image(
                        view.environment(\.dynamicTypeSize, size),
                        width: 375,
                        height: size == .large ? 900 : 2400,
                        style: style,
                        settle: 0.3
                    )
                    let attachment = XCTAttachment(image: UIImage(cgImage: image))
                    attachment.name = "ages-13-to-17-\(name)-\(styleName)-\(sizeName)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                    XCTAssertGreaterThan(try SnapshotContent.share(of: UIImage(cgImage: image)), SnapshotContent.minimumShare, attachment.name ?? "")
                }
            }
        }
    }

    /// The new states, each with the words or controls whose size and place are checked.
    private func drawnScreens() throws -> [(name: String, view: AnyView, controls: [String])] {
        let user = try loadedUser(isAges13To17: true)
        let stats = try VoteResultsFormattingTests.stats(
            totals: VoteResultsFormattingTests.totals(yea: 706, nay: 451, abstain: 127, yeaPct: 61),
            verified: VoteResultsFormattingTests.totals(yea: 38, nay: 29, abstain: 2, yeaPct: 56.7)
        )
        // In a scroll view, as on their pages, so nothing is squeezed.
        func paper(_ view: some View) -> AnyView {
            AnyView(ScrollView { view }.background(BillboardColors.document))
        }
        func editor(_ saved: LocationEditorResult?) -> AnyView {
            AnyView(NavigationStack {
                LocationEditorView(context: .setup, congressService: FakeCongressService(), onSkip: {}, onSignOut: {}, savedResult: saved) { _ in }
                    .preTabBar()
            }.environmentObject(user))
        }
        func results(_ access: BillResultsAccess, _ stats: BillStatsService.BillStats?, vote: VoteChoice?) -> AnyView {
            paper(BillResultsArea(
                access: access, billStats: stats, isLoadingBillStats: false, billStatsError: nil, userStateCode: "", userDistrictValue: "",
                congress: 119, yourVote: vote, locationAsk: .stateAndDistrict, isAges13To17: true
            ))
        }
        func yourVote(_ standing: BillYourVoteSection.Standing, isAges13To17: Bool, stamp: VoteChoice? = nil) -> AnyView {
            paper(BillYourVoteSection(
                standing: standing, isWatching: false, showsReasonPicker: standing == .voted, selectedReasons: [], reasonVoteType: .yea,
                reasonOrder: VoteReason.offered(for: .yea).sorted { $0.rawValue < $1.rawValue }, onToggleReason: { _ in }, onSetWatch: { _ in },
                isAges13To17: isAges13To17, isVoteNotCounted: !isAges13To17 && standing == .voted, movedRows: .init(stamp: stamp)
            ))
        }
        let saved = LocationEditorResult(
            state: "VA", district: "11", method: .chosenDistrict,
            verification: DistrictVerificationStatus(
                verified: false, status: "self_attested", method: DistrictVerificationStatus.methodManualStateDistrict, verifiedAt: nil,
                resolved: nil, signals: nil, repsSignalEligible: nil, nextStep: nil
            ),
            representatives: [], followedRepresentatives: false
        )
        return [
            ("who-represents-you", editor(nil), ["Who represents you?", "Skip for now", "You can add this later in Profile."]),
            ("district-saved", editor(saved), ["Continue"]),
            ("results", results(.open, stats, vote: .yea), [Self.resultsLine, "Choose your state and district"]),
            ("results-sealed", results(.locked(.notVoted), nil, vote: nil), [Self.resultsLine]),
            ("your-vote", yourVote(.notVoted, isAges13To17: true), [Self.privacyLine]),
            ("your-vote-reasons", yourVote(.voted, isAges13To17: true), [Self.reasonsLine]),
            ("vote-not-counted", yourVote(.voted, isAges13To17: false, stamp: .yea), [Self.notCountedLine]),
            ("congress", paper(YourRepresentativesContent(
                state: .needsLocation, billCounts: nil, historyWindow: .oneWeek, locationAsk: .stateAndDistrict, onAddAddress: {}
            )), ["Choose district"]),
            ("congress-not-found", paper(YourRepresentativesContent(
                state: .notFound(region: "GU at-large"), billCounts: nil, historyWindow: .oneWeek, locationAsk: .stateAndDistrict, onAddAddress: {}
            )), ["Check district"]),
            ("where-you-vote", paper(WhereYouVoteContent(
                summary: .make(state: "VA", district: "11", status: nil, isLoading: false, locationAsk: .stateAndDistrict), onChange: {}
            )), [])
        ]
    }

    // MARK: - Helpers

    private static let guid = "BILLS-119hr4101"
    private static let pairGuid = "BILLS-119s4102"

    /// The one sentence that names an address says that none is asked for.
    private func assertAsksForNoAddress(_ said: [String], _ context: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let asking = said.filter { $0.replacingOccurrences(of: "We don't ask for your address.", with: "").localizedCaseInsensitiveContains("address") }
        XCTAssertEqual(asking, [], context, file: file, line: line)
    }

    private func assertSaysNothingCounts(_ said: [String], file: StaticString = #filePath, line: UInt = #line) {
        for words in ["combined results", "anonymous", "counts once", "one that counts", "national results"] {
            XCTAssertEqual(said.filter { $0.contains(words) }, [], file: file, line: line)
        }
    }

    private static func segmentedControl(in view: UIView) -> UISegmentedControl? {
        if let control = view as? UISegmentedControl { return control }
        return view.subviews.lazy.compactMap { segmentedControl(in: $0) }.first
    }

    /// What `GET /district-verification` answers: an address at its limit until a test changes it.
    @MainActor
    private final class StatusBody {
        var json = #"{"verified":false,"status":"self_attested","method":"address_capped","limitReason":"address_limit"}"#
        var data: Data { Data(json.utf8) }
    }

    /// The Congress tab on My state, with one member from Virginia loaded.
    private func congressHost(_ user: UserStore) throws -> AccessibilityTreeText.Host {
        let congress = FakeCongressService()
        congress.cachedManifest = [CongressMemberManifestItem(dto: UserAPIContractsV1.CongressMemberManifestItem(
            bioguideId: "K000384", name: "Tim Kaine", chamber: "Senate", state: "VA", party: "Democratic", district: nil, depictionImageUrl: nil,
            updatedAt: nil, currentCongressBillsSupportedCount: nil, trackedSponsoredCount: nil, trackedSupportedCount: nil, currentCongressCounts: nil
        ))]
        congress.cacheIsFresh = true
        let scope = "ages-13-to-17-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let tab = NavigationStack { CongressTab(isActive: true, search: .constant(CongressSearchState(text: "", filter: .myState))) }
            .environmentObject(CongressMembersManifestStore(service: congress))
            .environmentObject(AppState())
            .environmentObject(user)
            .environmentObject(BillsStore(bills: [], cacheScope: scope, service: FakeBillsService(), preferencesService: FakePreferencesService()))
        return AccessibilityTreeText.Host(tab, size: CGSize(width: 390, height: 4000), settle: 0.5)
    }

    /// The real Profile tab on fakes. `isActive` reads the district's status, as the app does.
    private func profileHost(_ user: UserStore, isActive: Bool = false) throws -> AccessibilityTreeText.Host {
        let suite = "ages-13-to-17-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let civic = FakeCivicService()
        let profile = NavigationStack {
            ProfileView(isActive: isActive, notificationSettings: NotificationSettingsStore(defaults: defaults, service: FakeDeviceNotificationSettingsService()))
        }
        .environmentObject(AppState())
        .environmentObject(user)
        .environmentObject(CivicProfileStore(service: civic))
        .environmentObject(CivicScoreStore(scope: suite, userDefaults: defaults, service: civic))
        .environmentObject(CongressMembersManifestStore(service: FakeCongressService()))
        let host = AccessibilityTreeText.Host(profile, size: CGSize(width: 390, height: 2400), settle: 0.5)
        XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "profile.notifications.master") != nil }), host.text())
        return host
    }

    /// The real bill page for `user`, whose Results are over the floor with a state to show on the map. `isPair`: the bill
    /// and its companion in the Senate.
    private func withBillPage(
        _ user: UserStore,
        votes: FakeBillVotesService,
        voteStore: BillVoteStore? = nil,
        isPair: Bool = false,
        _ body: (AccessibilityTreeText.Host) throws -> Void
    ) throws {
        let guids = isPair ? [Self.guid, Self.pairGuid] : [Self.guid]
        let bills = guids.map { guid in
            Bill(
                id: UUID.deterministic(from: guid),
                title: "A bill",
                category: "Other",
                soWhat: "",
                storedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-60 * 60)),
                link: "https://www.govinfo.gov/app/details/\(guid)ih",
                billStatus: .new,
                guid: guid,
                userVoted: false,
                isPriority: true
            )
        }
        let scope = "ages-13-to-17-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let service = FakeBillsService()
        service.cachedManifest = []
        service.cachedGroups = isPair ? [BillCompanionGroup(primaryGuid: Self.guid, memberGuids: guids, relationship: "identical")] : []
        let billsStore = BillsStore(bills: bills, cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        let voteStore = voteStore ?? BillVoteStore(cache: BillVoteCache(config: .init(persistenceKey: nil)), service: votes)
        billsStore.connect(voteStore: voteStore)
        voteStore.connect(userStore: user)
        if isPair {
            let restored = expectation(description: "the pair is known")
            Task { @MainActor in
                await billsStore.restoreCachedStateIfNeeded()
                restored.fulfill()
            }
            wait(for: [restored], timeout: 10)
        }

        let state = VoteResultsFormattingTests.totals(yea: 38, nay: 29, abstain: 2, yeaPct: 56.7)
        let stats = Data("""
        {"billId":"\(Self.guid)","totals":\(VoteResultsFormattingTests.totals(yea: 706, nay: 451, abstain: 127, yeaPct: 61)),
         "segments":{"verified":\(state),"selfAttested":\(state)},
         "rollups":{"byState":{"VA":{"state":"VA","totals":\(state),"segments":{"verified":\(state),"selfAttested":\(state)}}},"byDistrict":{}}}
        """.utf8)
        let client = APIClient(transport: { request in
            guard await request.path == "bill-stats" else { throw URLError(.notConnectedToInternet) }
            return stats
        })
        try APIClient.$current.withValue(client) {
            let host = AccessibilityTreeText.Host(
                NavigationStack { BillDetail(billID: bills[0].id) }
                    .environmentObject(billsStore)
                    .environmentObject(voteStore)
                    .environmentObject(AppReadState(scope: .user("ages-13-to-17-tests"), store: InMemoryReadStateStore()))
                    .environmentObject(user)
                    .environmentObject(CongressMembersManifestStore(service: FakeCongressService())),
                size: CGSize(width: 390, height: 9000),
                settle: 0.6
            )
            defer { host.close() }
            try body(host)
        }
        withExtendedLifetime(voteStore) {}
    }
}
