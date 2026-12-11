import Combine
import Foundation

/// What the member pages have read of members' records this session (UX-39d), so a second visit to a member sends no
/// request: the pages of each member's record (public facts), and the signed-in user's own votes on the bills in it,
/// kept for the account whose vote store asked. Held in memory only and emptied at sign-out and account deletion
/// (`UserLocalDataPurge`). A member's record is reused for an hour: a page that shows after that (a new visit, or the
/// page shown again on the way back from a bill) reads it again from the first page. A page that stays on screen
/// keeps what it read.
@MainActor
final class CongressMemberRecordCache {
    static let shared = CongressMemberRecordCache()

    /// How long a member's record (and the user's votes read with it) is reused.
    static let maxAge: TimeInterval = 60 * 60

    /// The pages read of one member's record, in the order the route sent them.
    struct Record: Equatable {
        var votes: [MemberRecordVote] = []
        /// The cursor for the next page; nil once the last page is read.
        var nextCursor: String?
        var pagesRead = 0
        /// From the first page.
        var sponsoredBills: [MemberRecordBill] = []
        var readAt: Date
    }

    /// The user's own votes on a member's bills, from `POST /feedback-batch`, for the account whose vote store asked:
    /// the store is held weakly and compared by identity, so after a sign-out the next account (with its own store)
    /// never reads them.
    struct YourVotes {
        weak var account: BillVoteStore?
        /// The bills the server was asked about and answered.
        var asked: Set<String> = []
        /// The user's vote on each of those bills that has one (Abstain included).
        var votes: [String: VoteType] = [:]
    }

    private var records: [String: Record] = [:]
    private var yourVotes: [String: YourVotes] = [:]
    let clock: () -> Date

    init(clock: @escaping () -> Date = Date.init) {
        self.clock = clock
    }

    /// The member's record read this session, or nil when none was read or it is older than `maxAge` (then it and the
    /// user's votes read with it are dropped).
    func record(for bioguideId: String) -> Record? {
        guard let record = records[bioguideId] else { return nil }
        guard clock().timeIntervalSince(record.readAt) < Self.maxAge else {
            records[bioguideId] = nil
            yourVotes[bioguideId] = nil
            return nil
        }
        return record
    }

    func store(_ record: Record, for bioguideId: String) {
        records[bioguideId] = record
    }

    /// The user's votes read for this member for the account of `voteStore`; empty for any other account.
    func yourVotes(for bioguideId: String, voteStore: BillVoteStore) -> YourVotes {
        if let entry = yourVotes[bioguideId], entry.account === voteStore { return entry }
        return YourVotes(account: voteStore)
    }

    func store(_ votes: YourVotes, for bioguideId: String) {
        yourVotes[bioguideId] = votes
    }

    /// Drops every record and every account's votes (sign-out and account deletion).
    func removeAll() {
        records = [:]
        yourVotes = [:]
    }
}

