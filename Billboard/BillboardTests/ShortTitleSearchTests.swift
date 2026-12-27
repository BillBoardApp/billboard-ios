import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// Search by short title (UX-39l): the manifest rows' `shortTitles` are searched, so "SAVE Act" finds a bill nobody on
/// this phone has opened; the bill page says "Also called" under the official title, and a search result says it when
/// the words typed are in a short title and not in the headline. A server that sends none leaves every screen as it
/// was. Each drawing is attached for review. No network.
@MainActor
final class ShortTitleSearchTests: XCTestCase {
    nonisolated private static let headline = "Requires proof of citizenship to register to vote"

    private var cache = BillsManifestCache(namespace: "short-title-tests")

    override func setUp() {
        super.setUp()
        cache = BillsManifestCache(namespace: "short-title-tests-\(UUID().uuidString)")
    }

    override func tearDown() {
        cache.clear()
        super.tearDown()
    }

    private func row(_ number: Int, type: String = "hr", title: String, shortTitles: [String]?) -> BillsManifestItem {
        BillsManifestItem(
            guid: "BILLS-119\(type)\(number)",
            congress: "119",
            billType: type,
            billID: "\(number)",
            updatedAt: ISO8601DateFormatter().string(from: Date()),
            subCategories: ["Elections"],
            lifeAreas: [],
            sponsors: [],
            cosponsors: [],
            title: title,
            billStatus: "New",
            facts: .init(shortTitles: shortTitles)
        )
    }

    private func bill(_ shortTitles: [String]?, headline: String = ShortTitleSearchTests.headline) -> Bill {
        var bill = BillsStore.placeholderBill(from: row(22, title: headline, shortTitles: shortTitles))
        bill.manifestFacts = .init(shortTitles: shortTitles)
        return bill
    }

    // MARK: - Finding

    func testAShortTitleFindsABillThatWasNeverOpened() async throws {
        let service = FakeBillsService()
        service.manifestResults = [.success([
            row(22, title: Self.headline, shortTitles: ["SAVE Act"]),
            row(23, title: "Funds rural water systems", shortTitles: nil)
        ])]
        let scope = "short-title-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        let coverage = await store.loadEveryBillForSearch(historyWindow: .oneWeek)
        XCTAssertEqual(coverage, .everyBill)

        for typed in ["SAVE Act", "save act", "act sav\u{00E9}"] {
            let query = try XCTUnwrap(BillsSearch.Query(typed))
            let found = BillsSearch.results(in: store.searchableBills(), query: query, companions: .empty)
            XCTAssertEqual(found.map(\.billID), ["22"], typed)
        }
        await settleBillsCache(scope: scope)
    }

    func testTheSavedListOf13IsNotReadSoSearchFetchesTheTitles() throws {
        let file = try JSONEncoder().encode([row(22, title: Self.headline, shortTitles: nil)])
        XCTAssertTrue(DiskJSONCache.store(file, forKey: "\(cache.namespace).data.v6"))
        UserDefaults.standard.set("full", forKey: "\(cache.namespace).coverage.v4")

        XCTAssertTrue(cache.holdsEarlierCache())
        XCTAssertNil(cache.items())
        XCTAssertNil(cache.coverage())

        XCTAssertEqual(cache.store([row(22, title: Self.headline, shortTitles: ["SAVE Act"])], fetched: .full), .full)
        XCTAssertEqual(cache.items()?.first?.facts.shortTitles, ["SAVE Act"], "the saved list keeps them")
        XCTAssertFalse(cache.holdsEarlierCache())
    }

    // MARK: - Also called

    func testAShortTitleThatSaysTheHeadlineIsNotRepeated() {
        XCTAssertEqual(bill(["SAVE Act"]).alsoCalledTitles, ["SAVE Act"])
        XCTAssertEqual(bill(["Save  Act", "SAVE Act of 2025"], headline: "S\u{00E1}veact").alsoCalledTitles, ["SAVE Act of 2025"])
        XCTAssertEqual(bill(nil).alsoCalledTitles, [])

        XCTAssertNil(BillDisplayFormatting.alsoCalledLine([]))
        XCTAssertNil(BillDisplayFormatting.spokenAlsoCalled([]))
        XCTAssertEqual(BillDisplayFormatting.alsoCalledLine(["SAVE Act"]), "Also called: SAVE Act")
        XCTAssertEqual(BillDisplayFormatting.spokenAlsoCalled(["SAVE Act"]), "Also called SAVE Act")
        XCTAssertEqual(
            BillDisplayFormatting.alsoCalledLine(["SAVE Act", "Laken Riley Act"]),
            "Also called: SAVE Act and Laken Riley Act"
        )
    }

