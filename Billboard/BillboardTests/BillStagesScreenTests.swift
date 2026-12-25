import SwiftUI
import XCTest
@testable import Billboard

/// Where bills stand: the rows that open it, its counts, its lists and the menu of Congresses, over a store whose first
/// answer is this week's bills and whose full list is all of them. The sorting itself is `BillStageListsTests`'. The
/// screens are drawn in light and dark at the default size and the largest, and attached.
@MainActor
final class BillStagesScreenTests: XCTestCase {
    private static let entry = "Where bills stand"
    private static let committee = "In committee"
    private static let committeeMeaning = "With a committee, or not yet lined up for a vote."

    override func setUp() async throws {
        // In the 120th Congress, after the 119th ended.
        CongressCalendar.clock = { Date(timeIntervalSince1970: 1_803_000_000) }
    }

    override func tearDown() async throws {
        CongressCalendar.clock = { BillboardTestBundle.pinnedCongressDate }
    }

    // MARK: - Fixtures

    private func row(
        _ guid: String,
        _ stage: String?,
        on stageOn: String = "2027-02-10",
        floor lastFloorOn: String? = nil,
        title: String? = nil,
        status: String = "Updated",
        ceremonial: Bool = false,
        daysAgo: Double = 100
    ) -> BillsManifestItem {
        let locator = BillsService.deriveLocator(from: guid)
        return BillsManifestItem(
            guid: guid, congress: locator?.congress, billType: locator?.billType, billID: locator?.billID,
            updatedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-daysAgo * 86_400)),
            subCategories: ["Energy"], lifeAreas: [], sponsors: [], cosponsors: [],
            title: title ?? "Bill \(guid)", billStatus: status,
            facts: .init(isCommemorative: ceremonial ? true : nil, stage: stage, stageOn: stage.map { _ in stageOn }, lastFloorOn: lastFloorOn)
        )
    }

    /// Two bills of the 120th Congress in committee, one of them this week's, a pair of identical bills the Senate
    /// passed, a bill whose stage this version doesn't know, and a bill of the 119th.
    private var rows: [BillsManifestItem] {
        [
            row("BILLS-120hr1", "committee", on: "2027-02-01", title: "Solar loans", daysAgo: 1),
            row("BILLS-120hr2", "reported", on: "2027-02-14", title: "Rural clinics"),
            row("BILLS-120hr3", "committee", on: "2027-02-10", title: "Bridge repairs"),
            row("BILLS-120s4", "passed_senate", on: "2027-02-12", title: "Bridge repairs", status: "Passed"),
            row("BILLS-120hr5", "a_later_stage", title: "Not in a group"),
            row("BILLS-119hr6", "calendar", on: "2026-12-10", title: "An older bill")
        ]
    }

    private let pair = BillCompanionGroup(primaryGuid: "BILLS-120hr3", memberGuids: ["BILLS-120hr3", "BILLS-120s4"], relationship: "identical")

    /// A service whose first answer is this week's rows of `rows`, and whose full list is all of them.
    private func service(_ rows: [BillsManifestItem], groups: [BillCompanionGroup] = []) -> FakeBillsService {
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        let service = FakeBillsService()
        service.cachedGroups = groups
        service.manifestResults = [
            .success(rows.filter { (FlexibleISO8601.parse($0.updatedAt) ?? .distantPast) > weekAgo }),
            .success(rows)
        ]
        return service
    }

    private func wait(_ work: @escaping @MainActor () async -> Void) {
        var isDone = false
        Task {
            await work()
            isDone = true
        }
        let deadline = Date().addingTimeInterval(20)
        while !isDone, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(isDone, "the work ended")
    }

    /// A store that holds this week's bills of `service`, as after a launch.
    private func store(_ service: FakeBillsService) -> BillsStore {
        let scope = "bill-stages-tests-\(UUID().uuidString)"
        addTeardownBlock { @MainActor in
            await self.settleBillsCache(scope: scope)
            BillsStore.clearCachedBills(scope: scope)
        }
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        wait { await store.load(historyWindow: .oneWeek) }
        XCTAssertFalse(store.hasFullManifestCoverage, "precondition: not every bill")
        return store
    }

    /// A store that has every bill of `service`.
    private func fullStore(_ service: FakeBillsService) -> BillsStore {
        let store = store(service)
        wait { _ = await store.loadEveryBillForSearch(historyWindow: .oneWeek) }
        XCTAssertTrue(store.hasFullManifestCoverage, "precondition: every bill")
        return store
    }

    /// `view` in a navigation stack, with the stores a bill page needs too.
    private func hosted(_ view: some View, _ store: BillsStore) -> some View {
        let voteStore = BillVoteStore(cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)), service: FakeBillVotesService())
        store.connect(voteStore: voteStore)
        let appState = AppState()
        appState.hasCompletedHomeQueueReconciliation = true
        appState.isReconcilingHomeQueue = false
        return NavigationStack { view }
            .environmentObject(store)
            .environmentObject(UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService()))
            .environmentObject(voteStore)
            .environmentObject(AppReadState(scope: .user("bill-stages"), store: InMemoryReadStateStore()))
            .environmentObject(appState)
            .environmentObject(BillAlertsStore(alerts: []))
            .environmentObject(CongressMembersManifestStore(service: FakeCongressService()))
    }

    private func host(_ view: some View, _ store: BillsStore, height: CGFloat = 3000) -> AccessibilityTreeText.Host {
        AccessibilityTreeText.Host(hosted(view, store), size: CGSize(width: 390, height: height), settle: 0.3)
    }

    /// What VoiceOver reads for a group's row with a count.
    private func label(_ title: String, _ count: String, _ meaning: String) -> String {
        "\(title), \(count). \(meaning)"
    }

    /// The labels of the groups' rows now, in order.
    private func groupLabels(_ host: AccessibilityTreeText.Host) -> [String] {
        host.elements().filter { $0.identifier.hasPrefix("billStages.group.") }.map(\.label)
    }

    /// Opens a group's list from the screen.
    private func open(_ group: String, _ host: AccessibilityTreeText.Host, line: UInt = #line) {
        let identifier = "billStages.group.\(group)"
        XCTAssertTrue(host.run(untilSettled: { host.identifiers().contains(identifier) }), host.text(), line: line)
        XCTAssertTrue(host.activate(identifier: identifier, settle: 0.5), host.text(), line: line)
        XCTAssertTrue(host.run(untilSettled: { !host.identifiers().contains(identifier) }), host.text(), line: line)
    }

    // MARK: - The rows that open it

    /// Before the server sends stages the bill list has none, and neither the Bills tab nor Search offers the screen. A
    /// stage this version doesn't know is none.
    func testTheRowsWaitForAListWithStages() throws {
        for (stage, isOffered) in [(nil, false), ("a_later_stage", false), ("committee", true)] as [(String?, Bool)] {
            let store = store(service([row("BILLS-120hr1", stage, daysAgo: 1)]))
            XCTAssertEqual(store.hasBillStages, isOffered)
            for (screen, identifier) in [(AnyView(BillBoardTab()), "home.billStages"), (AnyView(BillsSearchView()), "search.billStages")] {
                let host = host(screen, store, height: 1600)
                defer { host.close() }
                XCTAssertEqual(host.identifiers().contains(identifier), isOffered, "\(identifier), \(stage ?? "no stage"): \(host.text())")
                XCTAssertEqual(host.identifier(of: Self.entry), isOffered ? identifier : nil)
                if isOffered { XCTAssertGreaterThanOrEqual(try XCTUnwrap(host.frame(of: Self.entry)).height, 44) }
            }
        }
    }

    /// The list can get its stages, or lose them, while the app is open: the row comes and goes with them.
    func testTheRowFollowsTheList() throws {
        let service = service([row("BILLS-120hr1", nil, daysAgo: 1)])
        service.manifestResults = [nil, "committee", nil].map { .success([row("BILLS-120hr1", $0, daysAgo: 1)]) }
        let store = store(service)
        let host = host(BillBoardTab(), store, height: 1600)
        defer { host.close() }
        XCTAssertNil(host.identifier(of: Self.entry))
        wait { await store.load(forceRefresh: true, historyWindow: .oneWeek) }
        XCTAssertTrue(host.run(until: { host.identifier(of: Self.entry) == "home.billStages" }), host.text())
        wait { await store.load(forceRefresh: true, historyWindow: .oneWeek) }
        XCTAssertTrue(host.run(until: { host.identifier(of: Self.entry) == nil }), host.text())
    }

    // MARK: - The counts

    /// Opened from Search, the groups show without counts until every bill is in, then count them all: the pair once,
    /// and the bill of the unknown stage nowhere.
    func testTheCountsWaitForEveryBill() throws {
        let service = service(rows, groups: [pair])
        let loading = CancellableGate()
        service.holdFullManifest = loading
        let host = host(BillsSearchView(), store(service))
        defer { host.close() }
        XCTAssertTrue(host.activate(identifier: "search.billStages", settle: 0.5))
        XCTAssertTrue(host.run(untilSettled: { host.strings().contains(BillStagesScreen.loadingText) }), host.text())
        // The words and their order are the table's.
        let table = UserAPIContractsV1.billStageTable
        XCTAssertEqual(groupLabels(host), table.groups.map { "\($0.title). \($0.meaning)" }, "no count yet")

        loading.open()
        let counted = label(Self.committee, "2 bills", Self.committeeMeaning)
        XCTAssertTrue(host.run(until: { host.identifier(of: counted) == "billStages.group.in_committee" }), host.text())
        XCTAssertFalse(host.strings().contains(BillStagesScreen.loadingText))
        let counts = ["2 bills", "0 bills", "1 bill", "0 bills", "0 bills"]
        XCTAssertEqual(groupLabels(host), zip(table.groups, counts).map { label($0.title, $1, $0.meaning) })
        XCTAssertEqual(host.label(ofIdentifier: "billStages.congress"), "Congress")
        XCTAssertEqual(host.value(ofIdentifier: "billStages.congress"), "120th Congress", "the newest")
    }

    /// Opened with every bill already in, the screen says it is loading until they are sorted: the groups never show
    /// without a count and without a reason.
    func testTheScreenIsLoadingUntilTheBillsAreSorted() throws {
        // Enough of them that the first look comes before they are sorted.
        let many = (1...4_000).map { row("BILLS-120hr\($0)", "committee") }
        let store = fullStore(service(many))
        let host = AccessibilityTreeText.Host(hosted(BillStagesScreen(), store), size: CGSize(width: 390, height: 1600), settle: 0)
        defer { host.close() }
        let counted = label(Self.committee, "4,000 bills", Self.committeeMeaning)
        var isLoadingSeen = false
        XCTAssertTrue(host.run(until: {
            let groups = groupLabels(host)
            guard !groups.isEmpty else { return false }
            let isLoading = host.strings().contains(BillStagesScreen.loadingText)
            XCTAssertNotEqual(isLoading, groups.contains(counted), host.text())
            isLoadingSeen = isLoadingSeen || isLoading
            return groups.contains(counted)
        }), host.text())
        XCTAssertTrue(isLoadingSeen, "looked before the bills were sorted")
    }

    /// A full list can have no stages. Its groups have no counts to wait for, so the screen doesn't stay loading.
    func testAFullListWithoutStagesIsNotLoading() throws {
        let host = host(BillStagesScreen(), fullStore(service([row("BILLS-120hr1", nil)])))
        defer { host.close() }
        XCTAssertTrue(host.run(until: { !groupLabels(host).isEmpty && !host.strings().contains(BillStagesScreen.loadingText) }), host.text())
        XCTAssertEqual(groupLabels(host), UserAPIContractsV1.billStageTable.groups.map { "\($0.title). \($0.meaning)" })
    }

    /// When every bill doesn't load, the screen says so with Try again, and gives no counts.
    func testAFailedLoadGivesNoCounts() throws {
        let service = FakeBillsService()
        service.manifestResults = [.success(rows.filter { $0.guid == "BILLS-120hr1" }), .failure(FakeServiceError()), .success(rows)]
        let host = host(BillStagesScreen(), store(service))
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.identifiers().contains("search.loadEveryBill.retry") }), host.text())
        XCTAssertEqual(groupLabels(host), UserAPIContractsV1.billStageTable.groups.map { "\($0.title). \($0.meaning)" })

        XCTAssertTrue(host.activate(identifier: "search.loadEveryBill.retry", settle: 0.5))
        XCTAssertTrue(host.run(until: { host.text().contains(label(Self.committee, "3 bills", Self.committeeMeaning)) }), host.text())
    }

    /// VoiceOver goes from the menu to the groups, and each has room for a finger.
    func testTheRowsAreLargeEnoughAndInOrder() throws {
        let host = host(BillStagesScreen(), store(service(rows)))
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.text().contains("2 bills") || host.text().contains("3 bills") }), host.text())
        let controls = host.elements().filter { $0.identifier.hasPrefix("billStages.") }
        XCTAssertEqual(
            controls.map(\.identifier),
            ["billStages.congress"] + UserAPIContractsV1.billStageTable.groups.map { "billStages.group.\($0.group)" }
        )
        for control in controls { XCTAssertGreaterThanOrEqual(control.frame.height, 44, control.identifier) }
        XCTAssertEqual(host.traits(ofIdentifier: "billStages.group.waiting")?.contains(.button), true)
    }

    // MARK: - A Congress that has ended

    /// The menu has every Congress with bills, and one that has ended shows the groups the table has for it. They open
    /// that Congress's lists, not the newest one's.
    func testAnEndedCongressShowsItsOwnGroups() throws {
        let congresses = [
            BillStagesCongress(number: 120, hasEnded: false, counts: [:]),
            BillStagesCongress(number: 119, hasEnded: true, counts: ["ended": 18_500, "passed_one": 840, "approved": 690, "rejected": 1])
        ]
        XCTAssertEqual(congresses.map(\.title), ["120th Congress", "119th Congress"])
        let host = AccessibilityTreeText.Host(NavigationStack {
            BillStagesContent(congresses: congresses, pickedCongress: .constant(119), coverage: .everyBill, onRetry: {}) { congress, group in
                Text("\(group.title), \(congress)")
            }
        })
        defer { host.close() }
        XCTAssertEqual(host.value(ofIdentifier: "billStages.congress"), "119th Congress")
        let table = UserAPIContractsV1.billStageTable
        XCTAssertEqual(
            groupLabels(host),
            zip(table.endedGroups, ["18,500 bills", "840 bills", "690 bills", "1 bill"]).map { label($0.title, $1, $0.meaning) }
        )
        // Both Congresses have this group.
        open("passed_one", host)
        XCTAssertTrue(host.strings().contains("Passed one chamber only, 119"), host.text())
    }

    /// A list holds the bills of the Congress it was opened for, and of no other.
    func testAListHoldsOneCongresssBills() throws {
        let store = fullStore(service(rows, groups: [pair]))
        let model = BillStagesModel()
        wait { await model.sort(store) }
        XCTAssertEqual(guids("ended", 119, model), ["BILLS-119hr6"])
        XCTAssertEqual(guids("passed_one", 119, model), [], "only the 120th has one")
        XCTAssertEqual(guids("passed_one", 120, model), ["BILLS-120hr3"])
        XCTAssertEqual(guids("in_committee", 120, model), ["BILLS-120hr2", "BILLS-120hr1"])
    }

    /// When a Congress ends with the app open, the same bills are sorted again, into the groups of one that has ended.
    func testTheBillsAreSortedAgainWhenTheirCongressEnds() throws {
        let end = CongressCalendar.endTime(ofCongress: 119)
        CongressCalendar.clock = { end.addingTimeInterval(-1) }
        let store = fullStore(service([row("BILLS-119hr6", "calendar", on: "2026-12-10")]))
        let model = BillStagesModel()
        wait { await model.sort(store) }
        XCTAssertEqual(model.congresses.map(\.hasEnded), [false])
        XCTAssertEqual(guids("waiting", 119, model), ["BILLS-119hr6"])

        CongressCalendar.clock = { end }
        wait { await model.sort(store) }
        XCTAssertEqual(model.congresses.map(\.hasEnded), [true])
        XCTAssertEqual(guids("waiting", 119, model), [])
        XCTAssertEqual(guids("ended", 119, model), ["BILLS-119hr6"])
    }

    /// The bills of a list of `model`, in order.
    private func guids(_ group: String, _ congress: Int, _ model: BillStagesModel) -> [String] {
        model.list(of: group, congress: congress, limit: 50).rows.map(\.item.guid)
    }

    // MARK: - A group's bills

    /// A group's bills, newest first, 50 at a time, the ceremonial resolutions after them all.
    func testAGroupsListShowsFiftyAtATime() throws {
        let many: [BillsManifestItem] = (1...61).map { (number: Int) -> BillsManifestItem in
            // Two of a day, and the one of the newest day ceremonial.
            let day = String(format: "2027-01-%02d", (number + 1) / 2)
            return row("BILLS-120hr\(number)", "committee", on: day, title: "Committee bill \(number)", ceremonial: number == 61)
        }
        let store = store(service(many + [row("BILLS-120hr900", "law", daysAgo: 1)]))
        let host = host(BillStagesScreen(), store, height: 18_000)
        defer { host.close() }
        open("in_committee", host)
        XCTAssertTrue(host.run(until: { host.strings().contains("In committee, 61 bills") }), host.text())
        XCTAssertTrue(host.strings().contains(Self.committeeMeaning), "the group's meaning is on its list")

        var days: [Int] = stride(from: 59, through: 1, by: -2).flatMap { (first: Int) -> [Int] in [first, first + 1] }
        days.append(61)
        XCTAssertEqual(listed(host), Array(days.prefix(50)))
        XCTAssertTrue(host.activate("Show 11 more", settle: 0.5), host.text())
        XCTAssertTrue(host.run(until: { listed(host).count == 61 }), "\(listed(host).count)")
        XCTAssertEqual(listed(host), days)
        XCTAssertFalse(host.identifiers().contains("billStages.showMore"))
    }

    /// The numbers of the bills on the list now, in order: "Committee bill 7".
    private func listed(_ host: AccessibilityTreeText.Host) -> [Int] {
        host.strings().compactMap { text in
            text.range(of: #"Committee bill \d+"#, options: .regularExpression).flatMap { Int(text[$0].split(separator: " ").last ?? "") }
        }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// A pair of identical bills is one entry with both numbers.
    func testAPairIsOneEntry() throws {
        let host = host(BillStagesScreen(), store(service(rows, groups: [pair])))
        defer { host.close() }
        open("passed_one", host)
        XCTAssertTrue(host.run(until: { host.strings().contains("Passed one chamber, 1 bill") }), host.text())
        let entries = host.strings().filter { $0.contains("Bridge repairs") }
        XCTAssertEqual(entries.count, 1, host.text())
        XCTAssertTrue(entries[0].contains("H.R. 3") || entries[0].contains("House bill 3"), entries[0])
        XCTAssertTrue(entries[0].contains("S. 4") || entries[0].contains("Senate bill 4"), entries[0])
    }

    /// The cards show the day the list is sorted by, not the day a bill was last updated, so the dates run in order. A
    /// pair's card has the day of the bill that got furthest, and a bill without a day shows none.
    func testTheCardsShowTheDayTheListIsSortedBy() throws {
        let undated = BillsManifestItem(
            guid: "BILLS-120hr7", congress: "120", billType: "hr", billID: "7", updatedAt: "2027-02-16T20:00:00.000Z",
            subCategories: [], lifeAreas: [], sponsors: [], cosponsors: [], title: "No day yet", facts: .init(stage: "committee")
        )
        let store = fullStore(service(rows + [undated], groups: [pair]))
        let screen = host(BillStagesScreen(), store)
        defer { screen.close() }
        open("in_committee", screen)
        XCTAssertTrue(screen.run(until: { screen.strings().contains("In committee, 3 bills") }), screen.text())
        let cards = screen.strings()
        for (title, date) in [("Rural clinics", "Latest step February 14"), ("Solar loans", "Latest step February 1")] {
            XCTAssertTrue(cards.contains { $0.contains(title) && $0.contains(date) }, "\(title): \(cards)")
        }
        XCTAssertTrue(cards.contains { $0.contains("No day yet") }, "\(cards)")
        XCTAssertFalse(cards.contains { $0.contains("No day yet") && $0.contains("Latest step") }, "\(cards)")
        XCTAssertFalse(cards.contains { $0.contains("Last updated") }, "\(cards)")

        let passed = host(BillStagesScreen(), store)
        defer { passed.close() }
        open("passed_one", passed)
        XCTAssertTrue(passed.run(until: { passed.strings().contains { $0.contains("Bridge repairs") && $0.contains("Latest step February 12") } }), passed.text())
    }

    /// Opened before every bill is in, a list shows the bills on the phone, says it is loading, never that there are
    /// none, and finishes the load itself: the screen's own ends when the list covers it.
    func testAListFinishesTheLoadTheScreenBegan() throws {
        for (group, title, bill) in [("in_committee", Self.committee, "Solar loans"), ("waiting", "Waiting for a vote", nil)] as [(String, String, String?)] {
            let service = service(rows)
            let loading = CancellableGate()
            service.holdFullManifest = loading
            let host = host(BillStagesScreen(), store(service))
            defer { host.close() }
            open(group, host)
            XCTAssertTrue(host.run(until: { host.strings().contains(BillStagesScreen.loadingText) }), host.text())
            XCTAssertTrue(host.strings().contains(title), "the head has no count yet: \(host.text())")
            XCTAssertFalse(host.text().contains("No bills here yet."), host.text())
            if let bill { XCTAssertTrue(host.text().contains(bill), host.text()) }

            loading.open()
            // The empty group says so once every bill is in.
            let whole = bill == nil ? "Nothing yet. No bills here yet." : "In committee, 3 bills"
            XCTAssertTrue(host.run(until: { host.strings().contains(whole) }), host.text())
            XCTAssertFalse(host.strings().contains(BillStagesScreen.loadingText))
        }
    }

    // MARK: - The time

    /// 20,000 bills are sorted off the main actor, once for the screen and its lists, and a vote doesn't sort them again.
    func testSortingTwentyThousandBillsLeavesTheMainThreadFree() async throws {
        let stages = UserAPIContractsV1.billStageTable.stages.map(\.stage)
        let many: [BillsManifestItem] = (1...20_000).map { (number: Int) -> BillsManifestItem in
            let congress = 119 + number % 2
            let type = number % 3 == 0 ? "s" : "hr"
            let stage = number % 9 == 0 ? stages[number % 12] : "committee"
            let day = String(format: "2027-%02d-%02d", 1 + number % 12, 1 + number % 28)
            return row("BILLS-\(congress)\(type)\(number)", stage, on: day, daysAgo: Double(number) / 80)
        }
        let service = FakeBillsService()
        service.manifestResults = [.success(many)]
        service.cachedGroups = (1...400).map { (number: Int) -> BillCompanionGroup in
            let house = "BILLS-120hr\(number * 6 + 1)"
            let senate = "BILLS-120s\(number * 6 + 3)"
            return BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")
        }
        let scope = "bill-stages-tests-\(UUID().uuidString)"
        let store = BillsStore(cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        let coverage = await store.loadEveryBillForSearch(historyWindow: .oneWeek)
        XCTAssertEqual(coverage, .everyBill)
        XCTAssertTrue(store.hasBillStages)

        let clock = ContinuousClock()
        var longestWaits: [Duration] = []
        var totals: [Duration] = []
        var model = BillStagesModel()
        for _ in 0..<3 {
            model = BillStagesModel()
            var isSorted = false
            let sorting = Task { [model] in
                await model.sort(store)
                isSorted = true
            }
            let start = clock.now
            var last = start
            var longest = Duration.zero
            while !isSorted {
                await Task.yield()
                let now = clock.now
                longest = max(longest, now - last)
                last = now
            }
            await sorting.value
            longestWaits.append(longest)
            totals.append(clock.now - start)
        }
        XCTAssertEqual(model.congresses.map(\.number), [120, 119])
        XCTAssertEqual(model.congresses.compactMap { $0.counts?.values.reduce(0, +) }, [10_000 - 400, 10_000])

        let sort = totals.min() ?? .zero
        let wait = longestWaits.min() ?? .zero
        store.vote(billID: try XCTUnwrap(store.bills.first?.id), vote: .yea, watch: nil)
        let afterVote = await clock.measure { await model.sort(store) }
        var bills = 0
        let page = clock.measure {
            bills = store.bills(ofRows: model.list(of: "in_committee", congress: 120, limit: 50).rows).count
        }
        XCTAssertEqual(bills, 50)
        let times = XCTAttachment(string: "sorted in \(totals), longest the main actor waited \(longestWaits), after a vote \(afterVote), a page of a list \(page)")
        times.name = "bill-stages-20000-bills"
        times.lifetime = .keepAlways
        add(times)
        // The best of three, against the same machine's time for the sort: a slow machine is slow at both.
        XCTAssertLessThan(wait * 3, sort, "\(longestWaits) of \(totals)")
        XCTAssertLessThan(afterVote * 10, sort, "a vote sorts nothing")
        XCTAssertLessThan(page, .milliseconds(100))
        await settleBillsCache(scope: scope)
        BillsStore.clearCachedBills(scope: scope)
    }

    // MARK: - The drawings

    private struct Look {
        let style: UIUserInterfaceStyle
        let size: DynamicTypeSize
        var name: String { "\(style == .dark ? "dark" : "light")-\(size == .large ? "default" : "AX5")" }
    }

    private static let looks = [
        Look(style: .light, size: .large), Look(style: .dark, size: .large),
        Look(style: .light, size: .accessibility5), Look(style: .dark, size: .accessibility5)
    ]

    /// Draws `view` in each look, `height` tall at the default size and `largestHeight` at the largest. Nothing is drawn
    /// of a window over about 2,700 points.
    private func draw(_ name: String, height: CGFloat, largestHeight: CGFloat, _ view: () -> some View) throws {
        for look in Self.looks {
            let image = try HostedRender.image(
                view().environment(\.dynamicTypeSize, look.size),
                width: 390, height: look.size == .large ? height : largestHeight, style: look.style, scale: 2, settle: 0.4
            )
            let bytes = try UpdatesRenderPixels.bytes(of: image)
            let shades = Set(stride(from: 0, to: bytes.count, by: 4 * 101).map { bytes[$0] })
            XCTAssertGreaterThan(shades.count, 8, "\(name), \(look.name): not blank")
            let attachment = XCTAttachment(image: UIImage(cgImage: image))
            attachment.name = "bill-stages-\(name)-\(look.name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    /// The screen's content with the counts of a full list, in the screen's own frame.
    private func page(_ congresses: [BillStagesCongress], picked: Int? = nil, coverage: BillsSearch.Coverage = .everyBill) -> some View {
        NavigationStack {
            ScrollView {
                BillStagesContent(congresses: congresses, pickedCongress: .constant(picked), coverage: coverage, onRetry: {}) { _, _ in EmptyView() }
                    .padding(.horizontal, BillsSearchLayout.gutter)
                    .padding(.top, BillboardStyle.Space.l)
            }
            .background(BillboardColors.background.ignoresSafeArea())
            .navigationTitle(BillStagesScreen.title)
            .navigationBarTitleDisplayMode(.inline)
            .glassNavigationBar()
        }
    }

    func testTheScreensAreDrawn() throws {
        let sitting = BillStagesCongress(
            number: 120, hasEnded: false, counts: ["in_committee": 4_212, "waiting": 96, "passed_one": 118, "approved": 41, "rejected": 0]
        )
        let ended = BillStagesCongress(number: 119, hasEnded: true, counts: ["ended": 18_500, "passed_one": 840, "approved": 690, "rejected": 30])
        try draw("screen", height: 700, largestHeight: 2200) { page([sitting, ended]) }
        try draw("ended-congress", height: 700, largestHeight: 2200) { page([sitting, ended], picked: 119) }
        let uncounted = BillStagesCongress(number: 120, hasEnded: false, counts: nil)
        try draw("loading", height: 700, largestHeight: 2200) { page([uncounted], coverage: .loading) }
        try draw("could-not-load", height: 800, largestHeight: 2700) {
            page([uncounted], coverage: .failed(message: "Can't reach Billboard right now. Check your connection and try again."))
        }

        let bills = [
            row("BILLS-120hr2", "reported", on: "2027-02-14", title: "Expands rural health clinics and pays for new ambulances", daysAgo: 4),
            row("BILLS-120hr3", "committee", on: "2027-02-10", title: "Repairs bridges on farm roads", status: "New", daysAgo: 5),
            row("BILLS-120s4", "committee", on: "2027-02-10", title: "Repairs bridges on farm roads", status: "New", daysAgo: 5),
            row("BILLS-120hres9", "committee", on: "2027-02-16", title: "Supports naming a week in April for libraries", ceremonial: true, daysAgo: 3)
        ]
        let store = fullStore(service(bills, groups: [pair]))
        let model = BillStagesModel()
        wait { await model.sort(store) }
        let groups = UserAPIContractsV1.billStageTable.groups
        try draw("list", height: 740, largestHeight: 2700) {
            hosted(BillStageGroupScreen(model: model, congress: 120, group: groups[0]), store)
        }
        try draw("empty-list", height: 500, largestHeight: 900) {
            hosted(BillStageGroupScreen(model: model, congress: 120, group: groups[1]), store)
        }
        try draw("search", height: 844, largestHeight: 1900) { hosted(BillsSearchView(), store) }
        // The top of the Bills tab, with the list as it is once it has loaded.
        try draw("bills-tab", height: 760, largestHeight: 2300) {
            hosted(ScrollView {
                VStack(spacing: 0) {
                    MastheadBand(date: CongressCalendar.now())
                    VStack(alignment: .leading, spacing: BillBoardQueueList.slipSpacing) {
                        BillsSearchEntryCard()
                        BillStagesEntry(identifier: "home.billStages")
                        BillBoardListLine(windowTitle: "1 week")
                        ForEach(store.bills(ofRows: Array(store.manifestRows.prefix(2)))) { BillCard(bill: $0) }
                    }
                    .padding(.horizontal, BillboardStyle.Space.l)
                    .padding(.top, 14)
                }
            }
            .background(BillboardColors.background.ignoresSafeArea()), store)
        }
    }
}
