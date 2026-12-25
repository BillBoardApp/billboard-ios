import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// Browse's screens as a person sees and hears them: Sign in's button, the list, Search and the read-only bill page. They
/// are hosted without any of the signed-in app's stores, which would stop the test if a screen asked for one, and on a
/// phone whose last account left its members list behind.
@MainActor
final class BrowseScreensTests: XCTestCase {
    private typealias Fixture = PublicBillsFixture

    private static let house = "BILLS-119hr1234"
    private static let senate = "BILLS-119s570"

    private func server() -> PublicBillsServer {
        func row(_ guid: String, _ title: String, _ updatedAt: String, _ more: [String: Any] = [:]) -> [String: Any] {
            Fixture.row(guid, title: title, updatedAt: "\(updatedAt)T15:00:00.000Z", more)
        }
        let recent = [
            row(Self.house, "Extends the repair deadline for county bridges", "2026-11-19", ["billStatus": "Passed", "passedHouseOn": "2026-11-18", "introducedDate": "2026-03-02"]),
            row("BILLS-119s88", "Requires a warning before a phone plan's price goes up", "2026-11-18", ["introducedDate": "2026-11-17"]),
            row("BILLS-119hres9", "Supports designating a week in March as National Library Week", "2026-11-17", ["isCommemorative": true, "subCategories": []]),
            row("BILLS-119hr77", "Funds rural health clinics for five more years", "2026-11-14", ["billStatus": "Finalized"])
        ]
        return PublicBillsServer([
            "v1/index.json": .ok(Fixture.index()),
            "v1/\(Fixture.recentFile)": .ok(Fixture.file(recent)),
            "v1/\(Fixture.congress119File)": .ok(Fixture.file(recent + [
                row("BILLS-119hr12", "Pays for safer rail bridges", "2026-05-02", ["billStatus": "Failed"])
            ])),
            Self.house: .ok(Fixture.bill(Self.house, title: "Extends the repair deadline for county bridges", [
                "billStatus": "Passed",
                "actions": [
                    ["actionCode": "8000", "actionDate": "2026-11-18", "text": "On passage Passed by the Yeas and Nays: 231 - 196 (Roll no. 58).", "type": "Floor"],
                    ["actionDate": "2026-03-02", "text": "Introduced in House", "type": "IntroReferral"]
                ],
                "officialVotes": [
                    "house": [
                        "yea": 231, "nay": 196, "present": 2, "notVoting": 6, "totalCounted": 429, "actionDate": "2026-11-18",
                        "resultText": "Passed", "memberDataAvailable": true,
                        "members": [
                            ["bioguideId": "D000001", "displayName": "Doe, Jane", "party": "D", "state": "CA", "district": "12", "votePosition": "Yea"],
                            ["bioguideId": "E000002", "displayName": "Ellis, Jordan", "party": "R", "state": "TX", "district": "07", "votePosition": "Nay"]
                        ]
                    ],
                    "lastSyncedAt": "2026-11-19T15:00:00.000Z", "source": "congress_api", "completeness": "partial"
                ]
            ]))
        ])
    }

    private func store(_ server: PublicBillsServer) -> BrowseStore {
        BrowseStore(service: server.service(), ignoresSwitch: { false }, now: { BillboardTestBundle.pinnedCongressDate })
    }

    private func browse(_ store: BrowseStore) -> some View {
        NavigationStack { BrowseBillsView(store: store) }
    }

    private func page(_ store: BrowseStore) -> some View {
        NavigationStack { BrowseBillPage(guid: Self.house, store: store, onNeedsAccount: {}, onAnswered: {}) }
    }

    /// What `work` gives, while the run loop turns. The tests that host a view are not async: the view's own tasks could not
    /// run while one waits.
    @discardableResult
    private func wait<Value>(_ work: @escaping @MainActor () async -> Value) throws -> Value {
        var result: Value?
        Task { result = await work() }
        let deadline = Date().addingTimeInterval(20)
        while result == nil, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        return try XCTUnwrap(result, "the work did not end")
    }

    private func loadedBill(from store: BrowseStore) throws -> BrowseBill {
        let load = try wait { await store.bill(Self.house) }
        guard case .ready(let bill) = load else { return try XCTUnwrap(nil as BrowseBill?, "\(load)") }
        return bill
    }

