import XCTest
@testable import Billboard

/// Server PR S1 adds a bill's facts to each manifest row: `isCommemorative` (only as true), `introducedDate`,
/// `passedHouseOn`, `passedSenateOn` and `latestAction`. The app decodes them into `BillsManifestItem.facts` and keeps
/// them through the cache, its merges and the store's normalization, so the one full fetch after the update to 1.3
/// (APPF-33) brings them to every device and the copy keeps them. No screen reads them yet (UX-29, UX-38). Every
/// field is optional: a server before S1, or a copy cached before it, decodes with none.
final class ManifestBillFactsTests: XCTestCase {
    private static let house = "BILLS-119hr2207"
    private static let resolution = "BILLS-119hres826"

    private var cache = BillsManifestCache(namespace: "manifest-bill-facts-tests")

    override func setUp() {
        super.setUp()
        cache = BillsManifestCache(namespace: "manifest-bill-facts-tests-\(UUID().uuidString)")
        StubURLProtocol.reset()
    }

    override func tearDown() {
        cache.clear()
        StubURLProtocol.reset()
        super.tearDown()
    }

    private static let passedFacts = BillsManifestItem.Facts(
        introducedDate: "2026-01-12",
        passedHouseOn: "2026-02-03",
        passedSenateOn: "2026-02-19",
        latestAction: .init(actionDate: "2026-02-19", text: "Passed/agreed to in Senate.")
    )

    /// A manifest row as the server sends it, with `extra` fields (a nil value leaves the field out).
    private func row(_ guid: String, updatedAt: String = "2026-02-19T21:00:00.000Z", _ extra: [String: Any?] = [:]) -> [String: Any] {
        let locator = BillsService.deriveLocator(from: guid)
        var object: [String: Any] = [
            "guid": guid, "billType": locator?.billType ?? "hr", "congress": "119", "billNumber": locator?.billID ?? "1",
            "updatedAt": updatedAt, "title": "A bill", "billStatus": "Passed"
        ]
        for (key, value) in extra { object[key] = value }
        return object
    }

    private static let passedFields: [String: Any?] = [
        "introducedDate": "2026-01-12",
        "passedHouseOn": "2026-02-03",
        "passedSenateOn": "2026-02-19",
        "latestAction": ["actionDate": "2026-02-19", "text": "Passed/agreed to in Senate."]
    ]

    private func manifestData(_ rows: [[String: Any]], generatedAt: String = "2026-11-22T12:00:00.000Z") throws -> Data {
        try JSONSerialization.data(withJSONObject: ["generatedAt": generatedAt, "count": rows.count, "bills": rows])
    }

