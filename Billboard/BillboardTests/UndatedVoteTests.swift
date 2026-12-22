import SwiftUI
import XCTest
@testable import Billboard

/// A vote the server stored before votes were timed has no `votedAt`: `GET /feedback` and `POST /feedback-batch` send
/// it as null. It is a vote all the same, so the bill page shows it with Results open, as Updates does, without a date:
/// the app never makes one up. A vote with no time is never taken as later than a vote made here.
@MainActor
final class UndatedVoteTests: XCTestCase {
    private nonisolated static let guid = "BILLS-119hr4100"

    /// The server's answer for a vote with no time, as the app decodes it.
    private func undated(_ vote: VoteType) throws -> BillVotesService.RemoteVoteState {
        try BillVotesService.decodeVoteState(
            from: Data(#"{"feedback":"\#(vote.feedbackValue)","votedAt":null,"reasons":[]}"#.utf8)
        )
    }

    private func makeStore(_ service: FakeBillVotesService) -> BillVoteStore {
        BillVoteStore(cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)), service: service)
    }

    private func openBill() -> Bill {
        Bill(
            id: UUID.deterministic(from: Self.guid),
            title: "Bill \(Self.guid)",
            category: "Other",
            soWhat: "",
            storedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-60 * 60)),
            link: "https://www.govinfo.gov/app/details/BILLS-119hr4100ih",
            billStatus: .new,
            guid: Self.guid,
            userVoted: false,
            isPriority: true
        )
    }

    // MARK: - The two reads

    func testTheSingleReadKeepsAVoteWithNoTime() throws {
        for vote in [VoteType.yea, .nay, .abstain] {
            for time in [#","votedAt":null"#, "", #","votedAt":"""#, #","votedAt":"not a time""#] {
                let body = #"{"feedback":"\#(vote.feedbackValue)"\#(time),"reasons":[]}"#
                guard case .voted(let row) = try BillVotesService.decodeVoteState(from: Data(body.utf8)) else {
                    XCTFail("a stored vote: \(body)")
                    continue
                }
                XCTAssertEqual(row.vote, vote, body)
                XCTAssertNil(row.votedAt, "no time is made up: \(body)")
            }
        }
        for body in ["{}", #"{"feedback":null,"votedAt":null}"#, #"{"feedback":"Maybe","votedAt":null}"#] {
            XCTAssertEqual(try BillVotesService.decodeVoteState(from: Data(body.utf8)), .notVoted, body)
        }
    }

    func testTheBatchReadKeepsAVoteWithNoTime() throws {
        let votes = #"""
        [{"billId":"A","feedback":"Yea","votedAt":null,"reasons":[]},
         {"billId":"B","feedback":"Abstain","reasons":[]},
         {"billId":"C","feedback":"Nay","votedAt":"2026-09-20T12:00:00Z","reasons":[]},
         {"billId":"D","feedback":null,"votedAt":null}]
        """#
        for body in [votes, #"{"votes":\#(votes)}"#] {
            let states = try BillVotesService.decodeBatchVoteStates(
                from: Data(body.utf8),
                requestedBillIds: ["A", "B", "C", "D", "E"]
            )
            guard case .voted(let yea)? = states["A"], case .voted(let abstain)? = states["B"], case .voted(let nay)? = states["C"] else {
                return XCTFail("three stored votes: \(states)")
            }
            XCTAssertEqual(yea.vote, .yea)
            XCTAssertNil(yea.votedAt)
            XCTAssertEqual(abstain.vote, .abstain)
            XCTAssertNil(abstain.votedAt)
            XCTAssertEqual(nay.vote, .nay)
            XCTAssertEqual(nay.votedAt, ISO8601DateFormatter().date(from: "2026-09-20T12:00:00Z"))
            XCTAssertEqual(states["D"], .notVoted)
            XCTAssertEqual(states["E"], .notVoted)
        }
    }

    // MARK: - The vote store

    /// Opening the bill replaces the "not voted" an earlier build kept for it, and the next launch still has the vote,
    /// with no time.
    func testOpeningABillFindsItsVoteWithNoTimeAndKeepsIt() async throws {
        let suiteName = "UndatedVoteTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suiteName) }
        let config = BillVoteCache.Config(persistenceKey: "BillVoteCache.v1.undated-tests")
        for vote in [VoteType.yea, .nay, .abstain] {
            let cache = BillVoteCache(config: config, defaults: defaults)
            cache.setNotVoted(billId: Self.guid)
            let service = FakeBillVotesService()
            service.singleResult = .success(try undated(vote))
            let store = BillVoteStore(cache: cache, service: service)

            await store.fetchVoteIfNeeded(for: Self.guid, reportError: false, revalidateNotVoted: true)

            XCTAssertEqual(store.heldVote(for: Self.guid), vote)
            XCTAssertEqual(store.vote(for: Self.guid), vote.countsAsVote ? .voted(vote) : .notVoted)
            XCTAssertNil(store.heldVoteDate(for: Self.guid), "\(vote): no date")
            XCTAssertEqual(store.abstainedGuids, vote == .abstain ? [Self.guid] : [])

            let next = BillVoteStore(cache: BillVoteCache(config: config, defaults: defaults), service: FakeBillVotesService())
            XCTAssertEqual(next.heldVote(for: Self.guid), vote, "the next launch")
            XCTAssertNil(next.heldVoteDate(for: Self.guid), "\(vote): still no date")
        }
    }

    /// A row saved with a time by an earlier build loads as it was, beside one without.
    func testRowsSavedWithATimeStillLoad() throws {
        let suiteName = "UndatedVoteTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suiteName) }
        let key = "BillVoteCache.v1.undated-tests"
        let votedAt = Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate - 86_400).rounded())
        let seconds = votedAt.timeIntervalSinceReferenceDate
        let saved = #"""
        {"A":{"voted":{"_0":{"vote":"yea","votedAt":\#(seconds),"cachedAt":\#(seconds)}}},
         "B":{"voted":{"_0":{"vote":"nay","cachedAt":\#(seconds)}}}}
        """#
        defaults.set(Data(saved.utf8), forKey: key)

        let cache = BillVoteCache(config: BillVoteCache.Config(persistenceKey: key), defaults: defaults)

        XCTAssertEqual(cache.votedRow(for: "A"), BillVote(vote: .yea, votedAt: votedAt, cachedAt: votedAt))
        XCTAssertEqual(cache.votedRow(for: "B"), BillVote(vote: .nay, votedAt: nil, cachedAt: votedAt))
    }

    /// The Bills list's own read keeps the votes with no time too, so their cards leave the list on a new phone.
    func testTheListsReadKeepsVotesWithNoTime() async throws {
        let service = FakeBillVotesService()
        service.batchResult = .success(["A": try undated(.yea), "B": try undated(.abstain), "C": .notVoted])
        let store = makeStore(service)

        await store.readListedVotes([["A"], ["B"], ["C"]])

        XCTAssertEqual(store.vote(for: "A"), .voted(.yea))
        XCTAssertEqual(store.abstainedGuids, ["B"])
        XCTAssertEqual(store.vote(for: "C"), .unknown)
    }

    // MARK: - Beside a vote made here

    /// A vote with no time never replaces a vote being sent, whichever left first, the read or the vote.
    func testAVoteWithNoTimeNeverReplacesAVoteBeingSent() async throws {
        let sending = Gate()
        let reading = Gate()
        let service = FakeBillVotesService()
        service.batchResult = .success([Self.guid: try undated(.nay)])
        service.holdSetFeedback = sending
        service.holdBatchFetch = reading
        let store = makeStore(service)

        let read = Task { await store.refreshVotes(for: [Self.guid]) }
        for _ in 0..<500 where service.batchRequests.isEmpty { await Task.yield() }
        let write = Task { await store.submitVote(billId: Self.guid, vote: .yea) }
        for _ in 0..<500 where service.setFeedbackCalls.isEmpty { await Task.yield() }
        reading.open()
        let rows = await read.value
        XCTAssertEqual(rows, [:], "the read's answer came while the vote was out")
        XCTAssertEqual(store.vote(for: Self.guid), .voted(.yea))
        XCTAssertNotNil(store.heldVoteDate(for: Self.guid))

        await store.refreshVotes(for: [Self.guid])
        XCTAssertEqual(service.batchRequests.count, 1, "a bill with a vote out is not read")
        sending.open()
        let result = await write.value
        XCTAssertEqual(result, .stored)
        XCTAssertEqual(store.vote(for: Self.guid), .voted(.yea))
    }

    /// A vote not saved yet: another vote with no time is an older one, so it leaves the vote shown, not saved and due
    /// its automatic resend. The same vote with no time confirms it, as an older dated one does.
    func testAVoteWithNoTimeIsNeverLaterThanAVoteNotSavedYet() async throws {
        let service = FakeBillVotesService()
        service.setFeedbackError = URLError(.notConnectedToInternet)
        let store = makeStore(service)
        var replaced: [VoteType] = []
        store.onUnsavedVoteReplaced = { _, vote in replaced.append(vote) }
        _ = await store.submitVote(billId: Self.guid, vote: .yea)

        for older in [VoteType.nay, .abstain] {
            service.batchResult = .success([Self.guid: try undated(older)])
            let rows = await store.refreshVotes(for: [Self.guid])
            XCTAssertEqual(rows, [:], "\(older): left as it is")
            XCTAssertEqual(store.vote(for: Self.guid), .voted(.yea), "\(older)")
            XCTAssertEqual(store.unsavedVotes, [Self.guid: .yea], "\(older)")
            XCTAssertEqual(store.votesAwaitingAutomaticResend().map(\.vote), [.yea], "\(older)")
        }

        service.batchResult = .success([Self.guid: try undated(.yea)])
        await store.refreshVotes(for: [Self.guid])
        XCTAssertEqual(store.unsavedVotes, [:], "the server holds the Yea")
        XCTAssertEqual(store.vote(for: Self.guid), .voted(.yea))
        XCTAssertEqual(replaced, [])
    }

    /// After an "updated" push dropped the app's copy of a vote not saved yet, the server's row decides, also one with no
    /// time.
    func testAfterAPushAVoteWithNoTimeIsTheBillsVote() async throws {
        let service = FakeBillVotesService()
        service.setFeedbackError = URLError(.timedOut)
        let store = makeStore(service)
        _ = await store.submitVote(billId: Self.guid, vote: .yea)
        store.clearVote(for: Self.guid)

        service.batchResult = .success([Self.guid: try undated(.nay)])
        let rows = await store.refreshVotes(for: [Self.guid])

        XCTAssertEqual(rows, [Self.guid: .voted(.nay)])
        XCTAssertEqual(store.vote(for: Self.guid), .voted(.nay))
        XCTAssertNil(store.heldVoteDate(for: Self.guid))
        XCTAssertEqual(store.unsavedVotes, [:])
    }

    /// A refused change goes back to the vote with no time in both stores, and neither gives it the time of the change:
    /// the stamp would carry today's date and Search would list it as voted on in the last 30 days.
    func testARefusedChangeRestoresAVoteWithNoTimeWithoutADate() async throws {
        let votes = FakeBillVotesService()
        votes.singleResult = .success(try undated(.yea))
        let bill = openBill()
        let (store, voteStore, scope) = await makeCompanionStore(bills: [bill], groups: [], votes: votes)
        await voteStore.fetchVoteIfNeeded(for: Self.guid)
        XCTAssertEqual(voteStore.vote(for: Self.guid), .voted(.yea), "precondition")

        votes.setFeedbackError = backendError("VOTE_DAILY_LIMIT")
        let result = await store.submitVote(billID: bill.id, vote: .nay, watch: nil)?.value

        XCTAssertEqual(result, .rolledBack(restored: .voted(.yea)))
        XCTAssertEqual(voteStore.vote(for: Self.guid), .voted(.yea))
        XCTAssertNil(voteStore.heldVoteDate(for: Self.guid))
        XCTAssertEqual(store.bill(for: bill.id)?.userVote, .yea)
        XCTAssertNil(store.bill(for: bill.id)?.lastVotedAt)
        await settleBillsCache(scope: scope)
    }

    /// Updates compares a held vote's time with the list's: a vote with no time is not one made since, so the row keeps
    /// what the server sent.
    func testAVoteWithNoTimeIsNotNewerThanTheUpdatesList() async throws {
        let votes = FakeBillVotesService()
        votes.singleResult = .success(try undated(.yea))
        let bill = openBill()
        let (store, voteStore, scope) = await makeCompanionStore(bills: [bill], groups: [], votes: votes)
        await voteStore.fetchVoteIfNeeded(for: Self.guid)

        XCTAssertEqual(store.heldVote(forBillGUID: Self.guid), .yea)
        XCTAssertFalse(store.heldVoteIsUnsaved(forBillGUID: Self.guid, listLoadedAt: .distantPast))
        await settleBillsCache(scope: scope)
    }

    // MARK: - The bill page

    /// The page of a bill whose vote has no time: "You voted Yea" with no date, no vote buttons, and Results open.
    func testTheBillPageShowsAVoteWithNoTimeAndOpensResults() throws {
        for (vote, words) in [(VoteType.yea, "You voted Yea"), (.abstain, "You abstained")] {
            let votes = FakeBillVotesService()
            votes.singleResult = .success(try undated(vote))
            let bill = openBill()
            let scope = "undated-vote-page-tests-\(UUID().uuidString)"
            addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
            let service = FakeBillsService()
            service.cachedManifest = []
            // Built here, not with the async `makeCompanionStore`: the hosted page needs the main run loop, which an
            // async test holds.
            let store = BillsStore(bills: [bill], cacheScope: scope, service: service, preferencesService: FakePreferencesService())
            let voteStore = makeStore(votes)
            store.connect(voteStore: voteStore)
            let transport = RecordingTransport()
            transport.failure = { _ in URLError(.notConnectedToInternet) }
            APIClient.$current.withValue(transport.client) {
                let host = AccessibilityTreeText.Host(
                    NavigationStack { BillDetail(billID: bill.id) }
                        .environmentObject(store)
                        .environmentObject(voteStore)
                        .environmentObject(AppReadState(scope: .user("undated-vote-tests"), store: InMemoryReadStateStore()))
                        .environmentObject(UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService()))
                        .environmentObject(CongressMembersManifestStore(service: FakeCongressService())),
                    size: CGSize(width: 390, height: 9000),
                    settle: 0.6
                )
                defer { host.close() }
                XCTAssertTrue(
                    host.run(until: { host.label(ofIdentifier: BillVoteBarModel.summaryIdentifier) != nil }),
                    "\(vote): the stamp: \(host.text())"
                )
                XCTAssertEqual(host.label(ofIdentifier: BillVoteBarModel.summaryIdentifier), words, "with no date")
                XCTAssertFalse(host.strings().contains("Vote Nay"), "\(vote): not asked for a vote: \(host.text())")
                XCTAssertNil(host.label(ofIdentifier: SealedTally.resultsIdentifier), "\(vote): Results are open: \(host.text())")
                XCTAssertTrue(host.run(until: { transport.requests.contains { $0.path == "bill-stats" } }), "\(vote): Results are asked for")
            }
            withExtendedLifetime(voteStore) {}
        }
    }

    /// On an updated bill an Abstain with no time is older than the update, as one of unknown age always was, so the bar
    /// asks for a vote again.
    func testAnAbstainWithNoTimeDoesNotAnswerAnUpdate() async throws {
        let service = FakeBillVotesService()
        service.singleResult = .success(try undated(.abstain))
        let store = makeStore(service)
        await store.fetchVoteIfNeeded(for: Self.guid)

        XCTAssertNil(BillVoteBarModel.shownChoice(
            pending: nil,
            counted: nil,
            held: store.heldVote(for: Self.guid),
            mode: .updatedOnly,
            heldVotedAt: store.heldVoteDate(for: Self.guid),
            billUpdatedAt: Date.distantPast
        ))
    }
}