    /// The members list a signed-in person left on the phone, put back after the test.
    private func leaveMembersListOnThePhone() throws {
        let file = "CongressService.congressMembersManifest.data"
        let stamp = "CongressService.congressMembersManifest.timestamp"
        let previousData = DiskJSONCache.data(forKey: file)
        let previousTimestamp = UserDefaults.standard.object(forKey: stamp)
        addTeardownBlock {
            if let previousData { DiskJSONCache.store(previousData, forKey: file) } else { DiskJSONCache.removeData(forKey: file) }
            UserDefaults.standard.set(previousTimestamp, forKey: stamp)
            CongressService.invalidateMemberIndex()
        }
        let members = try JSONDecoder().decode([CongressMemberManifestItem].self, from: Fixture.data([
            ["bioguideId": "D000001", "name": "Janet Q. Doe", "chamber": "House of Representatives", "state": "CA", "district": 12, "party": "D"],
            ["bioguideId": "E000002", "name": "Jordan T. Ellis", "chamber": "House of Representatives", "state": "TX", "district": 7, "party": "R"]
        ]))
        CongressService.cacheCongressMembersManifest(members)
        XCTAssertNotNil(CongressService.cachedMemberManifestItem(for: UUID.deterministic(from: "D000001")), "precondition")
    }

    /// What needs an account on the bill page: tapping one says so (`BrowseToAccountTests`).
    private static let needsAccount = ["Vote", "Vote Yea", "Vote Nay", "Abstain", "Watch this bill. Get notified when Congress acts on it.", "Follow Transportation"]

    /// Words of the signed-in app that must not show, or that name an age, a place or a person's own members.
    private func assertNothingNeedsAnAccount(_ strings: [String], except allowed: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        for words in ["your representative", "your senator", "your vote", "address", "district to see", "Watch", "Follow", "In the news", "notif", "13", "18 or older", "Vote Yea", "Vote Nay", "Abstain"] {
            let found = strings.filter { !allowed.contains($0) && $0.localizedCaseInsensitiveContains(words) }
            XCTAssertEqual(found, [], words, file: file, line: line)
        }
    }

    // MARK: - Sign in