    /// A snapshot pointer to `StubURLProtocol`'s session.
    private func pointer(generatedAt: String) -> Data {
        Data(#"{"snapshotUrl":"https://snapshots.example.test/bills-manifest.v1.json.gz","generatedAt":"\#(generatedAt)","count":3,"expiresAt":"2999-01-01T00:00:00.000Z"}"#.utf8)
    }

    private static func daysAgo(_ days: Double) -> Date {
        Date().addingTimeInterval(-days * 24 * 60 * 60)
    }

    private static func timestamp(daysAgo days: Double) -> String {
        ISO8601DateFormatter().string(from: daysAgo(days))
    }

    private func factsByGuid(_ items: [BillsManifestItem]?) -> [String: BillsManifestItem.Facts] {
        Dictionary((items ?? []).map { ($0.guid, $0.facts) }) { first, _ in first }
    }

    private func item(
        _ guid: String,
        updatedAt: String = "2026-02-19T21:00:00.000Z",
        facts: BillsManifestItem.Facts = .empty
    ) -> BillsManifestItem {
        let locator = BillsService.deriveLocator(from: guid)
        return BillsManifestItem(
            guid: guid,
            congress: locator?.congress,
            billType: locator?.billType,
            billID: locator?.billID,
            updatedAt: updatedAt,
            subCategories: [],
            lifeAreas: [],
            sponsors: [],
            cosponsors: [],
            title: "A bill",
            billStatus: "Passed",
            facts: facts
        )
    }

    // MARK: - Decoding

    func testTheContractDecodesTheFactsAndAManifestWithoutThem() throws {
        let manifest = try JSONDecoder.convertingFromSnakeCase().decode(
            UserAPIContractsV1.BillsManifest.self,
            from: try manifestData([
                row(Self.house, Self.passedFields),
                row(Self.resolution, ["isCommemorative": true, "latestAction": ["actionDate": "2026-02-27"]]),
                row("BILLS-119hr504")
            ])
        )
        let items = manifest.bills.map(BillsManifestItem.init(dto:))

        XCTAssertEqual(items.map(\.facts), [
            Self.passedFacts,
            .init(isCommemorative: true, latestAction: .init(actionDate: "2026-02-27")),
            .empty
        ])
    }

    func testTheAppsItemDecodesTheFactsAndRoundTripsThroughTheCacheEncoding() throws {
        let decoder = JSONDecoder.convertingFromSnakeCase()
        let items = try decoder.decode(
            [BillsManifestItem].self,
            from: JSONSerialization.data(withJSONObject: [
                row(Self.house, Self.passedFields), row(Self.resolution, ["isCommemorative": true]), row("BILLS-119hr504")
            ])
        )
        XCTAssertEqual(items.map(\.facts), [Self.passedFacts, .init(isCommemorative: true), .empty])

        let encoded = try JSONEncoder().encode(items)
        XCTAssertEqual(try decoder.decode([BillsManifestItem].self, from: encoded), items)
        let written = String(decoding: encoded, as: UTF8.self)
        // Each fact is on one item only, so absent ones are not written.
        for key in ["isCommemorative", "introducedDate", "passedHouseOn", "passedSenateOn", "latestAction"] {
            XCTAssertEqual(written.components(separatedBy: "\"\(key)\"").count - 1, 1, "\(key) in \(written)")
        }
        XCTAssertFalse(written.contains("\"facts\""), "the facts are fields of the item, as the server sends them")
    }

    /// The cache decoder (`BillsManifestItem.init(from:)`). The network and snapshot path is below.
    func testAFactOfTheWrongTypeNeverFailsACachedCopy() throws {
        let items = try JSONDecoder.convertingFromSnakeCase().decode(
            [BillsManifestItem].self,
            from: JSONSerialization.data(withJSONObject: [
                row(Self.resolution, ["isCommemorative": "yes", "introducedDate": 20_260_227, "latestAction": "Referred"]),
                row("BILLS-119hr504", ["isCommemorative": false, "passedHouseOn": ["2026-02-03"], "latestAction": ["text": "Referred"]]),
                row("BILLS-119hr505", ["passedSenateOn": NSNull(), "latestAction": ["actionDate": "2026-02-19", "text": 5]])
            ])
        )

        XCTAssertEqual(items.map(\.guid), [Self.resolution, "BILLS-119hr504", "BILLS-119hr505"], "every row decodes")
        XCTAssertEqual(items.map(\.facts), [.empty, .empty, .init(latestAction: .init(actionDate: "2026-02-19"))])
    }

    func testACopyCachedBeforeTheFactsDecodesWithNone() throws {
        // A v6 copy written before S1: the same item without the keys.
        let data = try JSONSerialization.data(withJSONObject: [row(Self.house)])
        let items = try JSONDecoder.convertingFromSnakeCase().decode([BillsManifestItem].self, from: data)
        XCTAssertEqual(items.first?.facts, .empty)
        XCTAssertEqual(items.first?.facts.presentCount, 0)
    }

    // MARK: - The cache

    /// One `getBillsManifest` call: the API answers with `responses` in turn, and S3 with `snapshot` (none: no
    /// download).
    @MainActor
    private func getManifest(
        updatedAfter: Date? = nil,
        responses: [Data],
        snapshot: Data? = nil
    ) async throws -> (items: [BillsManifestItem], requests: [APIClient.Request]) {
        let transport = RecordingTransport()
        transport.responses = responses
        StubURLProtocol.reset(snapshot.map { [StubURLProtocol.Stub(body: $0)] } ?? [])
        let snapshotClient = BillsManifestSnapshotClient(session: StubURLProtocol.session())
        let items = try await APIClient.$current.withValue(transport.client) {
            try await BillsManifestSnapshotClient.$current.withValue(snapshotClient) {
                try await BillsManifestCache.$current.withValue(cache) {
                    try await BillsService.getBillsManifest(updatedAfter: updatedAfter)
                }
            }
        }
        return (items, transport.requests)
    }

    @MainActor
    func testTheFullFetchAfterTheUpdateBringsTheFactsFromTheSnapshotAndTheCopyKeepsThem() async throws {
        let generatedAt = Self.timestamp(daysAgo: 0.05)
        let fetched = try await getManifest(
            responses: [pointer(generatedAt: generatedAt), Data()],
            snapshot: try manifestData(
                [row(Self.house, Self.passedFields), row(Self.resolution, ["isCommemorative": true]), row("BILLS-119hr504")],
                generatedAt: generatedAt
            )
        )

        let expected: [String: BillsManifestItem.Facts] = [
            Self.house: Self.passedFacts, Self.resolution: .init(isCommemorative: true), "BILLS-119hr504": .empty
        ]
        XCTAssertEqual(factsByGuid(fetched.items), expected)
        // The pointer request does not ask for the facts (the snapshot carries them); its delta does.
        XCTAssertEqual(fetched.requests.map { $0.queryParameters?["delivery"] }, ["snapshot", nil])
        XCTAssertEqual(fetched.requests.map { $0.queryParameters?["facts"] }, [nil, "1"])
        XCTAssertEqual(cache.coverage(), .full)
        XCTAssertEqual(factsByGuid(cache.items()), expected)
    }

    @MainActor
    func testTheWindowedRequestAsksForTheFactsAndItsRowKeepsThemInTheFullCopy() async throws {
        let date = Self.timestamp(daysAgo: 2)
        XCTAssertEqual(cache.store([item(Self.house, updatedAt: date, facts: Self.passedFacts)], fetched: .full), .full)

        let windowed = try await getManifest(
            updatedAfter: Self.daysAgo(7),
            responses: [try manifestData([row(Self.house, updatedAt: date, Self.passedFields)])]
        )

        // The server adds the facts only to a request that asks, so without this the row would arrive bare.
        XCTAssertEqual(windowed.requests.map { $0.queryParameters?["facts"] }, ["1"])
        XCTAssertEqual(cache.coverage(), .full)
        XCTAssertEqual(cache.items()?.map(\.facts), [Self.passedFacts])
    }

    /// The whole manifest inline: the answer to the full request when no snapshot can be offered. That request does
    /// not ask for the facts, so its rows have none, and they keep the copy's, in the copy and in what the fetch
    /// returns; a row the copy has no facts for stays without.
    @MainActor
    func testTheWholeManifestInlineKeepsTheCopysFacts() async throws {
        let date = Self.timestamp(daysAgo: 2)
        let newer = Self.timestamp(daysAgo: 1)
        cache.store(
            [item(Self.house, updatedAt: date, facts: Self.passedFacts), item(Self.resolution, updatedAt: date, facts: .init(isCommemorative: true))],
            fetched: .full
        )

        let full = try await getManifest(responses: [try manifestData([
            row(Self.house, updatedAt: newer), row(Self.resolution, updatedAt: date), row("BILLS-119hr504")
        ])])

        XCTAssertEqual(full.requests.map(\.queryParameters), [["delivery": "snapshot"]])
        let expected: [String: BillsManifestItem.Facts] = [
            Self.house: Self.passedFacts, Self.resolution: .init(isCommemorative: true), "BILLS-119hr504": .empty
        ]
        XCTAssertEqual(factsByGuid(full.items), expected)
        XCTAssertEqual(cache.coverage(), .full)
        XCTAssertEqual(factsByGuid(cache.items()), expected)
        XCTAssertEqual(cache.items()?.first { $0.guid == Self.house }?.updatedAt, newer, "the row itself is the answer's")
    }

    /// The rule itself, for a windowed row without facts too (every windowed request asks for them today).
    func testARowWithoutFactsFromARequestThatDidNotAskKeepsTheCachedFacts() throws {
        let date = Self.timestamp(daysAgo: 2)
        XCTAssertEqual(cache.store([item(Self.house, updatedAt: date, facts: Self.passedFacts), item(Self.resolution, updatedAt: date)], fetched: .full), .full)

        let bare = [item(Self.house, updatedAt: Self.timestamp(daysAgo: 1)), item(Self.resolution, updatedAt: date)]
        let kept = cache.keepingCachedFacts(in: bare)
        XCTAssertEqual(kept.map(\.facts), [Self.passedFacts, .empty])
        XCTAssertEqual(cache.store(kept, fetched: .windowed(updatedAfter: Self.daysAgo(7))), .full)
        XCTAssertEqual(factsByGuid(cache.items()), [Self.house: Self.passedFacts, Self.resolution: .empty])

        // A row with facts keeps its own, and an answer with the facts replaces them as one set, none included.
        let own = BillsManifestItem.Facts(introducedDate: "2026-01-12")
        XCTAssertEqual(cache.keepingCachedFacts(in: [item(Self.house, facts: own)]).map(\.facts), [own])
        XCTAssertEqual(cache.store([item(Self.house, updatedAt: Self.timestamp(daysAgo: 0.5))], fetched: .windowed(updatedAfter: Self.daysAgo(7))), .full)
        XCTAssertEqual(factsByGuid(cache.items())[Self.house], .empty)

        // No copy: the items as they are.
        cache.clear()
        XCTAssertEqual(cache.keepingCachedFacts(in: bare), bare)
    }

    @MainActor
    func testAFactOfTheWrongTypeNeverFailsANetworkManifest() async throws {
        let fetched = try await getManifest(updatedAfter: Self.daysAgo(7), responses: [try manifestData([
            row(Self.house, Self.passedFields),
            row(Self.resolution, ["isCommemorative": "yes", "introducedDate": 20_260_227, "latestAction": "Referred"]),
            row("BILLS-119hr504", ["isCommemorative": 1, "passedHouseOn": ["2026-02-03"], "latestAction": ["text": "Referred"]]),
            row("BILLS-119hr505", ["passedSenateOn": "2026-02-19", "latestAction": ["actionDate": "2026-02-19", "text": 5]])
        ])]).items

        XCTAssertEqual(fetched.map(\.guid), [Self.house, Self.resolution, "BILLS-119hr504", "BILLS-119hr505"], "every row decodes")
        XCTAssertEqual(fetched.map(\.facts), [
            Self.passedFacts, .empty, .empty,
            .init(passedSenateOn: "2026-02-19", latestAction: .init(actionDate: "2026-02-19"))
        ])
    }

    /// Short titles come through the network answer, a list of the wrong type never fails the manifest, and the
    /// store trims them like the other facts.
    @MainActor
    func testShortTitlesComeThroughTheNetworkAnswer() async throws {
        let fetched = try await getManifest(updatedAfter: Self.daysAgo(7), responses: [try manifestData([
            row(Self.house, ["shortTitles": ["SAVE Act", "Safeguard Act"]]),
            row(Self.resolution, ["shortTitles": "SAVE Act"]),
            row("BILLS-119hr504", ["shortTitles": ["SAVE Act", 5], "passedSenateOn": "2026-02-19"])
        ])]).items

        XCTAssertEqual(fetched.map(\.facts), [
            .init(shortTitles: ["SAVE Act", "Safeguard Act"]), .empty, .init(passedSenateOn: "2026-02-19")
        ])
        let untidy = [item(Self.house, facts: .init(shortTitles: [" SAVE Act ", ""])), item(Self.resolution, facts: .init(shortTitles: ["  "]))]
        XCTAssertEqual(BillsStore.deduplicateManifest(untidy).map(\.facts), [.init(shortTitles: ["SAVE Act"]), .empty])
    }

    func testAWindowedRowOfTheSameDateBringsTheFactsIntoAFullCopyWrittenBeforeThem() throws {
        // A full copy from before the replay, then a windowed fetch that reaches back to it: the replay rewrote the
        // row at its own date, and the copy takes the row as it is now.
        let date = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-2 * 24 * 60 * 60))
        XCTAssertEqual(cache.store([item(Self.house, updatedAt: date)], fetched: .full), .full)

