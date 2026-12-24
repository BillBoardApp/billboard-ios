import XCTest
@testable import Billboard

/// Votes that results never count (project decision, 2026-12-23): every vote cast in an account for ages 13 to 17 says
/// so when it is sent, whenever that is, and a vote sent again never starts to count by itself.
@MainActor
final class VoteCountedMarkTests: XCTestCase {
    private let billId = "BILLS-119hr1"
    private let service = FakeBillVotesService()

    // MARK: - Votes cast in an account for ages 13 to 17

    func testEveryVoteAndReasonsChangeSaysItIsNotCounted() async {
        let store = makeStore()
        store.accountVotesMayCount = { false }
        await store.setVote(billId: billId, vote: .yea)
        await store.updateReasons(billId: billId, vote: .yea, reasons: [.education])
        await store.setVote(billId: billId, vote: .nay)
        XCTAssertEqual(sentMarks, [false, false, false])
    }

    func testAnAdultsVotesSayNothing() async {
        let store = makeStore()
        await store.setVote(billId: billId, vote: .yea)
        await store.updateReasons(billId: billId, vote: .yea, reasons: [.education])
        XCTAssertEqual(sentMarks, [true, true])
    }

    // MARK: - A vote not saved yet, after the change to 18 or older

    /// The vote fails at 17. The account becomes one for people 18 or older and the app starts again: Try again, the
    /// automatic resend and a change of reasons all send it as it was cast.
    func testAnUnsavedVoteKeepsHowItWasCast() async throws {
        let (defaults, key) = try savedDefaults()
        service.setFeedbackError = URLError(.notConnectedToInternet)
        let first = makeStore(defaults: defaults, key: key)
        first.accountVotesMayCount = { false }
        let cast = await first.submitVote(billId: billId, vote: .yea)
        XCTAssertEqual(cast, .unconfirmed)

        let relaunch = makeStore(defaults: defaults, key: key)
        relaunch.accountVotesMayCount = { true }
        await relaunch.updateReasons(billId: billId, vote: .yea, reasons: [.education])
        let retry = await relaunch.submitVote(billId: billId, vote: .yea, isResend: true)
        XCTAssertEqual(retry, .unconfirmed)

        service.setFeedbackError = nil
        let sent = await relaunch.submitVote(billId: billId, vote: .yea, isResend: true)
        XCTAssertEqual(sent, .stored)
        XCTAssertEqual(sentMarks, [false, false, false, false])

        // Sent and stored: its reasons still go with it as it was cast.
        await relaunch.updateReasons(billId: billId, vote: .yea, reasons: [.healthcare])
        XCTAssertEqual(sentMarks.last, false)
    }

    /// The bills store's own resend, once the phone is back online.
    func testTheAutomaticResendKeepsHowTheVoteWasCast() async throws {
        let (billsStore, store, scope) = await makeCompanionStore(bills: [companionTestBill(billId)], groups: [], votes: service)
        store.accountVotesMayCount = { false }
        service.setFeedbackError = URLError(.notConnectedToInternet)
        let bill = try XCTUnwrap(billsStore.bills.first)
        let cast = await billsStore.submitVote(billID: bill.id, vote: .yea, watch: nil)?.value
        XCTAssertEqual(cast, .unconfirmed)

        store.accountVotesMayCount = { true }
        service.setFeedbackError = nil
        service.batchResult = .success([billId: .notVoted])
        let results = await billsStore.resendUnsavedVotesOnce()
        XCTAssertEqual(results, [billId: .stored])
        XCTAssertEqual(sentMarks, [false, false])
        await settleBillsCache(scope: scope)
    }

    /// Voting again is a new vote: it counts once the account is for people 18 or older.
    func testVotingAgainAt18OrOlderCounts() async {
        let store = makeStore()
        store.accountVotesMayCount = { false }
        await store.setVote(billId: billId, vote: .yea)
        store.accountVotesMayCount = { true }
        await store.setVote(billId: billId, vote: .yea)
        await store.updateReasons(billId: billId, vote: .yea, reasons: [.education])
        XCTAssertEqual(sentMarks, [false, true, true])
    }

    /// An adult's vote that waits when the account becomes one for ages 13 to 17 goes out as not counted.
    func testAWaitingVoteOfAnAccountThatIsNow13To17IsNotCounted() async {
        let store = makeStore()
        service.setFeedbackOutcomes = [URLError(.timedOut)]
        await store.setVote(billId: billId, vote: .yea)
        store.accountVotesMayCount = { false }
        _ = await store.submitVote(billId: billId, vote: .yea, isResend: true)
        XCTAssertEqual(sentMarks, [true, false])
    }

