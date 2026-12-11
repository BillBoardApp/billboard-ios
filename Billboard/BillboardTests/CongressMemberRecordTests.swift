import SwiftUI
import XCTest
@testable import Billboard

/// The member page's record (UX-39d): the backend's fixture and other pages decoded, the roll call's day shown as sent
/// in any time zone, the UX-18 "voted alike" count and its threshold, the requests a visit sends (bounded, and none on
/// a second visit), and INT-11: only the member's public record and the user's own votes, never another account's.
@MainActor
final class CongressMemberRecordTests: XCTestCase {
    private typealias Contract = UserAPIContractsV1.CongressMemberRecord
    private typealias ContractVote = UserAPIContractsV1.CongressMemberRecordVote

    /// billboard-backend contracts/fixtures/entities/congress-member-record.v1.valid.json (backend main a0a9384), with
    /// its cursor replaced by a plainly fake one.
    private static let fixture = Data(#"""
    {
      "bioguideId": "D000001",
      "votes": [
        {
          "billGuid": "BILLS-119hr1285",
          "congress": "119",
          "billType": "hr",
          "billNumber": "1285",
          "title": "Funds grants for rural broadband",
          "chamber": "House",
          "position": "Yea",
          "votedOn": "2026-03-04",
          "actionText": "On passage Passed by the Yeas and Nays: 220 - 210 (Roll no. 61)."
        },
        {
          "billGuid": "BILLS-119hr900",
          "congress": "119",
          "billType": "hr",
          "billNumber": "900",
          "chamber": "House",
          "position": "Not Voting",
          "votedOn": "2026-02-11"
        },
        {
          "billGuid": "BILLS-119hr812",
          "congress": "119",
          "billType": "hr",
          "billNumber": "812",
          "title": "Names a post office",
          "chamber": "House",
          "position": "Present",
          "votedOn": "2026-01-20",
          "actionText": "On motion to suspend the rules and pass the bill Agreed to by the Yeas and Nays: 401 - 2 (Roll no. 18)."
        },
        {
          "billGuid": "BILLS-119hr77",
          "congress": "119",
          "billType": "hr",
          "billNumber": "77",
          "title": "Changes the rules for small farms",
          "chamber": "House",
          "position": "Nay",
          "votedOn": "2025-11-05",
          "actionText": "On passage Failed by the Yeas and Nays: 200 - 215 (Roll no. 301)."
        }
      ],
      "nextCursor": "sample-cursor_page-2",
      "sponsoredBills": [
        {
          "billGuid": "BILLS-120hr12",
          "congress": "120",
          "billType": "hr",
          "billNumber": "12",
          "title": "Extends a school meals program",
          "billStatus": "New",
          "updatedAt": "2027-01-09T15:00:00.000Z"
        },
        {
          "billGuid": "BILLS-119hr1285",
          "congress": "119",
          "billType": "hr",
          "billNumber": "1285",
          "title": "Funds grants for rural broadband",
          "billStatus": "Passed",
          "vetoed": true,
          "updatedAt": "2026-03-10T12:00:00.000Z"
        },
        {
          "billGuid": "BILLS-119hr404",
          "congress": "119",
          "billType": "hr",
          "billNumber": "404"
        }
      ],
      "sponsoredBillCount": 3,
      "sponsoredBillCounts": [
        { "congress": "120", "count": 1 },
        { "congress": "119", "count": 2 }
      ]
    }
    """#.utf8)

    // MARK: - Fixtures

    private func vote(
        _ number: Int,
        _ position: String = "Yea",
        congress: Int = 119,
        chamber: String = "House",
        votedOn: String = "2026-03-04"
    ) -> ContractVote {
        ContractVote(
            billGuid: "BILLS-\(congress)hr\(number)",
            congress: "\(congress)",
            billType: "hr",
            billNumber: "\(number)",
            title: "Bill \(number)",
            chamber: chamber,
            position: position,
            votedOn: votedOn,
            actionText: nil
        )
    }

    private func page(_ votes: [ContractVote], next: String?, first: Bool = true) -> Contract {
        Contract(
            bioguideId: "D000001",
            votes: votes,
            nextCursor: next,
            sponsoredBills: first ? [] : nil,
            sponsoredBillCount: first ? 0 : nil,
            sponsoredBillCounts: first ? [] : nil
        )
    }

    /// `count` pages of `perPage` Yea votes each (bills 1, 2, 3, ... in order), chained by plainly fake cursors.
    private func pages(_ count: Int, perPage: Int = 100) -> [Contract] {
        (0..<count).map { index in
            let votes = (0..<perPage).map { vote(index * perPage + $0 + 1) }
            return page(votes, next: index + 1 < count ? "sample-cursor_page-\(index + 2)" : nil, first: index == 0)
        }
    }

    private func guid(_ number: Int) -> String { "BILLS-119hr\(number)" }

    /// The server's answer to `POST /feedback-batch`: these votes, and no vote on any other bill asked about.
    private func answer(_ votes: [String: VoteType]) -> Result<[String: BillVotesService.RemoteVoteState], Error> {
        .success(votes.mapValues { .voted(BillVotesService.RemoteVote(vote: $0, votedAt: Date(timeIntervalSince1970: 1_780_000_000))) })
    }

    /// A vote store on an in-memory cache, as an account's.
    private func makeVoteStore(_ service: FakeBillVotesService? = nil) -> BillVoteStore {
        BillVoteStore(cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)), service: service ?? FakeBillVotesService())
    }

    private func makeModel(
        _ service: FakeCongressService,
        votes: FakeBillVotesService,
        cache: CongressMemberRecordCache
    ) -> CongressMemberRecordModel {
        CongressMemberRecordModel(bioguideId: "d000001", service: service, votesService: votes, cache: cache)
    }

    // MARK: - Decoding

    /// The backend's fixture, through the service: four votes with all four positions, a cursor, and three sponsored
    /// bills across two Congresses, one vetoed and one without a manifest row yet.
    func testTheBackendFixtureDecodesThroughTheService() async throws {
        let transport = RecordingTransport()
        transport.responses = [Self.fixture]
        let record = try await APIClient.$current.withValue(transport.client) {
            try await CongressService.getCongressMemberRecord(bioguideId: "D000001", limit: 100, cursor: nil)
        }

        XCTAssertEqual(record.bioguideId, "D000001")
        XCTAssertEqual(record.votes.map(\.position), ["Yea", "Not Voting", "Present", "Nay"])
        XCTAssertEqual(record.nextCursor, "sample-cursor_page-2")
        XCTAssertEqual(record.sponsoredBillCount, 3)
        XCTAssertEqual(record.sponsoredBillCounts?.map(\.congress), ["120", "119"])
        XCTAssertEqual(record.sponsoredBillCounts?.map(\.count), [1, 2])

        let votes = record.votes.map(MemberRecordVote.init(dto:))
        XCTAssertEqual(votes[0].number, "H.R. 1285")
        XCTAssertEqual(votes[0].congress, 119)
        XCTAssertEqual(votes[0].title, "Funds grants for rural broadband")
        XCTAssertEqual(votes[0].votedOn, "2026-03-04")
        XCTAssertEqual(votes[0].actionText, "On passage Passed by the Yeas and Nays: 220 - 210 (Roll no. 61).")
        XCTAssertEqual(votes[0].comparableVote, .yea)
        XCTAssertNil(votes[1].title, "no manifest row yet")
        XCTAssertNil(votes[1].actionText)
        XCTAssertNil(votes[1].comparableVote, "Not voting is not compared")
        XCTAssertNil(votes[2].comparableVote, "Present is not compared")
        XCTAssertEqual(votes[3].comparableVote, .nay)
        XCTAssertEqual(Set(votes.map(\.id)).count, 4)

        let bills = (record.sponsoredBills ?? []).map(MemberRecordBill.init(dto:))
        XCTAssertEqual(bills.map(\.number), ["H.R. 12", "H.R. 1285", "H.R. 404"])
        XCTAssertEqual(bills.map(\.congress), [120, 119, 119])
        XCTAssertEqual(bills.map(\.status), [.new, .passed, nil])
        XCTAssertEqual(bills.map(\.vetoed), [false, true, false])
        XCTAssertNil(bills[2].title)
        XCTAssertEqual(CongressMemberRecordModel.billGroups(bills).map(\.congress), [120, 119])
    }

    /// A later page (with a cursor, no sponsored bills) and a member with an empty record.
    func testALaterPageAndAnEmptyMemberDecode() throws {
        let later = try JSONDecoder().decode(Contract.self, from: Data(#"""
        {"bioguideId": "D000001", "nextCursor": "sample-cursor_page-3",
         "votes": [{"billGuid": "BILLS-119s50", "congress": "119", "billType": "s", "billNumber": "50",
                    "chamber": "Senate", "position": "Nay", "votedOn": "2025-06-30"}]}
        """#.utf8))
        XCTAssertEqual(later.nextCursor, "sample-cursor_page-3")
        XCTAssertNil(later.sponsoredBills)
        XCTAssertNil(later.sponsoredBillCounts)
        XCTAssertEqual(MemberRecordVote(dto: later.votes[0]).number, "S. 50")
        XCTAssertEqual(MemberRecordVote(dto: later.votes[0]).id, "BILLS-119s50#Senate")

        let empty = try JSONDecoder().decode(Contract.self, from: Data(#"""
        {"bioguideId": "D000002", "votes": [], "sponsoredBills": [], "sponsoredBillCount": 0, "sponsoredBillCounts": []}
        """#.utf8))
        XCTAssertTrue(empty.votes.isEmpty)
        XCTAssertNil(empty.nextCursor)
        XCTAssertEqual(empty.sponsoredBills?.count, 0)
        XCTAssertEqual(empty.sponsoredBillCount, 0)
    }

    // MARK: - The roll call's day

    /// The day is Congress's (Washington's, with no time or zone) and is shown exactly as sent: under a device time
    /// zone 14 hours ahead of UTC and one 11 hours behind, the row prints "2026-03-04" and draws the same pixels.
    func testTheRollCallDayIsShownAsSentInAFarEastAndAFarWestTimeZone() throws {
        let original = NSTimeZone.default
        addTeardownBlock { NSTimeZone.default = original }
        let contract = try JSONDecoder().decode(Contract.self, from: Self.fixture)

        var images: [Data] = []
        for zone in ["Pacific/Kiritimati", "Pacific/Pago_Pago"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
            let vote = MemberRecordVote(dto: contract.votes[0])
            XCTAssertEqual(vote.votedOn, "2026-03-04", zone)
            XCTAssertEqual(CongressMemberRecordVoteRow.printedDay(vote), "2026-03-04", zone)
            XCTAssertEqual(CongressMemberRecordVoteRow.printedDay(MemberRecordVote(dto: contract.votes[3])), "2025-11-05", zone)

            let renderer = ImageRenderer(
                content: CongressMemberRecordVoteRow(vote: vote, yourVote: .nay)
                    .padding(20)
                    .frame(width: 390)
                    .background(BillboardColors.document)
            )
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.uiImage?.pngData(), zone)
            images.append(image)
            let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
            attachment.name = "member-record-row-\(zone.replacingOccurrences(of: "/", with: "-"))"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertEqual(images[0], images[1], "the row is drawn the same in both time zones")
    }

    // MARK: - Voted alike (UX-18, approved 2026-11-23)

    /// The line needs 3 bills where both voted Yea or Nay: Abstain (yours), Present and Not voting (theirs) are left
    /// out, and only the member's latest roll call on a bill counts.
    func testVotedAlikeNeedsThreeSharedYeaOrNayVotesAndLeavesAbstainOut() {
        let theirs = [
            vote(1, "Yea"),
            vote(2, "Nay"),
            vote(3, "Yea"),
            vote(4, "Present"),
            vote(5, "Not Voting"),
            vote(6, "Yea"),
            // The same bill in the other chamber, older: not counted again.
            vote(1, "Nay", chamber: "Senate", votedOn: "2025-01-10")
        ].map(MemberRecordVote.init(dto:))
        var yours: [String: VoteType] = [guid(1): .yea, guid(2): .yea, guid(4): .yea, guid(5): .nay, guid(6): .abstain]

        XCTAssertNil(CongressMemberRecordModel.votedAlike(votes: theirs) { yours[$0] }, "2 shared votes: no line")

        yours[guid(3)] = .yea
        XCTAssertEqual(
            CongressMemberRecordModel.votedAlike(votes: theirs) { yours[$0] },
            CongressMemberRecordModel.VotedAlike(alike: 2, shared: 3),
            "bills 1, 2 and 3; the Abstain on 6 and Present and Not voting on 4 and 5 are left out"
        )
        XCTAssertEqual(
            CongressMemberRecordCopy.votedAlike(memberName: "Jordan Ellis", alike: 2, shared: 3),
            "You and Jordan Ellis voted alike on 2 of 3 bills."
        )
    }

    /// Through the model: hidden at 2 shared votes, shown at 3.
    func testTheModelShowsTheLineAtThreeSharedVotesNotTwo() async {
        for (yours, expected) in [
            ([guid(1): VoteType.yea, guid(2): .nay], nil as CongressMemberRecordModel.VotedAlike?),
            ([guid(1): .yea, guid(2): .nay, guid(3): .yea], CongressMemberRecordModel.VotedAlike(alike: 2, shared: 3))
        ] {
            let service = FakeCongressService()
            service.recordPages = [page([vote(1), vote(2), vote(3), vote(4, "Present")], next: nil)]
            let votes = FakeBillVotesService()
            votes.batchResult = answer(yours)
            let store = makeVoteStore()
            let model = makeModel(service, votes: votes, cache: CongressMemberRecordCache())

            await model.load()
            await model.readYourVotes(voteStore: store)

            XCTAssertTrue(model.votedAlikeIsKnown)
            XCTAssertEqual(model.votedAlike(voteStore: store), expected, "\(yours.count) votes")
        }
    }

    // MARK: - Requests

    /// A member with 3 pages: 3 record requests of 100 votes each, chained by the cursor, then one
    /// `POST /feedback-batch` for all 300 bills. A second visit in the session sends nothing and shows the same line.
    func testThreePagesSendThreeRecordRequestsAndOneFeedbackBatchAndASecondVisitNone() async {
        let service = FakeCongressService()
        service.recordPages = pages(3)
        let votes = FakeBillVotesService()
        votes.batchResult = answer([guid(1): .yea, guid(2): .yea, guid(3): .nay])
        let store = makeVoteStore()
        let cache = CongressMemberRecordCache()

        let first = makeModel(service, votes: votes, cache: cache)
        await first.load()
        await first.readYourVotes(voteStore: store)

        XCTAssertEqual(service.recordRequests, [
            .init(bioguideId: "D000001", limit: 100, cursor: nil),
            .init(bioguideId: "D000001", limit: 100, cursor: "sample-cursor_page-2"),
            .init(bioguideId: "D000001", limit: 100, cursor: "sample-cursor_page-3")
        ])
        XCTAssertEqual(votes.batchRequests.count, 1)
        XCTAssertEqual(Set(votes.batchRequests[0]), Set((1...300).map(guid)))
        XCTAssertEqual(first.record.votes.count, 300)
        XCTAssertEqual(first.shownVotes.count, 10)
        XCTAssertEqual(first.votedAlike(voteStore: store), .init(alike: 2, shared: 3))

        let second = makeModel(service, votes: votes, cache: cache)
        await second.load()
        await second.readYourVotes(voteStore: store)

        XCTAssertEqual(service.recordRequests.count, 3, "no record request on the second visit")
        XCTAssertEqual(votes.batchRequests.count, 1, "no feedback-batch on the second visit")
        XCTAssertEqual(second.votedAlike(voteStore: store), .init(alike: 2, shared: 3))
        XCTAssertEqual(votes.singleRequests, [], "no single vote reads")
    }

    /// A record of 12 pages: 10 record requests, never more, and the line is hidden rather than undercounted, though
    /// the 1,000 bills read hold 3 shared votes. The user's votes on them take 2 calls of 500 at most.
    func testARecordPastTenPagesShowsNoLineAndSendsNoMoreThanTenRecordRequests() async {
        let service = FakeCongressService()
        service.recordPages = pages(12)
        let votes = FakeBillVotesService()
        votes.batchResult = answer([guid(1): .yea, guid(2): .yea, guid(3): .yea])
        let store = makeVoteStore()
        let cache = CongressMemberRecordCache()
        let model = makeModel(service, votes: votes, cache: cache)

        await model.load()
        await model.readYourVotes(voteStore: store)

        XCTAssertEqual(service.recordRequests.count, 10)
        XCTAssertEqual(model.record.votes.count, 1000)
        XCTAssertNotNil(model.record.nextCursor)
        XCTAssertEqual(votes.batchRequests.map(\.count), [500, 500])
        XCTAssertFalse(model.votedAlikeIsKnown)
        XCTAssertNil(model.votedAlike(voteStore: store), "more than 10 pages: no line")
        XCTAssertEqual(model.yourVote(on: guid(1), voteStore: store), .yea, "the rows still say You voted")

        let again = makeModel(service, votes: votes, cache: cache)
        await again.load()
        await again.readYourVotes(voteStore: store)
        XCTAssertEqual(service.recordRequests.count, 10, "a second visit reads no page")
        XCTAssertEqual(votes.batchRequests.count, 2)
        XCTAssertNil(again.votedAlike(voteStore: store))
    }

    /// Past the 10 pages read for "voted alike", Show more reads one page at a time, and only the new page's bills are
    /// asked about.
    func testShowMorePastTheTenPagesReadsTheNextPageOnly() async {
        let service = FakeCongressService()
        service.recordPages = pages(12, perPage: 1)
        let votes = FakeBillVotesService()
        let store = makeVoteStore()
        let model = makeModel(service, votes: votes, cache: CongressMemberRecordCache())

        await model.load()
        await model.readYourVotes(voteStore: store)
        XCTAssertEqual(service.recordRequests.count, 10)
        XCTAssertEqual(model.shownVotes.count, 10)
        XCTAssertTrue(model.hasMoreVotes)

        await model.showMoreVotes()
        XCTAssertEqual(service.recordRequests.count, 11)
        XCTAssertEqual(service.recordRequests.last?.cursor, "sample-cursor_page-11")
        XCTAssertEqual(model.shownVotes.count, 11)

        await model.readYourVotes(voteStore: store)
        XCTAssertEqual(votes.batchRequests.last, [guid(11)])
        XCTAssertEqual(votes.batchRequests.count, 2)
    }

    /// A failed first page is the page's error; Try again reads it.
    func testAFailedFirstPageFailsAndTryAgainLoadsIt() async {
        let service = FakeCongressService()
        service.recordError = FakeServiceError()
        let model = makeModel(service, votes: FakeBillVotesService(), cache: CongressMemberRecordCache())

        await model.load()
        XCTAssertEqual(model.phase, .failed)

        service.recordError = nil
        service.recordPages = [page([vote(1)], next: nil)]
        await model.retry()
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(model.record.votes.count, 1)
        XCTAssertEqual(service.recordRequests.count, 2)
    }

    /// The session's copy lasts an hour: after that the record is read again.
    func testTheRecordIsReadAgainAfterAnHour() async {
        var now = Date(timeIntervalSince1970: 1_780_000_000)
        let cache = CongressMemberRecordCache(clock: { now })
        let service = FakeCongressService()
        service.recordPages = [page([vote(1)], next: nil)]

        await makeModel(service, votes: FakeBillVotesService(), cache: cache).load()
        now += 59 * 60
        await makeModel(service, votes: FakeBillVotesService(), cache: cache).load()
        XCTAssertEqual(service.recordRequests.count, 1)

        now += 2 * 60
        await makeModel(service, votes: FakeBillVotesService(), cache: cache).load()
        XCTAssertEqual(service.recordRequests.count, 2)
    }

    /// A page that stays in the navigation stack (the member page under a bill) and shows again: within the hour it
    /// sends nothing; after the hour it reads the record again from the first page, and the user's votes with it.
    func testAPageShownAgainAfterAnHourReadsTheRecordAndYourVotesAgain() async {
        var now = Date(timeIntervalSince1970: 1_780_000_000)
        let cache = CongressMemberRecordCache(clock: { now })
        let service = FakeCongressService()
        service.recordPages = [page([vote(1), vote(2), vote(3)], next: nil)]
        let votes = FakeBillVotesService()
        votes.batchResult = answer([guid(1): .yea, guid(2): .yea, guid(3): .yea])
        let store = makeVoteStore()
        let model = makeModel(service, votes: votes, cache: cache)
        await model.load()
        await model.readYourVotes(voteStore: store)
        XCTAssertEqual(model.votedAlike(voteStore: store), .init(alike: 3, shared: 3))

        now += 59 * 60
        await model.load()
        XCTAssertFalse(model.needsYourVotes)
        XCTAssertEqual(service.recordRequests.count, 1, "shown again within the hour: no request")
        XCTAssertEqual(votes.batchRequests.count, 1)

        // A new roll call since, on a fourth bill.
        service.recordPages = [page([vote(4, "Nay"), vote(1), vote(2), vote(3)], next: nil)]
        votes.batchResult = answer([guid(1): .yea, guid(2): .yea, guid(3): .yea, guid(4): .yea])
        now += 2 * 60
        await model.load()
        XCTAssertEqual(service.recordRequests.map(\.cursor), [nil, nil], "read again from the first page")
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(model.record.readAt, now)
        XCTAssertEqual(model.record.votes.map(\.guid), [guid(4), guid(1), guid(2), guid(3)])
        XCTAssertEqual(model.shownVotes.count, 4)
        XCTAssertNil(model.votedAlike(voteStore: store), "the line waits for the user's votes on the new read")
        XCTAssertTrue(model.needsYourVotes)

        await model.readYourVotes(voteStore: store)
        XCTAssertEqual(votes.batchRequests.count, 2)
        XCTAssertEqual(Set(votes.batchRequests[1]), Set((1...4).map(guid)))
        XCTAssertEqual(model.votedAlike(voteStore: store), .init(alike: 3, shared: 4))
    }

    /// Leaving the page while page 3 is out cancels the read: the 2 pages read are kept for the session. A new visit
    /// reads on from page 3, and the page shown again takes what that visit read and sends nothing. 6 record
    /// requests in all (10 at most), and one `POST /feedback-batch`.
    func testLeavingThePageMidReadKeepsThePagesReadAndTheNextVisitReadsOn() async {
        let service = FakeCongressService()
        service.recordPages = pages(5)
        service.holdRecord = (cursor: "sample-cursor_page-3", gate: CancellableGate())
        let votes = FakeBillVotesService()
        let store = makeVoteStore()
        let cache = CongressMemberRecordCache()
        let model = makeModel(service, votes: votes, cache: cache)

        let visit = Task { await model.load() }
        await waitUntil { service.recordRequests.count == 3 }
        visit.cancel()
        await visit.value

        XCTAssertEqual(cache.record(for: "D000001")?.pagesRead, 2, "the 2 pages read are kept")
        XCTAssertEqual(model.record.votes.count, 200)
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertFalse(model.isReadingPages)
        XCTAssertFalse(model.pageFailed, "a cancelled read is no failure")

        service.holdRecord = nil
        let next = makeModel(service, votes: votes, cache: cache)
        await next.load()
        await next.readYourVotes(voteStore: store)
        XCTAssertEqual(service.recordRequests.map(\.cursor), [
            nil, "sample-cursor_page-2", "sample-cursor_page-3",
            "sample-cursor_page-3", "sample-cursor_page-4", "sample-cursor_page-5"
        ])
        XCTAssertEqual(next.record.votes.count, 500)
        XCTAssertNil(next.record.nextCursor)
        XCTAssertTrue(next.votedAlikeIsKnown)

        await model.load()
        await model.readYourVotes(voteStore: store)
        XCTAssertEqual(service.recordRequests.count, 6, "the page shown again sends nothing")
        XCTAssertEqual(model.record.pagesRead, 5)
        XCTAssertEqual(votes.batchRequests.map(\.count), [500])
    }

    /// The page shown again before its cancelled read has ended: the new read waits for that one (sending nothing
    /// meanwhile), then reads on from where it stopped, rather than stopping for the visit. The user's votes likewise:
    /// a read while one is out waits for it.
    func testAPageShownAgainBeforeItsCancelledReadEndsReadsOnAfterIt() async {
        let service = FakeCongressService()
        service.recordPages = pages(5)
        service.holdRecord = (cursor: "sample-cursor_page-3", gate: CancellableGate())
        let model = makeModel(service, votes: FakeBillVotesService(), cache: CongressMemberRecordCache())

        let left = Task { await model.load() }
        await waitUntil { service.recordRequests.count == 3 }
        let shownAgainEnded = Flag()
        let shownAgain = Task {
            await model.load()
            shownAgainEnded.isSet = true
        }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(shownAgainEnded.isSet, "it waits for the read out")
        XCTAssertEqual(service.recordRequests.count, 3, "one read at a time")
        XCTAssertTrue(model.isReadingPages)

        service.holdRecord = nil
        left.cancel()
        await left.value
        await shownAgain.value
        XCTAssertEqual(service.recordRequests.map(\.cursor), [
            nil, "sample-cursor_page-2", "sample-cursor_page-3",
            "sample-cursor_page-3", "sample-cursor_page-4", "sample-cursor_page-5"
        ])
        XCTAssertEqual(model.record.pagesRead, 5)
        XCTAssertNil(model.record.nextCursor)
        XCTAssertFalse(model.isReadingPages)

        let votes = FakeBillVotesService()
        let hold = Gate()
        votes.holdBatchFetch = hold
        let store = makeVoteStore()
        let withVotes = makeModel(service, votes: votes, cache: CongressMemberRecordCache())
        service.recordPages = pages(1)
        await withVotes.load()
        let firstRead = Task { await withVotes.readYourVotes(voteStore: store) }
        await waitUntil { votes.batchRequests.count == 1 }
        let secondReadEnded = Flag()
        let secondRead = Task {
            await withVotes.readYourVotes(voteStore: store)
            secondReadEnded.isSet = true
        }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(secondReadEnded.isSet, "it waits for the read out")
        hold.open()
        await firstRead.value
        await secondRead.value
        XCTAssertEqual(votes.batchRequests.count, 1, "nothing left to ask")
        XCTAssertTrue(withVotes.votedAlikeIsKnown)
    }

    /// Sign-out and account deletion empty the session's records and the account's votes read with them.
    func testSignOutEmptiesTheSessionsRecords() throws {
        let cache = CongressMemberRecordCache.shared
        let bioguideId = "T000001"
        let store = makeVoteStore()
        cache.store(CongressMemberRecordCache.Record(pagesRead: 1, readAt: cache.clock()), for: bioguideId)
        cache.store(CongressMemberRecordCache.YourVotes(account: store, asked: [guid(1)], votes: [guid(1): .yea]), for: bioguideId)
        XCTAssertNotNil(cache.record(for: bioguideId))

        let suite = "CongressMemberRecordTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        UserLocalDataPurge.purge(userId: "record-cache-test", defaults: defaults)

        XCTAssertNil(cache.record(for: bioguideId))
        XCTAssertEqual(cache.yourVotes(for: bioguideId, voteStore: store).asked, [])
    }

    // MARK: - Your vote

    /// "You voted" only for a real vote: the server's answer, or a newer vote in the vote store (Abstain included);
    /// never for a bill without a vote, nor for a vote not saved yet.
    func testYouVotedComesOnlyFromARealVote() async {
        let service = FakeCongressService()
        service.recordPages = [page([vote(1), vote(2), vote(3), vote(4)], next: nil)]
        let votes = FakeBillVotesService()
        votes.batchResult = answer([guid(1): .yea, guid(2): .abstain])
        let storeService = FakeBillVotesService()
        let store = makeVoteStore(storeService)
        let model = makeModel(service, votes: votes, cache: CongressMemberRecordCache())
        await model.load()
        await model.readYourVotes(voteStore: store)

        XCTAssertEqual(model.yourVote(on: guid(1), voteStore: store), .yea)
        XCTAssertEqual(model.yourVote(on: guid(2), voteStore: store), .abstain)
        XCTAssertNil(model.yourVote(on: guid(3), voteStore: store))

        _ = await store.submitVote(billId: guid(1), vote: .nay)
        XCTAssertEqual(model.yourVote(on: guid(1), voteStore: store), .nay, "the vote made since wins")

        storeService.setFeedbackError = URLError(.notConnectedToInternet)
        _ = await store.submitVote(billId: guid(3), vote: .yea)
        XCTAssertEqual(store.unsavedVote(for: guid(3)), .yea)
        XCTAssertNil(model.yourVote(on: guid(3), voteStore: store), "a vote not saved yet is not shown")

        XCTAssertEqual(CongressMemberRecordCopy.yourVote(.yea), "You voted Yea")
        XCTAssertEqual(CongressMemberRecordCopy.yourVote(.nay), "You voted Nay")
        XCTAssertEqual(CongressMemberRecordCopy.yourVote(.abstain), "You abstained")
    }

    // MARK: - INT-11

    /// Only the member's public record and the user's own votes are read: the record route and the user's own
    /// `POST /feedback-batch`, nothing else. Another account on the phone (its own vote store) never sees the first
    /// account's votes from the session's copy: it reads its own.
    func testNoOtherUsersDataAppears() async {
        let service = FakeCongressService()
        service.recordPages = [page([vote(1), vote(2), vote(3)], next: nil)]
        let votes = FakeBillVotesService()
        votes.batchResult = answer([guid(1): .yea, guid(2): .yea, guid(3): .yea])
        let cache = CongressMemberRecordCache()
        let firstAccount = makeVoteStore()
        let model = makeModel(service, votes: votes, cache: cache)
        await model.load()
        await model.readYourVotes(voteStore: firstAccount)
        XCTAssertEqual(model.votedAlike(voteStore: firstAccount), .init(alike: 3, shared: 3))

        let secondAccount = makeVoteStore()
        XCTAssertNil(model.yourVote(on: guid(1), voteStore: secondAccount), "the first account's vote")
        XCTAssertNil(model.votedAlike(voteStore: secondAccount))

        votes.batchResult = answer([:])
        let next = makeModel(service, votes: votes, cache: cache)
        await next.load()
        await next.readYourVotes(voteStore: secondAccount)
        XCTAssertEqual(votes.batchRequests.count, 2, "the second account reads its own votes")
        XCTAssertNil(next.yourVote(on: guid(1), voteStore: secondAccount))
        XCTAssertNil(next.votedAlike(voteStore: secondAccount), "no shared votes")

        XCTAssertEqual(service.recordRequests.count, 1, "the record is public: read once for both")
        XCTAssertEqual(service.manifestRequestCount, 0)
        XCTAssertEqual(votes.singleRequests, [])
        XCTAssertEqual(votes.setFeedbackCalls, [])
    }

    // MARK: - Copy

    /// The approved copy (approved 2026-11-23, and the 2026-11-26 answers for the per-Congress subhead and the Present and Not voting
    /// VoiceOver lines), and the row labels VoiceOver reads.
    func testCopyAndSpokenRows() {
        typealias Copy = CongressMemberRecordCopy
        XCTAssertEqual(Copy.howTheyVotedTitle, "How they voted")
        XCTAssertEqual(Copy.howTheyVotedCaption, "Their latest roll-call vote on each bill in Billboard, newest first.")
        XCTAssertEqual(Copy.noVotes, "No roll-call votes on bills in Billboard yet.")
        XCTAssertEqual(Copy.theirBillsTitle, "Their bills")
        XCTAssertEqual(Copy.noBills, "No sponsored bills in Billboard yet.")
        XCTAssertEqual(Copy.couldNotLoadTitle, "Couldn't load their votes and bills")
        XCTAssertEqual(Copy.couldNotLoadMessage, "Check your connection and try again.")
        XCTAssertEqual(Copy.tryAgain, "Try again")
        XCTAssertEqual(Copy.showMore, "Show more")
        XCTAssertEqual(Copy.sponsoredSubhead(congress: 120), "Bills they sponsored in the 120th Congress, in Billboard.")
        XCTAssertEqual(Copy.sponsoredSubhead(congress: 119), "Bills they sponsored in the 119th Congress, in Billboard.")

        XCTAssertEqual(
            Copy.spokenVoteRow(number: "H.R. 1285", congressTag: nil, title: "Funds grants for rural broadband", position: "Yea", yourVote: .nay),
            "House bill 1285, Funds grants for rural broadband. They voted Yea. You voted Nay."
        )
        XCTAssertEqual(
            Copy.spokenVoteRow(number: "H.R. 812", congressTag: nil, title: "Names a post office", position: "Present", yourVote: nil),
            "House bill 812, Names a post office. They voted Present."
        )
        XCTAssertEqual(
            Copy.spokenVoteRow(number: "H.R. 900", congressTag: nil, title: nil, position: "Not Voting", yourVote: nil),
            "House bill 900. Not voting."
        )
        XCTAssertEqual(
            Copy.spokenVoteRow(number: "S. 50", congressTag: "118th", title: "Changes a rule", position: "Nay", yourVote: .abstain),
            "Senate bill 50, 118th Congress, Changes a rule. They voted Nay. You abstained."
        )
        XCTAssertEqual(
            Copy.spokenBillRow(number: "H.R. 12", title: "Extends a school meals program", stamp: "New"),
            "House bill 12, Extends a school meals program. New."
        )
        XCTAssertEqual(Copy.spokenBillRow(number: "H.R. 404", title: nil, stamp: nil), "House bill 404.")

        // No judging word for a position (approved 2026-11-23).
        for position in ["Yea", "Nay", "Present", "Not Voting"] {
            let spoken = Copy.spokenPosition(position).lowercased()
            for judging in ["missed", "absent", "skipped", "failed to"] {
                XCTAssertFalse(spoken.contains(judging), "\(position): \(spoken)")
            }
        }
    }

    /// Their bills by Congress, newest first, each Congress's bills in the route's order; a bill with no Congress last.
    func testTheirBillsGroupByCongressNewestFirst() {
        func bill(_ guid: String, _ congress: Int?) -> MemberRecordBill {
            MemberRecordBill(guid: guid, congress: congress, typeCode: "hr", number: guid, title: nil, status: nil, vetoed: false)
        }
        let groups = CongressMemberRecordModel.billGroups([
            bill("a", 119), bill("b", 120), bill("c", nil), bill("d", 119), bill("e", 120)
        ])
        XCTAssertEqual(groups.map(\.congress), [120, 119, nil])
        XCTAssertEqual(groups.map { $0.bills.map(\.guid) }, [["b", "e"], ["a", "d"], ["c"]])
    }

    /// Lets other tasks run until `condition` holds (at most 1,000 turns).
    private func waitUntil(_ condition: () -> Bool) async {
        var turns = 0
        while !condition(), turns < 1_000 {
            turns += 1
            await Task.yield()
        }
    }
}

/// Set from inside a task, read by the test.
@MainActor
private final class Flag {
    var isSet = false
}
