import XCTest
@testable import Billboard

/// A companion pair's status lead when the store has not loaded its bills (Search lists every bill of the manifest):
/// each member is read from its manifest row. Before, such a member counted as New, so the card of H.R. 2481, a law,
/// had no stamp until someone opened it, and from the end of the 119th Congress it would have read ENDED WITH THE
/// 119TH CONGRESS with a note that it did not become law.
@MainActor
final class CompanionManifestLeadTests: XCTestCase {
    private static let house = "BILLS-119hr2481"
    private static let senate = "BILLS-119s841"
    private static let group = BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")

    private static func at(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private static let beforeNoon = at("2027-01-03T16:59:59Z")
    /// The 119th Congress ends.
    private static let noon = at("2027-01-03T17:00:00Z")
    private static let februaryFirst = at("2027-02-01T05:00:00Z")
    private static let everyTime = [CongressCalendar.now(), beforeNoon, noon, februaryFirst]

    /// A manifest row dated long before every history window, so the store loads no bill for it.
    private func row(
        _ guid: String,
        _ status: BillStatus?,
        vetoed: Bool? = nil,
        introduced: String? = nil,
        passedHouse: Bool = false,
        passedSenate: Bool = false,
        updatedAt: String = "2025-06-01T12:00:00.000Z"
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
            title: "Rural Broadband Access Act",
            billStatus: status?.rawValue,
            vetoed: vetoed,
            facts: BillsManifestItem.Facts(
                introducedDate: introduced,
                passedHouseOn: passedHouse ? "2025-03-04" : nil,
                passedSenateOn: passedSenate ? "2025-05-06" : nil
            )
        )
    }

