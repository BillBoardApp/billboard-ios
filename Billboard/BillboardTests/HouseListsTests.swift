import SwiftUI
import XCTest
@testable import Billboard

/// The rules of the House's weekly lists (`HouseLists`), what the app says of them, and when it reads them for someone
/// signed in (`HouseListsStore`). The screens are `HouseListScreensTests`'.
@MainActor
final class HouseListsTests: XCTestCase {
    private typealias Fixture = PublicBillsFixture

    // MARK: - Fixtures

    private func date(_ text: String) throws -> Date {
        try XCTUnwrap(FlexibleISO8601.parse(text), text)
    }

    /// The lists as the app decodes them.
    private func lists(_ lists: [[String: Any]]?) throws -> HouseLists {
        HouseLists(try JSONDecoder().decode(UserAPIContractsV1.PublicBillsIndex.self, from: Fixture.index(houseLists: lists)).houseLists)
    }

    private static let january11 = Fixture.houseList("2027-01-11", showUntil: "2027-01-18T05:00:00.000Z", ["BILLS-120hr1", "BILLS-120hr2"], changesTo: ["BILLS-120hr2"])

    // MARK: - The words

    /// The four lines and the two titles, word for word. "This week" starts with the Monday in Washington, wherever the phone
    /// is, in winter and in summer time.
    func testTheWordsChangeOnMondayInWashington() throws {
        let original = NSTimeZone.default
        addTeardownBlock { NSTimeZone.default = original }
        let january = try lists([Self.january11])
        let july = try lists([Fixture.houseList("2027-07-12", showUntil: "2027-07-19T04:00:00.000Z", ["BILLS-120hr1", "BILLS-120hr2"], changesTo: ["BILLS-120hr2"])])
        // At that moment it is Sunday evening in Honolulu and Monday afternoon in Tokyo.
        for zone in ["Pacific/Honolulu", "America/New_York", "Asia/Tokyo"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
            for (lists, day, before, monday) in [
                (january, "January 11", "2027-01-11T04:59:59Z", "2027-01-11T05:00:00Z"),
                (july, "July 12", "2027-07-12T03:59:59Z", "2027-07-12T04:00:00Z")
            ] {
                let (before, monday) = (try date(before), try date(monday))
                XCTAssertEqual(lists.line(for: ["BILLS-120hr1"], at: before), "On the House's list for the week of \(day). The House may vote on it then.", zone)
                XCTAssertEqual(lists.line(for: ["BILLS-120hr2"], at: before), "On the House's list for the week of \(day). The House may vote on changes to it then.", zone)
                XCTAssertEqual(lists.weeks(at: before).map { $0.title(at: before) }, ["The House's list for the week of \(day)"], zone)
                XCTAssertEqual(lists.line(for: ["BILLS-120hr1"], at: monday), "On the House's list for this week. The House may vote on it.", zone)
                XCTAssertEqual(lists.line(for: ["BILLS-120hr2"], at: monday), "On the House's list for this week. The House may vote on changes to it.", zone)
                XCTAssertEqual(lists.weeks(at: monday).map { $0.title(at: monday) }, ["The House's list this week"], zone)
            }
        }
        XCTAssertEqual(HouseLists.meaning, "The House's majority leaders choose this list, and it can change. The Senate doesn't publish one.")
    }

    // MARK: - For how long

    /// A list stops at its `showUntil`, to the second, which can be before its week starts: 24 hours after the server last
    /// read the House's list. An old copy says nothing then.
    func testNothingShowsFromShowUntilOn() throws {
        for (weekOf, showUntil) in [("2027-01-11", "2027-01-12T19:40:00.000Z"), ("2027-01-18", "2027-01-12T19:40:00.000Z"), ("2027-01-11", "2027-01-18T05:00:00Z")] {
            let lists = try lists([Fixture.houseList(weekOf, showUntil: showUntil, ["BILLS-120hr1"])])
            let end = try date(showUntil)
            let last = end.addingTimeInterval(-1)
            XCTAssertNotNil(lists.line(for: ["BILLS-120hr1"], at: last))
            XCTAssertEqual(lists.weeks(at: last).count, 1)
            for later in [end, end.addingTimeInterval(90 * 86_400)] {
                XCTAssertNil(lists.line(for: ["BILLS-120hr1"], at: later))
                XCTAssertEqual(lists.weeks(at: later), [])
            }
        }
    }