    func testAResultSaysAlsoCalledOnlyWhenTheWordsAreInAShortTitleAndNotTheHeadline() throws {
        let bill = bill(["SAVE Act", "Safeguard American Voter Eligibility Act"])
        func shown(_ typed: String) throws -> [String] {
            BillsSearch.alsoCalledTitles(for: bill, query: try XCTUnwrap(BillsSearch.Query(typed)))
        }
        XCTAssertEqual(bill.alsoCalledTitles.count, 2)
        XCTAssertEqual(try shown("save act"), bill.alsoCalledTitles)
        XCTAssertEqual(try shown("eligibility"), bill.alsoCalledTitles)
        XCTAssertEqual(try shown("citizenship"), [], "the headline says why")
        XCTAssertEqual(try shown("vote"), [], "in the headline and in a short title")
        XCTAssertEqual(try shown("elections"), [], "found by its topic")
        XCTAssertEqual(try shown("save eligibility"), [], "no one title has both words")
        XCTAssertEqual(try shown("H.R. 22"), [], "found by its number")
        XCTAssertEqual(
            BillsSearch.alsoCalledTitles(for: self.bill(nil), query: try XCTUnwrap(BillsSearch.Query("save"))), []
        )
    }

    /// A pair of identical bills shows as one card, with the first bill's headline. Found by the other bill's short
    /// title, the card names that one.
    func testAPairFoundByItsOtherBillsShortTitleNamesIt() throws {
        func shown(_ typed: String, for bill: Bill, pairedWith other: Bill) throws -> [String] {
            BillsSearch.alsoCalledTitles(for: bill, companions: [bill, other], query: try XCTUnwrap(BillsSearch.Query(typed)))
        }
        XCTAssertEqual(try shown("save act", for: bill(nil), pairedWith: bill(["SAVE Act"])), ["SAVE Act"])
        XCTAssertEqual(try shown("save act", for: bill(["Voter Roll Act"]), pairedWith: bill(["SAVE Act"])), ["SAVE Act"])
        XCTAssertEqual(try shown("save act", for: bill(["SAVE Act"]), pairedWith: bill(["SAVE Act of 2026"])), ["SAVE Act"], "its own first")
        XCTAssertEqual(try shown("citizenship", for: bill(nil), pairedWith: bill(["Citizenship Act"])), [], "the headline says why")
        XCTAssertEqual(
            try shown("save act", for: bill(nil, headline: "Save the act"), pairedWith: bill(["SAVE Act"], headline: "Another headline")), [],
            "the headline on the card decides"
        )
    }

    /// Words typed into the real screen. The card of a pair says "Also called" though only its second bill has the short
    /// title and neither was ever opened; a card whose headline has the words says nothing more.
    func testTypingInSearchSaysAlsoCalledOnTheCards() throws {
        let service = FakeBillsService()
        service.cachedGroups = [
            BillCompanionGroup(primaryGuid: "BILLS-119hr22", memberGuids: ["BILLS-119hr22", "BILLS-119s128"], relationship: "identical")
        ]
        service.manifestResults = [.success([
            row(22, title: Self.headline, shortTitles: nil),
            row(128, type: "s", title: Self.headline, shortTitles: ["SAVE Act"]),
            row(23, title: "Funds rural water systems", shortTitles: ["Save Rural Water Act"]),
            row(24, title: "Helps towns save water and act on drought", shortTitles: ["Save Every Drop Act"])
        ])]
        let scope = "short-title-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        let voteStore = BillVoteStore(cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)), service: FakeBillVotesService())
        store.connect(voteStore: voteStore)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = AccessibilityTreeText.Host(
            NavigationStack { BillsSearchView() }
                .environmentObject(store)
                .environmentObject(voteStore)
                .environmentObject(UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService()))
                .environmentObject(AppReadState(scope: .user(scope), store: InMemoryReadStateStore()))
                .environmentObject(AppState()),
            size: CGSize(width: scene.screen.bounds.width, height: 1400),
            settle: 0.5,
            scene: scene
        )
        defer { host.close() }
        XCTAssertTrue(host.run(until: { store.hasFullManifestCoverage }), "Search loads every bill")

        let field = try XCTUnwrap(searchField(in: host.window))
        field.insertText("save act")
        XCTAssertTrue(host.run(until: { host.text().contains("Helps towns save water") }), host.text())

