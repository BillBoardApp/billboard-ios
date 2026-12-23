import SwiftUI
import XCTest
@testable import Billboard

/// A Congress action push ("alert") names one bill. Its tap opens that bill, also when the tap launched the app; and the
/// pushes that arrive change nothing a life area's page shows, whose three topic tags count the area's bills.
@MainActor
final class CongressActionPushTests: XCTestCase {
    private static let lifeArea = "Medical Costs"
    private static let guid = "BILLS-119hr4101"

    override func tearDown() async throws {
        PendingPushDeepLink.clear()
    }

    /// Where the router took the app, and whether it may navigate yet.
    private final class Navigation: ObservableObject {
        @Published var isReady = false
        @Published var path = NavigationPath()
    }

    private struct RoutedPage<Page: View>: View {
        @ObservedObject var navigation: Navigation
        let billsStore: BillsStore
        let readState: AppReadState
        let appState: AppState
        let voteStore: BillVoteStore
        let page: Page

        var body: some View {
            page.modifier(PushDeepLinkRouter(
                billsStore: billsStore,
                readState: readState,
                appState: appState,
                voteStore: voteStore,
                billBoardPath: $navigation.path,
                updatesPath: .constant(NavigationPath()),
                profilePath: .constant(NavigationPath()),
                isReadyForDeepLinks: navigation.isReady,
                onCacheRestoreReady: {},
                onOpenWeeklyBriefFromPush: {}
            ))
        }
    }

    private struct Fixture {
        let host: AccessibilityTreeText.Host
        let navigation: Navigation
        let appState: AppState
        let billsStore: BillsStore
    }