    /// A list that is open when it stops counting is named by its week: it may be another week by then.
    func testAListThatNoLongerCountsIsNotThisWeeks() throws {
        let lists = try lists([Self.january11])
        let week = try XCTUnwrap(lists.weeks(at: try date("2027-01-12T17:00:00Z")).first)
        XCTAssertEqual(week.title(at: try date("2027-01-18T05:00:00Z")), "The House's list for the week of January 11")
    }

    // MARK: - Two lists, and pairs

    /// A bill on two lists has the line of the earliest that still counts, whichever order they come in.
    func testABillOnTwoListsHasTheEarliestThatCounts() throws {
        let later = Fixture.houseList("2027-01-18", showUntil: "2027-01-25T05:00:00.000Z", ["BILLS-120hr2"])
        let lists = try lists([later, Self.january11])
        let tuesday = try date("2027-01-12T17:00:00Z")
        XCTAssertEqual(lists.weeks(at: tuesday).map(\.id), ["2027-01-11", "2027-01-18"])
        XCTAssertEqual(lists.line(for: ["BILLS-120hr2"], at: tuesday), "On the House's list for this week. The House may vote on changes to it.")
        // The first list lapses early: the server could not read the House's page for a day.
        let early = try self.lists([later, Fixture.houseList("2027-01-11", showUntil: "2027-01-12T10:00:00.000Z", ["BILLS-120hr2"])])
        XCTAssertEqual(early.line(for: ["BILLS-120hr2"], at: tuesday), "On the House's list for the week of January 18. The House may vote on it then.")
    }

    /// A pair of identical bills is on a list when either of the two is.
    func testAPairIsOnAListWhenEitherIs() throws {
        let tuesday = try date("2027-01-12T17:00:00Z")
        let pair = ["BILLS-120hr3", "BILLS-120s4"]
        for listed in [["BILLS-120hr3"], ["BILLS-120s4"], pair] {
            let lists = try lists([Fixture.houseList("2027-01-11", showUntil: "2027-01-18T05:00:00Z", listed)])
            XCTAssertEqual(lists.line(for: pair, at: tuesday), "On the House's list for this week. The House may vote on it.", "\(listed)")
        }
        // Changes to one of them, and the other for its own vote.
        let changes = try lists([Fixture.houseList("2027-01-11", showUntil: "2027-01-18T05:00:00Z", pair, changesTo: ["BILLS-120hr3"])])
        XCTAssertEqual(changes.line(for: pair, at: tuesday), "On the House's list for this week. The House may vote on it.")
        XCTAssertEqual(changes.line(for: ["BILLS-120hr3"], at: tuesday), "On the House's list for this week. The House may vote on changes to it.")
        XCTAssertNil(changes.line(for: ["BILLS-120hr30"], at: tuesday))
        XCTAssertNil(changes.line(for: [], at: tuesday))
    }

    /// The bills a phone has, in the list's order. A pair is there once, on its House bill, and also when the phone has only
    /// the other one; a bill the phone doesn't have is left out.
    func testTheBillsOfAListThatThePhoneHas() throws {
        let lists = try lists([Fixture.houseList("2027-01-11", showUntil: "2027-01-18T05:00:00Z", [
            "BILLS-120hr9", "BILLS-120s4", "BILLS-120hr404", "BILLS-120hr1", "BILLS-120hr3", "BILLS-120s6"
        ])])
        let companions = CompanionGroupIndex(groups: [
            BillCompanionGroup(primaryGuid: "BILLS-120hr3", memberGuids: ["BILLS-120hr3", "BILLS-120s4"], relationship: "identical"),
            BillCompanionGroup(primaryGuid: "BILLS-120hr5", memberGuids: ["BILLS-120hr5", "BILLS-120s6"], relationship: "identical")
        ])
        let phone: Set = ["BILLS-120hr1", "BILLS-120hr3", "BILLS-120s4", "BILLS-120s6", "BILLS-120hr9", "BILLS-120hr77"]
        let week = try XCTUnwrap(lists.weeks(at: try date("2027-01-12T17:00:00Z")).first)
        XCTAssertEqual(week.bills(companions: companions) { phone.contains($0) ? $0 : nil }, ["BILLS-120hr9", "BILLS-120hr3", "BILLS-120hr1", "BILLS-120s6"])
        XCTAssertEqual(week.bills(companions: companions) { _ in nil as String? }, [])
    }

