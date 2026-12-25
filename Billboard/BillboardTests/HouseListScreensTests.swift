import Combine
import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// The House's weekly lists on the screens, signed in and in Browse: the line on a bill's page, the rows above the groups of
/// Where bills stand and the lists they open. Their dates and words are `HouseListsTests`'.
@MainActor
final class HouseListScreensTests: XCTestCase {
    private typealias Fixture = PublicBillsFixture

    private static let index = "v1/index.json"
    private static let thisWeek = "The House's list this week"
    private static let nextWeek = "The House's list for the week of January 18"
    private static let meaning = "The House's majority leaders choose this list, and it can change. The Senate doesn't publish one."
    private static let line = "On the House's list for this week. The House may vote on it."
    private static let changesLine = "On the House's list for this week. The House may vote on changes to it."
    private static let laterLine = "On the House's list for the week of January 18. The House may vote on it then."
    private static let menu = "billStages.congress"
    private static let rows = ["billStages.houseList.2027-01-11", "billStages.houseList.2027-01-18"]
    private static let groups = UserAPIContractsV1.billStageTable.groups.map { "billStages.group.\($0.group)" }
    private static let pair = ["BILLS-120hr3", "BILLS-120s4"]

    override func setUp() async throws {
        setClock("2027-01-12T17:00:00Z")
    }

    override func tearDown() async throws {
        CongressCalendar.clock = { BillboardTestBundle.pinnedCongressDate }
    }

    // MARK: - Fixtures

    /// Sets the app's clock, which then stands still or runs on.
    private func setClock(_ text: String, runsOn: Bool = false) {
        let date = FlexibleISO8601.parse(text)!
        let start = Date()
        CongressCalendar.clock = { runsOn ? date.addingTimeInterval(Date().timeIntervalSince(start)) : date }
    }

    /// This week's list: a bill, the Senate's bill of a pair, one that no phone has, and a bill with changes to vote on. Next
    /// week's: two bills, one of them on this week's list too.
    private static let lists = [
        Fixture.houseList("2027-01-11", showUntil: "2027-01-13T14:40:00.000Z", ["BILLS-120hr2", "BILLS-120s4", "BILLS-120hr404", "BILLS-120hr1"], changesTo: ["BILLS-120hr1"]),
        Fixture.houseList("2027-01-18", showUntil: "2027-01-13T14:40:00.000Z", ["BILLS-120hr5", "BILLS-120hr2"])
    ]

    private func houseLists(_ lists: [[String: Any]]? = nil) throws -> HouseLists {
        HouseLists(try JSONDecoder().decode(UserAPIContractsV1.PublicBillsIndex.self, from: Fixture.index(houseLists: lists ?? Self.lists)).houseLists)
    }

    private func label(_ title: String, _ count: String?) -> String {
        [title, count].compactMap { $0 }.joined(separator: ", ") + ". \(Self.meaning)"
    }

    /// What VoiceOver stops on of Where bills stand's menu and rows, in order.
    private func controls(_ host: AccessibilityTreeText.Host) -> [String] {
        host.elements().map(\.identifier).filter { $0.hasPrefix("billStages.") }
    }

    private func labels(of identifiers: [String], _ host: AccessibilityTreeText.Host) -> [String?] {
        identifiers.map { host.label(ofIdentifier: $0) }
    }

    /// The titles of the cards that show, in order.
    private func cards(_ host: AccessibilityTreeText.Host, _ titles: [String]) -> [String] {
        host.strings().compactMap { text in titles.first { text.hasPrefix("\($0). ") } }
    }

    @discardableResult
    private func wait<Value>(_ work: @escaping @MainActor () async -> Value) throws -> Value {
        var result: Value?
        Task { result = await work() }
        let deadline = Date().addingTimeInterval(20)
        while result == nil, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        return try XCTUnwrap(result, "the work did not end")
    }

