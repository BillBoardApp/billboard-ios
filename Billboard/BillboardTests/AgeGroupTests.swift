import Amplify
import XCTest
@testable import Billboard

/// Accounts for ages 13 to 17 (project decision, 2026-12-23), without any screen: what is sent and read, which accounts
/// are open, and what a server from before the age group does to one.
@MainActor
final class AgeGroupTests: XCTestCase {
    private nonisolated static let answeredAt = "2027-03-01T15:00:00.000Z"
    private nonisolated static let later = "2027-03-02T09:30:00.000Z"

    // MARK: - What is sent

    /// "18 or older" is the only answer that sends `isAdult: true`, and under 18 names no group.
    func testOnlyEighteenOrOlderSendsIsAdult() async throws {
        let cases: [(answer: AgeAnswer, body: NSDictionary)] = [
            (.group(.adult), ["isAdult": true, "ageGroup": "18_plus"]),
            (.group(.ages13To17), ["isAdult": false, "ageGroup": "13_17"]),
            (.under18, ["isAdult": false])
        ]
        for (answer, body) in cases {
            let transport = RecordingTransport()
            transport.responses = [Data(#"{"adultStatus":"self_reported_under18","canWrite":false}"#.utf8)]
            try await APIClient.$current.withValue(transport.client) {
                _ = try await AccountComplianceService.submitAgeAnswer(answer)
            }
            XCTAssertEqual(try jsonObject(transport.requests.first?.body), body, "\(answer)")
        }
    }

    func testAVoteSaysOnlyThatItIsNotCounted() async throws {
        for (counted, body) in [
            (true, ["billId": "BILLS-119hr1", "feedback": "Yea"] as NSDictionary),
            (false, ["billId": "BILLS-119hr1", "feedback": "Yea", "counted": false] as NSDictionary)
        ] {
            let transport = RecordingTransport()
            try await AppAttestManager.$current.withValue(FakeAppAttestManager()) {
                try await APIClient.$current.withValue(transport.client) {
                    try await BillVotesService.setFeedback(billId: "BILLS-119hr1", feedback: .yea, countedInResults: counted)
                }
            }
            XCTAssertEqual(try jsonObject(transport.requests.first?.body), body)
        }
    }

    // MARK: - What is read

    func testAVoteIsCountedUnlessTheServerSaysNot() throws {
        let date = try XCTUnwrap(FlexibleISO8601.parse("2027-03-01T15:05:00.000Z"))
        let single = Data(#"{"feedback":"Yea","votedAt":"2027-03-01T15:05:00.000Z","reasons":[],"counted":false}"#.utf8)
        XCTAssertEqual(
            try BillVotesService.decodeVoteState(from: single),
            .voted(.init(vote: .yea, votedAt: date, countedInResults: false))
        )

        let batch = Data(#"""
        {"votes":[
          {"billId":"BILLS-119hr1","feedback":"Yea","votedAt":"2027-03-01T15:05:00.000Z","reasons":[],"counted":false},
          {"billId":"BILLS-119hr2","feedback":"Nay","votedAt":"2027-03-01T15:05:00.000Z","reasons":[]}
        ]}
        """#.utf8)
        XCTAssertEqual(
            try BillVotesService.decodeBatchVoteStates(from: batch, requestedBillIds: ["BILLS-119hr1", "BILLS-119hr2"]),
            [
                "BILLS-119hr1": .voted(.init(vote: .yea, votedAt: date, countedInResults: false)),
                "BILLS-119hr2": .voted(.init(vote: .nay, votedAt: date))
            ]
        )
    }

    // MARK: - The answer that waits

    func testTheWaitingAnswerKeepsItsGroup() throws {
        let (answers, defaults) = makeAnswers()
        answers.save(.ages13To17, email: "first sign-up")
        answers.save(.adult, email: "second sign-up")

        XCTAssertEqual(answers.waitingAnswer(email: " First sign-up"), WaitingAgeAnswer(group: .ages13To17))
        XCTAssertEqual(answers.waitingAnswer(email: "second sign-up"), WaitingAgeAnswer(group: .adult))
        XCTAssertNil(answers.waitingAnswer(email: "another sign-up"))
        // Apps 1.2 and 1.3 read this place as a yes or no: 13 to 17 must not be a yes there.
        XCTAssertFalse(defaults.bool(forKey: FirstRunStorage.pendingAdultAnswerKey(email: "first sign-up")))

        answers.clear(email: "first sign-up")
        XCTAssertNil(answers.waitingAnswer(email: "first sign-up"))
    }

    func testAYesLeftByAnOlderAppIsEighteenOrOlder() {
        let (answers, defaults) = makeAnswers()
        defaults.set(true, forKey: FirstRunStorage.pendingAdultAnswerKey(email: "first sign-up"))
        XCTAssertEqual(answers.waitingAnswer(email: "first sign-up"), WaitingAgeAnswer(group: .adult))
    }

    // MARK: - Which accounts are open

    func testAnAccountFor13To17IsOpenAndCanSave() async {
        let (store, _) = await makeStore(me: Self.me("self_reported_under18", group: "13_17", canWrite: true))
        XCTAssertEqual(store.ageGroup, .ages13To17)
        XCTAssertFalse(store.isUnderageBlocked)
        XCTAssertTrue(store.canPerformUserWrites)
        XCTAssertFalse(store.requiresAdultAttestation)
        XCTAssertTrue(store.shouldShowOnboarding, "it is asked where it votes")
        XCTAssertNil(store.unsavedAgeAnswer)
    }

    func testTheOtherAccountsStayAsTheyWere() async {
        let (under18, _) = await makeStore(me: Self.me("self_reported_under18", canWrite: false))
        XCTAssertTrue(under18.isUnderageBlocked)
        XCTAssertFalse(under18.canPerformUserWrites)
        XCTAssertNil(under18.ageGroup)

        let (adult, _) = await makeStore(me: Self.me("attested_adult", canWrite: true))
        XCTAssertFalse(adult.isUnderageBlocked)
        XCTAssertTrue(adult.canPerformUserWrites)
        XCTAssertEqual(adult.ageGroup, .adult)

        let (deleting, _) = await makeStore(me: Self.me("self_reported_under18", group: "13_17", canWrite: false, deletion: "in_progress"))
        XCTAssertFalse(deleting.canPerformUserWrites)
        XCTAssertFalse(deleting.isAgeGroupMissingOnServer, "being deleted, not an older server")
    }

    /// The tabs connect the vote store to the account, whose group decides what every vote says.
    func testTheAccountDecidesWhetherItsVotesCount() async {
        for (me, counted) in [
            (Self.me("self_reported_under18", group: "13_17", canWrite: true), false),
            (Self.me("attested_adult", canWrite: true), true),
            (Self.me("unknown", setAt: nil, canWrite: false), true)
        ] {
            let (account, _) = await makeStore(me: me)
            let service = FakeBillVotesService()
            let votes = BillVoteStore(cache: BillVoteCache(config: .init(persistenceKey: nil)), service: service)
            votes.connect(userStore: account)
            await votes.setVote(billId: "BILLS-119hr1", vote: .yea)
            XCTAssertEqual(service.setFeedbackCalls.map(\.countedInResults), [counted], me)
        }
    }

    /// The group comes from the server, so one this app does not know leaves the account closed rather than unread.
    func testAnUnknownGroupIsNoGroup() async {
        let (store, _) = await makeStore(me: Self.me("self_reported_under18", group: "something_new", canWrite: false))
        XCTAssertTrue(store.hasLoadedCompliance)
        XCTAssertTrue(store.isUnderageBlocked)
    }

    // MARK: - A start without a connection

    func testAnAccountFor13To17OpensWithoutAConnection() async {
        let (first, userId) = await makeStore(me: Self.me("self_reported_under18", group: "13_17", canWrite: true))
        XCTAssertFalse(first.isUnderageBlocked)

        let offline = await relaunch(userId: userId, me: nil)
        XCTAssertEqual(offline.compliance.adultStatus, .selfReportedUnder18, "precondition: from this device's copy")
        XCTAssertFalse(offline.hasLoadedCompliance, "precondition: nothing heard from the server")
        XCTAssertFalse(offline.isUnderageBlocked, "not the closed screen")
        XCTAssertTrue(offline.isAges13To17)
        XCTAssertTrue(offline.canPerformUserWrites)
    }

    /// Apps 1.1 to 1.3 kept the status alone, under the same name.
    func testTheCopyAnOlderAppLeftStillReads() async {
        for (status, blocked) in [("attested_adult", false), ("self_reported_under18", true)] {
            let userId = newUserID()
            UserDefaults.standard.set(status, forKey: "\(AccountComplianceStorage.cachedAdultStatusKeyPrefix)\(userId)")
            let store = await relaunch(userId: userId, me: nil)
            XCTAssertEqual(store.isUnderageBlocked, blocked, status)
            XCTAssertEqual(store.canPerformUserWrites, !blocked, status)
            XCTAssertFalse(store.isAges13To17, status)
        }
    }

    // MARK: - A server from before the age group

    /// The same answer, by its date, without its group: an older server is back. The account stays open to read, saves
    /// wait, and nobody is asked again. The server had the group, so it is not sent again either: that would give the
    /// answer a new date, which the person's other phone would read as a new "under 18".
    func testAnOlderServerDoesNotCloseAnAccountFor13To17() async {
        let (_, userId) = await makeStore(me: Self.me("self_reported_under18", group: "13_17", canWrite: true))

        let store = await relaunch(userId: userId, me: Self.me("self_reported_under18", canWrite: false))
        XCTAssertFalse(store.isUnderageBlocked)
        XCTAssertFalse(store.requiresAdultAttestation, "never asked again")
        XCTAssertTrue(store.isAges13To17)
        XCTAssertTrue(store.isAgeGroupMissingOnServer)
        XCTAssertFalse(store.canPerformUserWrites)
        XCTAssertTrue(store.savesWaitForAge)
        XCTAssertNil(store.unsavedAgeAnswer)

        // It holds at the launch after that, and ends when the server knows the group again.
        let again = await relaunch(userId: userId, me: Self.me("self_reported_under18", canWrite: false))
        XCTAssertFalse(again.isUnderageBlocked)
        let restored = await relaunch(userId: userId, me: Self.me("self_reported_under18", group: "13_17", canWrite: true))
        XCTAssertTrue(restored.canPerformUserWrites)
    }

    func testALaterUnder18AnswerIsANewAnswer() async {
        let (_, userId) = await makeStore(me: Self.me("self_reported_under18", group: "13_17", canWrite: true))
        let store = await relaunch(userId: userId, me: Self.me("self_reported_under18", setAt: Self.later, canWrite: false))
        XCTAssertTrue(store.isUnderageBlocked)
        XCTAssertFalse(store.isAges13To17)
        XCTAssertNil(store.unsavedAgeAnswer)
    }

    /// 13 to 17 sent to an older server: it stores "under 18" and answers without the group. That is not saved, and it
    /// must not close the account it was just made for. The answer waits, also over a start from this device's copy, and
    /// goes once a server has the group.
    func testSending13To17ToAnOlderServerIsNotSavedAndDoesNotClose() async {
        let (answers, _) = makeAnswers()
        let email = "sign-up-\(UUID().uuidString)"
        answers.save(.ages13To17, email: email)
        let (store, userId) = await makeStore(me: Self.me("unknown", setAt: nil, canWrite: false), email: email, answers: answers)
        XCTAssertTrue(store.requiresAdultAttestation, "precondition")

        let requests = await send(.group(.ages13To17), from: store, reply: Self.reply("self_reported_under18"), me: Self.me("self_reported_under18", canWrite: false)) { error in
            XCTAssertEqual(error as? AccountComplianceService.ServiceError, .attestationNotApplied)
        }
        XCTAssertEqual(requests, ["adult-attestation", "me"], "no use in asking again and again")
        XCTAssertFalse(store.isUnderageBlocked)
        XCTAssertFalse(store.requiresAdultAttestation)
        XCTAssertFalse(store.canPerformUserWrites)
        store.clearSavedAgeAnswer()
        XCTAssertEqual(store.unsavedAgeAnswer, .ages13To17, "sent again until the server has it")

        let offline = await relaunch(userId: userId, me: nil, email: email, answers: answers)
        XCTAssertFalse(offline.isUnderageBlocked)
        offline.clearSavedAgeAnswer()
        XCTAssertEqual(answers.waitingAnswer(email: email)?.group, .ages13To17, "the copy a launch starts from proves nothing")

        let saved = await relaunch(userId: userId, me: Self.me("self_reported_under18", group: "13_17", canWrite: true), email: email, answers: answers)
        saved.clearSavedAgeAnswer()
        XCTAssertNil(answers.waitingAnswer(email: email))
    }

    // MARK: - Saving an answer

    func testAnAnswerIsSavedOnlyWhenTheServerHasExactlyThatOne() async {
        let stored: [(answer: AgeAnswer, me: String, saved: Bool)] = [
            (.group(.adult), Self.me("attested_adult", canWrite: true), true),
            // An "under 18" reply used to count as success for an adult's answer.
            (.group(.adult), Self.me("self_reported_under18", setAt: Self.later, canWrite: false), false),
            (.group(.adult), Self.me("self_reported_under18", group: "13_17", setAt: Self.later, canWrite: true), false),
            (.group(.ages13To17), Self.me("self_reported_under18", group: "13_17", canWrite: true), true),
            (.group(.ages13To17), Self.me("attested_adult", setAt: Self.later, canWrite: true), false),
            (.under18, Self.me("self_reported_under18", canWrite: false), true),
            (.under18, Self.me("self_reported_under18", group: "13_17", setAt: Self.later, canWrite: true), false)
        ]
        for (answer, me, saved) in stored {
            let (store, _) = await makeStore(me: Self.me("unknown", setAt: nil, canWrite: false))
            let reply = Self.reply(answer.isAdult ? "attested_adult" : "self_reported_under18", group: answer.isAdult ? nil : answer.ageGroup?.rawValue)
            var failure: Error?
            await send(answer, from: store, reply: reply, me: me) { failure = $0 }
            XCTAssertEqual(failure == nil, saved, "\(answer) against \(me)")
        }
    }

    /// Under 13 on an account for 13 to 17 is a new answer, with a new date: it closes the account, at once and at the
    /// next start.
    func testUnder18ClosesAnAccountFor13To17() async {
        let (store, userId) = await makeStore(me: Self.me("self_reported_under18", group: "13_17", canWrite: true))
        let closed = Self.me("self_reported_under18", setAt: Self.later, canWrite: false)
        await send(.under18, from: store, reply: Self.reply("self_reported_under18", setAt: Self.later), me: closed) { XCTFail("\($0)") }
        XCTAssertTrue(store.isUnderageBlocked)

        let offline = await relaunch(userId: userId, me: nil)
        XCTAssertTrue(offline.isUnderageBlocked)
    }

    /// Two answers at once: the server refuses the one that lost, and the app follows what is stored.
    func testAConflictShowsWhatIsStored() async {
        let (store, _) = await makeStore(me: Self.me("unknown", setAt: nil, canWrite: false))
        var failure: Error?
        await send(.group(.adult), from: store, reply: nil, me: Self.me("self_reported_under18", group: "13_17", canWrite: true)) { failure = $0 }
        XCTAssertNotNil(failure)
        XCTAssertTrue(store.isAges13To17)
        XCTAssertFalse(store.requiresAdultAttestation)
    }

    /// The answer given at sign-up counts before the server has it: a vote cast meanwhile must not be counted.
    func testA13To17AnswerThatWaitsMakesTheAccountOne() async {
        let (answers, _) = makeAnswers()
        let email = "sign-up-\(UUID().uuidString)"
        answers.save(.ages13To17, email: email)
        let (store, _) = await makeStore(me: Self.me("unknown", setAt: nil, canWrite: false), email: email, answers: answers)
        XCTAssertTrue(store.isAges13To17)
        XCTAssertFalse(store.canPerformUserWrites)
        XCTAssertEqual(store.unsavedAgeAnswer, .ages13To17)
    }

    /// The account's attributes, its email among them, can fail to load right after the sign-in, and `GET /me` with them.
    /// The answer is then found under the email just signed in with, and a vote cast meanwhile is still not counted.
    func testTheWaitingAnswerIsFoundWithoutTheProfilesEmail() async {
        let (answers, _) = makeAnswers()
        let email = "sign-up-\(UUID().uuidString)"
        answers.save(.ages13To17, email: email)
        let store = await relaunch(userId: newUserID(), me: nil, signInEmail: email, answers: answers)
        XCTAssertEqual(store.profile.email, "", "precondition: the attributes were not read")
        XCTAssertEqual(store.unsavedAgeAnswer, .ages13To17)
        XCTAssertTrue(store.isAges13To17)

        let service = FakeBillVotesService()
        let votes = BillVoteStore(cache: BillVoteCache(config: .init(persistenceKey: nil)), service: service)
        votes.connect(userStore: store)
        await votes.setVote(billId: "BILLS-119hr1", vote: .yea)
        XCTAssertEqual(service.setFeedbackCalls.map(\.countedInResults), [false])

        store.clearForSignOut()
        XCTAssertNil(store.unsavedAgeAnswer, "not the next account's")
    }

    // MARK: - Helpers

    private static func me(_ status: String, group: String? = nil, setAt: String? = answeredAt, canWrite: Bool, deletion: String = "not_requested") -> String {
        let groupField = group.map { #""ageGroup":"\#($0)","# } ?? ""
        let date = setAt.map { "\"\($0)\"" } ?? "null"
        return #"{"adultStatus":"\#(status)",\#(groupField)"adultMethod":null,"adultStatusSetAt":\#(date),"deletionStatus":"\#(deletion)","canWrite":\#(canWrite)}"#
    }

    private static func reply(_ status: String, group: String? = nil, setAt: String = answeredAt) -> String {
        me(status, group: group, setAt: setAt, canWrite: status == "attested_adult" || group != nil)
    }

    private func makeAnswers() -> (AdultAnswerStore, UserDefaults) {
        let suiteName = "age-group-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suiteName) }
        return (AdultAnswerStore(defaults: defaults), defaults)
    }

    /// An account whose files and defaults go in teardown.
    private func newUserID() -> String {
        let userId = "age-group-tests-\(UUID().uuidString)"
        addTeardownBlock { @MainActor in
            UserStore.clearCachedProfile(userId: userId)
            UserDefaults.standard.removeObject(forKey: "\(AccountComplianceStorage.cachedAdultStatusKeyPrefix)\(userId)")
        }
        return userId
    }

    /// A store after its first refresh, with this `GET /me` body.
    private func makeStore(me: String, email: String? = nil, answers: AdultAnswerStore? = nil) async -> (UserStore, String) {
        let userId = newUserID()
        return (await relaunch(userId: userId, me: me, email: email, answers: answers), userId)
    }

    /// The account's next launch: a new store, and `GET /me` answered with `me` (nil: no connection). With `signInEmail` it
    /// is the start after a sign-in whose attributes could not be read.
    private func relaunch(
        userId: String,
        me: String?,
        email: String? = nil,
        signInEmail: String? = nil,
        answers: AdultAnswerStore? = nil
    ) async -> UserStore {
        let store = UserStore(
            preferencesService: StaticPreferencesService(items: []),
            congressService: FakeCongressService(),
            adultAnswerStore: answers ?? makeAnswers().0
        )
        // As the launch does: this device's copy first, then the server.
        store.prepareForRefreshBootstrap(signInEmail: signInEmail)
        store.hydrateCachedProfileIfAvailable(userId: userId)
        let client = APIClient(transport: { _ in
            guard let me else { throw URLError(.notConnectedToInternet) }
            return Data(me.utf8)
        })
        await APIClient.$current.withValue(client) {
            let attributes = email.map { [AuthUserAttribute(.email, value: $0)] } ?? []
            await store.refresh(userId: userId, attributes: signInEmail == nil ? attributes : nil)
        }
        return store
    }

    /// Sends `answer`: `reply` answers the request (nil: a 409), `me` every `GET /me` after it. Returns the paths asked.
    @discardableResult
    private func send(_ answer: AgeAnswer, from store: UserStore, reply: String?, me: String, onError: (Error) -> Void) async -> [String] {
        let transport = RecordingTransport()
        transport.failure = { reply == nil && $0.path == "adult-attestation" ? httpStatusError(409) : nil }
        transport.responses = [reply].compactMap { $0.map { Data($0.utf8) } } + Array(repeating: Data(me.utf8), count: 6)
        await APIClient.$current.withValue(transport.client) {
            do {
                try await store.submitAgeAnswer(answer)
            } catch {
                onError(error)
            }
        }
        return transport.requests.map(\.path)
    }
}