    // MARK: - An index that says something else

    /// Each of these is skipped, and nothing beside it.
    func testAnIndexWithSomethingUnreadableIsHarmless() throws {
        XCTAssertEqual(try lists(nil), HouseLists())
        XCTAssertEqual(try lists([]), HouseLists())
        let lists = try lists([
            Fixture.houseList("next week", showUntil: "2027-01-18T05:00:00Z", ["BILLS-120hr1"]),
            Fixture.houseList("2027-02-30", showUntil: "2027-03-18T05:00:00Z", ["BILLS-120hr1"]),
            Fixture.houseList("2027-01-04", showUntil: "soon", ["BILLS-120hr1"]),
            Fixture.houseList("2027-01-11", showUntil: "2027-01-18T05:00:00Z", []),
            Fixture.houseList("2027-01-18", showUntil: "2027-01-25T05:00:00Z", ["not a bill", "BILLS-120hr2is", "BILLS-120hr2"]),
            Fixture.houseList("2027-01-25", showUntil: "2027-02-01T05:00:00Z", ["", "120hr1"])
        ])
        let weeks = lists.weeks(at: try date("2027-01-08T15:00:00Z"))
        XCTAssertEqual(weeks.map(\.id), ["2027-01-18"])
        XCTAssertEqual(weeks.first?.bills.map(\.guid), ["BILLS-120hr2"])
    }

    /// The lists of the sample index in the server's contracts, on the evening the sample is of.
    func testTheContractsSampleReads() throws {
        let lists = try lists([
            Fixture.houseList("2027-02-15", showUntil: "2027-02-17T19:40:00.000Z", ["BILLS-120hr9010"]),
            Fixture.houseList("2027-02-22", showUntil: "2027-02-17T19:40:00.000Z", ["BILLS-120s9005", "BILLS-120hr9011"], changesTo: ["BILLS-120s9005"])
        ])
        let now = try date("2027-02-16T20:10:00.000Z")
        XCTAssertEqual(lists.weeks(at: now).map { $0.title(at: now) }, ["The House's list this week", "The House's list for the week of February 22"])
        XCTAssertEqual(lists.line(for: ["BILLS-120s9005"], at: now), "On the House's list for the week of February 22. The House may vote on changes to it then.")
        XCTAssertEqual(lists.weeks(at: try date("2027-02-17T19:40:00Z")), [])
    }

    // MARK: - Changing by itself

    /// What a list says changes at its Monday and at its end, and the lists are unequal across each of the two, so that a
    /// screen left open is drawn again.
    func testTheListsTurnWhenAWeekStartsAndWhenAListEnds() throws {
        let lists = try lists([Self.january11, Fixture.houseList("2027-01-18", showUntil: "2027-01-12T19:40:00Z", ["BILLS-120hr5"])])
        let turns = try ["2027-01-11T05:00:00Z", "2027-01-12T19:40:00Z", "2027-01-18T05:00:00Z"].map(date)
        var now = try date("2027-01-08T15:00:00Z")
        var shown = [lists.turned(at: now)]
        for turn in turns {
            XCTAssertEqual(lists.nextTurn(after: now), turn)
            XCTAssertEqual(lists.turned(at: turn.addingTimeInterval(-1)), shown.last, "nothing changed yet")
            now = turn
            shown.append(lists.turned(at: now))
        }
        XCTAssertNil(lists.nextTurn(after: now))
        for (before, after) in zip(shown, shown.dropFirst()) { XCTAssertNotEqual(before, after) }
        XCTAssertNil(HouseLists().nextTurn(after: now))
    }

    // MARK: - Reading them for someone signed in

    private static let index = "v1/index.json"
    private static let hr1 = ["BILLS-120hr1"]

    /// What the store's clock says.
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    private func server(_ guid: String = "BILLS-120hr1", browseEnabled: Bool = true) -> PublicBillsServer {
        PublicBillsServer([Self.index: .ok(index(guid, browseEnabled: browseEnabled))])
    }