    /// The lists a hosted screen gets, which a test can change.
    private final class Shown: ObservableObject {
        @Published var lists: HouseLists
        @Published var phase = ScenePhase.active
        init(_ lists: HouseLists = HouseLists()) { self.lists = lists }
    }

    private struct WithLists<Screen: View>: View {
        @ObservedObject var shown: Shown
        let screen: Screen
        var body: some View { screen.houseLists(shown.lists) }
    }

    // MARK: - Signed in

    private static let titles = ["Solar loans", "Rural clinics", "Bridge repairs", "Park signs", "Not listed"]

    private func signedInRows() -> [BillsManifestItem] {
        [("BILLS-120hr1", "Solar loans", "committee"), ("BILLS-120hr2", "Rural clinics", "calendar"), ("BILLS-120hr3", "Bridge repairs", "committee"),
         ("BILLS-120s4", "Bridge repairs", "committee"), ("BILLS-120hr5", "Park signs", "committee"), ("BILLS-120hr6", "Not listed", "committee"),
         ("BILLS-119hr7", "An older bill", "committee")].map { guid, title, stage in
            let locator = BillsService.deriveLocator(from: guid)
            return BillsManifestItem(
                guid: guid, congress: locator?.congress, billType: locator?.billType, billID: locator?.billID,
                updatedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-86_400)),
                subCategories: ["Energy"], lifeAreas: [], sponsors: [], cosponsors: [], title: title, billStatus: "Updated",
                facts: .init(stage: stage, stageOn: "2027-01-08")
            )
        }
    }

    private func service() -> FakeBillsService {
        let service = FakeBillsService()
        service.cachedGroups = [BillCompanionGroup(primaryGuid: Self.pair[0], memberGuids: Self.pair, relationship: "identical")]
        service.manifestResults = [.success(signedInRows())]
        return service
    }

    private func detail(_ guid: String, _ title: String) -> Bill {
        let locator = BillsService.deriveLocator(from: guid)
        return Bill(
            id: UUID.deterministic(from: guid), title: title, category: "Energy", soWhat: "Why it matters here.",
            storedAt: "2027-01-08T15:00:00.000Z", billStatus: .updated, guid: guid, congress: locator?.congress,
            billType: locator?.billType, billID: locator?.billID, userVoted: false, isProcessedDetailHydrated: true, manifestFacts: .empty
        )
    }

    private func store(_ service: FakeBillsService, holding bills: [Bill]? = nil, isWhole: Bool = true) throws -> BillsStore {
        let scope = "house-lists-tests-\(UUID().uuidString)"
        addTeardownBlock { @MainActor in BillsStore.clearCachedBills(scope: scope) }
        let store = bills.map { BillsStore(bills: $0, cacheScope: scope, service: service, preferencesService: FakePreferencesService()) }
            ?? BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        if isWhole {
            try wait { await store.loadEveryBillForSearch(historyWindow: .oneWeek) }
        } else {
            try wait { await store.load(historyWindow: .oneWeek) }
        }
        XCTAssertEqual(store.hasFullManifestCoverage, isWhole, "precondition")
        return store
    }

    /// `view` with the stores the signed-in app has.
    private func signedIn(_ view: some View, _ store: BillsStore) -> some View {
        let voteStore = BillVoteStore(cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)), service: FakeBillVotesService())
        store.connect(voteStore: voteStore)
        let appState = AppState()
        appState.hasCompletedHomeQueueReconciliation = true
        appState.isReconcilingHomeQueue = false
        return NavigationStack { view }
            .environmentObject(store)
            .environmentObject(UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService()))
            .environmentObject(voteStore)
            .environmentObject(AppReadState(scope: .user("house-lists"), store: InMemoryReadStateStore()))
            .environmentObject(appState)
            .environmentObject(BillAlertsStore(alerts: []))
            .environmentObject(CongressMembersManifestStore(service: FakeCongressService()))
    }

    private func host(_ view: some View, _ shown: Shown, height: CGFloat = 3000) -> AccessibilityTreeText.Host {
        AccessibilityTreeText.Host(WithLists(shown: shown, screen: view), size: CGSize(width: 390, height: height), settle: 0.3)
    }

    /// Runs `test` with a signed-in API that never answers, for the bill page's own reads.
    private func offline(_ test: @MainActor () throws -> Void) throws {
        try APIClient.$current.withValue(APIClient(transport: { _ in throw URLError(.notConnectedToInternet) })) { try test() }
    }

    /// The rows are between the menu and the groups, read as the groups' rows are, with the bills this phone has. The groups
    /// stay as they are without them.
    func testTheListsStandAboveTheGroups() throws {
        let store = try store(service())
        let without = host(signedIn(BillStagesScreen(), store), Shown())
        XCTAssertTrue(without.run(until: { without.text().contains("In committee, 4 bills") }), without.text())
        XCTAssertEqual(controls(without), [Self.menu] + Self.groups)
        let groups = labels(of: Self.groups, without)
        without.close()

        let host = host(signedIn(BillStagesScreen(), store), Shown(try houseLists()))
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.strings().contains(label(Self.thisWeek, "3 bills")) }), host.text())
        XCTAssertEqual(controls(host), [Self.menu] + Self.rows + Self.groups)
        XCTAssertEqual(labels(of: Self.rows, host), [label(Self.thisWeek, "3 bills"), label(Self.nextWeek, "2 bills")])
        XCTAssertEqual(labels(of: Self.groups, host), groups)
        for row in Self.rows {
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(host.frame(ofIdentifier: row)).height, 44)
            XCTAssertEqual(host.traits(ofIdentifier: row)?.contains(.button), true)
        }
    }

    /// Until every bill is in there is no count, as for the groups. A list of bills that the phone doesn't have goes then.
    func testTheCountsWaitForEveryBill() throws {
        let service = service()
        let loading = CancellableGate()
        service.holdFullManifest = loading
        let unknown = Fixture.houseList("2027-01-18", showUntil: "2027-01-13T14:40:00.000Z", ["BILLS-120hr404"])
        let host = host(signedIn(BillStagesScreen(), try store(service, isWhole: false)), Shown(try houseLists([Self.lists[0], unknown])))
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.strings().contains(BillStagesScreen.loadingText) }), host.text())
        XCTAssertEqual(labels(of: Self.rows, host), [label(Self.thisWeek, nil), label(Self.nextWeek, nil)])
        loading.open()
        XCTAssertTrue(host.run(until: { host.strings().contains(label(Self.thisWeek, "3 bills")) }), host.text())
        XCTAssertEqual(controls(host), [Self.menu, Self.rows[0]] + Self.groups)
    }

    /// Only with the Congress in office, and only while a list counts.
    func testTheRowsAreOfTheCongressInOffice() throws {
        let congresses = [BillStagesCongress(number: 120, hasEnded: false, counts: nil), BillStagesCongress(number: 119, hasEnded: true, counts: nil)]
        for (picked, clock, isShown) in [(nil, "2027-01-12T17:00:00Z", true), (119, "2027-01-12T17:00:00Z", false), (120, "2027-01-13T14:40:00Z", false)] as [(Int?, String, Bool)] {
            setClock(clock)
            let content = NavigationStack {
                BillStagesContent(congresses: congresses, pickedCongress: .constant(picked), coverage: .everyBill, onRetry: {}, houseLists: { _ in
                    HouseListRows { $0.bills.count } link: { _, row in Button {} label: { row } }
                }) { _, _ in EmptyView() }
            }
            let host = host(content, Shown(try houseLists()))
            defer { host.close() }
            XCTAssertEqual(controls(host).filter(Self.rows.contains), isShown ? Self.rows : [], "\(clock), \(picked ?? 0)")
        }
    }

    /// A list has its bills in the House's order, a pair once, each with its usual date and nothing about the House's list. A
    /// bill's page has the line.
    func testAListOpensInTheHousesOrder() throws {
        try offline {
            let service = service()
            service.processedBillResult = .success(detail("BILLS-120hr1", "Solar loans"))
            let shown = Shown(try houseLists())
            let host = host(signedIn(BillStagesScreen(), try store(service)), shown)
            defer { host.close() }
            XCTAssertTrue(host.run(until: { host.strings().contains(label(Self.thisWeek, "3 bills")) }), host.text())
            XCTAssertTrue(host.activate(identifier: Self.rows[0], settle: 0.5))
            XCTAssertTrue(host.run(untilSettled: { host.strings().contains("\(Self.thisWeek), 3 bills") }), host.text())
            XCTAssertEqual(cards(host, Self.titles), ["Rural clinics", "Bridge repairs", "Solar loans"])
            XCTAssertTrue(host.strings().contains(Self.meaning), host.text())
            XCTAssertEqual(host.navigationController?.topViewController?.navigationItem.title, BillStagesScreen.title)
            let slips = host.strings().filter { text in Self.titles.contains { text.hasPrefix("\($0). ") } }
            for slip in slips {
                XCTAssertTrue(slip.contains("Last updated"), slip)
                XCTAssertFalse(slip.contains("Latest step") || slip.contains("House's list"), slip)
            }

            // The page of a bill that leaves the list meanwhile stays open.
            XCTAssertTrue(host.activate(try XCTUnwrap(slips.last), settle: 0.5))
            XCTAssertTrue(host.run(untilSettled: { host.strings().contains(Self.changesLine) }), host.text())
            shown.lists = try houseLists([Self.lists[1]])
            XCTAssertTrue(host.run(until: { !host.strings().contains(Self.changesLine) }), host.text())
            host.run(0.5)
            XCTAssertTrue(host.strings().contains("Solar loans"), host.text())
            XCTAssertEqual(host.navigationController?.viewControllers.count, 3)
        }
    }

    /// The clock takes a list away with nothing else happening: from the groups, from an open list and from a bill's page.
    /// The week's first moment changes the words the same way.
    func testTheClockChangesWhatShows() throws {
        try offline {
            let service = service()
            let store = try store(service, holding: [detail("BILLS-120hr2", "Rural clinics")])
            let model = BillStagesModel()
            try wait { await model.sort(store) }
            let week = try XCTUnwrap(try houseLists().weeks().first)
            let later = Fixture.houseList("2027-01-18", showUntil: "2027-01-25T05:00:00.000Z", ["BILLS-120hr2"])
            @MainActor func screens() -> [(AnyView, before: String, after: String?)] {
                [
                    (AnyView(BillStagesScreen()), label(Self.thisWeek, "3 bills"), nil),
                    (AnyView(HouseListScreen(model: model, week: week)), "\(Self.thisWeek), 3 bills", "Nothing yet. No bills here yet."),
                    (AnyView(BillDetail(billID: UUID.deterministic(from: "BILLS-120hr2"))), Self.line, nil)
                ]
            }
            for (screen, before, after) in screens() {
                setClock("2027-01-13T14:39:57Z", runsOn: true)
                let host = host(signedIn(screen, store), Shown(try houseLists()), height: 7000)
                defer { host.close() }
                XCTAssertTrue(host.run(until: { host.strings().contains(before) }, timeout: 2.5), "\(before): \(host.text())")
                XCTAssertTrue(host.run(until: { !host.text().contains(Self.thisWeek) && !host.text().contains("On the House's list") }), host.text())
                if let after { XCTAssertTrue(host.strings().contains(after), host.text()) }
                XCTAssertEqual(cards(host, ["Bridge repairs"]), [])
            }
            for (screen, before, after) in [
                (AnyView(BillStagesScreen()), label(Self.nextWeek, "1 bill"), label(Self.thisWeek, "1 bill")),
                (AnyView(BillDetail(billID: UUID.deterministic(from: "BILLS-120hr2"))), Self.laterLine, Self.line)
            ] {
                setClock("2027-01-18T04:59:57Z", runsOn: true)
                let host = host(signedIn(screen, store), Shown(try houseLists([later])), height: 7000)
                defer { host.close() }
                XCTAssertTrue(host.run(until: { host.strings().contains(before) }, timeout: 2.5), "\(before): \(host.text())")
                XCTAssertTrue(host.run(until: { host.strings().contains(after) }), host.text())
                XCTAssertFalse(host.strings().contains(before))
            }
        }
    }

    /// On a bill's page the line is one stop for VoiceOver, right after the date and before the first section. Without a list
    /// the page is as it was. The page of either bill of a pair has it when the list has one of them.
    func testTheLineIsAfterTheDate() throws {
        try offline {
            let service = service()
            service.processedBillResult = .success(detail(Self.pair[0], "Bridge repairs"))
            let store = try store(service, holding: Self.pair.map { detail($0, "Bridge repairs") } + [detail("BILLS-120hr6", "Not listed")])
            for (guid, lists, line) in [
                (Self.pair[0], try houseLists(), Self.line), (Self.pair[1], try houseLists(), Self.line),
                ("BILLS-120hr6", try houseLists(), nil), (Self.pair[0], HouseLists(), nil)
            ] as [(String, HouseLists, String?)] {
                let host = host(signedIn(BillDetail(billID: UUID.deterministic(from: guid)), store), Shown(lists), height: 7000)
                defer { host.close() }
                XCTAssertTrue(host.run(until: { host.text().contains("Last updated") }), host.text())
                XCTAssertEqual(host.label(ofIdentifier: BillFrontMatter.houseListIdentifier), line, guid)
                let said = host.elements().map(\.label)
                let date = try XCTUnwrap(said.firstIndex { $0.hasPrefix("Last updated") })
                XCTAssertEqual(said[date + 1], line ?? BillSoWhatSection.title, "\(said)")
                XCTAssertEqual(said.filter { $0.contains("House's list") }.count, line == nil ? 0 : 1)
            }
        }
    }

    /// The lists are read when the app becomes active, at launch and on a return after half an hour. Opening Where bills
    /// stand, a list or a bill asks the public address for nothing, however old the lists are.
    func testOnlyComingToTheAppReadsTheLists() throws {
        try offline {
            let server = PublicBillsServer([Self.index: .ok(Fixture.index(browseEnabled: false, houseLists: Self.lists))])
            var now = Date(timeIntervalSince1970: 1_800_000_000)
            let service = service()
            service.processedBillResult = .success(detail("BILLS-120hr2", "Rural clinics"))
            let listsStore = HouseListsStore(service: server.service(), now: { now })
            let shown = Shown()
            shown.phase = .inactive
            let screen = InPhase(shown: shown, screen: signedIn(BillStagesScreen(), try store(service)), store: listsStore)
            let host = AccessibilityTreeText.Host(screen, size: CGSize(width: 390, height: 3000), settle: 0.3)
            defer { host.close() }
            XCTAssertEqual(server.paths, [], "not while the app is starting in the background")
            shown.phase = .active
            XCTAssertTrue(host.run(until: { host.strings().contains(label(Self.thisWeek, "3 bills")) }), host.text())
            XCTAssertEqual(server.paths, [Self.index])

            now += 86_400
            XCTAssertTrue(host.activate(identifier: Self.rows[0], settle: 0.5))
            XCTAssertTrue(host.run(untilSettled: { !cards(host, Self.titles).isEmpty }), host.text())
            XCTAssertTrue(host.activate(try XCTUnwrap(host.strings().first { $0.hasPrefix("Rural clinics. ") }), settle: 0.5))
            XCTAssertTrue(host.run(untilSettled: { host.strings().contains(Self.line) }), host.text())
            XCTAssertEqual(server.paths, [Self.index])

            shown.phase = .background
            host.run(0.2)
            XCTAssertEqual(server.paths, [Self.index])
            server[Self.index] = .status(503)
            shown.phase = .active
            XCTAssertTrue(host.run(until: { server.paths == [Self.index, Self.index] }), "\(server.paths)")
            host.run(0.3)
            XCTAssertTrue(host.strings().contains(Self.line), "no answer: what was read stays, with no error: \(host.text())")
        }
    }

    private struct InPhase<Screen: View>: View {
        @ObservedObject var shown: Shown
        let screen: Screen
        let store: HouseListsStore
        var body: some View {
            screen.modifier(HouseListsReader(store: store, staysOffline: false)).environment(\.scenePhase, shown.phase)
        }
    }

    // MARK: - Browse

    private func browseServer(browseEnabled: Bool = true) -> PublicBillsServer {
        func row(_ guid: String, _ title: String) -> [String: Any] {
            Fixture.row(guid, title: title, updatedAt: "2027-01-08T15:00:00.000Z", ["introducedDate": "2027-01-05", "stage": "committee", "stageOn": "2027-01-06"])
        }
        return PublicBillsServer([
            Self.index: .ok(Fixture.index(
                congresses: [(120, Fixture.congress120File), (119, Fixture.congress119File)], ended: [119],
                groups: [120: ["in_committee": 5], 119: ["ended": 3]], browseEnabled: browseEnabled, houseLists: Self.lists
            )),
            "v1/\(Fixture.recentFile)": .ok(Fixture.file([row("BILLS-120hr2", "Rural clinics")])),
            "v1/\(Fixture.congress120File)": .ok(Fixture.file([
                row("BILLS-120hr1", "Solar loans"), row("BILLS-120hr3", "Bridge repairs"), row("BILLS-120s4", "Bridge repairs"),
                row("BILLS-120hr5", "Park signs"), row("BILLS-120hr6", "Not listed")
            ], pairs: [Self.pair])),
            "BILLS-120hr3": .ok(Fixture.bill("BILLS-120hr3", title: "Bridge repairs", [
                "companionGroup": ["primaryGuid": Self.pair[0], "memberGuids": Self.pair, "relationship": "identical"]
            ])),
            "BILLS-120s4": .ok(Fixture.bill("BILLS-120s4", title: "Bridge repairs"))
        ])
    }

    private func browseStore(_ server: PublicBillsServer, savingIn directory: URL? = nil) -> BrowseStore {
        BrowseStore(service: server.service(savingIn: directory), ignoresSwitch: { false }, now: { CongressCalendar.now() })
    }

    /// The signed-out app on `path`.
    private func signedOut(_ store: BrowseStore, _ path: [SignedOutRoute]) -> some View {
        let auth = AuthManager(appAttest: FakeAppAttestManager())
        auth.cancelSignIn()
        return SignedOutView(store: store, path: path, phoneAgeMark: PhoneAgeMarkStore(directory: nil), waitingBill: PendingAppDeepLink(directory: nil))
            .environmentObject(auth)
            .environmentObject(UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService()))
    }

    private func phone(_ store: BrowseStore, _ path: [SignedOutRoute], height: CGFloat = 1600) throws -> AccessibilityTreeText.Host {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        return AccessibilityTreeText.Host(signedOut(store, path), size: CGSize(width: 390, height: height), settle: 0.5, scene: scene)
    }

    /// The rows are there at once, with as many bills as the index names. Opening one downloads its Congress's file, and from
    /// then on the row and the list count the bills that are in the files. Then a bill with its line, and the way back.
    func testBrowseHasTheRowsTheListsAndTheLine() throws {
        let server = browseServer()
        XCTAssertTrue(SignedOutRoute.houseList(BrowseHouseList(congress: 120, week: try XCTUnwrap(try houseLists().weeks().first))).isReading)
        let host = try phone(browseStore(server), [.browse, .billStages])
        defer { host.close() }
        XCTAssertTrue(host.run(untilSettled: { controls(host).contains(Self.rows[0]) }), host.text())
        XCTAssertEqual(controls(host), [Self.menu] + Self.rows + Self.groups)
        XCTAssertEqual(labels(of: Self.rows, host), [label(Self.thisWeek, "4 bills"), label(Self.nextWeek, "2 bills")])
        XCTAssertFalse(server.paths.contains("v1/\(Fixture.congress120File)"))

        XCTAssertTrue(host.activate(identifier: Self.rows[0], settle: 0.5))
        XCTAssertTrue(host.run(untilSettled: { host.strings().contains("\(Self.thisWeek), 3 bills") }), host.text())
        XCTAssertEqual(cards(host, Self.titles), ["Rural clinics", "Bridge repairs", "Solar loans"])
        XCTAssertTrue(host.strings().contains(Self.meaning), host.text())
        XCTAssertEqual(host.navigationController?.topViewController?.navigationItem.title, BillStagesScreen.title)
        XCTAssertFalse(host.text().contains("Latest step"), host.text())
        XCTAssertTrue(host.strings().contains { $0.hasPrefix("Bridge repairs. ") && $0.contains("Last updated January 8") }, host.text())
        XCTAssertFalse(server.paths.contains("v1/\(Fixture.congress119File)"))

        XCTAssertTrue(host.activate(try XCTUnwrap(host.strings().first { $0.hasPrefix("Bridge repairs. ") }), settle: 0.5))
        XCTAssertTrue(host.run(untilSettled: { host.strings().contains(Self.line) }), host.text())
        let said = host.elements().map(\.label)
        let date = try XCTUnwrap(said.firstIndex { $0.hasPrefix("Last updated") })
        XCTAssertEqual(said[date + 1], Self.line)

        for words in ["\(Self.thisWeek), 3 bills", label(Self.thisWeek, "3 bills")] {
            try XCTUnwrap(host.navigationController).popViewController(animated: true)
            XCTAssertTrue(host.run(untilSettled: { host.strings().contains(words) }), "\(words): \(host.text())")
        }
    }

    /// Browsing that is switched off has no lists either, on the groups, on an open list and on a bill's page.
    func testBrowsingSwitchedOffHasNoLists() throws {
        let list = BrowseHouseList(congress: 120, week: try XCTUnwrap(try houseLists().weeks().first))
        for (path, shown) in [
            ([.browse, .billStages], label(Self.thisWeek, "4 bills")),
            ([.browse, .billStages, .houseList(list)], "\(Self.thisWeek), 3 bills"),
            ([.browse, .bill(guid: "BILLS-120s4")], Self.line)
        ] as [([SignedOutRoute], String)] {
            let server = browseServer()
            let store = browseStore(server)
            try wait { await store.load() }
            XCTAssertEqual(store.houseLists.weeks().count, 2)
            let host = try phone(store, path)
            defer { host.close() }
            XCTAssertTrue(host.run(untilSettled: { host.strings().contains(shown) }), host.text())
            server[Self.index] = browseServer(browseEnabled: false)[Self.index]
            try wait { await store.load() }
            XCTAssertEqual(store.houseLists, HouseLists())
            XCTAssertTrue(host.run(until: { !host.text().contains("House's list") }), host.text())
        }
    }

    /// Before the Congress's file is here a row counts the bills the index names. The index says that the files have each of
    /// them, but not which two are a pair: that is in the recent file.
    func testARowCountsAPairOnceBeforeItsListOpens() throws {
        let server = browseServer()
        server["v1/\(Fixture.recentFile)"] = server["v1/\(Fixture.congress120File)"]
        server[Self.index] = .ok(Fixture.index(
            congresses: [(120, Fixture.congress120File)], groups: [120: ["in_committee": 4]],
            houseLists: [Fixture.houseList("2027-01-11", showUntil: "2027-01-13T14:40:00.000Z", ["BILLS-120hr1"] + Self.pair)]
        ))
        let store = browseStore(server)
        try wait { await store.load() }
        let list = BrowseHouseList(congress: 120, week: try XCTUnwrap(store.houseLists.weeks().first))
        XCTAssertEqual(store.count(of: list), 2)
        try wait { await store.loadStages(for: list) }
        XCTAssertNotNil(store.stages(for: list))
        XCTAssertEqual(store.count(of: list), 2)
    }

    /// The copy of the index saved last shows its lists without a connection, for as long as they count.
    func testASavedIndexShowsItsListsOnlyWhileTheyCount() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let server = browseServer()
        let first = browseStore(server, savingIn: directory)
        try wait { await first.load() }
        for path in [Self.index, "v1/\(Fixture.recentFile)"] { server[path] = .failure(URLError(.notConnectedToInternet)) }
        for (clock, isShown) in [("2027-01-13T14:39:59Z", true), ("2027-01-13T14:40:00Z", false)] {
            setClock(clock)
            let host = try phone(browseStore(server, savingIn: directory), [.browse, .billStages])
            defer { host.close() }
            XCTAssertTrue(host.run(untilSettled: { controls(host).contains(Self.groups[0]) }), host.text())
            XCTAssertEqual(controls(host).filter(Self.rows.contains), isShown ? Self.rows : [], clock)
        }
    }

    // MARK: - Drawings

    /// Every new or changed screen in light and dark, at the default and the largest text size, for review.
    func testRenders() throws {
        try offline {
            let service = service()
            let store = try store(service, holding: [detail("BILLS-120hr1", "Solar loans"), detail("BILLS-120hr2", "Rural clinics")])
            let model = BillStagesModel()
            try wait { await model.sort(store) }
            let lists = try houseLists()
            let weeks = lists.weeks()
            let browse = browseStore(browseServer())
            try wait { await browse.load() }
            try wait { await browse.loadStages(for: BrowseHouseList(congress: 120, week: weeks[0])) }
            @MainActor func page(_ guid: String) -> AnyView { AnyView(signedIn(BillDetail(billID: UUID.deterministic(from: guid)), store)) }
            @MainActor func reading(_ route: SignedOutRoute) -> AnyView { AnyView(signedOut(browse, [route])) }
            let screens: [(name: String, view: AnyView, height: (normal: CGFloat, largest: CGFloat))] = [
                ("screen", AnyView(signedIn(BillStagesScreen(), store)), (1000, 2700)),
                ("list", AnyView(signedIn(HouseListScreen(model: model, week: weeks[0]), store)), (800, 2700)),
                ("bill", page("BILLS-120hr2"), (844, 1800)),
                ("bill-changes", page("BILLS-120hr1"), (844, 1800)),
                ("browse-screen", reading(.billStages), (1000, 2700)),
                ("browse-list", reading(.houseList(BrowseHouseList(congress: 120, week: weeks[0]))), (800, 2700)),
                ("browse-coming-list", reading(.houseList(BrowseHouseList(congress: 120, week: weeks[1]))), (800, 2700)),
                ("browse-bill", reading(.bill(guid: "BILLS-120s4")), (844, 1800))
            ]
            for (name, view, height) in screens {
                for (style, styleName) in [(UIUserInterfaceStyle.light, "light"), (.dark, "dark")] {
                    for (size, sizeName, tall) in [(DynamicTypeSize.large, "default", height.normal), (.accessibility5, "AX5", height.largest)] {
                        let image = try HostedRender.image(
                            view.houseLists(lists).environment(\.dynamicTypeSize, size), width: 390, height: tall, style: style, scale: 2, settle: 0.8
                        )
                        let attachment = XCTAttachment(image: UIImage(cgImage: image))
                        attachment.name = "house-weekly-list-\(name)-\(styleName)-\(sizeName)"
                        attachment.lifetime = .keepAlways
                        add(attachment)
                    }
                }
            }
        }
    }
}
