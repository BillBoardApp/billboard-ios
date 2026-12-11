import Foundation
import XCTest
@testable import Billboard

/// The server's list for Updates (UX-35): `GET /recent-actions` decoded from the backend's own fixture, the copy kept
/// per account and purged at sign-out, the 2- and 15-minute throttles, Clear and Clear all with Undo, a newer action
/// bringing a cleared bill back, the 300-id caps, the reader's own vote and watch on this device taking precedence over
/// the server's, and the loading, empty and error states.
@MainActor
final class RecentActionsStoreTests: XCTestCase {
    // MARK: - Fixtures

    /// billboard-backend contracts/fixtures/entities/recent-actions.v1.valid.json at a0a9384, as it is.
    static let backendFixture = #"""
    {
      "generatedAt": "2026-11-25T15:04:05.000Z",
      "windowDays": 30,
      "items": [
        {
          "id": "BILLS-119hr77#2026-11-19#6b3f0c2a91d4e857",
          "billGuid": "BILLS-119hr77",
          "congress": "119",
          "billType": "hr",
          "billNumber": "77",
          "officialNumber": "H.R. 77",
          "title": "Rural Broadband Access Act",
          "billStatus": "Passed",
          "action": {
            "date": "2026-11-19",
            "text": "Passed the House",
            "actionCode": "8000",
            "billGuid": "BILLS-119hr77",
            "officialNumber": "H.R. 77"
          },
          "yourVote": "Yea",
          "votedOn": "2026-10-26",
          "voteTiming": { "chamber": "House", "rollCallDate": "2026-11-19", "daysBefore": 24 },
          "watched": true
        },
        {
          "id": "BILLS-119s570#2026-11-12#0d9a5e7f3c21b468",
          "billGuid": "BILLS-119s570",
          "congress": "119",
          "billType": "s",
          "billNumber": "570",
          "officialNumber": "S. 570",
          "title": "Adds Reporting Rules for Federal Grant Programs",
          "billStatus": "New",
          "action": {
            "date": "2026-11-12",
            "text": "Committee on Homeland Security and Governmental Affairs. Hearings held",
            "billGuid": "BILLS-119s570",
            "officialNumber": "S. 570"
          },
          "watched": true
        },
        {
          "id": "BILLS-119hjres140#2026-11-05#c7e14b9026fa3d85",
          "billGuid": "BILLS-119hjres140",
          "congress": "119",
          "billType": "hjres",
          "billNumber": "140",
          "officialNumber": "H.J.Res. 140",
          "title": "Ends a Federal Rule on Water Permits",
          "billStatus": "Passed",
          "vetoed": true,
          "action": {
            "date": "2026-11-05",
            "text": "Vetoed by President",
            "actionCode": "31000",
            "billGuid": "BILLS-119hjres140",
            "officialNumber": "H.J.Res. 140"
          },
          "yourVote": "Abstain",
          "votedOn": "2026-10-30",
          "watched": false
        }
      ]
    }
    """#

    /// A companion pair's row whose latest action is on the member it does not show, as the contract describes it (the
    /// backend fixture has none): H.R. 77 (Passed) carries S. 50's "Failed in the Senate".
    static let otherMemberJSON = #"""
    {
      "generatedAt": "2026-11-25T15:04:05.000Z",
      "windowDays": 30,
      "items": [
        {
          "id": "BILLS-119hr77#2026-11-21#1f2e3d4c5b6a7980",
          "billGuid": "BILLS-119hr77",
          "congress": "119",
          "billType": "hr",
          "billNumber": "77",
          "officialNumber": "H.R. 77",
          "title": "Rural Broadband Access Act",
          "billStatus": "Passed",
          "action": {
            "date": "2026-11-21",
            "text": "Failed in the Senate",
            "billGuid": "BILLS-119s50",
            "officialNumber": "S. 50"
          },
          "watched": true
        }
      ]
    }
    """#

    static func decodedFixture() throws -> [RecentAction] {
        try RecentActionsService.decode(Data(backendFixture.utf8))
    }

    static func row(
        _ id: String,
        guid: String = "BILLS-119hr77",
        number: String = "H.R. 77",
        type: String = "hr",
        title: String = "Rural Broadband Access Act",
        status: BillStatus? = .passed,
        vetoed: Bool = false,
        actionText: String = "Passed the House",
        actionGuid: String? = nil,
        actionNumber: String? = nil,
        vote: VoteType? = nil,
        watched: Bool = false
    ) -> RecentAction {
        RecentAction(
            id: id,
            billGuid: guid,
            officialNumber: number,
            congress: 119,
            billType: type,
            title: title,
            billStatus: status,
            vetoed: vetoed,
            action: .init(date: "2026-11-19", text: actionText, billGuid: actionGuid ?? guid, officialNumber: actionNumber ?? number),
            yourVote: vote,
            votedOn: nil,
            voteTiming: nil,
            watched: watched
        )
    }

    /// Saves `ids` as the account's seen rows, as on a device where a list has loaded for the account before: the next
    /// list is then not the account's first, so its rows count until Updates shows them (UX-35).
    static func saveSeenRows(_ ids: [String], scope: String, defaults: UserDefaults) {
        defaults.set(ids, forKey: RecentActionsStore.seenStorageName(scope: scope))
    }

    /// The account's seen rows as saved on the device; nil when none were ever saved.
    static func savedSeenRows(scope: String, defaults: UserDefaults) -> [String]? {
        defaults.stringArray(forKey: RecentActionsStore.seenStorageName(scope: scope))
    }

    private struct Harness {
        let store: RecentActionsStore
        let service: FakeRecentActionsService
        let defaults: UserDefaults
        let scope: String

        @MainActor var savedSeenRows: [String]? {
            RecentActionsStoreTests.savedSeenRows(scope: scope, defaults: defaults)
        }
    }

    /// A store for a fresh account and its own defaults, on a fake service and the clock `now` reads. With `seenRows`,
    /// those are saved as the account's seen rows first (`saveSeenRows`).
    private func makeStore(
        rows: [RecentAction] = [],
        scope: String? = nil,
        defaults: UserDefaults? = nil,
        seenRows: [String]? = nil,
        now: @escaping () -> Date = { Date() }
    ) throws -> Harness {
        let scope = scope ?? "recent-actions-\(UUID().uuidString)"
        let defaults = try defaults ?? makeDefaults()
        if let seenRows { Self.saveSeenRows(seenRows, scope: scope, defaults: defaults) }
        let service = FakeRecentActionsService(rows: rows)
        let store = RecentActionsStore(scope: scope, defaults: defaults, service: service, now: now)
        return Harness(store: store, service: service, defaults: defaults, scope: scope)
    }

    private func makeDefaults() throws -> UserDefaults {
        let suite = "recent-actions-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return defaults
    }

    private func makeUndoCenter(_ scheduler: ManualUndoScheduler) -> UndoCenter {
        UndoCenter(
            scheduler: scheduler,
            notificationCenter: NotificationCenter(),
            isVoiceOverRunning: { false },
            isSwitchControlRunning: { false },
            announce: { _ in }
        )
    }

    // MARK: - The contract

    func testTheBackendFixtureDecodes() throws {
        let rows = try Self.decodedFixture()
        XCTAssertEqual(rows.map(\.id), [
            "BILLS-119hr77#2026-11-19#6b3f0c2a91d4e857",
            "BILLS-119s570#2026-11-12#0d9a5e7f3c21b468",
            "BILLS-119hjres140#2026-11-05#c7e14b9026fa3d85"
        ], "the server's order, ids as given")

        let voted = rows[0]
        XCTAssertEqual(voted.billGuid, "BILLS-119hr77")
        XCTAssertEqual(voted.officialNumber, "H.R. 77")
        XCTAssertEqual(voted.congress, 119)
        XCTAssertEqual(voted.billType, "hr")
        XCTAssertEqual(voted.title, "Rural Broadband Access Act")
        XCTAssertEqual(voted.billStatus, .passed)
        XCTAssertFalse(voted.vetoed)
        XCTAssertEqual(voted.action, .init(date: "2026-11-19", text: "Passed the House", billGuid: "BILLS-119hr77", officialNumber: "H.R. 77"))
        XCTAssertFalse(voted.isOnOtherMember)
        XCTAssertEqual(voted.yourVote, .yea)
        XCTAssertEqual(voted.votedOn, "2026-10-26")
        XCTAssertEqual(voted.voteTiming, .init(chamber: "House", rollCallDate: "2026-11-19", daysBefore: 24))
        XCTAssertTrue(voted.watched)

        let watchedOnly = rows[1]
        XCTAssertEqual(watchedOnly.billStatus, .new)
        XCTAssertNil(watchedOnly.yourVote, "watched, not voted")
        XCTAssertNil(watchedOnly.votedOn)
        XCTAssertNil(watchedOnly.voteTiming)
        XCTAssertTrue(watchedOnly.watched)

        let vetoed = rows[2]
        XCTAssertEqual(vetoed.billType, "hjres")
        XCTAssertEqual(vetoed.officialNumber, "H.J.Res. 140")
        XCTAssertEqual(vetoed.billStatus, .passed, "the status keeps its value")
        XCTAssertTrue(vetoed.vetoed)
        XCTAssertEqual(vetoed.yourVote, .abstain, "an Abstain is a vote (approved 2026-11-23)")
        XCTAssertNil(vetoed.voteTiming)
        XCTAssertFalse(vetoed.watched)
    }

    func testAnActionOnTheOtherMemberDecodesAndIsNamed() throws {
        let row = try XCTUnwrap(RecentActionsService.decode(Data(Self.otherMemberJSON.utf8)).first)
        XCTAssertEqual(row.billGuid, "BILLS-119hr77")
        XCTAssertEqual(row.action.billGuid, "BILLS-119s50")
        XCTAssertEqual(row.action.officialNumber, "S. 50")
        XCTAssertTrue(row.isOnOtherMember)
        XCTAssertNil(row.yourVote)

        let line = UpdatesBillRow(item: row).actionText
        XCTAssertEqual(line.printed, "S. 50: Failed in the Senate")
        XCTAssertEqual(line.spoken, "Senate bill 50: Failed in the Senate")
    }

    func testABodyThatIsNotTheListThrows() {
        XCTAssertThrowsError(try RecentActionsService.decode(Data()))
        XCTAssertThrowsError(try RecentActionsService.decode(Data(#"{"items":"none"}"#.utf8)))
        XCTAssertEqual(try RecentActionsService.decode(Data(#"{"generatedAt":"2026-11-25T15:04:05.000Z","windowDays":30,"items":[]}"#.utf8)), [])
    }

    func testTheRouteIsRecentActions() {
        XCTAssertEqual(RecentActionsService.path, "recent-actions")
    }

    // MARK: - The copy kept on the device

    func testTheListIsKeptPerAccountAndSurvivesARelaunch() async throws {
        let rows = try Self.decodedFixture()
        let harness = try makeStore(rows: rows)
        await harness.store.refresh()
        XCTAssertEqual(harness.store.rows, rows)

        let relaunched = RecentActionsStore(scope: harness.scope, defaults: harness.defaults, service: FakeRecentActionsService(rows: []))
        XCTAssertEqual(relaunched.rows, rows, "the last list shows offline")
        XCTAssertTrue(relaunched.hasList)
        XCTAssertEqual(relaunched.listState, .rows(rows))

        let otherAccount = RecentActionsStore(scope: "another-\(UUID().uuidString)", defaults: harness.defaults, service: FakeRecentActionsService(rows: []))
        XCTAssertEqual(otherAccount.rows, [], "each account keeps its own list")
        XCTAssertFalse(otherAccount.hasList)
    }

    func testSignOutPurgesTheListAndTheClearedAndSeenRows() async throws {
        let rows = try Self.decodedFixture()
        let harness = try makeStore(rows: rows)
        await harness.store.refresh()
        harness.store.markAllSeen()
        harness.store.clear([rows[0].id], message: .cleared(numbers: ["H.R. 77"]), undoCenter: makeUndoCenter(ManualUndoScheduler()))

        UserLocalDataPurge.purge(userId: harness.scope, defaults: harness.defaults)

        let afterSignOut = RecentActionsStore(scope: harness.scope, defaults: harness.defaults, service: FakeRecentActionsService(rows: []))
        XCTAssertEqual(afterSignOut.rows, [])
        XCTAssertFalse(afterSignOut.hasList)
        XCTAssertEqual(afterSignOut.clearedRowIDs, [])
        XCTAssertEqual(afterSignOut.seenRowIDs, [])

        // The store made before sign-out writes nothing more for the account.
        await harness.store.refresh()
        harness.store.markAllSeen()
        let later = RecentActionsStore(scope: harness.scope, defaults: harness.defaults, service: FakeRecentActionsService(rows: []))
        XCTAssertEqual(later.rows, [])
        XCTAssertEqual(later.seenRowIDs, [])
    }

    func testASignOutThatDoesNotKnowTheAccountPurgesEveryAccount() async throws {
        let rows = try Self.decodedFixture()
        let first = try makeStore(rows: rows)
        let second = try makeStore(rows: rows, defaults: first.defaults)
        await first.store.refresh()
        await second.store.refresh()

        UserLocalDataPurge.purge(userId: nil, defaults: first.defaults)

        for scope in [first.scope, second.scope] {
            XCTAssertFalse(RecentActionsStore(scope: scope, defaults: first.defaults, service: FakeRecentActionsService(rows: [])).hasList, scope)
        }
    }

    func testAReadThatAnswersAfterSignOutKeepsNothing() async throws {
        let harness = try makeStore(rows: try Self.decodedFixture())
        let gate = CancellableGate()
        harness.service.hold = gate
        let read = Task { await harness.store.refresh() }
        while harness.service.fetchCount == 0 { await Task.yield() }

        RecentActionsStore.clearCache(scope: harness.scope, defaults: harness.defaults)
        gate.open()
        await read.value

        XCTAssertEqual(harness.store.rows, [], "the signed-out account's list does not come back")
        XCTAssertFalse(RecentActionsStore(scope: harness.scope, defaults: harness.defaults, service: FakeRecentActionsService(rows: [])).hasList)
    }

    // MARK: - When it loads

    func testUpdatesReadsAgainOnlyOnceTheListIsTwoMinutesOld() async throws {
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let harness = try makeStore(rows: try Self.decodedFixture(), now: { clock })
        await harness.store.refreshIfOlder(than: RecentActionsStore.updatesRefreshAge)
        XCTAssertEqual(harness.service.fetchCount, 1, "never loaded: it reads")

        clock += 119
        await harness.store.refreshIfOlder(than: RecentActionsStore.updatesRefreshAge)
        XCTAssertEqual(harness.service.fetchCount, 1, "under 2 minutes old")

        clock += 1
        await harness.store.refreshIfOlder(than: RecentActionsStore.updatesRefreshAge)
        XCTAssertEqual(harness.service.fetchCount, 2, "2 minutes old")

        await harness.store.refresh()
        XCTAssertEqual(harness.service.fetchCount, 3, "pull to refresh and Try again always read")
    }

    func testAReturnToTheAppReadsAgainOnlyOnceTheListIsFifteenMinutesOld() async throws {
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let harness = try makeStore(rows: try Self.decodedFixture(), now: { clock })
        await harness.store.refresh()

        clock += 14 * 60 + 59
        await harness.store.refreshIfOlder(than: RecentActionsStore.returnRefreshAge)
        XCTAssertEqual(harness.service.fetchCount, 1)

        clock += 1
        await harness.store.refreshIfOlder(than: RecentActionsStore.returnRefreshAge)
        XCTAssertEqual(harness.service.fetchCount, 2)

        // A relaunch takes the kept copy's time.
        clock += 60
        let relaunched = RecentActionsStore(scope: harness.scope, defaults: harness.defaults, service: harness.service, now: { clock })
        await relaunched.refreshIfOlder(than: RecentActionsStore.updatesRefreshAge)
        XCTAssertEqual(harness.service.fetchCount, 2, "the kept list is a minute old")
    }

    func testAFailedReadIsTriedAgainAtTheNextChance() async throws {
        let harness = try makeStore(rows: [])
        harness.service.result = .failure(URLError(.notConnectedToInternet))
        await harness.store.refreshIfOlder(than: RecentActionsStore.updatesRefreshAge)
        await harness.store.refreshIfOlder(than: RecentActionsStore.updatesRefreshAge)
        XCTAssertEqual(harness.service.fetchCount, 2, "no list has loaded, so nothing holds the next read back")
    }

    func testAReadWhileOneIsOutJoinsIt() async throws {
        let harness = try makeStore(rows: try Self.decodedFixture())
        let gate = CancellableGate()
        harness.service.hold = gate
        let first = Task { await harness.store.refresh() }
        while harness.service.fetchCount == 0 { await Task.yield() }
        XCTAssertTrue(harness.store.isLoading)
        let second = Task { await harness.store.refresh() }
        await Task.yield()
        gate.open()
        await first.value
        await second.value
        XCTAssertEqual(harness.service.fetchCount, 1)
        XCTAssertFalse(harness.store.isLoading)
    }

    // MARK: - Clear and Undo (approved 2026-11-23)

    /// Clear is this device's alone: the store holds no vote or preferences service, so it can write neither. That
    /// Updates' Clear and Clear all write no vote and no preference and keep every watch is checked through the real
    /// tab (`RecentActionsRenderTests.testClearAndClearAllOnUpdatesWriteNoVoteAndNoPreferenceAndKeepEveryWatch`).
    func testClearHidesARowWithUndo() async throws {
        let rows = try Self.decodedFixture()
        let harness = try makeStore(rows: rows)
        await harness.store.refresh()
        let scheduler = ManualUndoScheduler()
        let center = makeUndoCenter(scheduler)

        harness.store.clear([rows[0].id], message: .cleared(numbers: [rows[0].officialNumber]), undoCenter: center)

        XCTAssertEqual(harness.store.visibleRows.map(\.id), [rows[1].id, rows[2].id])
        XCTAssertEqual(center.toast?.message, "Cleared H.R. 77")
        XCTAssertEqual(center.toast?.accessibilityMessage, "Cleared H.R. 77. Undo available.")
        XCTAssertEqual(harness.store.rows, rows, "the list itself is unchanged: Clear is this device's")
        let relaunched = RecentActionsStore(scope: harness.scope, defaults: harness.defaults, service: FakeRecentActionsService(rows: rows))
        XCTAssertEqual(relaunched.visibleRows.map(\.id), [rows[1].id, rows[2].id], "kept on the device")

        center.undo()

        XCTAssertEqual(harness.store.visibleRows, rows)
        XCTAssertEqual(harness.store.clearedRowIDs, [])
        XCTAssertNil(center.toast)
        XCTAssertEqual(RecentActionsStore(scope: harness.scope, defaults: harness.defaults, service: FakeRecentActionsService(rows: rows)).clearedRowIDs, [])
    }

    func testClearAllIsOneActionWithOneUndo() async throws {
        let rows = try Self.decodedFixture()
        let harness = try makeStore(rows: rows)
        await harness.store.refresh()
        let scheduler = ManualUndoScheduler()
        let center = makeUndoCenter(scheduler)
        // A row cleared earlier stays cleared after Clear all's Undo.
        harness.store.clear([rows[2].id], message: .cleared(numbers: ["H.J.Res. 140"]), undoCenter: center)
        scheduler.fireLatest()
        XCTAssertNil(center.toast, "the first Clear's window closed")

        let shown = harness.store.visibleRows
        harness.store.clear(shown.map(\.id), message: .clearedActions(count: shown.count), undoCenter: center)

        XCTAssertEqual(harness.store.visibleRows, [])
        XCTAssertEqual(harness.store.listState, .empty, "NOTHING YET once every row is cleared")
        XCTAssertEqual(center.toast?.message, "Cleared 2 actions")
        XCTAssertEqual(scheduler.entries.count, 2, "one undo record for the batch")

        center.undo()

        XCTAssertEqual(harness.store.visibleRows.map(\.id), [rows[0].id, rows[1].id])
        XCTAssertEqual(harness.store.clearedRowIDs, [rows[2].id])
    }

    func testClearingRowsAlreadyClearedOffersNoUndo() async throws {
        let rows = try Self.decodedFixture()
        let harness = try makeStore(rows: rows)
        await harness.store.refresh()
        let center = makeUndoCenter(ManualUndoScheduler())
        harness.store.clear([rows[0].id], message: .cleared(numbers: ["H.R. 77"]), undoCenter: center)
        center.commitPending()

        XCTAssertEqual(harness.store.clear([rows[0].id], message: .cleared(numbers: ["H.R. 77"]), undoCenter: center), [])
        XCTAssertNil(center.toast)
    }

    func testANewerActionBringsAClearedBillBack() async throws {
        let first = Self.row("BILLS-119hr77#2026-11-19#aaaa", actionText: "Passed the House")
        let harness = try makeStore(rows: [first])
        await harness.store.refresh()
        harness.store.clear([first.id], message: .cleared(numbers: ["H.R. 77"]), undoCenter: makeUndoCenter(ManualUndoScheduler()))
        XCTAssertEqual(harness.store.visibleRows, [])

        // The same answer keeps it cleared.
        await harness.store.refresh()
        XCTAssertEqual(harness.store.visibleRows, [])

        // The bill's next action is a new row id.
        let newer = Self.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate")
        harness.service.result = .success([newer])
        await harness.store.refresh()
        XCTAssertEqual(harness.store.visibleRows, [newer])
    }

    // MARK: - The caps

    func testRememberingKeepsTheLatestIDsUpToTheLimit() {
        let (list, added) = RecentActionsStore.remembering(["c", "a", "d", "d"], in: ["a", "b"], limit: 3)
        XCTAssertEqual(list, ["c", "a", "d"], "b, the oldest, goes; a moves up as it is given again; d once")
        XCTAssertEqual(added, ["c", "d"])
        XCTAssertEqual(RecentActionsStore.remembering(["a"], in: ["a"], limit: 3).added, [])
    }

    func testTheClearedAndSeenRowsKeepTheLatest300() async throws {
        XCTAssertEqual(RecentActionsStore.rememberedRowLimit, 300)
        let harness = try makeStore()
        let center = makeUndoCenter(ManualUndoScheduler())
        let ids = (0..<310).map { "row-\($0)" }
        harness.store.clear(Array(ids.prefix(200)), message: .clearedActions(count: 200), undoCenter: center)
        harness.store.clear(Array(ids.suffix(110)), message: .clearedActions(count: 110), undoCenter: center)
        XCTAssertEqual(harness.store.clearedRowIDs, Array(ids.suffix(300)), "the 10 oldest go")

        for start in stride(from: 0, to: 310, by: 50) {
            let page = ids[start..<min(start + 50, ids.count)].map { Self.row($0) }
            harness.service.result = .success(page)
            await harness.store.refresh()
            harness.store.markAllSeen()
        }
        XCTAssertEqual(harness.store.seenRowIDs, Array(ids.suffix(300)))

        let relaunched = RecentActionsStore(scope: harness.scope, defaults: harness.defaults, service: FakeRecentActionsService(rows: []))
        XCTAssertEqual(relaunched.clearedRowIDs.count, 300)
        XCTAssertEqual(relaunched.seenRowIDs.count, 300)
    }

    // MARK: - Seen (approved 2026-11-23)

    func testShowingUpdatesMarksEveryRowSeen() async throws {
        let rows = try Self.decodedFixture()
        // An account whose seen rows were saved before, so this list is not its first.
        let harness = try makeStore(rows: rows, seenRows: [])
        await harness.store.refresh()
        XCTAssertEqual(harness.store.unseenRowCount, 3)

        harness.store.markAllSeen()
        XCTAssertEqual(harness.store.unseenRowCount, 0)

        let newer = Self.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate")
        harness.service.result = .success([newer] + rows.dropFirst())
        await harness.store.refresh()
        XCTAssertEqual(harness.store.unseenRowCount, 1, "the newer action is not seen yet")
        harness.store.clear([newer.id], message: .cleared(numbers: ["H.R. 77"]), undoCenter: makeUndoCenter(ManualUndoScheduler()))
        XCTAssertEqual(harness.store.unseenRowCount, 0, "a cleared row never counts")
    }

    // MARK: - The first list counts as seen (UX-35, decided by the maintainers 2026-12-04)

    /// No seen rows saved for the account (the first launch after an update, a new device, a sign-in): the first list
    /// that loads counts as seen and its rows are saved as seen; a row in a later list counts. Clear, Undo and Updates
    /// showing work as before.
    func testTheFirstListCountsAsSeenAndARowInALaterListCounts() async throws {
        let rows = try Self.decodedFixture()
        let harness = try makeStore(rows: rows)
        XCTAssertNil(harness.savedSeenRows, "precondition: no seen rows saved")

        await harness.store.refresh()
        XCTAssertEqual(harness.store.unseenRowCount, 0, "the badge starts at 0")
        XCTAssertEqual(harness.store.seenRowIDs, rows.map(\.id))
        XCTAssertEqual(harness.savedSeenRows, rows.map(\.id), "saved on the device")

        let newer = Self.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate")
        harness.service.result = .success([newer] + rows.dropFirst())
        await harness.store.refresh()
        XCTAssertEqual(harness.store.unseenRowCount, 1, "a row that arrives in a later list counts")

        let center = makeUndoCenter(ManualUndoScheduler())
        harness.store.clear([newer.id], message: .cleared(numbers: ["H.R. 77"]), undoCenter: center)
        XCTAssertEqual(harness.store.unseenRowCount, 0, "a cleared row never counts")
        center.undo()
        XCTAssertEqual(harness.store.unseenRowCount, 1, "Undo counts it again")
        harness.store.clear([rows[1].id], message: .cleared(numbers: ["S. 570"]), undoCenter: center)
        center.undo()
        XCTAssertEqual(harness.store.unseenRowCount, 1, "a row of the first list stays seen through Clear and Undo")

        harness.store.markAllSeen()
        XCTAssertEqual(harness.store.unseenRowCount, 0)
        XCTAssertEqual(Set(harness.savedSeenRows ?? []), Set(rows.map(\.id) + [newer.id]))
    }

    /// Seen rows saved before, even none, mean a list has loaded for the account: the next list is not its first, so
    /// its rows count.
    func testSavedSeenRowsEvenNoneDoNotSeed() async throws {
        let rows = try Self.decodedFixture()
        let harness = try makeStore(rows: rows, seenRows: [])
        await harness.store.refresh()
        XCTAssertEqual(harness.store.unseenRowCount, 3)
        XCTAssertEqual(harness.savedSeenRows, [], "nothing is added to them")

        let seenOne = try makeStore(rows: rows, seenRows: [rows[0].id])
        await seenOne.store.refresh()
        XCTAssertEqual(seenOne.store.unseenRowCount, 2)
    }

    /// An empty first list is saved as seen rows (none), so every row of the next list counts, after a relaunch too.
    func testAnEmptyFirstListIsSavedSoTheNextListsRowsCount() async throws {
        let harness = try makeStore(rows: [])
        await harness.store.refresh()
        XCTAssertEqual(harness.store.listState, .empty)
        XCTAssertEqual(harness.savedSeenRows, [], "saved, with no row")

        let rows = try Self.decodedFixture()
        let relaunched = RecentActionsStore(scope: harness.scope, defaults: harness.defaults, service: FakeRecentActionsService(rows: rows))
        await relaunched.refresh()
        XCTAssertEqual(relaunched.unseenRowCount, 3, "every row that arrived after the empty first list counts")

        harness.service.result = .success(rows)
        await harness.store.refresh()
        XCTAssertEqual(harness.store.unseenRowCount, 3, "in the same run too")
    }

    /// A failed read seeds nothing; the next read that works does, whichever starts it (here Updates showing).
    func testAFailedFirstReadSeedsNothingAndTheNextReadThatWorksDoes() async throws {
        let rows = try Self.decodedFixture()
        let harness = try makeStore(rows: rows)
        harness.service.result = .failure(URLError(.notConnectedToInternet))
        await harness.store.refresh()
        harness.service.result = .failure(CancellationError())
        await harness.store.refresh()
        XCTAssertEqual(harness.store.seenRowIDs, [])
        XCTAssertNil(harness.savedSeenRows, "nothing saved")

        harness.service.result = .success(rows)
        await harness.store.refreshIfOlder(than: RecentActionsStore.updatesRefreshAge)
        XCTAssertEqual(harness.service.fetchCount, 3)
        XCTAssertEqual(harness.store.unseenRowCount, 0, "the first list that loads counts as seen")
        XCTAssertEqual(harness.savedSeenRows, rows.map(\.id))
    }

    /// Sign-out removes the seen rows (`clearCache`, and `clearAllCaches` when the account is not known), so the first
    /// list after the next sign-in counts as seen again.
    func testAfterSignOutTheFirstListOfTheNextSignInIsSeenAgain() async throws {
        let rows = try Self.decodedFixture()
        let newer = Self.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate")
        for knowsTheAccount in [true, false] {
            let harness = try makeStore(rows: rows)
            await harness.store.refresh()
            harness.store.markAllSeen()

            UserLocalDataPurge.purge(userId: knowsTheAccount ? harness.scope : nil, defaults: harness.defaults)
            XCTAssertNil(harness.savedSeenRows, "sign-out removes them")

            let signedIn = RecentActionsStore(
                scope: harness.scope,
                defaults: harness.defaults,
                service: FakeRecentActionsService(rows: [newer] + rows.dropFirst())
            )
            XCTAssertEqual(signedIn.seenRowIDs, [])
            await signedIn.refresh()
            XCTAssertEqual(signedIn.unseenRowCount, 0, "the first list after the sign-in counts as seen")
            XCTAssertEqual(harness.savedSeenRows, [newer.id] + rows.dropFirst().map(\.id))
        }
    }

    /// A store made again from the device (a relaunch) keeps the first list's rows seen, and its own first read is not
    /// a first list: a row that arrived since counts.
    func testAStoreMadeAgainKeepsTheFirstListsRowsSeen() async throws {
        let rows = try Self.decodedFixture()
        let harness = try makeStore(rows: rows)
        await harness.store.refresh()

        let newer = Self.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate")
        let relaunched = RecentActionsStore(
            scope: harness.scope,
            defaults: harness.defaults,
            service: FakeRecentActionsService(rows: [newer] + rows.dropFirst())
        )
        XCTAssertEqual(relaunched.seenRowIDs, rows.map(\.id))
        XCTAssertEqual(relaunched.unseenRowCount, 0)
        await relaunched.refresh()
        XCTAssertEqual(relaunched.unseenRowCount, 1)
    }

    /// The first list's seen rows are saved before the list itself, so a list is never kept without them.
    func testTheFirstListsSeenRowsAreSavedBeforeTheList() async throws {
        let suite = "recent-actions-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(RecordingDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let harness = try makeStore(rows: try Self.decodedFixture(), defaults: defaults)
        await harness.store.refresh()
        XCTAssertEqual(defaults.namesSet, [
            RecentActionsStore.seenStorageName(scope: harness.scope),
            RecentActionsStore.listStorageName(scope: harness.scope)
        ])
    }

    /// A list kept on the device with no seen rows saved (a build before this rule, or a launch that saved the list and
    /// lost the seen rows): it is the account's first list, so its rows count as seen as soon as the store is made, and
    /// rows that arrive in the next read count. A kept empty list (NOTHING YET) is the first list too.
    func testAKeptListWithNoSeenRowsSavedIsTheFirstList() async throws {
        let rows = try Self.decodedFixture()
        let newer = Self.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate")
        let harness = try makeStore(rows: rows)
        await harness.store.refresh()
        harness.defaults.removeObject(forKey: RecentActionsStore.seenStorageName(scope: harness.scope))

        let relaunched = RecentActionsStore(
            scope: harness.scope,
            defaults: harness.defaults,
            service: FakeRecentActionsService(rows: [newer] + rows.dropFirst())
        )
        XCTAssertEqual(relaunched.rows, rows, "the kept list shows")
        XCTAssertEqual(relaunched.unseenRowCount, 0, "no badge for the kept list's rows")
        XCTAssertEqual(harness.savedSeenRows, rows.map(\.id), "saved at once")
        await relaunched.refresh()
        XCTAssertEqual(relaunched.unseenRowCount, 1, "a row that arrived after the kept list counts")

        let empty = try makeStore(rows: [])
        await empty.store.refresh()
        empty.defaults.removeObject(forKey: RecentActionsStore.seenStorageName(scope: empty.scope))
        let emptyRelaunched = RecentActionsStore(scope: empty.scope, defaults: empty.defaults, service: FakeRecentActionsService(rows: rows))
        XCTAssertEqual(empty.savedSeenRows, [])
        await emptyRelaunched.refresh()
        XCTAssertEqual(emptyRelaunched.unseenRowCount, 3, "every row that arrived after the kept empty list counts")
    }

    /// A read that answers after the account signed out writes nothing: no seen rows and no list.
    func testAReadForASignedOutAccountSavesNoSeenRows() async throws {
        let suite = "recent-actions-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(RecordingDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let harness = try makeStore(rows: try Self.decodedFixture(), defaults: defaults)
        let gate = CancellableGate()
        harness.service.hold = gate
        let read = Task { await harness.store.refresh() }
        while harness.service.fetchCount == 0 { await Task.yield() }

        RecentActionsStore.clearCache(scope: harness.scope, defaults: harness.defaults)
        let setBeforeTheAnswer = defaults.namesSet
        gate.open()
        await read.value

        XCTAssertEqual(defaults.namesSet, setBeforeTheAnswer, "nothing written")
        XCTAssertEqual(harness.store.seenRowIDs, [])
        XCTAssertNil(harness.savedSeenRows)
    }

    // MARK: - The reader's own vote and watch come first

    private static let house = "BILLS-119hr900"
    private static let senate = "BILLS-119s456"
    private static let group = BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")

    func testALocalVoteEvenOneNotSavedYetOverridesTheServers() async throws {
        let votes = FakeBillVotesService()
        // A write whose outcome is unknown: the vote stays on the device, not saved yet (APPF-30).
        votes.setFeedbackError = URLError(.timedOut)
        let (billsStore, voteStore, scope) = await makeCompanionStore(bills: [], groups: [], votes: votes)
        let row = Self.row("r1", guid: "BILLS-119hr77", vote: .yea)

        XCTAssertEqual(RecentActionsStore.shown(row, billsStore: billsStore, watchedGUIDs: [], followsAreKnown: true).vote, .yea, "the server's")

        await voteStore.setVote(billId: "BILLS-119hr77", vote: .nay)
        XCTAssertEqual(voteStore.unsavedVote(for: "BILLS-119hr77"), .nay, "precondition: the Nay is not saved yet")

        XCTAssertEqual(RecentActionsStore.shown(row, billsStore: billsStore, watchedGUIDs: [], followsAreKnown: true).vote, .nay)
        await settleBillsCache(scope: scope)
    }

    func testTheGroupsVoteShowsOnTheRowForTheOtherMember() async throws {
        let (billsStore, voteStore, scope) = await makeCompanionStore(
            bills: [companionTestBill(Self.house), companionTestBill(Self.senate, status: .passed)],
            groups: [Self.group]
        )
        // The row shows S. 456 (the Passed member); the vote was cast on the group's card, which writes H.R. 900.
        let row = Self.row("r1", guid: Self.senate, number: "S. 456")
        XCTAssertNil(RecentActionsStore.shown(row, billsStore: billsStore, watchedGUIDs: [], followsAreKnown: true).vote)

        await voteStore.setVote(billId: Self.house, vote: .abstain)
        XCTAssertEqual(RecentActionsStore.shown(row, billsStore: billsStore, watchedGUIDs: [], followsAreKnown: true).vote, .abstain)
        await settleBillsCache(scope: scope)
    }

    func testALocalWatchOverridesWatchedFalse() async throws {
        var watched = companionTestBill(Self.senate)
        watched.userWatched = true
        let (billsStore, _, scope) = await makeCompanionStore(bills: [companionTestBill(Self.house), watched], groups: [Self.group])
        let row = Self.row("r1", guid: Self.house, number: "H.R. 900", vote: .yea, watched: false)

        // A watch on the other member, on a loaded bill.
        XCTAssertTrue(RecentActionsStore.shown(row, billsStore: billsStore, watchedGUIDs: [], followsAreKnown: true).isWatched)
        // A watch in the profile, under a text-version guid.
        let (plainStore, _, plainScope) = await makeCompanionStore(bills: [], groups: [])
        XCTAssertTrue(RecentActionsStore.shown(row, billsStore: plainStore, watchedGUIDs: ["BILLS-119hr900ih"], followsAreKnown: true).isWatched)
        XCTAssertFalse(RecentActionsStore.shown(row, billsStore: plainStore, watchedGUIDs: ["BILLS-119hr901"], followsAreKnown: true).isWatched)

        // The app's own state comes first once the account's follows are known; before that the server's shows.
        let serverWatched = Self.row("r2", guid: Self.house, number: "H.R. 900", watched: true)
        XCTAssertFalse(RecentActionsStore.shown(serverWatched, billsStore: plainStore, watchedGUIDs: [], followsAreKnown: true).isWatched)
        XCTAssertTrue(RecentActionsStore.shown(serverWatched, billsStore: plainStore, watchedGUIDs: [], followsAreKnown: false).isWatched)
        await settleBillsCache(scope: scope)
        await settleBillsCache(scope: plainScope)
    }

    // MARK: - Loading, empty and error states

    func testTheStatesBeforeAndAfterALoad() async throws {
        let harness = try makeStore(rows: [])
        XCTAssertEqual(harness.store.listState, .loading, "nothing kept yet")

        await harness.store.refresh()
        XCTAssertEqual(harness.store.listState, .empty, "NOTHING YET")

        harness.service.result = .failure(URLError(.badServerResponse))
        await harness.store.refresh()
        XCTAssertEqual(harness.store.listState, .failed(message: "We couldn't load recent actions right now. Try again in a moment."))

        harness.service.result = .failure(URLError(.notConnectedToInternet))
        await harness.store.refresh()
        XCTAssertEqual(harness.store.listState, .failed(message: "Can't reach Billboard right now. Check your connection and try again."))

        let rows = try Self.decodedFixture()
        harness.service.result = .success(rows)
        await harness.store.refresh()
        XCTAssertEqual(harness.store.listState, .rows(rows))
        XCTAssertNil(harness.store.errorMessage)

        // Offline after a list loaded: the kept rows show, and the error is kept for the banner.
        harness.service.result = .failure(URLError(.notConnectedToInternet))
        await harness.store.refresh()
        XCTAssertEqual(harness.store.listState, .rows(rows))
        XCTAssertNotNil(harness.store.errorMessage)
    }

    func testACancelledReadSaysNothing() async throws {
        let harness = try makeStore(rows: [])
        harness.service.result = .failure(CancellationError())
        await harness.store.refresh()
        XCTAssertNil(harness.store.errorMessage)
        XCTAssertEqual(harness.store.listState, .loading)
    }

    func testTheListStateRule() {
        let row = Self.row("r1")
        XCTAssertEqual(RecentActionsStore.listState(visibleRows: [row], hasList: true, isLoading: true, errorMessage: "x"), .rows([row]))
        XCTAssertEqual(RecentActionsStore.listState(visibleRows: [], hasList: false, isLoading: true, errorMessage: nil), .loading)
        XCTAssertEqual(RecentActionsStore.listState(visibleRows: [], hasList: true, isLoading: true, errorMessage: nil), .empty, "no flash of the spinner over a kept empty list")
        XCTAssertEqual(RecentActionsStore.listState(visibleRows: [], hasList: false, isLoading: true, errorMessage: "x"), .loading, "Try again shows the spinner")
        XCTAssertEqual(
            RecentActionsStore.listState(visibleRows: [], hasList: true, isLoading: true, errorMessage: "x"),
            .loading,
            "Try again over a kept empty or cleared list shows the spinner, never NOTHING YET before a read has worked"
        )
        XCTAssertEqual(RecentActionsStore.listState(visibleRows: [], hasList: true, isLoading: false, errorMessage: "x"), .failed(message: "x"))
    }

    /// A failed read with no row to show, tried again: COULDN'T LOAD, the spinner while the read is out (never NOTHING
    /// YET), then COULDN'T LOAD again or the list.
    func testTryingAgainAfterAFailedReadShowsTheSpinnerWhileItRuns() async throws {
        let rows = try Self.decodedFixture()
        let harness = try makeStore(rows: rows)
        await harness.store.refresh()
        harness.store.clear(rows.map(\.id), message: .clearedActions(count: rows.count), undoCenter: makeUndoCenter(ManualUndoScheduler()))
        harness.service.result = .failure(URLError(.notConnectedToInternet))
        await harness.store.refresh()
        let offline = RecentActionsStore.ListState.failed(message: "Can't reach Billboard right now. Check your connection and try again.")
        XCTAssertEqual(harness.store.listState, offline, "every row cleared, then a failed read")

        let gate = CancellableGate()
        harness.service.hold = gate
        let retry = Task { await harness.store.refresh() }
        while harness.service.fetchCount < 3 { await Task.yield() }
        XCTAssertEqual(harness.store.listState, .loading, "the spinner, not NOTHING YET")
        gate.open()
        await retry.value
        XCTAssertEqual(harness.store.listState, offline, "it failed again")

        let newer = Self.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate")
        harness.service.result = .success([newer])
        harness.service.hold = nil
        await harness.store.refresh()
        XCTAssertEqual(harness.store.listState, .rows([newer]))
    }
}

// MARK: - Fakes

/// `GET /recent-actions`: `result` answers each read; with `hold` set, each read waits for it to open.
@MainActor
final class FakeRecentActionsService: RecentActionsServicing {
    var result: Result<[RecentAction], Error>
    var hold: CancellableGate?
    private(set) var fetchCount = 0

    init(rows: [RecentAction]) {
        result = .success(rows)
    }

    func fetchRecentActions() async throws -> [RecentAction] {
        fetchCount += 1
        if let hold { try await hold.wait() }
        return try result.get()
    }
}

/// `UserDefaults` that records the name of each value set, in order.
final class RecordingDefaults: UserDefaults {
    private(set) var namesSet: [String] = []

    override func set(_ value: Any?, forKey defaultName: String) {
        namesSet.append(defaultName)
        super.set(value, forKey: defaultName)
    }
}

/// An undo timer the test fires by hand.
@MainActor
final class ManualUndoScheduler: UndoTimerScheduling {
    final class Entry {
        let fire: @MainActor @Sendable () -> Void
        var isCancelled = false
        init(fire: @escaping @MainActor @Sendable () -> Void) { self.fire = fire }
    }

    private(set) var entries: [Entry] = []

    func schedule(after seconds: TimeInterval, _ fire: @escaping @MainActor @Sendable () -> Void) -> UndoTimerCancellation {
        let entry = Entry(fire: fire)
        entries.append(entry)
        return UndoTimerCancellation { entry.isCancelled = true }
    }

    /// Fires the latest timer, as it would after 4 seconds, unless it was cancelled.
    func fireLatest() {
        guard let entry = entries.last, !entry.isCancelled else { return }
        entry.fire()
    }
}