    private func index(_ guid: String, browseEnabled: Bool = true) -> Data {
        Fixture.index(browseEnabled: browseEnabled, houseLists: [Fixture.houseList("2027-01-11", showUntil: "2027-01-18T05:00:00Z", [guid])])
    }

    private func store(_ server: PublicBillsServer) -> HouseListsStore {
        HouseListsStore(service: server.service(), now: { self.now })
    }

    /// The bills on the lists the store has.
    private func listed(_ store: HouseListsStore) throws -> [String] {
        store.lists.weeks(at: try date("2027-01-12T17:00:00Z")).flatMap { $0.bills.map(\.guid) }
    }

    /// The index alone, with nothing in the request about the phone, the app or the person, and nothing is saved. Whether
    /// Browse is switched off makes no difference.
    func testTheListsComeFromTheIndexAlone() async throws {
        for browseEnabled in [true, false] {
            let server = server(browseEnabled: browseEnabled)
            let store = store(server)
            XCTAssertEqual(store.lists, HouseLists())
            await store.readIfOld()
            XCTAssertEqual(try listed(store), Self.hr1)
            XCTAssertEqual(server.paths, [Self.index])
            XCTAssertEqual(server.requests.first?.allHTTPHeaderFields, ["Accept": "application/json", "Accept-Language": "en", "User-Agent": "Billboard"])
            XCTAssertNil(server.requests.first?.url?.query())
        }
        XCTAssertNil(HouseListsStore().service.files.directory, "the app's own store has nowhere to save")
    }

    /// A read lasts 30 minutes, and there is no second one while it is under way.
    func testAReadLastsHalfAnHour() async throws {
        let server = server()
        let store = store(server)
        await store.readIfOld()
        server[Self.index] = .ok(index("BILLS-120hr2"))
        now += 30 * 60
        await store.readIfOld()
        XCTAssertEqual(server.paths.count, 1)
        XCTAssertEqual(try listed(store), Self.hr1)
        now += 1
        let reply = PublicBillsServer.HeldReply()
        server[Self.index] = .held(reply)
        let slow = Task { await store.readIfOld() }
        while server.paths.count < 2 { await Task.yield() }
        now += 60
        await store.readIfOld()
        XCTAssertEqual(server.paths.count, 2)
        reply.answer(.ok(index("BILLS-120hr2")))
        await slow.value
        XCTAssertEqual(try listed(store), ["BILLS-120hr2"])
        // A clock that was set back doesn't stop the reading.
        now -= 86_400
        server[Self.index] = .ok(index("BILLS-120hr1"))
        await store.readIfOld()
        XCTAssertEqual(server.paths.count, 3)
    }

    /// After a read that failed the next may come 5 minutes later. What was read before stays, for as long as it counts.
    func testAFailedReadIsTriedAgainAfterFiveMinutes() async throws {
        for reply in [.failure(URLError(.notConnectedToInternet)), .status(429), .status(503), .ok(Data("{}".utf8))] as [PublicBillsServer.Reply] {
            let server = server()
            let store = store(server)
            await store.readIfOld()
            server[Self.index] = reply
            now += 31 * 60
            await store.readIfOld()
            XCTAssertEqual(server.paths.count, 2)
            XCTAssertEqual(try listed(store), Self.hr1)

            server[Self.index] = .ok(index("BILLS-120hr2"))
            now += 5 * 60
            await store.readIfOld()
            XCTAssertEqual(server.paths.count, 2)
            now += 1
            await store.readIfOld()
            XCTAssertEqual(server.paths.count, 3)
            XCTAssertEqual(try listed(store), ["BILLS-120hr2"])
        }
        let server = PublicBillsServer([Self.index: .status(503)])
        let store = store(server)
        await store.readIfOld()
        XCTAssertEqual(store.lists, HouseLists())
    }

    /// An index in which the House has no list takes the old ones away.
    func testAnIndexWithoutListsClearsThem() async throws {
        let server = server()
        let store = store(server)
        await store.readIfOld()
        server[Self.index] = .ok(Fixture.index())
        now += 31 * 60
        await store.readIfOld()
        XCTAssertEqual(store.lists, HouseLists())
    }
}