/// One read at a time, in turn. A call that finds a read out waits for it to end, then takes its turn: a page shown
/// again before its cancelled read has ended reads on after that read, rather than stopping for the visit.
@MainActor
private final class ReadTurns {
    private(set) var isTaken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Returns once the turn is this call's.
    func take() async {
        guard isTaken else {
            isTaken = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Hands the turn to the call that has waited longest, or frees it.
    func release() {
        if waiting.isEmpty {
            isTaken = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// A member page's record (UX-39d): How they voted and Their bills, from `GET /congress-member-record`, and the UX-18
/// "voted alike" line, worked out on the device.
///
/// Every request is bounded. The record is read 100 votes a page (the route's largest), the first page at once; then
/// on, up to 10 pages in all, so "voted alike" can count up to 1,000 bills. The user's own votes on those bills come
/// from `POST /feedback-batch`, at most 500 bills a call (the server reads no more), so two calls at most. Neither the
/// vote cache (500 rows from 90 days) nor `GET /account-data/votes` (throttled for all users together) is the source.
/// Both reads are kept for the session (`CongressMemberRecordCache`), so a second visit within the hour sends nothing.
/// A record longer than 10 pages hides the line rather than undercount it; Show more then reads on a page at a time.
///
/// INT-11: the page shows only the member's public record and the user's own votes. No other user's vote, count or
/// result is read or shown.
@MainActor
final class CongressMemberRecordModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        /// The first page could not be read: "Couldn't load their votes and bills" with Try again.
        case failed
        case loaded
    }

    /// The votes asked for a page: the route's largest.
    static let pageLimit = 100
    /// The pages read for "voted alike" (1,000 votes).
    static let votedAlikePageLimit = 10
    /// The bills one `POST /feedback-batch` reads.
    static let feedbackBatchLimit = 500
    /// Rows shown at first, and added by each Show more.
    static let rowsStep = 10
    /// The fewest shared Yea and Nay votes the line needs (approved 2026-11-23).
    static let votedAlikeMinimum = 3

    let bioguideId: String

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var record = CongressMemberRecordCache.Record(readAt: .distantPast)
    /// A page of the record is being read (the first, the pages for "voted alike", or one for Show more).
    @Published private(set) var isReadingPages = false
    /// The latest read of a later page failed: Show more says so, with Try again.
    @Published private(set) var pageFailed = false
    /// The user's own votes on the record's bills, as the server answered for this account.
    @Published private(set) var yourVotes = CongressMemberRecordCache.YourVotes()
    @Published private(set) var shownVoteCount = rowsStep
    @Published private(set) var shownBillCount = rowsStep

    private let service: any CongressServicing
    private let votesService: any BillVotesServicing
    private let cache: CongressMemberRecordCache
    /// The record's pages are read one at a time (`isReadingPages` says when one is out), and so are the user's votes.
    private let pageTurns = ReadTurns()
    private let yourVotesTurns = ReadTurns()

    init(
        bioguideId: String,
        service: (any CongressServicing)? = nil,
        votesService: (any BillVotesServicing)? = nil,
        cache: CongressMemberRecordCache? = nil
    ) {
        self.bioguideId = bioguideId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.service = service ?? CongressService.Live()
        self.votesService = votesService ?? BillVotesService.Live()
        self.cache = cache ?? .shared
    }

    // MARK: - Reading the record

    /// Reads the record: the first page, then on to 10 pages for "voted alike", each page shown as it comes. A record
    /// read this session is not read again within the hour, and one cut short (the page was left) is read on from
    /// where it stopped. After the hour, the page that shows again reads it again from the first page, and the user's
    /// votes with it. A call made while a read is out (the page shown again before its cancelled read has ended)
    /// waits for that read, then reads on.
    func load() async {
        await pageTurns.take()
        isReadingPages = true
        defer { endPageRead() }
        guard !Task.isCancelled else { return }
        if let cached = cache.record(for: bioguideId) {
            if cached.readAt > record.readAt {
                // Another visit's read, or a newer one than this page's: shown from the top.
                startOver()
                record = cached
                phase = .loaded
            } else if cached.readAt == record.readAt, cached.pagesRead > record.pagesRead {
                // The same read, taken further by another visit.
                record = cached
            }
        } else if phase == .loaded {
            // Read an hour ago or more (the session's copy is gone): read again from the first page.
            startOver()
        }
        if phase != .loaded {
            phase = .loading
            guard await readPage() else { return }
        }
        while record.nextCursor != nil, record.pagesRead < Self.votedAlikePageLimit {
            guard await readPage() else { return }
        }
    }

    /// Ends a read of the record's pages: the next call waiting takes its turn, or no read is out.
    private func endPageRead() {
        pageTurns.release()
        if !pageTurns.isTaken {
            isReadingPages = false
        }
    }

    /// Forgets an older read of the record: its pages, the user's votes read with them, the rows shown and Show
    /// more's failure.
    private func startOver() {
        record = CongressMemberRecordCache.Record(readAt: .distantPast)
        yourVotes = CongressMemberRecordCache.YourVotes()
        shownVoteCount = Self.rowsStep
        shownBillCount = Self.rowsStep
        pageFailed = false
        phase = .loading
    }

    /// Try again after the first page failed.
    func retry() async {
        guard phase == .failed else { return }
        await load()
    }

    /// Reads the page after those held (the first when none is) and adds it to the record and the session's copy.
    /// False when the read failed or was cancelled. A failed first page is the page's error; a failed later page is
    /// Show more's.
    private func readPage() async -> Bool {
        let isFirst = record.pagesRead == 0
        guard isFirst || record.nextCursor != nil else { return false }
        pageFailed = false
        do {
            let page = try await service.getCongressMemberRecord(
                bioguideId: bioguideId,
                limit: Self.pageLimit,
                cursor: isFirst ? nil : record.nextCursor
            )
            var next = isFirst ? Self.firstRecord(from: page, readAt: cache.clock()) : record
            if !isFirst {
                let held = Set(next.votes.map(\.id))
                next.votes += page.votes.map(MemberRecordVote.init(dto:)).filter { !held.contains($0.id) }
            }
            next.nextCursor = page.nextCursor
            next.pagesRead += 1
            record = next
            cache.store(next, for: bioguideId)
            if isFirst { phase = .loaded }
            return true
        } catch {
            guard !Task.isCancelled, !APIErrorResponse.isCancellation(error) else { return false }
            if isFirst {
                phase = .failed
            } else {
                pageFailed = true
            }
#if DEBUG
            print("[CongressMemberRecordModel] page \(record.pagesRead + 1) failed: \(CongressService.debugString(for: error))")
#endif
            return false
        }
    }

    /// The session's copy of a record from its first page, with no page counted yet.
    private static func firstRecord(
        from page: UserAPIContractsV1.CongressMemberRecord,
        readAt: Date
    ) -> CongressMemberRecordCache.Record {
        var seen = Set<String>()
        return CongressMemberRecordCache.Record(
            votes: page.votes.map(MemberRecordVote.init(dto:)).filter { seen.insert($0.id).inserted },
            nextCursor: nil,
            pagesRead: 0,
            sponsoredBills: (page.sponsoredBills ?? []).map(MemberRecordBill.init(dto:)),
            readAt: readAt
        )
    }

    // MARK: - Show more

    /// The How they voted rows shown: 10, then 10 more for each Show more.
    var shownVotes: [MemberRecordVote] {
        Array(record.votes.prefix(shownVoteCount))
    }

    /// Show more under How they voted: rows held but not shown, or pages not read.
    var hasMoreVotes: Bool {
        shownVoteCount < record.votes.count || record.nextCursor != nil
    }

    /// Show more asked for rows that are on a page not read yet.
    var isWaitingForVotes: Bool {
        shownVoteCount > record.votes.count && record.nextCursor != nil
    }

    /// Shows 10 more rows, reading the next page when they are not held (past the pages read for "voted alike").
    func showMoreVotes() async {
        if shownVoteCount <= record.votes.count {
            shownVoteCount += Self.rowsStep
        }
        await readMoreIfNeeded()
    }

    /// Reads the next page when Show more asked for rows not held and no read is out (Show more's Try again too).
    func readMoreIfNeeded() async {
        guard phase == .loaded, isWaitingForVotes, !pageTurns.isTaken else { return }
        await pageTurns.take()
        isReadingPages = true
        defer { endPageRead() }
        _ = await readPage()
    }

    /// The Their bills rows shown: 10, then 10 more for each Show more.
    var shownBills: [MemberRecordBill] {
        Array(record.sponsoredBills.prefix(shownBillCount))
    }

    var hasMoreBills: Bool {
        shownBillCount < record.sponsoredBills.count
    }

    func showMoreBills() {
        shownBillCount += Self.rowsStep
    }

    /// Their bills by Congress, newest Congress first, each Congress's bills in the route's order (approved 2026-11-23: the label names
    /// each bill's own Congress, so after January 3, 2027 the 120th and 119th each get theirs). A bill whose Congress is
    /// not known comes last, under no Congress.
    static func billGroups(_ bills: [MemberRecordBill]) -> [(congress: Int?, bills: [MemberRecordBill])] {
        var order: [Int?] = []
        var grouped: [Int?: [MemberRecordBill]] = [:]
        for bill in bills {
            if grouped[bill.congress] == nil { order.append(bill.congress) }
            grouped[bill.congress, default: []].append(bill)
        }
        let sorted = order.sorted { ($0 ?? Int.min) > ($1 ?? Int.min) }
        return sorted.map { (congress: $0, bills: grouped[$0] ?? []) }
    }

    // MARK: - Your votes

    /// What starts the read of the user's votes: once the record's pages stop coming, and again when Show more adds
    /// a page.
    var yourVotesTrigger: String {
        "\(phase)|\(isReadingPages)|\(record.votes.count)"
    }

    /// The record is read as far as it will be and some of its bills have no answer yet for the user.
    var needsYourVotes: Bool {
        phase == .loaded && !isReadingPages && record.votes.contains { !yourVotes.asked.contains($0.guid) }
    }

    /// Reads the user's own votes on the record's bills that were not read for this account this session: at most 500
    /// bills a call, so one or two calls for the 10 pages "voted alike" reads, and one for a page Show more adds. A
    /// failed or cancelled call leaves its bills unread (the line stays hidden) for the next read. A call made while
    /// a read is out waits for it, then asks only about the bills still unread.
    ///
    /// The answers are kept here, not in the vote store: the store writes each answer to its vote cache, which keeps
    /// 500 rows and drops the oldest, so up to 1,000 answers (mostly "not voted") would push out the user's own cached
    /// votes and the marks of votes not saved yet (APPF-30). The store is still read first (`yourVote(on:voteStore:)`).
    func readYourVotes(voteStore: BillVoteStore) async {
        guard phase == .loaded, !isReadingPages else { return }
        await yourVotesTurns.take()
        defer { yourVotesTurns.release() }
        guard !Task.isCancelled, phase == .loaded, !isReadingPages else { return }
        var entry = cache.yourVotes(for: bioguideId, voteStore: voteStore)
        var seen = Set<String>()
        let missing = record.votes.map(\.guid).filter { !entry.asked.contains($0) && seen.insert($0).inserted }
        var start = 0
        while start < missing.count {
            let chunk = Array(missing[start..<min(start + Self.feedbackBatchLimit, missing.count)])
            start += chunk.count
            do {
                let answer = try await votesService.fetchFeedback(billIds: chunk)
                for guid in chunk {
                    entry.asked.insert(guid)
                    if case .voted(let row)? = answer[guid] {
                        entry.votes[guid] = row.vote
                    } else {
                        entry.votes[guid] = nil
                    }
                }
                cache.store(entry, for: bioguideId)
            } catch {
#if DEBUG
                if !APIErrorResponse.isCancellation(error) {
                    print("[CongressMemberRecordModel] your votes failed: \(APIErrorDebug.debugString(for: error))")
                }
#endif
                break
            }
        }
        yourVotes = entry
    }

    /// The user's vote on `guid`: the vote store's when it holds one (a vote made since the read, an Abstain
    /// included), else the server's answer read for this member. Nil without a vote, and for a vote not saved yet,
    /// which the server may not hold (UX-49): the page shows "You voted" only for a real vote.
    func yourVote(on guid: String, voteStore: BillVoteStore) -> VoteType? {
        if voteStore.unsavedVote(for: guid) != nil { return nil }
        if case .voted(let vote) = voteStore.vote(for: guid) { return vote }
        if let held = voteStore.heldVote(for: guid) { return held }
        guard yourVotes.account === voteStore else { return nil }
        return yourVotes.votes[guid]
    }

    // MARK: - Voted alike (UX-18)

    struct VotedAlike: Equatable {
        /// Bills where the user and the member took the same side.
        let alike: Int
        /// Bills where both voted Yea or Nay.
        let shared: Int
    }

    /// The bills where both the member and the user voted Yea or Nay, and how many of them alike, from the member's
    /// latest roll call on each bill (the first row of a bill, newest first). Abstain, Present and Not voting are left
    /// out. Nil below 3 shared bills (approved 2026-11-23).
    static func votedAlike(votes: [MemberRecordVote], yourVote: (String) -> VoteType?) -> VotedAlike? {
        var seen = Set<String>()
        var shared = 0
        var alike = 0
        for vote in votes where seen.insert(vote.guid).inserted {
            guard let theirs = vote.comparableVote, let yours = yourVote(vote.guid), yours.countsAsVote else { continue }
            shared += 1
            if yours == theirs { alike += 1 }
        }
        return shared >= votedAlikeMinimum ? VotedAlike(alike: alike, shared: shared) : nil
    }

    /// The record is read in full within 10 pages and the user's vote on each of its bills is known: only then is the
    /// count complete. A longer record, or a read that failed, hides the line rather than undercount it.
    var votedAlikeIsKnown: Bool {
        phase == .loaded
            && !isReadingPages
            && record.nextCursor == nil
            && record.pagesRead <= Self.votedAlikePageLimit
            && record.votes.allSatisfy { yourVotes.asked.contains($0.guid) }
    }

    /// The line's figures for this account, or nil when the line is hidden.
    func votedAlike(voteStore: BillVoteStore) -> VotedAlike? {
        guard votedAlikeIsKnown, yourVotes.account === voteStore else { return nil }
        return Self.votedAlike(votes: record.votes) { yourVote(on: $0, voteStore: voteStore) }
    }
}