    /// A store whose manifest is `rows`, holding only the bills in `loaded`.
    private func makeStore(
        _ rows: [BillsManifestItem],
        loaded: [Bill] = [],
        service: FakeBillsService? = nil,
        scope: String = "companion-manifest-lead-tests-\(UUID().uuidString)"
    ) async -> BillsStore {
        let service = service ?? FakeBillsService()
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        service.cachedManifest = rows
        service.cachedGroups = [Self.group]
        let store = BillsStore(bills: loaded, cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        await store.restoreCachedStateIfNeeded()
        XCTAssertEqual(store.manifestItems.count, rows.count, "precondition: the manifest is in memory")
        XCTAssertEqual(store.bills.map(\.guid), loaded.map(\.guid), "precondition: the store loaded no row's bill")
        return store
    }

    /// The pair's card in Search and its page's front matter at `now`, led by the store's status lead.
    private func pair(in store: BillsStore, at now: Date) throws -> (slip: BillSlipContent, page: BillFrontMatter.Content) {
        let query = try XCTUnwrap(BillsSearch.Query("H.R. 2481"))
        let found = BillsSearch.results(in: store.searchableBills(), query: query, companions: store.companionGroupIndex)
        let card = try XCTUnwrap(found.first)
        let display = BillCompanionDisplay(group: Self.group, statusLead: store.companionStatusLead(for: Self.group, now: now))
        return (
            BillSlipContent(bill: card, profile: .placeholder(), companion: display, now: now),
            BillFrontMatter.Content(bill: card, companion: display, now: now)
        )
    }

    // MARK: - A law

    func testALawNobodyOpenedReadsBecameLaw() async throws {
        let store = await makeStore([
            row(Self.house, .finalized, passedHouse: true, passedSenate: true),
            row(Self.senate, .new)
        ])
        for now in Self.everyTime {
            let lead = store.companionStatusLead(for: Self.group, now: now)
            XCTAssertEqual(lead.guid, Self.house, "\(now)")
            XCTAssertEqual(lead.label, "Became law", "\(now)")
            XCTAssertNil(lead.endedCongress, "\(now)")
            XCTAssertNil(lead.endedNote, "\(now)")

            let shown = try pair(in: store, at: now)
            XCTAssertEqual(shown.slip.stamp, .becameLaw, "\(now)")
            XCTAssertTrue(shown.slip.accessibilityLabel(now: now).contains("Became law."), shown.slip.accessibilityLabel(now: now))
            XCTAssertEqual(shown.page.stamp, .becameLaw, "\(now)")
            XCTAssertTrue(shown.page.endedLines.isEmpty, "no 'did not become law' at \(now)")
        }

        // The lookup Search passes its cards.
        let card = try XCTUnwrap(store.searchableBills().first { $0.guid == Self.house })
        XCTAssertEqual(BillCompanionDisplay.lookup(for: [card], in: store)[card.id]?.statusLead?.status, .finalized)
    }

    /// The law is S. 841 and the card's bill, H.R. 2481, is New; the New row is the later one.
    func testALawThatIsNotThePrimaryIsNamed() async throws {
        let store = await makeStore([
            row(Self.house, .new, updatedAt: "2025-06-20T12:00:00.000Z"),
            row(Self.senate, .finalized, passedHouse: true, passedSenate: true)
        ])
        for now in Self.everyTime {
            let shown = try pair(in: store, at: now)
            XCTAssertEqual(shown.slip.stamp, .companionLead(number: "S. 841", status: .finalized), "\(now)")
            XCTAssertTrue(
                shown.slip.accessibilityLabel(now: now).contains("Senate bill 841 became law"),
                shown.slip.accessibilityLabel(now: now)
            )
            XCTAssertNil(shown.page.endedCongress, "\(now)")
            XCTAssertTrue(shown.page.endedLines.isEmpty, "no 'did not become law' at \(now)")
        }
    }

    // MARK: - What else the lead reads of a row

    func testAMemberThatPassedOneChamberReadsItsPassage() async throws {
        let store = await makeStore([row(Self.house, .new), row(Self.senate, .passed, passedSenate: true)])
        let lead = store.companionStatusLead(for: Self.group)
        XCTAssertEqual(lead.guid, Self.senate)
        XCTAssertEqual(lead.passedChamber, .senate)
        XCTAssertEqual(
            try pair(in: store, at: CongressCalendar.now()).slip.stamp,
            .companionLead(number: "S. 841", status: .passed, passedChamber: .senate)
        )

        // The tie at Passed goes to the later row, which reads plain PASSED: its identical bill passed both chambers.
        let further = await makeStore([
            row(Self.house, .passed, passedHouse: true, passedSenate: true),
            row(Self.senate, .passed, passedSenate: true, updatedAt: "2025-06-20T12:00:00.000Z")
        ])
        let tied = further.companionStatusLead(for: Self.group)
        XCTAssertEqual(tied.guid, Self.senate, "the later row wins the tie")
        XCTAssertNil(tied.passedChamber)
    }

    func testAVetoedMemberReadsVetoed() async throws {
        let store = await makeStore([
            row(Self.house, .failed, vetoed: true, passedHouse: true, passedSenate: true),
            row(Self.senate, .passed, passedSenate: true)
        ])
        for now in Self.everyTime {
            let lead = store.companionStatusLead(for: Self.group, now: now)
            XCTAssertEqual(lead.guid, Self.house, "\(now)")
            XCTAssertTrue(lead.vetoed, "\(now)")
            XCTAssertEqual(try pair(in: store, at: now).slip.stamp, .vetoed, "\(now)")
        }
    }

    func testANewMemberTakesItsRowsIntroductionDay() async throws {
        let now = CongressCalendar.now()
        let store = await makeStore([
            row(Self.house, .new, introduced: EasternDay.key(daysBefore: 1, now)),
            row(Self.senate, .new)
        ])
        XCTAssertEqual(try pair(in: store, at: now).slip.stamp, .new)
        XCTAssertEqual(try pair(in: store, at: Self.noon).slip.stamp, .ended(congress: 119), "neither bill has an outcome")
    }

    /// The ended stamp and note are held for a status the app cannot read, as for a single bill's row.
    func testRowsWithNoStatusGetNoEndedStamp() async {
        let store = await makeStore([row(Self.house, nil), row(Self.senate, nil)])
        let lead = store.companionStatusLead(for: Self.group, now: Self.noon)
        XCTAssertNil(lead.endedCongress)
        XCTAssertNil(lead.endedNote)
    }

    /// The manifest can list a bill under a text-version guid only.
    func testATextVersionRowCountsForItsMember() async {
        let store = await makeStore([row(Self.house, .new), row("\(Self.senate)es", .finalized)])
        let lead = store.companionStatusLead(for: Self.group)
        XCTAssertEqual(lead.guid, Self.senate)
        XCTAssertEqual(lead.label, "Became law · S. 841")
    }

    // MARK: - Which copy counts

    /// The loaded H.R. 2481 stands over its row, and S. 841, not loaded, is read from its own.
    func testALoadedBillStandsOverItsRow() async {
        for guid in [Self.house, "\(Self.house)ih"] {
            let store = await makeStore(
                [row(Self.house, .finalized), row(Self.senate, .passed, passedSenate: true)],
                loaded: [companionTestBill(guid, status: .updated)]
            )
            let lead = store.companionStatusLead(for: Self.group)
            XCTAssertEqual(lead.label, "Passed · S. 841", "\(guid) is Updated as loaded, not Became law as its row says")
        }
    }

    func testAPairWithNoRowAndNoBillIsReadFromItsGuid() async {
        let store = await makeStore([row("BILLS-119hr1", .finalized)])
        for now in Self.everyTime {
            XCTAssertEqual(
                store.companionStatusLead(for: Self.group, now: now),
                store.companionGroupIndex.statusLead(for: Self.group, memberBills: [], now: now),
                "\(now)"
            )
        }
        XCTAssertEqual(store.companionStatusLead(for: Self.group, now: Self.noon).endedCongress, 119)
    }

    func testTheLeadFollowsANewManifest() async {
        let service = FakeBillsService()
        let scope = "companion-manifest-lead-tests-\(UUID().uuidString)"
        let store = await makeStore([row(Self.house, .new), row(Self.senate, .new)], service: service, scope: scope)
        XCTAssertEqual(store.companionStatusLead(for: Self.group).status, .new)

        // The next full manifest: S. 841 became law, and a new bill moved every row down.
        service.manifestResults = [.success([
            row("BILLS-119hr1", .failed), row(Self.house, .new), row(Self.senate, .finalized)
        ])]
        await store.load(forceRefresh: true, loadFullManifest: true)

        XCTAssertTrue(store.bills.isEmpty, "precondition: the store loaded no row's bill")
        XCTAssertEqual(store.companionStatusLead(for: Self.group).label, "Became law · S. 841")
        await settleBillsCache(scope: scope)
    }
}
