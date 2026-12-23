import SwiftUI
import XCTest
@testable import Billboard

/// Search's Passed list and its count go through every bill, as the results on the same screen do. They read the
/// bills the phone holds, the Bills tab's window, which left out every bill that passed before it, and listed them by
/// the time of the person's last vote.
@MainActor
final class SearchPassedListTests: XCTestCase {
    private nonisolated static let topic = "Energy"
    /// The Passed row in Your lists, as VoiceOver reads it without a count.
    private static let rowLabel = "Passed, Passed or became law, on your topics"

    // MARK: - Fixtures

    private func stamp(daysAgo: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(-daysAgo * 86_400))
    }

    private func bill(_ guid: String, _ status: BillStatus = .passed, daysAgo: Double, lastVotedAt: Date? = nil) -> Bill {
        bill(guid, status, storedAt: stamp(daysAgo: daysAgo), lastVotedAt: lastVotedAt)
    }

    private func bill(_ guid: String, _ status: BillStatus, storedAt: String, lastVotedAt: Date? = nil) -> Bill {
        Bill(
            id: UUID.deterministic(from: guid),
            title: "Bill \(guid)",
            category: "Other",
            subCategory: Self.topic,
            soWhat: "",
            storedAt: storedAt,
            billStatus: status,
            guid: guid,
            userVoted: lastVotedAt != nil,
            lastVotedAt: lastVotedAt
        )
    }

    /// A manifest row on `topic`: "Energy bill 7".
    private func row(_ number: Int, status: String = "Passed", daysAgo: Double, topic: String = topic) -> BillsManifestItem {
        BillsManifestItem(
            guid: "BILLS-119hr\(number)",
            congress: "119",
            billType: "hr",
            billID: "\(number)",
            updatedAt: stamp(daysAgo: daysAgo),
            subCategories: [topic],
            lifeAreas: [],
            sponsors: [],
            cosponsors: [],
            title: "\(topic) bill \(number)",
            billStatus: status
        )
    }

    /// Three passed bills on the topic, one of them this week, and two that are not on the list.
    private var manifest: [BillsManifestItem] {
        [
            row(1, daysAgo: 1),
            row(2, status: "Finalized", daysAgo: 200),
            row(3, daysAgo: 300),
            row(4, status: "New", daysAgo: 2),
            row(5, daysAgo: 3, topic: "Housing")
        ]
    }

    private var follower: UserProfile {
        UserProfile.placeholder().updating(id: "search-passed-\(UUID().uuidString)", subscribedSubCategories: [Self.topic])
    }

    /// Search in a navigation stack, for someone who follows the topic, over a store that holds this week's bills of
    /// `service`'s first answer, as after a launch.
    private func searchHost(_ service: FakeBillsService, height: CGFloat = 3000) throws -> AccessibilityTreeText.Host {
        let scope = "search-passed-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let billsStore = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        let voteStore = BillVoteStore(
            cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)),
            service: FakeBillVotesService()
        )
        billsStore.connect(voteStore: voteStore)
        var isLoaded = false
        Task {
            await billsStore.load(historyWindow: .oneWeek)
            isLoaded = true
        }
        let deadline = Date().addingTimeInterval(10)
        while !isLoaded, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(isLoaded, "precondition: this week's bills are in")
        XCTAssertFalse(billsStore.hasFullManifestCoverage, "precondition: not every bill")

        let profile = follower
        UserProfileDiskCache.store(try JSONEncoder().encode(profile), userId: profile.id)
        addTeardownBlock { @MainActor in UserStore.clearCachedProfile(userId: profile.id) }
        let userStore = UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService())
        userStore.hydrateCachedProfileIfAvailable(userId: profile.id)

        return AccessibilityTreeText.Host(
            NavigationStack { BillsSearchView() }
                .environmentObject(billsStore)
                .environmentObject(userStore)
                .environmentObject(voteStore)
                .environmentObject(AppReadState(scope: .user(scope), store: InMemoryReadStateStore()))
                .environmentObject(AppState())
                .environmentObject(CongressMembersManifestStore(service: FakeCongressService())),
            size: CGSize(width: 390, height: height),
            settle: 0.3
        )
    }

    /// A service whose first answer is this week's rows of `rows`, and whose full manifest is all of them.
    private func service(_ rows: [BillsManifestItem]) -> FakeBillsService {
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        let service = FakeBillsService()
        service.manifestResults = [
            .success(rows.filter { (FlexibleISO8601.parse($0.updatedAt) ?? .distantPast) > weekAgo }),
            .success(rows)
        ]
        return service
    }

    /// The bills on the list now, in order: "Energy bill 1".
    private func listed(_ host: AccessibilityTreeText.Host) -> [String] {
        host.strings().compactMap { text in
            text.range(of: #"Energy bill \d+"#, options: .regularExpression).map { String(text[$0]) }
        }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    // MARK: - The order

    /// Newest first by the bill's own date, whenever the person voted.
    func testTheListIsNewestFirstWheneverYouVoted() {
        let bills = [
            bill("BILLS-119hr1", daysAgo: 30, lastVotedAt: Date()),
            bill("BILLS-119hr2", daysAgo: 400),
            bill("BILLS-119hr3", .finalized, daysAgo: 2),
            bill("BILLS-119hr4", daysAgo: 10, lastVotedAt: Date().addingTimeInterval(-86_400)),
            bill("BILLS-119hr5", .failed, daysAgo: 1)
        ]
        let listed = BillBoardDerivedCollections.passedSubscribed(bills: bills, profile: follower, companions: .empty)
        XCTAssertEqual(listed.compactMap(\.guid), ["BILLS-119hr3", "BILLS-119hr4", "BILLS-119hr1", "BILLS-119hr2"])
    }

    /// A companion group stands where its newest bill does, on the primary's bill.
    func testAGroupStandsWhereItsNewestBillDoes() {
        let group = BillCompanionGroup(primaryGuid: "BILLS-119hr900", memberGuids: ["BILLS-119hr900", "BILLS-119s456"], relationship: "identical")
        let bills = [bill("BILLS-119hr7", daysAgo: 20), bill("BILLS-119hr900", daysAgo: 90), bill("BILLS-119s456", daysAgo: 3)]
        let listed = BillBoardDerivedCollections.passedSubscribed(bills: bills, profile: follower, companions: CompanionGroupIndex(groups: [group]))
        XCTAssertEqual(listed.compactMap(\.guid), ["BILLS-119hr900", "BILLS-119hr7"])
    }

    // MARK: - The same list as going through every bill

    /// A store with `rows` in the manifest and `loaded` over them, as after bills were opened: no row is in the Bills
    /// tab's window, so the store holds `loaded` alone.
    private func store(
        rows: [BillsManifestItem],
        loaded: [Bill],
        groups: [BillCompanionGroup] = [],
        service: FakeBillsService? = nil,
        scope: String
    ) async -> BillsStore {
        let service = service ?? FakeBillsService()
        service.cachedManifest = rows
        service.cachedGroups = groups
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        await store.restoreCachedStateIfNeeded()
        XCTAssertEqual(store.manifestItems.count, rows.count, "precondition: the manifest is in")
        XCTAssertTrue(store.bills.isEmpty, "precondition: no row is loaded")
        for bill in loaded { store.upsertProcessedBill(bill) }
        XCTAssertEqual(Set(store.bills.map(\.id)), Set(loaded.map(\.id)), "precondition: the copies are loaded")
        return store
    }

    /// Every field of `bills`, in order.
    private func fields(_ bills: [Bill]) throws -> [String] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try bills.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
    }

    /// The Passed list, made with `index` and what it kept, is what `passedSubscribed` makes of every bill Search looks
    /// through, field by field.
    @discardableResult
    private func checkTheListIsWhatEveryBillGives(
        _ store: BillsStore,
        index: BillsSearchIndex,
        profile: UserProfile,
        companions: CompanionGroupIndex? = nil,
        _ message: String = "",
        line: UInt = #line
    ) throws -> [String] {
        let companions = companions ?? store.companionGroupIndex
        let listed = index.passed(
            for: profile,
            version: store.searchVersion,
            companions: companions,
            rows: { store.passedManifestRows() },
            loaded: { store.loadedPassedBills(followedBy: profile) }
        )
        let expected = BillBoardDerivedCollections.passedSubscribed(bills: store.searchableBills(), profile: profile, companions: companions)
        XCTAssertEqual(listed.map(\.guid), expected.map(\.guid), message, line: line)
        XCTAssertEqual(try fields(listed), try fields(expected), message, line: line)
        return listed.compactMap(\.guid)
    }

    /// The loaded copy and the manifest row can differ on whether a bill passed, and either can be missing.
    func testALoadedCopyAndItsRowMayDiffer() async throws {
        let pair = BillCompanionGroup(primaryGuid: "BILLS-119hr60", memberGuids: ["BILLS-119hr60", "BILLS-119s61"], relationship: "identical")
        let senate = BillsManifestItem(
            guid: "BILLS-119s61", congress: "119", billType: "s", billID: "61", updatedAt: stamp(daysAgo: 100),
            subCategories: [Self.topic], lifeAreas: [], sponsors: [], cosponsors: [], title: "Energy bill 61", billStatus: "Passed"
        )
        let scope = "search-passed-tests-\(UUID().uuidString)"
        let service = FakeBillsService()
        let rows = [
            row(10, daysAgo: 400),
            row(20, status: "New", daysAgo: 410),
            row(30, daysAgo: 420),
            row(40, daysAgo: 430),
            row(50, status: "New", daysAgo: 440),
            row(60, status: "New", daysAgo: 450),
            senate
        ]
        let store = await store(
            rows: rows,
            loaded: [
                bill("BILLS-119hr20", .passed, daysAgo: 50),
                bill("BILLS-119hr30", .failed, daysAgo: 40),
                bill("BILLS-119hr40", .passed, daysAgo: 430, lastVotedAt: Date()),
                bill("BILLS-119hr50", .updated, daysAgo: 30),
                bill("BILLS-119hr70", .finalized, daysAgo: 425),
                bill("BILLS-119hr80", .new, daysAgo: 20)
            ],
            groups: [pair],
            service: service,
            scope: scope
        )
        // One index throughout, as Search keeps.
        let index = BillsSearchIndex()
        let profile = follower
        XCTAssertEqual(
            try checkTheListIsWhatEveryBillGives(store, index: index, profile: profile),
            // hr30's copy failed, later than its row. hr70 has no row. S. 61 passed and H.R. 60, its primary, has not.
            ["BILLS-119hr20", "BILLS-119s61", "BILLS-119hr10", "BILLS-119hr70", "BILLS-119hr40"]
        )

        // Opening the primary, passed since its row was written, puts the pair on the primary's bill.
        store.upsertProcessedBill(bill("BILLS-119hr60", .passed, daysAgo: 5))
        XCTAssertEqual(
            try checkTheListIsWhatEveryBillGives(store, index: index, profile: profile),
            ["BILLS-119hr60", "BILLS-119hr20", "BILLS-119hr10", "BILLS-119hr70", "BILLS-119hr40"]
        )
        // Opening a bill only its row had passed.
        store.upsertProcessedBill(bill("BILLS-119hr10", .finalized, daysAgo: 45))
        XCTAssertEqual(
            try checkTheListIsWhatEveryBillGives(store, index: index, profile: profile),
            ["BILLS-119hr60", "BILLS-119hr10", "BILLS-119hr20", "BILLS-119hr70", "BILLS-119hr40"]
        )
        for id in store.bills.map(\.id) {
            store.vote(billID: id, vote: .nay, watch: true)
            try checkTheListIsWhatEveryBillGives(store, index: index, profile: profile, "after a vote on \(id)")
        }
        // Another manifest: H.R. 90 passed and H.R. 70 has a row.
        service.manifestResults = [.success(rows + [row(90, daysAgo: 35), row(70, status: "Updated", daysAgo: 425)])]
        await store.load(forceRefresh: true, loadFullManifest: true, historyWindow: .oneWeek)
        XCTAssertEqual(store.manifestItems.count, 9, "precondition: the new manifest is in")
        XCTAssertEqual(
            try checkTheListIsWhatEveryBillGives(store, index: index, profile: profile),
            ["BILLS-119hr60", "BILLS-119hr90", "BILLS-119hr10", "BILLS-119hr20", "BILLS-119hr70", "BILLS-119hr40"]
        )
        // Other follows.
        XCTAssertEqual(
            try checkTheListIsWhatEveryBillGives(store, index: index, profile: profile.updating(subscribedSubCategories: ["Housing"])),
            []
        )
        await settleBillsCache(scope: scope)
    }

    /// Every row status, or no row, with every loaded copy's status, or no copy, newer than the row and not, in both
    /// chambers and paired as companions in many ways. All the rows are of one moment, and the Senate's copies that are
    /// not newer too, so the order of ties counts.
    func testEveryRowWithEveryCopyGivesTheSameList() async throws {
        let statuses: [BillStatus?] = [nil, .new, .updated, .passed, .failed, .finalized]
        var kinds: [(row: BillStatus?, copy: BillStatus?, copyIsNewer: Bool)] = []
        for row in statuses {
            for copy in statuses where row != nil || copy != nil {
                kinds.append((row, copy, true))
                if copy != nil { kinds.append((row, copy, false)) }
            }
        }
        let rowDate = stamp(daysAgo: 400)
        var rows: [BillsManifestItem] = []
        var loaded: [Bill] = []
        for type in ["hr", "s"] {
            for (position, kind) in kinds.enumerated() {
                let number = 100 + position
                let guid = "BILLS-119\(type)\(number)"
                if let status = kind.row {
                    rows.append(BillsManifestItem(
                        // The store's lookups trim a guid.
                        guid: position % 5 == 0 ? " \(guid) " : guid,
                        congress: "119", billType: type, billID: "\(number)", updatedAt: rowDate,
                        subCategories: [position % 7 == 0 ? "Housing" : Self.topic], lifeAreas: [], sponsors: [], cosponsors: [],
                        title: "Bill \(number)", billStatus: status.rawValue
                    ))
                }
                if let status = kind.copy {
                    let notNewer = type == "s" ? rowDate : stamp(daysAgo: 500)
                    loaded.append(bill(guid, status, storedAt: kind.copyIsNewer ? stamp(daysAgo: 300) : notNewer))
                }
            }
        }
        let scope = "search-passed-tests-\(UUID().uuidString)"
        let store = await store(rows: rows, loaded: loaded, scope: scope)
        let index = BillsSearchIndex()
        let profile = follower
        XCTAssertGreaterThan(try checkTheListIsWhatEveryBillGives(store, index: index, profile: profile).count, 40)
        for shift in stride(from: 0, to: kinds.count, by: 3) {
            let pairs = stride(from: 0, to: kinds.count, by: 2).map { position in
                let house = "BILLS-119hr\(100 + position)"
                let senate = "BILLS-119s\(100 + (position + shift) % kinds.count)"
                return BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")
            }
            let companions = CompanionGroupIndex(groups: pairs)
            try checkTheListIsWhatEveryBillGives(store, index: index, profile: profile, companions: companions, "pairs shifted by \(shift)")
        }
        await settleBillsCache(scope: scope)
    }

    /// A row and its loaded copy can also differ on why the bill is on the list: its topic, a life area, a member, or a
    /// priority, current or run out.
    func testARowAndItsCopyMayBeFollowedForOtherReasons() async throws {
        let member = "BLACK-S000001"
        let reasons: [(name: String, topic: String?, lifeArea: String?, member: String?, isPriority: Bool, expires: String?)] = [
            ("nothing", nil, nil, nil, false, nil),
            ("another topic", "Housing", nil, nil, false, nil),
            ("the topic", Self.topic, nil, nil, false, nil),
            ("a life area", nil, "Medical Costs", nil, false, nil),
            ("a member", nil, nil, member, false, nil),
            ("a priority", nil, nil, nil, true, nil),
            ("a priority that ran out", nil, nil, nil, true, stamp(daysAgo: 1)),
            ("a priority's end alone", nil, nil, nil, false, stamp(daysAgo: -1))
        ]
        var rows: [BillsManifestItem] = []
        var loaded: [Bill] = []
        for row in reasons {
            for copy in reasons {
                let number = 100 + rows.count
                let guid = "BILLS-119hr\(number)"
                rows.append(BillsManifestItem(
                    guid: guid, congress: "119", billType: "hr", billID: "\(number)", updatedAt: stamp(daysAgo: 400),
                    subCategories: row.topic.map { [$0] } ?? [], lifeAreas: row.lifeArea.map { [$0] } ?? [],
                    sponsors: row.member.map { [$0] } ?? [], cosponsors: [],
                    isPriority: row.isPriority, priorityExpiresAt: row.expires,
                    title: "\(row.name), then \(copy.name)", billStatus: "Passed"
                ))
                loaded.append(Bill(
                    id: UUID.deterministic(from: guid), title: "", category: "Other", subCategory: copy.topic, soWhat: "",
                    storedAt: stamp(daysAgo: 300), lifeAreas: copy.lifeArea.map { [$0] } ?? [], billStatus: .passed, guid: guid,
                    relatedMemberIDs: copy.member.map { [UUID.deterministic(from: $0)] }, userVoted: false,
                    isPriority: copy.isPriority, priorityExpiresAt: copy.expires
                ))
            }
        }
        let scope = "search-passed-tests-\(UUID().uuidString)"
        let store = await store(rows: rows, loaded: loaded, scope: scope)
        let profile = follower.updating(
            subscribedLifeAreas: ["Medical Costs"],
            subscribedMemberIDs: [UUID.deterministic(from: member)]
        )
        let listed = try checkTheListIsWhatEveryBillGives(store, index: BillsSearchIndex(), profile: profile)
        XCTAssertGreaterThan(listed.count, reasons.count)
        XCTAssertLessThan(listed.count, rows.count)
        await settleBillsCache(scope: scope)
    }

    // MARK: - The screens

    /// The row has no count until every bill is in, then counts all of them.
    func testTheRowCountsEveryPassedBillOnceTheyAreLoaded() throws {
        let service = service(manifest)
        let loading = CancellableGate()
        service.holdFullManifest = loading
        let host = try searchHost(service)
        defer { host.close() }

        XCTAssertTrue(host.run(until: { service.manifestRequests.contains(nil) }), "every bill is asked for")
        host.run(0.3)
        XCTAssertEqual(host.identifier(of: Self.rowLabel), "search.tile.passed", "no count yet: \(host.text())")

        loading.open()
        XCTAssertTrue(
            host.run(until: { host.identifier(of: "\(Self.rowLabel), 3 bills") == "search.tile.passed" }),
            "every passed bill on the topic: \(host.text())"
        )
    }

    /// The list has every passed bill on the person's topics, newest first, 50 at a time.
    func testTheListShowsEveryPassedBillFiftyAtATime() throws {
        let older = (10..<70).map { row($0, daysAgo: Double(100 + $0)) }
        let host = try searchHost(service(manifest + older), height: 18_000)
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.identifier(of: "\(Self.rowLabel), 63 bills") != nil }), host.text())

        XCTAssertTrue(host.activate(identifier: "search.tile.passed", settle: 0.5))
        XCTAssertTrue(host.run(untilSettled: { host.strings().contains("Passed, 63 bills") }), "the list's count: \(host.text())")
        let everyBill = ["Energy bill 1"] + (10..<70).map { "Energy bill \($0)" }
        let inOrder = (everyBill + ["Energy bill 2", "Energy bill 3"]).sorted { daysAgo($0) < daysAgo($1) }
        XCTAssertEqual(listed(host), Array(inOrder.prefix(50)))

        XCTAssertTrue(host.activate("Show 13 more", settle: 0.5), host.text())
        XCTAssertTrue(host.run(until: { listed(host).count == 63 }), "\(listed(host).count)")
        XCTAssertEqual(listed(host), inOrder)
        XCTAssertFalse(host.strings().contains { $0.hasPrefix("Show ") && $0.hasSuffix(" more") })
    }

    /// The age `row(_:)` gave "Energy bill N" in the test above.
    private func daysAgo(_ title: String) -> Int {
        switch Int(title.split(separator: " ").last ?? "") ?? 0 {
        case 1: return 1
        case 2: return 200
        case 3: return 300
        case let number: return 100 + number
        }
    }

    /// Opened before every bill is in, the list shows the passed bills on the phone with no count, says it is loading,
    /// and finishes the load itself: the one Search began ends when the list covers Search.
    func testTheListFinishesTheLoadSearchBegan() throws {
        let service = service(manifest)
        let loading = CancellableGate()
        service.holdFullManifest = loading
        let host = try searchHost(service)
        defer { host.close() }
        XCTAssertTrue(host.run(until: { service.manifestRequests.contains(nil) }), "Search asks for every bill")

        XCTAssertTrue(host.activate(identifier: "search.tile.passed", settle: 0.5))
        XCTAssertTrue(host.run(untilSettled: { host.strings().contains(BillsSearch.loadingText) }), host.text())
        XCTAssertEqual(listed(host), ["Energy bill 1"], "this week's")
        XCTAssertFalse(host.strings().contains("Passed, 1 bill"), "no count yet: \(host.text())")

        loading.open()
        XCTAssertTrue(host.run(until: { host.strings().contains("Passed, 3 bills") }), host.text())
        XCTAssertEqual(listed(host), ["Energy bill 1", "Energy bill 2", "Energy bill 3"])
        XCTAssertFalse(host.strings().contains(BillsSearch.loadingText))
    }

    /// When every bill doesn't load, the list says so with Try again. It never says there are none.
    func testAFailedLoadIsNotAnEmptyList() throws {
        let service = FakeBillsService()
        // This week's bills (none passed), then Search's try and the list's.
        service.manifestResults = [.success([]), .failure(FakeServiceError()), .failure(FakeServiceError()), .success(manifest)]
        let host = try searchHost(service)
        defer { host.close() }
        XCTAssertTrue(host.run(until: { service.manifestRequests.count == 2 }))
        host.run(0.3)
        XCTAssertEqual(host.identifier(of: Self.rowLabel), "search.tile.passed", "no count: \(host.text())")

        XCTAssertTrue(host.activate(identifier: "search.tile.passed", settle: 0.5))
        XCTAssertTrue(
            host.run(untilSettled: { host.identifiers().contains("search.loadEveryBill.retry") && service.manifestRequests.count == 3 }),
            host.text()
        )
        XCTAssertFalse(host.text().contains(BillCollectionList.emptyTitle(for: .passed)), host.text())

        XCTAssertTrue(host.activate(identifier: "search.loadEveryBill.retry", settle: 0.5))
        XCTAssertTrue(host.run(until: { host.strings().contains("Passed, 3 bills") }), host.text())
    }

    /// With every bill in and none passed on the person's topics, the row counts 0 and the list says so.
    func testAnEmptyListSaysSoOnceEveryBillIsLoaded() throws {
        let host = try searchHost(service([row(4, status: "New", daysAgo: 2), row(5, daysAgo: 300, topic: "Housing")]))
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.identifier(of: "\(Self.rowLabel), 0 bills") != nil }), host.text())

        XCTAssertTrue(host.activate(identifier: "search.tile.passed", settle: 0.5))
        XCTAssertTrue(
            host.run(untilSettled: { host.text().contains(BillCollectionList.emptyTitle(for: .passed)) }),
            host.text()
        )
    }

    // MARK: - Typing

    /// How many of the 20,000 bills below the store loads: a week of them.
    private nonisolated static let loadedOfTwentyThousand = 560

    /// A store whose manifest is 20,000 bills over four topics, newest first, and those rows.
    private func storeOfTwentyThousandBills(scope: String, isPassed: (Int) -> Bool) async -> (store: BillsStore, rows: [BillsManifestItem]) {
        let topics = [Self.topic, "Housing", "Education", "Healthcare"]
        let rows = (0..<20_000).map { number in
            row(number, status: isPassed(number) ? "Passed" : "New", daysAgo: Double(number) / 80, topic: topics[number % 4])
        }
        let service = FakeBillsService()
        service.manifestResults = [.success(rows)]
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        let coverage = await store.loadEveryBillForSearch(historyWindow: .oneWeek)
        XCTAssertEqual(coverage, .everyBill)
        XCTAssertEqual(store.searchableBills().count, 20_000)
        XCTAssertEqual(store.bills.count, Self.loadedOfTwentyThousand, accuracy: 1)
        return (store, rows)
    }

    private func keepTimes(_ text: String, name: String) {
        let times = XCTAttachment(string: text)
        times.name = name
        times.lifetime = .keepAlways
        add(times)
    }

    /// Search draws its lists again on every letter typed, until the results take their place. With 20,000 bills loaded
    /// the first draw goes through them once; the next ones read the list it made, whatever is typed.
    func testTypingDoesNotGoThroughTwentyThousandBillsAgain() async throws {
        let scope = "search-passed-tests-\(UUID().uuidString)"
        let (store, rows) = await storeOfTwentyThousandBills(scope: scope) { $0 % 3 == 0 }

        let index = BillsSearchIndex()
        let profile = follower
        let clock = ContinuousClock()
        var count = 0
        let first = clock.measure { count = BillsSearchView.passedBills(index: index, billsStore: store, profile: profile).count }
        XCTAssertEqual(count, rows.filter { $0.billStatus == "Passed" && $0.subCategories == [Self.topic] }.count)
        let letters = clock.measure {
            for _ in 0..<1000 { count += BillsSearchView.passedBills(index: index, billsStore: store, profile: profile).count }
        }
        let query = try XCTUnwrap(BillsSearch.Query("energy bill"))
        var found = 0
        let search = clock.measure {
            found = index.results(for: query, version: store.searchVersion, companions: store.companionGroupIndex) { store.searchableBillsByPosition() }.count
        }
        XCTAssertEqual(found, 5000)
        keepTimes("first draw \(first), 1,000 more \(letters), first search \(search)", name: "search-passed-20000-bills")
        // Going through the bills 1,000 times takes minutes, so a second leaves a slow machine plenty of room.
        XCTAssertLessThan(letters, .seconds(1), "first draw \(first)")

        // What changes the list makes it again: other bills, or another profile.
        let other = profile.updating(subscribedSubCategories: ["Housing"])
        let housing = BillsSearchView.passedBills(index: index, billsStore: store, profile: other)
        XCTAssertEqual(Set(housing.compactMap(\.subCategory)), ["Housing"])
        await settleBillsCache(scope: scope)
    }

    /// A vote, a watch or a bill opened from Search changes the store's bills, and Search draws its lists again under the
    /// page that covers it. Made from all 20,000 bills, the Passed list stopped the app for 0.2 to 0.3 seconds each time.
    /// Timed with a third of the bills passed, and nearer the real list: a third of the week's and one in eleven of the
    /// rest.
    func testAVoteDoesNotGoThroughTwentyThousandBillsAgain() async throws {
        let shares: [(name: String, isPassed: (Int) -> Bool)] = [
            ("a third passed", { $0 % 3 == 0 }),
            ("one in eleven passed", { $0 % ($0 < Self.loadedOfTwentyThousand ? 3 : 11) == 0 })
        ]
        for share in shares {
            let scope = "search-passed-tests-\(UUID().uuidString)"
            let (store, _) = await storeOfTwentyThousandBills(scope: scope, isPassed: share.isPassed)
            let index = BillsSearchIndex()
            let profile = follower
            let clock = ContinuousClock()
            var listed: [Bill] = []
            let first = clock.measure { listed = BillsSearchView.passedBills(index: index, billsStore: store, profile: profile) }
            var afterVotes: [Duration] = []
            for id in store.bills.prefix(10).map(\.id) {
                store.vote(billID: id, vote: .yea, watch: nil)
                afterVotes.append(clock.measure { listed = BillsSearchView.passedBills(index: index, billsStore: store, profile: profile) })
            }
            var everyBill: [Bill] = []
            let everyBillTimes = (0..<3).map { _ in clock.measure { everyBill = store.searchableBills() } }
            var expected: [Bill] = []
            let listTime = clock.measure {
                expected = BillBoardDerivedCollections.passedSubscribed(bills: everyBill, profile: profile, companions: .empty)
            }
            XCTAssertEqual(try fields(listed), try fields(expected), share.name)
            XCTAssertEqual(listed.filter(\.userVoted).count, store.bills.filter { $0.userVoted && $0.billStatus == .passed && $0.subCategory == Self.topic }.count)
            keepTimes(
                "\(listed.count) listed, first draw \(first), after each vote \(afterVotes), every bill \(everyBillTimes) and the list from them \(listTime)",
                name: "search-passed-after-a-vote, \(share.name)"
            )
            // The fastest of each, so a pause of the machine doesn't count, and against the same machine's time for every
            // bill, which the list alone took before: a slow machine is slow at both. The fixed limit has room for one
            // ten times slower than a desktop Mac.
            let afterVote = try XCTUnwrap(afterVotes.min())
            XCTAssertLessThan(afterVote, .milliseconds(250), "\(share.name): \(afterVotes)")
            XCTAssertLessThan(afterVote * 3, try XCTUnwrap(everyBillTimes.min()), "\(share.name): \(afterVotes)")
            await settleBillsCache(scope: scope)
        }
    }

    /// The results ask for the bills once per version of them. The Passed list doesn't read them: it reads the loaded bills
    /// once per version, and the manifest's passed rows once per manifest and what the person follows, so not after a
    /// vote or a watch.
    func testTheIndexReadsTheBillsOncePerVersion() throws {
        let index = BillsSearchIndex()
        let hr1 = bill("BILLS-119hr1", daysAgo: 5)
        let hr2 = bill("BILLS-119hr2", .new, daysAgo: 4)
        let hr3 = bill("BILLS-119hr3", .finalized, daysAgo: 1)
        var everyBill = [hr1, hr2]
        var loaded = BillsStore.LoadedPassedBills(bills: [], loadedPositions: [])
        var (everyBillReads, rowReads, loadedReads) = (0, 0, 0)
        func results(_ text: String, _ version: BillsStore.SearchVersion) throws -> [String] {
            let query = try XCTUnwrap(BillsSearch.Query(text))
            return index.results(for: query, version: version, companions: .empty) {
                everyBillReads += 1
                return BillsStore.SearchableBills(rows: [], copies: [:], withoutRow: everyBill)
            }.compactMap(\.guid)
        }
        func passed(_ version: BillsStore.SearchVersion, _ profile: UserProfile) -> [String] {
            index.passed(
                for: profile,
                version: version,
                companions: .empty,
                rows: { rowReads += 1; return [BillsStore.PassedBill(position: 0, date: hr1.boardSortDate, bill: hr1)] },
                loaded: { loadedReads += 1; return loaded }
            ).compactMap(\.guid)
        }
        let profile = follower
        let first = BillsStore.SearchVersion(bills: 1, manifest: 1)
        XCTAssertEqual(passed(first, profile), ["BILLS-119hr1"])
        XCTAssertEqual(try results("bill", first), ["BILLS-119hr1", "BILLS-119hr2"])
        XCTAssertEqual(passed(first, profile), ["BILLS-119hr1"])
        XCTAssertEqual(try results("bills", first), ["BILLS-119hr1", "BILLS-119hr2"])
        XCTAssertEqual([everyBillReads, rowReads, loadedReads], [1, 1, 1])

        // The store's bills changed.
        everyBill.append(hr3)
        loaded = BillsStore.LoadedPassedBills(
            bills: [BillsStore.PassedBill(position: 2, date: hr3.boardSortDate, bill: hr3)],
            loadedPositions: [2]
        )
        let second = BillsStore.SearchVersion(bills: 2, manifest: 1)
        XCTAssertEqual(try results("bills", second), ["BILLS-119hr1", "BILLS-119hr2", "BILLS-119hr3"], "the text of the new bills")
        XCTAssertEqual(passed(second, profile), ["BILLS-119hr3", "BILLS-119hr1"])
        XCTAssertEqual([everyBillReads, rowReads, loadedReads], [2, 1, 2])

        // So did the bills the person watches.
        XCTAssertEqual(passed(second, profile.updating(watchedBillGUIDs: ["BILLS-119hr1"])), ["BILLS-119hr3", "BILLS-119hr1"])
        XCTAssertEqual(rowReads, 1)

        // Another manifest, and other follows.
        XCTAssertEqual(passed(BillsStore.SearchVersion(bills: 2, manifest: 2), profile), ["BILLS-119hr3", "BILLS-119hr1"])
        XCTAssertEqual(rowReads, 2)
        loaded = BillsStore.LoadedPassedBills(bills: [], loadedPositions: [2])
        XCTAssertEqual(passed(BillsStore.SearchVersion(bills: 2, manifest: 2), profile.updating(subscribedSubCategories: ["Housing"])), [])
        XCTAssertEqual(rowReads, 3)
        XCTAssertEqual(everyBillReads, 2)
    }

    /// A row on the list for its priority alone leaves with the next change of the bills after the priority runs out,
    /// as it did when every change went through every row.
    func testAPriorityThatRanOutLeavesTheList() async throws {
        let index = BillsSearchIndex()
        let runsOut = stamp(daysAgo: -3 / 86_400)
        let priority = Bill(
            id: UUID.deterministic(from: "BILLS-119hr1"),
            title: "Bill BILLS-119hr1",
            category: "Other",
            subCategory: "Housing",
            soWhat: "",
            storedAt: stamp(daysAgo: 5),
            billStatus: .passed,
            guid: "BILLS-119hr1",
            userVoted: false,
            isPriority: true,
            priorityExpiresAt: runsOut
        )
        func passed(afterVotes votes: Int) -> [String] {
            index.passed(
                for: follower,
                version: BillsStore.SearchVersion(bills: votes, manifest: 1),
                companions: .empty,
                rows: { [BillsStore.PassedBill(position: 0, date: priority.boardSortDate, bill: priority)] },
                loaded: { BillsStore.LoadedPassedBills(bills: [], loadedPositions: []) }
            ).compactMap(\.guid)
        }
        XCTAssertEqual(passed(afterVotes: 0), ["BILLS-119hr1"])
        let end = try XCTUnwrap(FlexibleISO8601.parse(runsOut))
        try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow) + 0.1))
        XCTAssertEqual(passed(afterVotes: 1), [])
    }
}