        let updatedAfter = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        XCTAssertEqual(
            cache.store([item(Self.house, updatedAt: date, facts: Self.passedFacts)], fetched: .windowed(updatedAfter: updatedAfter)),
            .full
        )

        XCTAssertEqual(cache.items()?.map(\.facts), [Self.passedFacts])
    }

    func testTheCacheMergeTakesThePreferredItemsFactsAsOneSet() {
        // Same date: the more complete item, which the facts make this one.
        let sameDate = BillsManifestCache.deduplicatedItems([item(Self.house), item(Self.house, facts: Self.passedFacts)])
        XCTAssertEqual(sameDate.map(\.facts), [Self.passedFacts])

        // The newer item wins with its own facts, none included: the resolution is no longer tagged ceremonial.
        let newer = BillsManifestCache.deduplicatedItems([
            item(Self.resolution, updatedAt: "2026-02-01T18:00:00.000Z", facts: .init(isCommemorative: true, introducedDate: "2026-01-30")),
            item(Self.resolution, updatedAt: "2026-02-27T18:00:00.000Z", facts: .init(introducedDate: "2026-01-30"))
        ])
        XCTAssertEqual(newer.map(\.facts), [.init(introducedDate: "2026-01-30")])
    }

    func testTheCacheAndTheStoreTrimTheFactsAndDropEmptyOnes() {
        let untidy = BillsManifestItem.Facts(
            isCommemorative: false,
            introducedDate: " 2026-01-12 ",
            passedHouseOn: "",
            passedSenateOn: "  ",
            latestAction: .init(actionDate: "2026-02-19 ", text: "  ")
        )
        let tidy = BillsManifestItem.Facts(introducedDate: "2026-01-12", latestAction: .init(actionDate: "2026-02-19"))

        XCTAssertEqual(BillsManifestCache.deduplicatedItems([item(Self.house, facts: untidy)]).map(\.facts), [tidy])
        XCTAssertEqual(BillsStore.deduplicateManifest([item(Self.house, facts: untidy)]).map(\.facts), [tidy])
        XCTAssertEqual(
            BillsStore.deduplicateManifest([item(Self.house, facts: .init(latestAction: .init(actionDate: " ", text: "Referred")))])
                .map(\.facts),
            [.empty],
            "a latest action without a day is none"
        )
    }

    // MARK: - The store

    func testDeduplicationKeepsTheKeptRowsFacts() {
        // The unsuffixed guid is kept, with its facts, even when the duplicate has others.
        let merged = BillsStore.deduplicateManifest([
            item("BILLS-119hr2207ih", facts: .init(introducedDate: "2026-01-11", passedHouseOn: "2026-02-03")),
            item(Self.house, facts: Self.passedFacts)
        ])
        XCTAssertEqual(merged.map(\.guid), [Self.house])
        XCTAssertEqual(merged.first?.facts, Self.passedFacts)
    }

    func testAChangeToTheFactsAloneIsAChange() {
        XCTAssertFalse(BillsStore.manifestsAreEquivalent([item(Self.house, facts: Self.passedFacts)], [item(Self.house)]))
        XCTAssertFalse(BillsStore.manifestsAreEquivalent(
            [item(Self.house, facts: Self.passedFacts)],
            [item(Self.house, facts: .init(introducedDate: "2026-01-12", passedHouseOn: "2026-02-03"))]
        ))
        XCTAssertTrue(BillsStore.manifestsAreEquivalent(
            [item(Self.house, facts: Self.passedFacts)],
            [item(Self.house, facts: Self.passedFacts)]
        ))
    }
}