        let cards = host.elements().map(\.label)
        XCTAssertTrue(
            cards.contains { $0.hasPrefix("\(Self.headline). Also called SAVE Act. House bill 22 and Senate bill 128") }, "\(cards)"
        )
        XCTAssertTrue(
            cards.contains { $0.hasPrefix("Funds rural water systems. Also called Save Rural Water Act. House bill 23") }, "\(cards)"
        )
        XCTAssertTrue(cards.contains { $0.hasPrefix("Helps towns save water and act on drought. House bill 24") }, "\(cards)")
    }

    /// The text field of the screen's search bar.
    private func searchField(in view: UIView) -> UISearchTextField? {
        (view as? UISearchTextField) ?? view.subviews.lazy.compactMap { self.searchField(in: $0) }.first
    }

    func testTheSlipAndTheBillPageSayItAloud() {
        let bill = bill(["SAVE Act"])
        let now = CongressCalendar.now()
        let plain = BillSlipContent(bill: bill, profile: UserProfile.placeholder(), now: now)
        XCTAssertEqual(plain.alsoCalled, [], "only Search asks for it")
        XCTAssertFalse(plain.accessibilityLabel(now: now).contains("Also called"))

        var named = plain
        named.alsoCalled = bill.alsoCalledTitles
        let spoken = named.accessibilityLabel(now: now)
        XCTAssertTrue(spoken.hasPrefix("\(Self.headline). Also called SAVE Act. House bill 22."), spoken)

        XCTAssertEqual(BillFrontMatter.Content(bill: bill).alsoCalled, ["SAVE Act"])
        let host = AccessibilityTreeText.Host(BillFrontMatter(bill: bill))
        defer { host.close() }
        XCTAssertEqual(host.label(ofIdentifier: BillFrontMatter.alsoCalledIdentifier), "Also called SAVE Act")

        let without = AccessibilityTreeText.text(of: BillFrontMatter(bill: self.bill(nil)))
        XCTAssertFalse(without.contains("Also called"), without)
    }

    // MARK: - Speed

    /// 20,000 bills with two short titles each: the index is built once, and each letter typed after that filters it.
    func testTypingStaysFastWithTwentyThousandBills() async throws {
        let many = (1...20_000).map { number in
            row(number, title: "Changes rural program number \(number)", shortTitles: ["Rural Act \(number)", "Another Act of 2026"])
        }
        let service = FakeBillsService()
        service.manifestResults = [.success(many)]
        let scope = "short-title-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        let coverage = await store.loadEveryBillForSearch(historyWindow: .oneWeek)
        XCTAssertEqual(coverage, .everyBill)

        let index = BillsSearchIndex()
        let clock = ContinuousClock()
        var times: [Duration] = []
        var found: [Int] = []
        for typed in ["rural act 1999", "another act", "rural act 19999"] {
            let query = try XCTUnwrap(BillsSearch.Query(typed))
            times.append(clock.measure {
                found.append(index.results(for: query, version: store.searchVersion, companions: .empty) {
                    store.searchableBills()
                }.count)
            })
        }
        XCTAssertEqual(found.last, 1)
        XCTAssertEqual(found[1], 20_000)
        let note = XCTAttachment(string: "first search (builds the index) and two more: \(times)")
        note.name = "short-title-20000-bills"
        note.lifetime = .keepAlways
        add(note)
        // The first builds the index; later keystrokes only filter it.
        XCTAssertLessThan(times[1], times[0], "\(times)")
        XCTAssertLessThan(times[2], .seconds(1), "\(times)")
        await settleBillsCache(scope: scope)
    }

    // MARK: - Drawings

    func testDrawsTheSlipAndTheBillPage() throws {
        let titles = ["SAVE Act", "Safeguard American Voter Eligibility Act"]
        var slip = BillSlipContent(
            title: Self.headline,
            numbers: ["H.R. 22"],
            status: .passed,
            tags: [.topic("Elections")],
            sponsor: .init(name: "Jordan Ellis", party: .republican),
            lastUpdated: Date(timeIntervalSince1970: 1_790_000_000)
        )
        slip.alsoCalled = titles
        let page = BillFrontMatter.Content(
            numbers: ["H.R. 22"],
            status: .passed,
            title: Self.headline,
            officialTitle: "To amend the National Voter Registration Act of 1993 to require proof of United States citizenship to register an individual to vote in elections for Federal office, and for other purposes.",
            alsoCalled: titles
        )
        for scheme in [ColorScheme.light, .dark] {
            for (size, sizeName) in [(DynamicTypeSize.large, "default"), (.accessibility5, "AX5")] {
                let name = "\(scheme == .dark ? "dark" : "light")-\(sizeName)"
                try attach(BillSlip(content: slip), name: "also-called-result-\(name)", scheme: scheme, size: size)
                try attach(BillFrontMatter(page), name: "also-called-bill-page-\(name)", scheme: scheme, size: size)
            }
        }
    }

    private func attach<Content: View>(_ view: Content, name: String, scheme: ColorScheme, size: DynamicTypeSize) throws {
        let renderer = ImageRenderer(
            content: view
                .padding(16)
                .frame(width: size == .large ? 390 : 375)
                .background(BillboardColors.background)
                .environment(\.colorScheme, scheme)
                .environment(\.dynamicTypeSize, size)
        )
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage, name)
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