    /// A mark saved by an app from before the field is a counted vote.
    func testAMarkFromAnOlderAppIsCounted() throws {
        let old = Data(#"{"vote":"yea","sentAt":700000000,"reasons":[],"autoResent":false}"#.utf8)
        XCTAssertTrue(try JSONDecoder().decode(BillVoteCache.UnsavedVote.self, from: old).countedInResults)
        let row = Data(#"{"vote":"yea","votedAt":700000000,"cachedAt":700000000}"#.utf8)
        XCTAssertTrue(try JSONDecoder().decode(BillVote.self, from: row).countedInResults)
    }

    // MARK: - The server's rows

    /// A vote read as not counted keeps the mark through a change of reasons and a refused new vote.
    func testAVoteReadAsNotCountedStaysSo() async {
        let store = makeStore()
        await read([billId: .voted(.init(vote: .yea, votedAt: Date(timeIntervalSince1970: 1_000), countedInResults: false))], in: store)
        await store.updateReasons(billId: billId, vote: .yea, reasons: [.education])
        XCTAssertEqual(sentMarks, [false])

        service.setFeedbackOutcomes = [backendError("VOTE_DAILY_LIMIT")]
        let refused = await store.submitVote(billId: billId, vote: .nay)
        XCTAssertEqual(refused, .rolledBack(restored: .voted(.yea)))
        _ = await store.submitVote(billId: billId, vote: .yea, isResend: true)
        XCTAssertEqual(sentMarks, [false, true, false], "back to the vote from before, as it was")
    }

    /// The same choice cast again so that it counts, not saved yet: the old row, still not counted, does not confirm it,
    /// and the new row does.
    func testTheOldRowDoesNotConfirmAVoteCastAgainToCount() async {
        let store = makeStore()
        let old = Date(timeIntervalSince1970: 1_000)
        await read([billId: .voted(.init(vote: .yea, votedAt: old, countedInResults: false))], in: store)
        service.setFeedbackError = URLError(.timedOut)
        await store.setVote(billId: billId, vote: .yea)
        XCTAssertEqual(store.unsavedVotes, [billId: .yea], "precondition")

        await read([billId: .voted(.init(vote: .yea, votedAt: old, countedInResults: false))], in: store)
        XCTAssertEqual(store.unsavedVotes, [billId: .yea], "the server still holds the earlier vote")
        await read([billId: .voted(.init(vote: .yea, votedAt: old))], in: store)
        XCTAssertEqual(store.unsavedVotes, [:])
    }

    // MARK: - A new age answer

    /// A new answer can take votes out on the server, so the rows held here are read again. The first answer this app sees
    /// changes nothing when the rows were read after it, nor does the same one again.
    func testANewAgeAnswerReadsTheVotesAgain() async throws {
        let (defaults, key) = try savedDefaults()
        let store = makeStore(defaults: defaults, key: key)
        await store.setVote(billId: billId, vote: .yea)
        await store.followAgeAnswer(setAt: nil)
        await store.followAgeAnswer(setAt: "2026-03-01T15:00:00.000Z")
        await store.followAgeAnswer(setAt: "2026-03-01T15:00:00.000Z")
        XCTAssertEqual(service.batchRequests, [], "nothing to read again")

        // The next launch hears of a later answer, given on another phone. One vote is not saved yet.
        let relaunch = makeStore(defaults: defaults, key: key)
        service.setFeedbackError = URLError(.timedOut)
        await relaunch.setVote(billId: "BILLS-119hr2", vote: .nay)
        service.batchResult = .success([billId: .voted(.init(vote: .yea, votedAt: Date(), countedInResults: false))])
        await relaunch.followAgeAnswer(setAt: "2027-03-05T15:00:00.000Z")
        XCTAssertEqual(service.batchRequests, [[billId]])
        XCTAssertEqual(relaunch.vote(for: billId), .voted(.yea))
        XCTAssertEqual(relaunch.unsavedVotes, ["BILLS-119hr2": .nay], "a vote not saved yet stays")

        service.setFeedbackError = nil
        await relaunch.updateReasons(billId: billId, vote: .yea, reasons: [.education])
        XCTAssertEqual(sentMarks.last, false, "the row says it is not counted now")
    }

    /// Rows an older app left, read before the first answer this app hears of: an account marked as under 18 that said 18
    /// or older in this app. Its votes may be out of results, and each bill says so, so they are read again.
    func testRowsFromBeforeTheFirstAnswerAreReadAgain() async throws {
        let (defaults, key) = try savedDefaults()
        // From the clock, because the cache drops rows by their age.
        let setAt = ISO8601DateFormatter().string(from: Date())
        let answeredAt = try XCTUnwrap(FlexibleISO8601.parse(setAt))
        let cache = BillVoteCache(config: .init(persistenceKey: key), defaults: defaults)
        cache.setVoted(billId: billId, vote: .yea, votedAt: answeredAt, now: answeredAt.addingTimeInterval(-60))
        cache.setVoted(billId: "BILLS-119hr2", vote: .nay, votedAt: answeredAt, now: answeredAt.addingTimeInterval(60))
        let store = makeStore(defaults: defaults, key: key)
        service.batchResult = .success([billId: .voted(.init(vote: .yea, votedAt: Date(), countedInResults: false))])
        await store.followAgeAnswer(setAt: setAt)
        XCTAssertEqual(service.batchRequests, [[billId]], "the one read since the answer stands")
        await store.updateReasons(billId: billId, vote: .yea, reasons: [.education])
        XCTAssertEqual(sentMarks, [false])
    }

    /// A vote that isn't counted may have been cast again on another phone, and count now: its bill page reads the row
    /// again, once the account's votes may count.
    func testAVoteThatIsNotCountedIsReadAgainWhenItsBillOpens() async {
        let store = makeStore()
        await read([billId: .voted(.init(vote: .yea, votedAt: Date(timeIntervalSince1970: 1_000), countedInResults: false))], in: store)
        service.singleResult = .success(.voted(.init(vote: .yea, votedAt: Date(timeIntervalSince1970: 2_000))))
        store.accountVotesMayCount = { false }
        await store.fetchVoteIfNeeded(for: billId, revalidateNotVoted: true)
        XCTAssertEqual(service.singleRequests, [], "none of an account's votes count at 13 to 17")

        store.accountVotesMayCount = { true }
        await store.fetchVoteIfNeeded(for: billId)
        XCTAssertEqual(service.singleRequests, [], "only its bill page asks")
        await store.fetchVoteIfNeeded(for: billId, revalidateNotVoted: true)
        await store.fetchVoteIfNeeded(for: billId, revalidateNotVoted: true)
        XCTAssertEqual(service.singleRequests, [billId], "a counted vote is not read again")
        await store.updateReasons(billId: billId, vote: .yea, reasons: [.education])
        XCTAssertEqual(sentMarks, [true])
    }

    /// Without a connection the rows still go, so none is sent as counted by mistake: the bill page reads its own.
    func testRowsThatCannotBeReadAgainAreUnknown() async throws {
        let (defaults, key) = try savedDefaults()
        let store = makeStore(defaults: defaults, key: key)
        await store.followAgeAnswer(setAt: "a")
        await store.setVote(billId: billId, vote: .yea)
        service.batchResult = .failure(URLError(.notConnectedToInternet))
        await store.followAgeAnswer(setAt: "b")
        XCTAssertEqual(store.vote(for: billId), .unknown)
        XCTAssertNil(store.lastError)
    }

    // MARK: - Helpers

    /// What each vote write said, in order: false for `counted: false`.
    private var sentMarks: [Bool] { service.setFeedbackCalls.map(\.countedInResults) }

    private func makeStore() -> BillVoteStore {
        BillVoteStore(cache: BillVoteCache(config: .init(persistenceKey: nil)), service: service)
    }

    private func makeStore(defaults: UserDefaults, key: String) -> BillVoteStore {
        BillVoteStore(cache: BillVoteCache(config: .init(persistenceKey: key), defaults: defaults), service: service)
    }

    private func savedDefaults() throws -> (defaults: UserDefaults, key: String) {
        let suiteName = "VoteCountedMarkTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suiteName) }
        return (defaults, "BillVoteCache.v1.counted-tests-\(UUID().uuidString)")
    }

    private func read(_ rows: [String: BillVotesService.RemoteVoteState], in store: BillVoteStore) async {
        service.batchResult = .success(rows)
        await store.refreshVotes(for: Array(rows.keys))
    }
}