    func testSignInOffersBrowseBillsUnderCreateAccount() throws {
        let auth = AuthManager()
        auth.cancelSignIn()
        let user = UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())
        let host = AccessibilityTreeText.Host(NavigationStack { LoginView() }.environmentObject(auth).environmentObject(user))
        defer { host.close() }
        let said = host.strings()
        XCTAssertEqual(said.firstIndex(of: "Browse bills"), said.firstIndex(of: "Create account").map { $0 + 1 }, "\(said)")
        XCTAssertEqual(host.traits(of: "Browse bills")?.contains(.button), true)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(host.frame(ofIdentifier: "login.browseBills")).height, 44)
    }

    // MARK: - Reading

    /// From the list to a bill, on a phone where someone was signed in before: every word comes from the public files,
    /// nothing opens a member's page and nothing is asked of the signed-in API.
    func testReadingABillNeedsNothingSignedIn() throws {
        try leaveMembersListOnThePhone()
        let signedInAPI = RecordingTransport()
        try APIClient.$current.withValue(signedInAPI.client) {
            let server = server()
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let auth = AuthManager()
            auth.cancelSignIn()
            let browse = SignedOutView(store: store(server), path: [.browse]).environmentObject(auth)
            let host = AccessibilityTreeText.Host(browse, size: CGSize(width: 390, height: 2600), scene: scene)
            defer { host.close() }
            let card = "Extends the repair deadline for county bridges. House bill 1234. Passed the House. Last updated November 19."
            XCTAssertTrue(host.run(until: { host.strings().contains(card) }), host.text())
            let list = host.strings()
            XCTAssertEqual(host.traits(of: "Browse bills")?.contains(.header), true)
            XCTAssertTrue(list.contains("Headlines and summaries are written with AI from the official text."), "\(list)")
            XCTAssertTrue(try XCTUnwrap(host.label(ofIdentifier: "browse.listDate")).hasPrefix("Bills as of November 20, 2026"), "\(list)")
            XCTAssertTrue(list.contains("Search bills"), "\(list)")
            assertNothingNeedsAnAccount(list)

            XCTAssertTrue(host.activate(card))
            XCTAssertTrue(host.run(untilSettled: { host.strings().contains("How Congress voted") }), host.text())
            let page = host.strings()
            assertNothingNeedsAnAccount(page, except: Self.needsAccount)
            XCTAssertTrue(page.contains("Results open after you vote. You need a free account to vote."), "\(page)")
            let sponsor = "Sponsor: Representative Jane Doe, Democrat, California's 12th district"
            let votes = ["Representative Jane Doe, Democrat, California's 12th district, Yea", "Representative Jordan Ellis, Republican, Texas's 7th district, Nay"]
            for row in [sponsor] + votes {
                let traits = try XCTUnwrap(host.traits(of: row), "\(row) in \(page)")
                XCTAssertFalse(traits.contains(.button) || traits.contains(.link), "\(row) opens nothing")
            }
            XCTAssertEqual(server.paths, ["v1/index.json", "v1/\(Fixture.recentFile)", Self.house])
        }
        // The app that hosts the tests may be signed in and ask for things of its own meanwhile, but not for this bill or
        // its members. (`BrowseStoreTests` pins that loading asks the signed-in API nothing at all.)
        let asked = signedInAPI.requests.flatMap { [$0.path] + ($0.queryParameters ?? [:]).values }
        for subject in [Self.house, "D000001", "E000002"] {
            XCTAssertFalse(asked.contains { $0.contains(subject) }, "\(subject): \(asked)")
        }
    }

    /// The sections, in the signed-in page's order. A new section of that page is a decision here too: does it need an
    /// account?
    func testThePagesSections() throws {
        let bill = try loadedBill(from: store(server()))
        let host = AccessibilityTreeText.Host(NavigationStack { BrowseBillDocument(content: bill, onNeedsAccount: {}) }, size: CGSize(width: 390, height: 4000), settle: 0.3)
        defer { host.close() }
        let headers = host.strings().filter { host.traits(of: $0)?.contains(.header) == true }
        XCTAssertEqual(headers.filter { $0 != "Bill" }, [
            "Extends the repair deadline for county bridges", "Sponsor", "Why it matters", "Bill Breakdown", "Results",
            "How Congress voted", "Committees", "Actions", "Source"
        ])
        let said = host.strings()
        XCTAssertTrue(said.contains("Share bill"), "\(said)")
        XCTAssertTrue(said.contains("The Senate hasn't voted on it yet."), "\(said)")
        XCTAssertTrue(said.contains("Written with AI from the official text. Report a problem"), "\(said)")
    }

    func testTheReadOnlySponsorIsTheBillsOwn() throws {
        try leaveMembersListOnThePhone()
        let content = try loadedBill(from: store(server()))
        guard case .member? = BillSponsorSection.shown(for: content.bill) else { return XCTFail("signed in, the members list names them") }
        guard case .fromBill(let row)? = BillSponsorSection.shown(for: content.bill, isReadOnly: true) else { return XCTFail("read-only, the bill does") }
        XCTAssertEqual(row.name, "Jane Doe")
        XCTAssertNil(row.photoURL)
        var unnamed = content.bill
        unnamed.sponsorDetail = nil
        XCTAssertTrue(BillSponsorSection.isShown(for: unnamed))
        XCTAssertFalse(BillSponsorSection.isShown(for: unnamed, isReadOnly: true))
    }

    // MARK: - States

    func testEachStateSaysItsWords() throws {
        let closed = server()
        closed["v1/index.json"] = .ok(Fixture.index(browseEnabled: false))
        let busy = server()
        busy["v1/index.json"] = .status(429)
        let offline = server()
        offline["v1/index.json"] = .failure(URLError(.notConnectedToInternet))
        for (server, words) in [
            (closed, "Browsing is off right now. Please try again later."),
            (busy, "A lot of people are reading right now. Try again in a minute."),
            (offline, "Can't reach Billboard right now. Check your connection and try again.")
        ] {
            let store = store(server)
            try wait { await store.load() }
            let host = AccessibilityTreeText.Host(browse(store), settle: 0.3)
            let said = host.strings()
            XCTAssertTrue(said.contains { $0.contains(words) }, "\(words) in \(said)")
            XCTAssertTrue(said.contains("Try again"), "\(said)")
            XCTAssertEqual(said.contains("Search bills"), server !== closed, "nothing is offered while browsing is off")

            // The same phone a little later.
            server["v1/index.json"] = .ok(Fixture.index())
            XCTAssertTrue(host.activate(identifier: "browse.retry"))
            XCTAssertTrue(host.run(until: { host.text().contains("House bill 1234") }), host.text())
            XCTAssertFalse(host.text().contains(words))
            host.close()
        }
    }

    func testSearchFindsABillOfEarlierInTheCongress() throws {
        let server = server()
        let store = store(server)
        try wait { await store.load() }
        let host = AccessibilityTreeText.Host(NavigationStack { BrowseSearchView(store: store, searchText: "bridges") }, settle: 0.6)
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.text().contains("Pays for safer rail bridges") }), host.text())
        XCTAssertTrue(host.strings().contains("Search results, 2 results"), host.text())
        XCTAssertTrue(host.text().contains("Extends the repair deadline for county bridges"), host.text())
        XCTAssertEqual(server.paths, ["v1/index.json", "v1/\(Fixture.recentFile)", "v1/\(Fixture.recentFile)", "v1/\(Fixture.congress119File)"])
        assertNothingNeedsAnAccount(host.strings())
    }

    func testSearchThatFindsNothingSaysWhereItLooked() throws {
        let store = store(server())
        try wait { await store.loadEveryBill() }
        let host = AccessibilityTreeText.Host(NavigationStack { BrowseSearchView(store: store, searchText: "volcano") }, settle: 0.6)
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.text().contains("No results for \"volcano\"") }), host.text())
    }

    // MARK: - Drawings

    /// Every screen in light and dark, at the default and the largest text size, for review. UIKit draws nothing in a
    /// very tall window, so the bill page has a drawing of its middle and its end too.
    func testRenders() throws {
        func loaded(_ change: (PublicBillsServer) -> Void = { _ in }) throws -> BrowseStore {
            let server = server()
            change(server)
            let store = store(server)
            try wait { await store.load() }
            return store
        }
        let open = try loaded()
        try wait { await open.loadEveryBill() }
        let old = try loaded { $0["v1/index.json"] = .ok(Fixture.index(lastCheckedAt: "2026-11-19T06:00:00.000Z")) }
        let closed = try loaded { $0["v1/index.json"] = .ok(Fixture.index(browseEnabled: false)) }
        let busy = try loaded { $0["v1/index.json"] = .status(429) }
        let offlineServer = server()
        let offline = store(offlineServer)
        try wait {
            await offline.load()
            offlineServer["v1/index.json"] = .failure(URLError(.notConnectedToInternet))
            await offline.load()
        }
        XCTAssertNotNil(offline.problem)
        XCTAssertTrue(old.isListOld)

        let auth = AuthManager()
        auth.cancelSignIn()
        let user = UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())
        let screens: [(name: String, view: AnyView, height: (normal: CGFloat, largest: CGFloat))] = [
            ("sign-in", AnyView(NavigationStack { LoginView() }.environmentObject(auth).environmentObject(user)), (844, 2200)),
            ("list", AnyView(browse(open)), (1100, 2700)),
            ("list-old", AnyView(browse(old)), (700, 1500)),
            ("list-no-connection", AnyView(browse(offline)), (900, 2600)),
            ("closed", AnyView(browse(closed)), (700, 1500)),
            ("too-many-requests", AnyView(browse(busy)), (700, 1700)),
            ("search", AnyView(NavigationStack { BrowseSearchView(store: open, searchText: "bridges") }), (700, 2000)),
            ("bill", AnyView(page(open)), (2000, 2700)),
            ("bill-middle", AnyView(page(open).defaultScrollAnchor(.center)), (900, 2700)),
            ("bill-end", AnyView(page(open).defaultScrollAnchor(.bottom)), (900, 2700)),
            ("bill-closed", AnyView(page(closed)), (500, 1000))
        ]
        for (name, view, height) in screens {
            for (style, styleName) in [(UIUserInterfaceStyle.light, "light"), (.dark, "dark")] {
                for (size, sizeName, tall) in [(DynamicTypeSize.large, "default", height.normal), (.accessibility5, "AX5", height.largest)] {
                    let image = try HostedRender.image(view.environment(\.dynamicTypeSize, size), width: 390, height: tall, style: style, settle: 0.6)
                    let attachment = XCTAttachment(image: UIImage(cgImage: image))
                    attachment.name = "browse-\(name)-\(styleName)-\(sizeName)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
    }
}