    /// `page` under the push router, over a store with `rows` in its manifest.
    private func routed(_ page: some View, rows: [BillsManifestItem] = [], isReady: Bool) -> Fixture {
        let scope = "congress-action-push-\(UUID().uuidString)"
        addTeardownBlock { @MainActor in
            await BillsStore.latestBillsCacheWrite(scope: scope)?.value
            BillsStore.clearCachedBills(scope: scope)
        }
        let service = FakeBillsService()
        service.manifestResults = [.success(rows)]
        let navigation = Navigation()
        navigation.isReady = isReady
        let appState = AppState()
        appState.selectedTab = TabsBar.Tab.congress.rawValue
        let billsStore = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        let voteStore = BillVoteStore(
            cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)),
            service: FakeBillVotesService()
        )
        let readState = AppReadState(scope: .user(scope), store: InMemoryReadStateStore())
        let host = AccessibilityTreeText.Host(
            RoutedPage(
                navigation: navigation, billsStore: billsStore, readState: readState, appState: appState, voteStore: voteStore,
                page: page
            )
            .environmentObject(billsStore)
            .environmentObject(readState)
            .environmentObject(voteStore)
            .environmentObject(appState)
            .environmentObject(UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService()))
            .environmentObject(CongressMembersManifestStore(service: FakeCongressService())),
            size: CGSize(width: 390, height: 3000),
            settle: 0.3
        )
        return Fixture(host: host, navigation: navigation, appState: appState, billsStore: billsStore)
    }

    /// A push as the app delegate posts it.
    private func post(guid: String, id: String, category: String, wasTapped: Bool) {
        NotificationCenter.default.post(name: .billboardBillAlertDidChange, object: nil, userInfo: [
            "user_interaction": wasTapped, "alertId": id, "billId": guid, "category": category,
            "subCategory": "Freedom of Speech and Press", "title": "Action in Congress", "body": "Passed the House",
            "alertText": "On passage Passed", "updatedAt": "2026-12-20T12:00:00Z"
        ])
    }

    // MARK: - The topic tags of a life area

    private func row(_ number: Int, topic: String, lifeArea: String) -> BillsManifestItem {
        BillsManifestItem(
            guid: "BILLS-119hr\(number)", congress: "119", billType: "hr", billID: "\(number)",
            updatedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-3600)),
            subCategories: [topic], lifeAreas: [lifeArea], sponsors: [], cosponsors: [], title: "Bill \(number)", billStatus: "New"
        )
    }

    /// The three topic groups with the most bills in the life area, ties by name. Pushes about its bills don't count,
    /// however many arrive and whatever they are about.
    func testALifeAreasTopicTagsCountItsBillsAndNoPushes() throws {
        let topics = ["Healthcare", "Healthcare", "Healthcare", "Labor and Employment", "Labor and Employment", "Energy", "Diplomacy"]
        var rows = topics.enumerated().map { row(4101 + $0, topic: $1, lifeArea: Self.lifeArea) }
        // Another life area's bills.
        rows += (0..<5).map { row(4201 + $0, topic: "Transportation", lifeArea: "Commute") }
        let fixture = routed(NavigationStack { CongressLifeAreaDetailView(lifeArea: Self.lifeArea) }, rows: rows, isReady: true)
        defer { fixture.host.close() }
        func tags() -> [String] {
            fixture.host.strings().filter { $0.hasPrefix("Topic group: ") }
        }
        let expected = [
            "Topic group: Social Policy", "Topic group: Economic Policy", "Topic group: Environmental and Energy Policy"
        ]
        XCTAssertTrue(fixture.host.run(until: { !tags().isEmpty }), fixture.host.text())
        XCTAssertEqual(tags(), expected)

        for number in 0..<9 {
            post(guid: Self.guid, id: "action-\(number)", category: "Cultural and Ethical Issues", wasTapped: false)
        }
        fixture.host.run(0.3)
        XCTAssertEqual(tags(), expected)
        XCTAssertEqual(storedAlertNames(in: .standard), [], "and the phone keeps none of them")
        XCTAssertTrue(fixture.navigation.path.isEmpty, "a push that arrives opens nothing")
    }

    // MARK: - The tap

    private func path(to guid: String) -> NavigationPath {
        var path = NavigationPath()
        path.append(TabsBar.AppRoute.billDetail(BillLinkTarget(billID: UUID.deterministic(from: guid), guid: guid)))
        return path
    }

    /// A tap while the app is open opens the push's bill on Bills, and doesn't leave it to open again.
    func testATapOpensThePushsBill() {
        let fixture = routed(Color.clear, isReady: true)
        defer { fixture.host.close() }
        PendingPushDeepLink.save(.alert(.init(billId: Self.guid)))

        post(guid: Self.guid, id: "action-1", category: "Bills", wasTapped: true)

        XCTAssertTrue(fixture.host.run(until: { !fixture.navigation.path.isEmpty }))
        XCTAssertEqual(fixture.navigation.path, path(to: Self.guid))
        XCTAssertEqual(fixture.appState.selectedTab, TabsBar.Tab.home.rawValue)
        XCTAssertNil(PendingPushDeepLink.peek())
    }

    /// A tap that launches the app comes before anything listens: the push waits, and its bill opens once navigation is
    /// allowed.
    func testATapThatLaunchedTheAppOpensThePushsBill() {
        PendingPushDeepLink.save(.alert(.init(billId: Self.guid)))
        let fixture = routed(Color.clear, isReady: false)
        defer { fixture.host.close() }
        XCTAssertTrue(fixture.navigation.path.isEmpty, "not before navigation is allowed")

        fixture.navigation.isReady = true

        XCTAssertTrue(fixture.host.run(until: { !fixture.navigation.path.isEmpty }))
        XCTAssertEqual(fixture.navigation.path, path(to: Self.guid))
        XCTAssertEqual(fixture.appState.selectedTab, TabsBar.Tab.home.rawValue)
        XCTAssertNil(PendingPushDeepLink.peek(), "opened once")
    }

    /// A push tapped just before the update to this version was saved with its ID and its words, which nothing reads any
    /// more. It still opens its bill.
    func testATapSavedByAnEarlierVersionStillOpens() throws {
        let suite = "congress-action-push-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let saved = #"{"alert":{"_0":{"alertId":"action-1","billId":"\#(Self.guid)","category":"Bills","title":"Action in Congress","body":"Passed the House","actionDate":"2026-12-20"}}}"#
        defaults.set(Data(saved.utf8), forKey: "BillBoard.pendingPushDeepLink.v1")

        XCTAssertEqual(PendingPushDeepLink.consume(defaults: defaults), .alert(.init(billId: Self.guid)))
    }

    // MARK: - The list earlier versions kept

    /// The names of the stored lists and their times.
    private func storedAlertNames(in defaults: UserDefaults) -> [String] {
        defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("BillAlertsStore") }.sorted()
    }

    /// Versions up to 1.3 kept each account's pushes on the phone. The launch removes them all, and so does a sign-out,
    /// with or without a known account; what else is stored stays.
    func testTheListEarlierVersionsKeptIsRemoved() throws {
        let suite = "congress-action-push-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let removals: [(name: String, run: (UserDefaults) -> Void)] = [
            ("at launch", { StoredBillAlerts.removeAll(defaults: $0) }),
            ("at sign-out", { UserLocalDataPurge.purge(userId: "person-1", defaults: $0) }),
            ("at a sign-out with no account", { UserLocalDataPurge.purge(userId: nil, defaults: $0) })
        ]
        for (name, run) in removals {
            for account in ["", ".person-1", ".person-2"] {
                defaults.set(Data("[]".utf8), forKey: "BillAlertsStore.alerts.data\(account)")
                defaults.set(1_790_000_000.0, forKey: "BillAlertsStore.alerts.timestamp\(account)")
            }
            defaults.set(7, forKey: "BillboardDisplay.kept")
            XCTAssertEqual(storedAlertNames(in: defaults).count, 6, "precondition, \(name)")

            run(defaults)

            XCTAssertEqual(storedAlertNames(in: defaults), [], name)
            XCTAssertEqual(defaults.integer(forKey: "BillboardDisplay.kept"), 7, name)
        }
    }

    /// The launch's own call, on the app's defaults.
    func testTheLaunchRemovesTheListOffTheMainActor() async {
        UserDefaults.standard.set(Data("[]".utf8), forKey: "BillAlertsStore.alerts.data.person-1")
        await StoredBillAlerts.removeAllInBackground().value
        XCTAssertEqual(storedAlertNames(in: .standard), [])
    }
}
