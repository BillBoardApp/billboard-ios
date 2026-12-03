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
    }

    override func tearDown() {
        cache.clear()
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

    private func manifestData(_ rows: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["generatedAt": "2026-11-22T12:00:00.000Z", "count": rows.count, "bills": rows])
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

    /// One `getBillsManifest` call answered with `payload`, inline, as a full fetch.
    @MainActor
    private func getFullManifest(_ payload: Data) async throws -> [BillsManifestItem] {
        let transport = RecordingTransport()
        transport.responses = [payload]
        return try await APIClient.$current.withValue(transport.client) {
            try await BillsManifestCache.$current.withValue(cache) {
                try await BillsService.getBillsManifest(updatedAfter: nil)
            }
        }
    }

    @MainActor
    func testTheFullFetchAfterTheUpdateBringsTheFactsAndTheCopyKeepsThem() async throws {
        let fetched = try await getFullManifest(try manifestData([
            row(Self.house, Self.passedFields), row(Self.resolution, ["isCommemorative": true]), row("BILLS-119hr504")
        ]))

        let expected: [String: BillsManifestItem.Facts] = [
            Self.house: Self.passedFacts, Self.resolution: .init(isCommemorative: true), "BILLS-119hr504": .empty
        ]
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: fetched.map { ($0.guid, $0.facts) }), expected)
        XCTAssertEqual(cache.coverage(), .full)
        let cached = try XCTUnwrap(cache.items())
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: cached.map { ($0.guid, $0.facts) }), expected)
    }

    @MainActor
    func testEveryManifestRequestAsksForTheFactsAndAWindowedRowKeepsThemInTheFullCopy() async throws {
        let date = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-2 * 24 * 60 * 60))
        XCTAssertEqual(cache.store([item(Self.house, updatedAt: date, facts: Self.passedFacts)], fetched: .full), .full)

        let transport = RecordingTransport()
        transport.responses = [try manifestData([row(Self.house, updatedAt: date, Self.passedFields)])]
        let updatedAfter = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        _ = try await APIClient.$current.withValue(transport.client) {
            try await BillsManifestCache.$current.withValue(cache) {
                try await BillsService.getBillsManifest(updatedAfter: updatedAfter)
            }
        }

        // The server adds the facts only to a request that asks, so without this the row would arrive bare.
        XCTAssertEqual(transport.requests.map { $0.queryParameters?["facts"] }, ["1"])
        XCTAssertEqual(cache.coverage(), .full)
        XCTAssertEqual(cache.items()?.map(\.facts), [Self.passedFacts])

        let full = RecordingTransport()
        _ = try await APIClient.$current.withValue(full.client) {
            try await BillsManifestCache.$current.withValue(cache) { try await BillsService.getBillsManifest(updatedAfter: nil) }
        }
        XCTAssertEqual(full.requests.map { $0.queryParameters?["facts"] }, ["1"])
    }

    @MainActor
    func testAFactOfTheWrongTypeNeverFailsANetworkManifest() async throws {
        let fetched = try await getFullManifest(try manifestData([
            row(Self.house, Self.passedFields),
            row(Self.resolution, ["isCommemorative": "yes", "introducedDate": 20_260_227, "latestAction": "Referred"]),
            row("BILLS-119hr504", ["isCommemorative": 1, "passedHouseOn": ["2026-02-03"], "latestAction": ["text": "Referred"]]),
            row("BILLS-119hr505", ["passedSenateOn": "2026-02-19", "latestAction": ["actionDate": "2026-02-19", "text": 5]])
        ]))

        XCTAssertEqual(fetched.map(\.guid), [Self.house, Self.resolution, "BILLS-119hr504", "BILLS-119hr505"], "every row decodes")
        XCTAssertEqual(fetched.map(\.facts), [
            Self.passedFacts, .empty, .empty,
            .init(passedSenateOn: "2026-02-19", latestAction: .init(actionDate: "2026-02-19"))
        ])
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
