import SwiftUI
import XCTest
@testable import Billboard

/// A voted or watched bill the store keeps outside the history window, whose manifest row supersedes the held copy
/// (`BillsStore.applyingManifestRowFacts`): it takes the row as a bill inside the window does. A bill that became law
/// after the user voted on it kept UPDATED or PASSED in the Voted and Watching lists and on its page, and from the end
/// of its Congress they would have said it did not become law.
@MainActor
final class HeldBillNewerRowTests: XCTestCase {
    nonisolated private static let house = "BILLS-119hr2481"
    private static let senate = "BILLS-119s1300"
    /// The one bill whose row is inside the window.
    private static let recent = "BILLS-119hr9"
    private static let group = BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")

    /// One "now" for a test's dates, so equal ages are equal strings.
    private lazy var now = Date()
    /// When the user voted: after the held copy was stored, before its row.
    private lazy var votedAt = Date(timeIntervalSince1970: now.addingTimeInterval(-39 * 24 * 60 * 60).timeIntervalSince1970.rounded(.down))

    // MARK: - Helpers

    private func iso(daysAgo: Double) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(-daysAgo * 24 * 60 * 60))
    }

    /// A manifest row, outside a one-week window unless `daysAgo` says otherwise.
    private func row(
        _ guid: String = HeldBillNewerRowTests.house,
        _ status: String? = "Finalized",
        daysAgo: Double = 20,
        title: String = "A bill",
        isPriority: Bool? = nil
    ) -> BillsManifestItem {
        let locator = BillsService.deriveLocator(from: guid)
        return BillsManifestItem(
            guid: guid,
            congress: locator?.congress,
            billType: locator?.billType,
            billID: locator?.billID,
            updatedAt: iso(daysAgo: daysAgo),
            subCategories: [],
            lifeAreas: [],
            sponsors: [],
            cosponsors: [],
            isPriority: isPriority,
            title: title,
            billStatus: status
        )
    }

    /// The manifest: the held bills' rows, outside the window, and one bill inside it.
    private func manifest(_ rows: BillsManifestItem...) -> [BillsManifestItem] {
        rows + [row(Self.recent, "Updated", daysAgo: 1, isPriority: true)]
    }

    /// A bill the user opened 40 days ago, with its details, then voted Yea on (`vote` nil: not voted).
    private func held(
        _ guid: String = HeldBillNewerRowTests.house,
        _ status: BillStatus = .updated,
        daysAgo: Double = 40,
        vote: UserVote? = .yea,
        watched: Bool = false
    ) -> Bill {
        let locator = BillsService.deriveLocator(from: guid)
        return Bill(
            id: UUID.deterministic(from: guid),
            title: "A bill",
            category: "Other",
            soWhat: "Why it matters",
            storedAt: iso(daysAgo: daysAgo),
            link: "https://example.test/bill",
            actions: [action("Referred to the Committee on Natural Resources.", type: "IntroReferral")],
            billStatus: status,
            guid: guid,
            congress: locator?.congress,
            billType: locator?.billType,
            billID: locator?.billID,
            userVoted: vote?.countsAsVote == true,
            userWatched: watched,
            userVote: vote,
            lastVotedAt: vote == nil ? nil : votedAt,
            userYeaCount: vote == .yea ? 1 : 0,
            isProcessedDetailHydrated: true,
            manifestFacts: .empty
        )
    }

    private func action(_ text: String, type: String) -> Bill.BillAction {
        Bill.BillAction(actionCode: nil, actionDate: "2026-06-01", text: text, type: type, sourceSystem: nil, committees: nil)
    }

    /// The processed bill of a bill that became law 20 days ago, as GET /processed-bill serves it.
    private func processedLaw(_ guid: String = HeldBillNewerRowTests.house) -> Bill {
        Bill(
            id: UUID.deterministic(from: guid),
            title: "A bill",
            category: "Other",
            soWhat: "Why it matters",
            storedAt: iso(daysAgo: 20),
            link: "https://example.test/bill",
            actions: [action("Became Public Law No: 119-300.", type: "BecameLaw")],
            billStatus: .finalized,
            guid: guid,
            userVoted: false,
            isProcessedDetailHydrated: true
        )
    }

    /// A guid no other test uses: the stores of one test run share which bills were fetched this launch.
    private func ownGuid(_ type: String = "hr") -> String {
        "BILLS-119\(type)\(Int.random(in: 100_000...999_999))"
    }

    /// `bill` after `manifest` is applied with the store holding it.
    private func merged(
        _ manifest: [BillsManifestItem],
        into bill: Bill,
        historyWindow: BillboardHistoryWindow = .oneWeek
    ) throws -> Bill {
        let update = BillsStore.manifestUpdate(for: manifest, replacing: [], existingBills: [bill], historyWindow: historyWindow)
        return try XCTUnwrap(update.changes?.mergedBills.first { $0.guid == bill.guid })
    }

    /// Every field of `bill` as the bills cache writes it, to compare two bills whole.
    private func written(_ bill: Bill?) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(try XCTUnwrap(bill)), as: UTF8.self)
    }

    /// A store holding `bills`, whose cache restore (of nothing) has run.
    private func makeStore(_ bills: [Bill]) async -> (store: BillsStore, service: FakeBillsService, scope: String) {
        let scope = "held-bill-newer-row-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let service = FakeBillsService()
        service.cachedManifest = []
        let store = BillsStore(bills: bills, cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        await store.restoreCachedStateIfNeeded()
        return (store, service, scope)
    }

    private func assertTheVoteIsUntouched(_ bill: Bill, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(bill.userVoted, file: file, line: line)
        XCTAssertEqual(bill.userVote, .yea, file: file, line: line)
        XCTAssertEqual(bill.lastVotedAt, votedAt, file: file, line: line)
        XCTAssertEqual(bill.userYeaCount, 1, file: file, line: line)
        XCTAssertEqual(bill.userNayCount, 0, file: file, line: line)
        XCTAssertFalse(bill.userWatched, file: file, line: line)
    }

    // MARK: - The three places a manifest is applied

    func testAManifestUpdateGivesAVotedBillOutsideTheWindowItsNewerRowsStatus() throws {
        for status in [BillStatus.new, .updated, .passed] {
            let rows = manifest(row())
            let update = BillsStore.manifestUpdate(for: rows, replacing: [], existingBills: [held(Self.house, status)], historyWindow: .oneWeek)
            XCTAssertEqual(update.changes?.visibleEntries.map(\.item.guid), [Self.recent], "precondition: its row is outside the window")

            let bill = try XCTUnwrap(update.changes?.mergedBills.first { $0.guid == Self.house })
            XCTAssertEqual(bill.billStatus, .finalized, "held as \(status)")
            XCTAssertEqual(bill.storedAt, iso(daysAgo: 20), "Last updated is the row's date")
            XCTAssertEqual(bill.isProcessedDetailHydrated, false, "its page fetches the new actions and roll calls")
            XCTAssertEqual(bill.actions.count, 1, "the held details show until then")
            XCTAssertEqual(bill.link, "https://example.test/bill")
            assertTheVoteIsUntouched(bill)
        }
    }

    func testTheCacheRestoreGivesItTheStatusToo() throws {
        // With a bill in the window, and with none (the cached bills are then restored as they are).
        for rows in [manifest(row()), [row()]] {
            let snapshot = BillsStore.cacheRestoreSnapshot(cachedManifest: rows, cachedBills: [held()], historyWindow: .oneWeek)
            let bill = try XCTUnwrap(snapshot.restoredBills?.first { $0.guid == Self.house })
            XCTAssertEqual(bill.billStatus, .finalized, "\(rows.count) rows")
            XCTAssertEqual(bill.storedAt, iso(daysAgo: 20))
            XCTAssertEqual(bill.isProcessedDetailHydrated, false)
            assertTheVoteIsUntouched(bill)
        }
    }

    /// The bills change while the manifest is being prepared, so the store merges it into the current ones.
    func testAVoteCastWhileTheManifestIsPreparedIsKeptAndTheBillTakesTheStatus() async throws {
        let watched = held(Self.house, vote: nil, watched: true)
        let (store, service, scope) = await makeStore([watched])
        service.manifestResults = [.success(manifest(row()))]
        let preparing = expectation(description: "the manifest is being prepared")
        let release = DispatchSemaphore(value: 0)
        service.onCachedCompanionGroupsRead = {
            preparing.fulfill()
            release.wait()
        }

        let load = Task { await store.load(loadFullManifest: true, historyWindow: .oneWeek) }
        await fulfillment(of: [preparing], timeout: 5)
        store.vote(billID: watched.id, vote: .yea, watch: nil)
        release.signal()
        await load.value

        let bill = try XCTUnwrap(store.bill(for: watched.id))
        XCTAssertEqual(bill.userVote, .yea)
        XCTAssertTrue(bill.userWatched)
        XCTAssertEqual(bill.billStatus, .finalized)
        XCTAssertFalse(store.isBillDetailHydrated(bill))
        await settleBillsCache(scope: scope)
    }

    // MARK: - Full and windowed loads

    func testAFullLoadGivesItTheStatus() async throws {
        let (store, service, scope) = await makeStore([held()])
        service.manifestResults = [.success(manifest(row()))]

        await store.load(loadFullManifest: true, historyWindow: .oneWeek)

        let bill = try XCTUnwrap(store.bill(forGUID: Self.house))
        XCTAssertEqual(bill.billStatus, .finalized)
        assertTheVoteIsUntouched(bill)
        await settleBillsCache(scope: scope)
    }

    /// A windowed refresh over a full copy applies the whole copy, so the held bill's row is there.
    func testAWindowedLoadOverAFullCopyGivesItTheStatus() async throws {
        let (store, service, scope) = await makeStore([held()])
        service.manifestResults = [.success(manifest())]
        service.cachedManifest = manifest(row())
        service.cacheIsFull = true

        await store.load(forceRefresh: true, historyWindow: .oneWeek)

        XCTAssertEqual(service.manifestRequests.compactMap { $0 }.count, 1, "precondition: a windowed request")
        XCTAssertEqual(store.bill(forGUID: Self.house)?.billStatus, .finalized)
        await settleBillsCache(scope: scope)
    }

    func testAWindowedManifestWithoutItsRowLeavesItUnchanged() async throws {
        let before = held()
        let (store, service, scope) = await makeStore([before])
        service.manifestResults = [.success(manifest())]

        await store.load(historyWindow: .oneWeek)

        XCTAssertEqual(store.manifestItems.map(\.guid), [Self.recent])
        XCTAssertEqual(try written(store.bill(forGUID: Self.house)), try written(before))
        await settleBillsCache(scope: scope)
    }

    // MARK: - The same as inside the window

    /// The whole bill, not only its status: the same row merged with the window one week and four weeks wide.
    func testItIsTheBillTheWindowsMergeGives() throws {
        for status in ["Updated", "Passed", "Failed", "Finalized", nil] {
            let rows = manifest(row(Self.house, status, title: "A new headline", isPriority: true))
            for bill in [held(), held(Self.house, .passed, vote: nil, watched: true)] {
                let outside = try merged(rows, into: bill)
                let inside = try merged(rows, into: bill, historyWindow: .fourWeeks)
                XCTAssertEqual(try written(outside), try written(inside), "row \(status ?? "without a status"), held \(bill.billStatus)")
            }
        }
    }

    // MARK: - A status corrected in place

    /// The server marked the laws from before it had Finalized without moving their rows (REL-44), so a held copy can
    /// have its row's date, or a later one. It takes the status alone: its date and details are current.
    func testALawMarkedInPlaceReachesACopyAsNewAsItsRowOrNewer() throws {
        for daysAgo in [20.0, 10] {
            for status in [BillStatus.new, .updated, .passed, .failed] {
                let copy = held(Self.house, status, daysAgo: daysAgo)
                let rows = manifest(row())
                let name = "held as \(status) \(daysAgo) days ago"

                let bill = try merged(rows, into: copy)
                XCTAssertEqual(bill.billStatus, .finalized, name)
                XCTAssertEqual(bill.storedAt, copy.storedAt, "Last updated does not move, \(name)")
                XCTAssertEqual(bill.isProcessedDetailHydrated, true, "its details are not fetched again, \(name)")
                XCTAssertEqual(bill.actions.count, 1, name)
                assertTheVoteIsUntouched(bill)
                XCTAssertEqual(try written(bill), try written(merged(rows, into: copy, historyWindow: .fourWeeks)), "the window's merge, \(name)")

                let snapshot = BillsStore.cacheRestoreSnapshot(cachedManifest: rows, cachedBills: [copy], historyWindow: .oneWeek)
                XCTAssertEqual(try written(snapshot.restoredBills?.first { $0.guid == Self.house }), try written(bill), "the restore, \(name)")
            }
        }
    }

    /// Any other status corrected in place reaches a copy with its row's date, as it does inside the window.
    func testARowOfTheCopysDateGivesItsStatus() throws {
        let cases: [(held: BillStatus, row: String, shown: BillStatus)] = [
            (.failed, "Passed", .passed), (.passed, "Failed", .failed), (.new, "Passed", .passed),
            (.passed, "Updated", .passed), (.finalized, "Passed", .finalized)
        ]
        for (heldStatus, rowStatus, shown) in cases {
            let rows = manifest(row(Self.house, rowStatus))
            let copy = held(Self.house, heldStatus, daysAgo: 20)
            let bill = try merged(rows, into: copy)
            XCTAssertEqual(bill.billStatus, shown, "held \(heldStatus), row \(rowStatus)")
            XCTAssertEqual(try written(bill), try written(merged(rows, into: copy, historyWindow: .fourWeeks)), "held \(heldStatus), row \(rowStatus)")
        }
    }

    // MARK: - When its Congress ends

    func testABillThatBecameLawIsNeverSaidToHaveEndedWithItsCongress() throws {
        let formatter = ISO8601DateFormatter()
        let before = try XCTUnwrap(formatter.date(from: "2027-01-03T16:59:59Z"))
        let end = try XCTUnwrap(formatter.date(from: "2027-01-03T17:00:00Z"))
        let february = try XCTUnwrap(formatter.date(from: "2027-02-01T05:00:00Z"))
        func stamp(_ bill: Bill, _ date: Date) -> StatusStamp.Kind? {
            BillSlipContent(bill: bill, profile: .placeholder(), now: date).stamp
        }
        func note(_ bill: Bill, _ date: Date) -> String? {
            BillFrontMatter.Content(bill: bill, now: date).endedNote
        }

        // What the held copies said on their own.
        XCTAssertEqual(stamp(held(), end), .ended(congress: 119))
        XCTAssertNotNil(note(held(), end))
        XCTAssertNotNil(note(held(Self.house, .passed), february), "a passed bill's note waits for February 1")

        // Held before its row, on the row's date, and since.
        for daysAgo in [40.0, 20, 10] {
            for status in [BillStatus.updated, .passed] {
                let bill = try merged(manifest(row()), into: held(Self.house, status, daysAgo: daysAgo))
                for date in [before, end, february] {
                    XCTAssertEqual(stamp(bill, date), .becameLaw, "held as \(status) \(daysAgo) days ago, \(date)")
                    XCTAssertNil(note(bill, date), "held as \(status) \(daysAgo) days ago, \(date)")
                }
            }
        }
    }

    /// Neither member's row is in the window; the Senate bill the user watches became law.
    func testAPairIsLedByTheHeldMemberThatBecameLaw() throws {
        let end = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-03T17:00:00Z"))
        let companions = CompanionGroupIndex(groups: [Self.group])
        let members = [held(), held(Self.senate, .updated, vote: nil, watched: true)]
        XCTAssertEqual(companions.statusLead(for: Self.group, memberBills: members, now: end).endedCongress, 119, "what the copies said")

        let update = BillsStore.manifestUpdate(
            for: manifest(row(Self.house, "Updated", daysAgo: 30), row(Self.senate)),
            companionGroups: [Self.group],
            replacing: [],
            existingBills: members,
            historyWindow: .oneWeek
        )
        let changes = try XCTUnwrap(update.changes)
        XCTAssertEqual(changes.visibleEntries.map(\.item.guid), [Self.recent], "precondition: both rows are outside the window")

        let merged = companions.memberBills(of: Self.group, in: changes.mergedBills)
        let lead = companions.statusLead(for: Self.group, memberBills: merged, now: end)
        XCTAssertEqual(lead.label, "Became law · S. 1300")
        XCTAssertNil(lead.endedCongress)
        let page = BillFrontMatter.Content(
            bill: try XCTUnwrap(merged.first),
            companion: BillCompanionDisplay(group: Self.group, statusLead: lead),
            now: end
        )
        XCTAssertEqual(page.stamp, .companionLead(number: "S. 1300", status: .finalized))
        XCTAssertNil(page.endedNote)
    }

    // MARK: - What stays as it was

    /// A copy just fetched from /processed-bill can be newer than its row: a reprocess keeps the row's date. Only a law
    /// reaches it (`testALawMarkedInPlaceReachesACopyAsNewAsItsRowOrNewer`).
    func testACopyNewerThanItsRowOrWithTheSameStatusAndDateIsUnchanged() throws {
        let cases: [(held: BillStatus, row: String)] = [(.updated, "Passed"), (.passed, "Failed"), (.finalized, "Passed")]
        for (heldStatus, rowStatus) in cases {
            let newer = held(Self.house, heldStatus, daysAgo: 10)
            XCTAssertEqual(try written(merged(manifest(row(Self.house, rowStatus)), into: newer)), try written(newer), "row \(rowStatus)")
        }
        let sameDate = held(Self.house, .passed, daysAgo: 20)
        XCTAssertEqual(try written(merged(manifest(row(Self.house, "Passed")), into: sameDate)), try written(sameDate))
    }

    func testARowWithNoReadableStatusKeepsAKnownOne() throws {
        for status in [BillStatus.updated, .passed, .failed, .finalized] {
            for unreadable in [nil, "Enrolled"] {
                let bill = try merged(manifest(row(Self.house, unreadable)), into: held(Self.house, status))
                XCTAssertEqual(bill.billStatus, status)
                XCTAssertNil(bill.statusIsUnknown)
            }
        }
    }

    /// A bill held under another id than its guid's keeps it: two bills must never share one.
    func testABillKeepsItsOwnID() {
        let other = UUID()
        let bill = Bill(id: other, title: "A bill", category: "Other", soWhat: "", billStatus: .updated, guid: Self.house, userVoted: true)

        let applied = BillsStore.applyingManifestRowFacts([row()], to: [bill, held()])

        XCTAssertEqual(applied.map(\.id), [other, UUID.deterministic(from: Self.house)])
    }

    /// The newer row brings a watched bill nowhere new: not to the Bills list, and not into the badge.
    func testAWatchedBillTakesTheStatusAndIsNotNewActivity() async throws {
        let watched = held(Self.house, .new, vote: nil, watched: true)
        let (store, service, scope) = await makeStore([watched])
        service.manifestResults = [.success(manifest(row(Self.house, "Updated", isPriority: true)))]

        await store.load(loadFullManifest: true, historyWindow: .oneWeek)

        let bill = try XCTUnwrap(store.bill(for: watched.id))
        XCTAssertEqual(bill.billStatus, .updated)
        XCTAssertTrue(bill.userWatched)
        XCTAssertFalse(bill.userVoted)
        XCTAssertNil(bill.userVote)
        XCTAssertNil(bill.lastVotedAt)
        XCTAssertEqual(store.activeManifestBills.compactMap(\.guid), [Self.recent], "the Bills list reads only the window's bills")
        let badges = TabBadgeCalculator.counts(for: TabBadgeCalculator.Snapshot(
            activeManifestBills: store.activeManifestBills,
            dismissedBillIDs: [],
            userProfile: .placeholder(),
            unseenRecentActionCount: 0,
            unreadDigestCount: 0,
            historyWindow: .oneWeek,
            voteStatesByBillID: [:]
        ))
        XCTAssertEqual(badges.home, 1, "the bill in the window alone")
        await settleBillsCache(scope: scope)
    }

    /// The vote panel reads the bill's date only for an Abstain, and only on a page that opened as an update (a Weekly
    /// Brief item that says Updated): there it asks again, as it does for a bill inside the window.
    func testTheVotePanelTreatsItAsABillInsideTheWindow() throws {
        let bill = try merged(manifest(row(Self.house, "Updated")), into: held())
        let updatedAt = FlexibleISO8601.parse(bill.storedAt)
        func shown(_ counted: VoteChoice?, _ heldRow: VoteType, _ mode: BillDetail.Mode) -> VoteChoice? {
            BillVoteBarModel.shownChoice(
                pending: nil, counted: counted, held: heldRow, mode: mode, heldVotedAt: votedAt, billUpdatedAt: updatedAt
            )
        }
        XCTAssertEqual(shown(.yea, .yea, .full), .yea)
        XCTAssertEqual(shown(.yea, .yea, .updatedOnly), .yea, "a Yea or Nay stands")
        XCTAssertEqual(shown(nil, .abstain, .full), .abstain, "the Voted and Watching lists open the page this way")
        XCTAssertNil(shown(nil, .abstain, .updatedOnly), "the update came after the Abstain")

        // An Abstain an old cache left on a held bill is still no vote after the merge.
        var abstained = held(Self.house, vote: .abstain, watched: true)
        abstained.userVoted = true
        let restored = BillsStore.cacheRestoreSnapshot(cachedManifest: [row()], cachedBills: [abstained], historyWindow: .oneWeek)
        XCTAssertEqual(restored.restoredBills?.map(\.billStatus), [.finalized])
        XCTAssertEqual(restored.restoredBills?.map(\.userVoted), [false])
        XCTAssertNil(restored.restoredBills?.first?.userVote)
    }

    // MARK: - Its details

    func testOpeningItFetchesItsDetailsOnce() async throws {
        let (store, service, scope) = await makeStore([held()])
        service.manifestResults = [.success(manifest(row()))]
        await store.load(loadFullManifest: true, historyWindow: .oneWeek)
        let stale = try XCTUnwrap(store.bill(forGUID: Self.house))
        XCTAssertFalse(store.isBillDetailHydrated(stale))
        XCTAssertTrue(BillDetail.isDetailReady(stale, in: store), "the held details stay on screen meanwhile")

        service.processedBillResult = .success(processedLaw())
        let failure = await store.ensureHydrated(billID: stale.id)
        XCTAssertNil(failure)
        _ = await store.ensureHydrated(billID: stale.id)

        XCTAssertEqual(service.processedBillRequests.map(\.guid), [Self.house], "once: the details are current again")
        let fetched = try XCTUnwrap(store.bill(forGUID: Self.house))
        XCTAssertEqual(fetched.actions.map(\.text), ["Became Public Law No: 119-300."])
        XCTAssertEqual(fetched.billStatus, .finalized)
        assertTheVoteIsUntouched(fetched)
        await settleBillsCache(scope: scope)
    }

    // MARK: - Opened before the full list loads

    /// After a time away longer than the window the app holds only the window's rows, so nothing says the bill changed.
    /// Opening it fetches it, once a launch.
    func testOpeningAHeldBillNoLoadedRowListsFetchesItOnce() async throws {
        let end = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-03T17:00:00Z"))
        let votes: [UserVote?] = [.yea, nil]
        for vote in votes {
            let copy = held(ownGuid(), .updated, vote: vote, watched: vote == nil)
            let guid = try XCTUnwrap(copy.guid)
            let (store, service, scope) = await makeStore([copy])
            service.manifestResults = [.success(manifest())]
            await store.load(historyWindow: .oneWeek)
            XCTAssertFalse(store.hasFullManifestCoverage, "precondition: only the window's rows")
            XCTAssertNotNil(BillFrontMatter.Content(bill: copy, now: end).endedNote, "what its page said")
            service.processedBillResult = .success(processedLaw(guid))

            let failure = await store.ensureHydrated(billID: copy.id)
            _ = await store.ensureHydrated(billID: copy.id)

            XCTAssertNil(failure)
            XCTAssertEqual(service.processedBillRequests.map(\.guid), [guid], "once a launch")
            let bill = try XCTUnwrap(store.bill(for: copy.id))
            XCTAssertEqual(bill.billStatus, .finalized)
            XCTAssertEqual(bill.storedAt, iso(daysAgo: 20))
            XCTAssertEqual(bill.actions.map(\.text), ["Became Public Law No: 119-300."])
            XCTAssertEqual(BillSlipContent(bill: bill, profile: .placeholder(), now: end).stamp, .becameLaw)
            XCTAssertNil(BillFrontMatter.Content(bill: bill, now: end).endedNote)
            XCTAssertEqual(bill.userVote, vote)
            XCTAssertEqual(bill.lastVotedAt, copy.lastVotedAt)
            XCTAssertEqual(bill.userWatched, copy.userWatched)
            XCTAssertEqual(store.activeManifestBills.compactMap(\.guid), [Self.recent], "it does not come to the Bills list")
            await settleBillsCache(scope: scope)
        }
    }

    func testAFailedLookAtAHeldBillSaysNothingAndTheNextOpenLooksAgain() async throws {
        let copy = held(ownGuid())
        let (store, service, _) = await makeStore([copy])
        service.processedBillResult = .failure(URLError(.notConnectedToInternet))

        let failure = await store.ensureHydrated(billID: copy.id)

        XCTAssertNil(failure)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(try written(store.bill(for: copy.id)), try written(copy))
        _ = await store.ensureHydrated(billID: copy.id)
        XCTAssertEqual(service.processedBillRequests.count, 2)
    }

    /// A bill whose row is loaded, one the full list does not name, and one neither voted nor watched.
    func testNoOtherBillWithCurrentDetailsIsFetchedAgain() async throws {
        let listed = held(ownGuid(), daysAgo: 1)
        let (windowed, windowedService, windowedScope) = await makeStore([listed])
        windowedService.manifestResults = [.success(manifest(row(try XCTUnwrap(listed.guid), "Updated", daysAgo: 1)))]
        await windowed.load(historyWindow: .oneWeek)
        await windowed.ensureHydrated(billID: listed.id)
        XCTAssertTrue(windowedService.processedBillRequests.isEmpty, "its row says it has not changed")
        await settleBillsCache(scope: windowedScope)

        let unlisted = held(ownGuid())
        let (full, fullService, fullScope) = await makeStore([unlisted])
        fullService.manifestResults = [.success(manifest())]
        await full.load(loadFullManifest: true, historyWindow: .oneWeek)
        await full.ensureHydrated(billID: unlisted.id)
        XCTAssertTrue(fullService.processedBillRequests.isEmpty, "the full list has no news of it")
        await settleBillsCache(scope: fullScope)

        let passing = held(ownGuid(), vote: nil)
        let (store, service, _) = await makeStore([passing])
        await store.ensureHydrated(billID: passing.id)
        XCTAssertTrue(service.processedBillRequests.isEmpty, "not held for the user")
    }

    func testThePageOfAHeldBillNoLoadedRowListsSaysItBecameLaw() {
        let guid = ownGuid()
        let service = FakeBillsService()
        service.processedBillResult = .success(processedLaw(guid))

        openPage(of: guid, holding: [guid], service: service) { host in
            XCTAssertTrue(host.run(until: { host.text().contains("Became law") }), host.text())
        }
        XCTAssertEqual(service.processedBillRequests.map(\.guid), [guid])
    }

    /// The page looks for the bill it shows, and In Congress for the pair's other member.
    func testThePageOfAPairLooksForEachHeldMember() {
        let house = ownGuid()
        let senate = ownGuid("s")
        let service = FakeBillsService()
        service.cachedGroups = [BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")]

        openPage(of: house, holding: [house, senate], service: service) { host in
            host.run(until: { Set(service.processedBillRequests.map(\.guid)) == [house, senate] })
        }
        XCTAssertEqual(Set(service.processedBillRequests.map(\.guid)), [house, senate])
    }

    /// Opens the page of `guid` offline, with `heldGuids` watched and held with their details and no manifest loaded.
    /// Not async: the page's tasks run on the main run loop, which an async test would hold.
    private func openPage(
        of guid: String,
        holding heldGuids: [String],
        service: FakeBillsService,
        check: (AccessibilityTreeText.Host) -> Void
    ) {
        let scope = "held-bill-newer-row-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        service.cachedManifest = []
        let bills = heldGuids.map { held($0, vote: nil, watched: true) }
        let store = BillsStore(bills: bills, cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        let voteStore = BillVoteStore(cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)), service: FakeBillVotesService())
        store.connect(voteStore: voteStore)
        addTeardownBlock { withExtendedLifetime(voteStore) {} }
        let restored = expectation(description: "the cache restore has run")
        Task {
            await store.restoreCachedStateIfNeeded()
            restored.fulfill()
        }
        wait(for: [restored], timeout: 5)

        let offline = APIClient(transport: { _ in throw URLError(.notConnectedToInternet) })
        APIClient.$current.withValue(offline) {
            let page = NavigationStack { BillDetail(billID: UUID.deterministic(from: guid)) }
                .environmentObject(store)
                .environmentObject(voteStore)
                .environmentObject(AppReadState(scope: .user(scope), store: InMemoryReadStateStore()))
                .environmentObject(UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService()))
                .environmentObject(CongressMembersManifestStore(service: FakeCongressService()))
            let host = AccessibilityTreeText.Host(page, size: CGSize(width: 390, height: 7000), settle: 0.5)
            defer { host.close() }
            check(host)
        }
    }

    // MARK: - The bills cache

    func testTheBillsCacheKeepsItAndTheNextLaunchRestoresTheSame() async throws {
        let (store, service, scope) = await makeStore([held()])
        let rows = manifest(row())
        service.manifestResults = [.success(rows)]
        await store.load(loadFullManifest: true, historyWindow: .oneWeek)
        await BillsStore.latestBillsCacheWrite(scope: scope)?.value

        let cached = try XCTUnwrap(BillsStore.cachedBills(scope: scope))
        let bill = try XCTUnwrap(cached.first { $0.guid == Self.house })
        XCTAssertEqual(bill.billStatus, .finalized)
        XCTAssertEqual(bill.storedAt, iso(daysAgo: 20))
        XCTAssertEqual(bill.isProcessedDetailHydrated, false)
        assertTheVoteIsUntouched(bill)

        let restored = BillsStore.cacheRestoreSnapshot(cachedManifest: rows, cachedBills: cached, historyWindow: .oneWeek)
        XCTAssertEqual(try written(restored.restoredBills?.first { $0.guid == Self.house }), try written(bill))
        await settleBillsCache(scope: scope)
    }
}
