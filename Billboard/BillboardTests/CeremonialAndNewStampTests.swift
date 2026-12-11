import SwiftUI
import XCTest
@testable import Billboard

/// UX-29 (approved 2026-11-23): ceremonial resolutions (the manifest's `isCommemorative`) carry the Ceremonial tag and
/// come last on the Bills list; NEW shows only on a bill introduced (the manifest's `introducedDate`) inside the
/// history-window setting, on every slip and the bill page, and on a member page's Their bills and the Weekly Brief;
/// the Bills badge counts only stamped cards (NEW inside the window, UPDATED, a group lead that passed a chamber), never
/// a ceremonial resolution's; and a slip with no stamp leaves the status word out of its sentence. The facts reach each bill from its manifest row (`Bill.manifestFacts`), and the bills cache keeps them.
@MainActor
final class CeremonialAndNewStampTests: XCTestCase {
    private static let house = "BILLS-119hr1234"
    private static let senate = "BILLS-119s456"
    private static let primary = "BILLS-119hr900"

    /// The clock the slips and the badge read (`CongressCalendar.now()`, pinned for the tests to 2026-11-20, noon in
    /// New York).
    private let now = CongressCalendar.now()

    private static let jordan = BillSlipContent.Sponsor(name: "Jordan Ellis", party: .republican, chamber: .house, stateCode: "TX", district: "7")
    private static let jordanSentence = "Sponsor: Representative Jordan Ellis, Republican, Texas's 7th district"

    /// A profile that follows Energy (the topic feed).
    private let reader = UserProfile.placeholder().updating(id: "user-1", subscribedSubCategories: ["Energy"])
    /// A profile that follows nothing (the starter feed).
    private let starter = UserProfile.placeholder().updating(id: "user-1")

    /// The day `days` Eastern days before `now`.
    private func day(_ days: Int) -> String {
        EasternDay.key(daysBefore: days, now)
    }

    /// Facts introducing the bill `introduced` days before `now` (nil: not known).
    private func facts(introduced days: Int?, ceremonial: Bool = false) -> BillsManifestItem.Facts {
        BillsManifestItem.Facts(isCommemorative: ceremonial ? true : nil, introducedDate: days.map { day($0) })
    }

    private func bill(
        _ guid: String,
        title: String = "Clean Energy Reporting Act",
        status: BillStatus = .new,
        facts: BillsManifestItem.Facts? = BillsManifestItem.Facts(),
        storedAt: String? = nil,
        hoursAgo: Double = 1,
        isPriority: Bool = false,
        priorityRank: Int? = nil,
        userVote: UserVote? = nil
    ) -> Bill {
        let locator = BillsService.deriveLocator(from: guid)
        return Bill(
            id: UUID.deterministic(from: guid),
            title: title,
            category: "Environmental and Energy Policy",
            subCategory: "Energy",
            soWhat: "",
            storedAt: storedAt ?? ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hoursAgo * 60 * 60)),
            billStatus: status,
            guid: guid,
            congress: locator?.congress,
            billType: locator?.billType,
            billID: locator?.billID,
            userVoted: userVote?.countsAsVote == true,
            userVote: userVote,
            isPriority: isPriority,
            priorityRank: priorityRank,
            manifestFacts: facts
        )
    }

    private func row(
        _ guid: String,
        status: String = "New",
        updatedAt: String = "2026-11-19T18:00:00.000Z",
        facts: BillsManifestItem.Facts = .empty
    ) -> BillsManifestItem {
        let locator = BillsService.deriveLocator(from: guid)
        return BillsManifestItem(
            guid: guid,
            congress: locator?.congress,
            billType: locator?.billType,
            billID: locator?.billID,
            updatedAt: updatedAt,
            subCategories: ["Energy"],
            lifeAreas: [],
            sponsors: [],
            cosponsors: [],
            title: "A bill",
            billStatus: status,
            facts: facts
        )
    }

    private func iso(daysAgo: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(-daysAgo * 24 * 60 * 60))
    }

    private func sentence(_ content: BillSlipContent) throws -> String {
        content.accessibilityLabel(
            now: now,
            locale: Locale(identifier: "en_US"),
            timeZone: try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        )
    }

    // MARK: - (a) The facts reach the bill, and the cache keeps them

    func testAPlaceholderTakesItsRowsFacts() {
        let rowFacts = facts(introduced: 2, ceremonial: true)
        let placeholder = BillsStore.placeholderBill(from: row(Self.house, facts: rowFacts))
        XCTAssertEqual(placeholder.manifestFacts, rowFacts)
        XCTAssertTrue(placeholder.isCeremonial)
        XCTAssertEqual(BillsStore.placeholderBill(from: row(Self.house)).manifestFacts, .empty, "a row without facts: none, but a row was seen")
        XCTAssertFalse(bill(Self.house, facts: nil).isCeremonial, "no row seen: not ceremonial")
    }

    /// A manifest row holds the bill's current facts, none included; no other copy holds them, so the held ones stay.
    func testTheMergeTakesTheRowsFactsAndKeepsTheHeldOnesFromOtherCopies() {
        let heldFacts = facts(introduced: 40, ceremonial: true)
        let held = bill(Self.house, facts: heldFacts)
        let newer = facts(introduced: 3)

        let cleared = BillsStore.mergedBillPreservingExistingContext(
            incoming: BillsStore.placeholderBill(from: row(Self.house)), existing: held, source: .manifestRow
        )
        XCTAssertEqual(cleared.manifestFacts, .empty, "a row without facts clears them: no longer ceremonial")
        XCTAssertFalse(cleared.isCeremonial)
        let replaced = BillsStore.mergedBillPreservingExistingContext(
            incoming: BillsStore.placeholderBill(from: row(Self.house, facts: newer)), existing: held, source: .manifestRow
        )
        XCTAssertEqual(replaced.manifestFacts, newer)

        var processed = bill(Self.house, facts: nil)
        processed.isProcessedDetailHydrated = true
        XCTAssertEqual(
            BillsStore.mergedBillPreservingExistingContext(incoming: processed, existing: held, source: .loadedBill).manifestFacts,
            heldFacts,
            "a /processed-bill response carries none: the held ones stay"
        )
        XCTAssertEqual(
            BillsStore.mergedBillPreservingExistingContext(incoming: bill(Self.house, facts: newer), existing: held, source: .cachedBill).manifestFacts,
            heldFacts,
            "a cached copy is older than the loaded one"
        )
        XCTAssertEqual(
            BillsStore.mergedBillPreservingExistingContext(incoming: bill(Self.house, facts: newer), existing: bill(Self.house, facts: nil), source: .cachedBill).manifestFacts,
            newer,
            "none held: the copy's"
        )
    }

    func testRenamingATopicKeepsTheFacts() {
        let kept = facts(introduced: 5, ceremonial: true)
        let legacy = Bill(
            title: "Clean Energy Reporting Act", category: "Social Policy", subCategory: SubscriptionsConfig.legacyTopicSocialJustice,
            soWhat: "", billStatus: .new, guid: Self.house, userVoted: false, manifestFacts: kept
        )
        let renamed = legacy.canonicalizingTopics()
        XCTAssertNotEqual(renamed.subCategory, legacy.subCategory, "precondition: the copy is rebuilt")
        XCTAssertEqual(renamed.manifestFacts, kept)
    }

    func testTheBillsCacheKeepsTheFacts() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder.usingDefaultKeys(dates: .iso8601)
        let all = BillsManifestItem.Facts(
            isCommemorative: true,
            introducedDate: "2026-11-18",
            passedHouseOn: "2026-11-19",
            latestAction: .init(actionDate: "2026-11-19", text: "Passed House")
        )
        let decoded = try decoder.decode([Bill].self, from: encoder.encode([bill(Self.house, facts: all), bill(Self.senate, facts: nil)]))
        XCTAssertEqual(decoded.first?.manifestFacts, all)
        XCTAssertNil(decoded.last?.manifestFacts, "no row seen, and a bill cached before the facts: none")
    }

    /// A cached value of the wrong kind never fails the bill, or the cache: it reads as no facts.
    func testMalformedCachedFactsReadAsNone() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder.usingDefaultKeys(dates: .iso8601)
        let cached = bill(Self.house, facts: facts(introduced: 1, ceremonial: true))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(cached)) as? [String: Any])
        let malformed: [Any] = [
            "not facts",
            12,
            ["isCommemorative": "yes", "introducedDate": 20261118, "latestAction": ["text": "No day"]] as [String: Any]
        ]
        for value in malformed {
            object["manifestFacts"] = value
            let data = try JSONSerialization.data(withJSONObject: [object])
            let decoded = try decoder.decode([Bill].self, from: data)
            XCTAssertEqual(decoded.first?.title, cached.title, "\(value): the bill decodes")
            XCTAssertEqual(decoded.first?.manifestFacts ?? .empty, .empty, "\(value)")
            XCTAssertEqual(decoded.first?.isCeremonial, false)
        }
    }

    /// Only the window's rows are merged into the bills; the copy by guid gives a voted bill outside the window its
    /// row's facts, and clears them when the row has none.
    func testTheRowsFactsReachAVotedBillOutsideTheWindow() throws {
        let voted = bill(Self.house, facts: nil, hoursAgo: 24 * 300, userVote: .yea)
        let rowFacts = facts(introduced: 300, ceremonial: true)
        let update = BillsStore.manifestUpdate(
            for: [row(Self.house, updatedAt: iso(daysAgo: 300), facts: rowFacts), row("BILLS-119hr9", updatedAt: iso(daysAgo: 1))],
            replacing: [],
            existingBills: [voted],
            historyWindow: .oneWeek
        )
        let changes = try XCTUnwrap(update.changes)
        XCTAssertEqual(changes.visibleEntries.map(\.item.guid), ["BILLS-119hr9"], "precondition: the voted bill's row is outside the window")
        let merged = try XCTUnwrap(changes.mergedBills.first { $0.guid == Self.house })
        XCTAssertEqual(merged.manifestFacts, rowFacts)
        XCTAssertEqual(merged.userVote, .yea)

        let cleared = BillsStore.applyingManifestRowFacts([row(Self.house, updatedAt: iso(daysAgo: 300))], to: [merged])
        XCTAssertEqual(cleared.first?.manifestFacts, .empty, "the row is the authority")
        let unlisted = BillsStore.applyingManifestRowFacts([row("BILLS-119hr9")], to: [merged])
        XCTAssertEqual(unlisted.first?.manifestFacts, rowFacts, "a bill the manifest does not list keeps its own")
    }

    func testTheCacheRestoreTakesTheRowsFacts() {
        let voted = bill(Self.house, facts: nil, hoursAgo: 24 * 300, userVote: .yea)
        let rowFacts = facts(introduced: 300, ceremonial: true)
        let snapshot = BillsStore.cacheRestoreSnapshot(
            cachedManifest: [row(Self.house, updatedAt: iso(daysAgo: 300), facts: rowFacts)],
            cachedBills: [voted],
            historyWindow: .oneWeek
        )
        XCTAssertEqual(snapshot.restoredBills?.first { $0.guid == Self.house }?.manifestFacts, rowFacts)
    }

    /// A bill the store does not hold, opened from a link, takes the facts of its row in the loaded manifest: a
    /// /processed-bill response carries none.
    func testAnInsertedProcessedBillTakesItsRowsFacts() async throws {
        let scope = "ceremonial-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let rowFacts = facts(introduced: 200, ceremonial: true)
        let service = FakeBillsService()
        service.cachedManifest = []
        service.manifestResults = [.success([
            row(Self.house, updatedAt: iso(daysAgo: 200), facts: rowFacts),
            row("BILLS-119hr9", updatedAt: iso(daysAgo: 1))
        ])]
        let store = BillsStore(bills: [], cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        await store.load(loadFullManifest: true, historyWindow: .oneWeek)
        XCTAssertNil(store.bill(forGUID: Self.house), "precondition: the row is outside the window, so no bill is held")

        var processed = bill(Self.house, facts: nil, hoursAgo: 24 * 200)
        processed.isProcessedDetailHydrated = true
        store.upsertProcessedBill(processed)

        XCTAssertEqual(store.bill(forGUID: Self.house)?.manifestFacts, rowFacts)
        await settleBillsCache(scope: scope)
    }

    // MARK: - (b) Introduced inside the window

    func testIntroducedInsideTheWindowCountsWholeEasternDays() throws {
        let noon = try XCTUnwrap(FlexibleISO8601.parse("2026-11-20T17:00:00Z"))
        let cases: [(String?, BillboardHistoryWindow, Bool, String)] = [
            ("2026-11-20", .oneWeek, true, "today"),
            ("2026-11-13", .oneWeek, true, "exactly 7 Eastern days back"),
            ("2026-11-12", .oneWeek, false, "8 days back"),
            ("2026-11-21", .oneWeek, true, "a day after the device's"),
            (" 2026-11-14 ", .oneWeek, true, "trimmed"),
            (nil, .oneWeek, false, "absent"),
            ("", .oneWeek, false, "empty"),
            ("Nov 13, 2026", .oneWeek, false, "malformed"),
            ("2026-13-01", .oneWeek, false, "no 13th month"),
            ("2026-11-1", .oneWeek, false, "not two digits"),
            ("2026-11-06", .twoWeeks, true, "14 days back with a 2-week setting"),
            ("2026-11-05", .twoWeeks, false, "15 days back with a 2-week setting")
        ]
        for (introduced, window, inside, name) in cases {
            XCTAssertEqual(BillsManifestItem.Facts.isIntroduced(introduced, within: window, now: noon), inside, name)
            var dated = bill(Self.house, facts: BillsManifestItem.Facts(introducedDate: introduced))
            XCTAssertEqual(dated.isIntroduced(within: window, now: noon), inside, name)
            dated.manifestFacts = nil
            XCTAssertFalse(dated.isIntroduced(within: window, now: noon), "\(name): no facts")
        }

        // 22:00 in New York on 2026-11-20 is already 2026-11-21 in UTC: the window counts New York days.
        let lateEvening = try XCTUnwrap(FlexibleISO8601.parse("2026-11-21T03:00:00Z"))
        XCTAssertTrue(BillsManifestItem.Facts.isIntroduced("2026-11-13", within: .oneWeek, now: lateEvening))
        XCTAssertFalse(BillsManifestItem.Facts.isIntroduced("2026-11-12", within: .oneWeek, now: lateEvening))
    }

    // MARK: - (c) A slip with no stamp

    func testANewBillIntroducedBeforeTheWindowHasNoStampAndNoStatusWord() throws {
        let old = bill(Self.house, facts: facts(introduced: 120), storedAt: "2026-10-14T15:00:00Z")
        let content = BillSlipContent(bill: old, profile: reader, sponsor: Self.jordan, now: now)
        XCTAssertNil(content.stamp)
        XCTAssertFalse(content.showsNewStamp)
        XCTAssertEqual(
            try sentence(content),
            "Clean Energy Reporting Act. House bill 1234. Topic: Energy. \(Self.jordanSentence). Last updated October 14."
        )

        let recent = bill(Self.house, facts: facts(introduced: 2), storedAt: "2026-10-14T15:00:00Z")
        let stamped = BillSlipContent(bill: recent, profile: reader, sponsor: Self.jordan, now: now)
        XCTAssertEqual(stamped.stamp, .new)
        XCTAssertEqual(
            try sentence(stamped),
            "Clean Energy Reporting Act. House bill 1234. New. Topic: Energy. \(Self.jordanSentence). Last updated October 14."
        )

        let updated = BillSlipContent(bill: bill(Self.house, status: .updated, facts: facts(introduced: 120)), profile: reader, now: now)
        XCTAssertEqual(updated.stamp, .updated, "only NEW depends on the introduction day")
        XCTAssertNil(BillSlipContent(bill: bill(Self.house, facts: nil), profile: reader, now: now).stamp, "an unknown day is not new")
    }

    /// VETOED and ENDED stand over the rule; a companion lead that would read New is left out too.
    func testTheDocketStampOnlyDropsNew() {
        XCTAssertNil(StatusStamp.Kind.docket(status: .new, showsNew: false))
        XCTAssertEqual(StatusStamp.Kind.docket(status: .new), .new)
        XCTAssertEqual(StatusStamp.Kind.docket(status: .new, endedCongress: 119, showsNew: false), .ended(congress: 119))
        XCTAssertEqual(StatusStamp.Kind.docket(status: .new, vetoed: true, showsNew: false), .vetoed)
        XCTAssertNil(StatusStamp.Kind.docket(status: .new, companionLead: "S. 456", showsNew: false))
        XCTAssertEqual(
            StatusStamp.Kind.docket(status: .updated, companionLead: "S. 456", showsNew: false),
            .companionLead(number: "S. 456", status: .updated)
        )
        XCTAssertEqual(DocketLine(number: "H.R. 1234", status: .new, showsNewStamp: false).accessibilityText, "House bill 1234.")
        XCTAssertEqual(DocketLine(number: "H.R. 1234", status: .updated, showsNewStamp: false).accessibilityText, "House bill 1234. Updated.")
    }

    /// On one line, a docket line whose New bill has no stamp stands as tall as a stamped one, so the title under it
    /// starts at the same height on every slip of the list. A line with no status is unchanged.
    func testADocketLineWithoutItsNewStampKeepsTheStampsHeight() {
        func height(_ line: DocketLine) -> CGFloat {
            UIHostingController(rootView: line).sizeThatFits(in: CGSize(width: 358, height: 1000)).height
        }
        let stamped = height(DocketLine(number: "H.R. 1234", status: .new))
        XCTAssertEqual(height(DocketLine(number: "H.R. 1234", status: .new, showsNewStamp: false)), stamped, accuracy: 0.5)
        XCTAssertEqual(height(DocketLine(number: "H.R. 1234", status: .updated)), stamped, accuracy: 0.5)
        XCTAssertLessThan(height(DocketLine(number: "H.R. 1234", status: nil)), stamped - 2)
    }

    // MARK: - (d) A group follows its status lead

    func testAGroupLedByANewMemberTakesTheLeadsIntroductionDay() {
        let group = BillCompanionGroup(primaryGuid: Self.primary, memberGuids: [Self.primary, Self.senate], relationship: "identical")
        let card = bill(Self.primary, facts: facts(introduced: 90))
        let newLead = CompanionStatusLead(guid: Self.senate, status: .new, introducedDate: day(1), isPrimary: false, billNumber: "S. 456")
        let led = BillSlipContent(bill: card, profile: reader, companion: BillCompanionDisplay(group: group, statusLead: newLead), now: now)
        XCTAssertEqual(led.stamp, .companionLead(number: "S. 456", status: .new), "the lead was introduced yesterday")

        let oldLead = CompanionStatusLead(guid: Self.senate, status: .new, introducedDate: day(90), isPrimary: false, billNumber: "S. 456")
        let recentCard = bill(Self.primary, facts: facts(introduced: 1))
        let notNew = BillSlipContent(bill: recentCard, profile: reader, companion: BillCompanionDisplay(group: group, statusLead: oldLead), now: now)
        XCTAssertNil(notNew.stamp, "the stamp is the lead's, so its day decides, not the card bill's")

        // The store's lead carries its member's day.
        let index = CompanionGroupIndex(groups: [group])
        let senateBill = bill(Self.senate, facts: facts(introduced: 1), hoursAgo: 1)
        let primaryBill = bill(Self.primary, facts: facts(introduced: 90), hoursAgo: 5)
        let lead = index.statusLead(for: group, memberBills: [primaryBill, senateBill], now: now)
        XCTAssertEqual(lead.guid, Self.senate, "precondition: the newer member leads")
        XCTAssertEqual(lead.introducedDate, day(1))
    }

    // MARK: - (e) The bill page

    func testTheBillPageStampsNewOnlyInsideTheWindow() throws {
        let old = bill(Self.house, facts: facts(introduced: 30))
        let recent = bill(Self.house, facts: facts(introduced: 3))
        func docket(_ content: BillFrontMatter.Content) -> String? {
            let host = AccessibilityTreeText.Host(BillFrontMatter(content))
            defer { host.close() }
            return host.label(ofIdentifier: BillFrontMatter.numberIdentifier)
        }
        XCTAssertEqual(docket(BillFrontMatter.Content(bill: old, newWindow: .oneWeek, now: now)), "House bill 1234.")
        XCTAssertEqual(docket(BillFrontMatter.Content(bill: recent, newWindow: .oneWeek, now: now)), "House bill 1234. New.")
        XCTAssertEqual(
            docket(BillFrontMatter.Content(bill: old, newWindow: BillboardHistoryWindow(rawValue: 35), now: now)),
            "House bill 1234. New.",
            "a wider setting reaches it"
        )

        // No number: the stamp alone, and none when it would be NEW outside the window.
        let bare = BillFrontMatter.Content(numbers: [], status: .new, title: "A bill with no number", showsNewStamp: false)
        XCTAssertNil(bare.stamp)
        XCTAssertFalse(AccessibilityTreeText.text(of: BillFrontMatter(bare)).contains("New"))
        var stampedBare = bare
        stampedBare.showsNewStamp = true
        XCTAssertTrue(AccessibilityTreeText.text(of: BillFrontMatter(stampedBare)).contains("New"))

        // In Congress: each member's docket line follows the same rule.
        func member(_ memberBill: Bill) -> String {
            AccessibilityTreeText.text(of: BillCompanionMemberRow(
                memberGuid: Self.house, bill: memberBill, isHydrated: false, isUnavailable: false, newWindow: .oneWeek, now: now
            ))
        }
        let oldMember = member(old)
        XCTAssertTrue(oldMember.contains("House bill 1234"), oldMember)
        XCTAssertFalse(oldMember.contains("New"), oldMember)
        XCTAssertTrue(member(recent).contains("House bill 1234. New"), member(recent))
    }

    // MARK: - (f) Every slip reads the setting

    func testACardStampsNewAgainstTheSettingItIsGiven() {
        XCTAssertEqual(EnvironmentValues().billNewStampWindow, .oneWeek, "the setting's default")
        let store = UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService())
        let threeWeeksOld = bill(Self.house, facts: facts(introduced: 21))
        func card(_ window: BillboardHistoryWindow) -> String {
            AccessibilityTreeText.text(of: BillCard(bill: threeWeeksOld)
                .environment(\.billNewStampWindow, window)
                .environmentObject(store)
                .frame(width: 390))
        }
        XCTAssertFalse(card(.oneWeek).contains("House bill 1234. New."), card(.oneWeek))
        XCTAssertTrue(card(.oneWeek).contains("House bill 1234."), card(.oneWeek))
        XCTAssertTrue(card(.fourWeeks).contains("House bill 1234. New."), card(.fourWeeks))
    }

    // MARK: - (g) The Ceremonial tag

    func testACeremonialResolutionsSlipCarriesTheTag() throws {
        XCTAssertEqual(IndexTag.Kind.ceremonial.title, "Ceremonial")
        XCTAssertEqual(IndexTag.Kind.ceremonial.accessibilityLabel, "Ceremonial resolution")

        let followed = UUID.deterministic(from: "member-1")
        var resolution = bill("BILLS-119hres345", title: "Designating National Library Week", facts: facts(introduced: 30, ceremonial: true))
        resolution.sponsorMemberID = followed
        let profile = reader.updating(subscribedMemberIDs: [followed])
        let content = BillSlipContent(bill: resolution, profile: profile, now: now)
        XCTAssertEqual(content.tags, [.memberYouFollow, .topic("Energy"), .ceremonial], "after the reasons it is on the list")
        XCTAssertNil(content.stamp, "introduced a month ago")
        let spoken = try sentence(content)
        XCTAssertTrue(spoken.hasPrefix("Designating National Library Week. House resolution 345. Member you follow. Topic: Energy. Ceremonial resolution. Last updated "), spoken)
        XCTAssertFalse(BillSlipContent(bill: bill(Self.house), profile: profile, now: now).tags.contains(.ceremonial))
    }

    // MARK: - (h) Ceremonial resolutions last

    private func derive(
        _ bills: [Bill],
        profile: UserProfile,
        dismissed: Set<UUID> = [],
        companions: CompanionGroupIndex = .empty,
        historyWindow: BillboardHistoryWindow = .oneWeek
    ) -> BillBoardDerivedCollections {
        BillBoardDerivedCollections.derive(from: input(
            bills, profile: profile, dismissed: dismissed, companions: companions, historyWindow: historyWindow
        ))
    }

    private func input(
        _ bills: [Bill],
        profile: UserProfile,
        dismissed: Set<UUID> = [],
        companions: CompanionGroupIndex = .empty,
        historyWindow: BillboardHistoryWindow = .oneWeek
    ) -> BillBoardDerivedCollections.Input {
        BillBoardDerivedCollections.Input(
            bills: bills,
            dismissedBillIDs: dismissed,
            userProfile: profile,
            historyWindow: historyWindow,
            voteStatesByBillID: [:],
            companions: companions,
            starterFeedEnabled: true
        )
    }

    /// In the news, newest first, then the newest; a ceremonial resolution after every other card, in the news or not.
    private var mixedBills: [Bill] {
        [
            bill("BILLS-119hres1", title: "Honoring a team", facts: facts(introduced: 0, ceremonial: true), hoursAgo: 1, isPriority: true),
            bill("BILLS-119hr2", facts: facts(introduced: 0), hoursAgo: 3),
            bill("BILLS-119hr3", facts: facts(introduced: 0), hoursAgo: 5, isPriority: true),
            bill("BILLS-119hres4", title: "Designating a week", facts: facts(introduced: 0, ceremonial: true), hoursAgo: 2)
        ]
    }

    func testCeremonialResolutionsComeLastOnTheTopicFeed() {
        let guids = derive(mixedBills, profile: reader).liveBoardItems.compactMap(\.bill.guid)
        XCTAssertEqual(guids, ["BILLS-119hr3", "BILLS-119hr2", "BILLS-119hres1", "BILLS-119hres4"], "each part in Home order")
    }

    func testCeremonialResolutionsComeLastOnTheStarterFeedAndAfterItsCap() {
        XCTAssertEqual(
            derive(mixedBills, profile: starter).liveBoardItems.compactMap(\.bill.guid),
            ["BILLS-119hr3", "BILLS-119hr2", "BILLS-119hres1", "BILLS-119hres4"]
        )
        // 15 other cards fill the list: the resolution in the news is left out.
        let plain = (1...15).map { bill("BILLS-119hr\(100 + $0)", facts: facts(introduced: 0), hoursAgo: Double($0) + 1) }
        let resolution = bill("BILLS-119hres1", facts: facts(introduced: 0, ceremonial: true), hoursAgo: 0.5, isPriority: true)
        let derived = derive(plain + [resolution], profile: starter)
        XCTAssertEqual(derived.liveBoardItems.count, BillsListCap.cardsPerWeek)
        XCTAssertFalse(derived.liveBoardItems.contains { $0.bill.isCeremonial })
        XCTAssertEqual(derived.listBadge(), 15)
    }

    func testAGroupCardStaysAheadOfACeremonialResolution() {
        let group = BillCompanionGroup(primaryGuid: Self.primary, memberGuids: [Self.primary, Self.senate], relationship: "identical")
        let bills = [
            bill("BILLS-119hres1", facts: facts(introduced: 0, ceremonial: true), hoursAgo: 1, isPriority: true),
            bill(Self.primary, facts: facts(introduced: 0), hoursAgo: 4),
            bill(Self.senate, facts: facts(introduced: 0), hoursAgo: 6)
        ]
        let items = derive(bills, profile: reader, companions: CompanionGroupIndex(groups: [group])).liveBoardItems
        XCTAssertEqual(items.compactMap(\.bill.guid), [Self.primary, "BILLS-119hres1"])
        XCTAssertEqual(items.first?.companionGroup, group)

        // The Skipped list follows the same order.
        let skipped = BillBoardDerivedCollections.skippedItems(from: input(
            bills, profile: reader, dismissed: Set(bills.map(\.id)), companions: CompanionGroupIndex(groups: [group])
        ))
        XCTAssertEqual(skipped.compactMap(\.bill.guid), [Self.primary, "BILLS-119hres1"])
    }

    // MARK: - (i) The badge counts stamped cards

    private func homeBadge(
        _ bills: [Bill],
        profile: UserProfile,
        companions: CompanionGroupIndex = .empty,
        historyWindow: BillboardHistoryWindow = .oneWeek,
        newStampWindow: BillboardHistoryWindow = .oneWeek
    ) -> Int {
        TabBadgeCalculator.counts(for: TabBadgeCalculator.Snapshot(
            activeManifestBills: bills,
            dismissedBillIDs: [],
            userProfile: profile,
            unseenRecentActionCount: 0,
            unreadDigestCount: 0,
            historyWindow: historyWindow,
            voteStatesByBillID: [:],
            companions: companions,
            newStampWindow: newStampWindow
        )).home
    }

    /// NEW inside the setting and UPDATED count; NEW introduced earlier and a ceremonial resolution's card do not.
    func testTheBadgeCountsOnlyTheStampedCards() {
        let bills = [
            bill("BILLS-119hr1", facts: facts(introduced: 2), hoursAgo: 1),
            bill("BILLS-119hr2", facts: facts(introduced: 21), hoursAgo: 2),
            bill("BILLS-119hr3", status: .updated, facts: facts(introduced: 200), hoursAgo: 3),
            bill("BILLS-119hres4", facts: facts(introduced: 1, ceremonial: true), hoursAgo: 4),
            bill("BILLS-119hres5", status: .updated, facts: facts(introduced: 1, ceremonial: true), hoursAgo: 5),
            bill("BILLS-119hr6", facts: nil, hoursAgo: 6)
        ]
        for profile in [reader, starter] {
            let derived = derive(bills, profile: profile)
            XCTAssertEqual(derived.liveBoardItems.count, 6, "every card is on the list")
            XCTAssertEqual(derived.listBadge(), 2, "H.R. 1 NEW and H.R. 3 UPDATED")
            XCTAssertEqual(homeBadge(bills, profile: profile), derived.listBadge(), "the tab badge counts the same cards")

            // The setting reaches H.R. 2; the window the list was widened to for the session never does.
            XCTAssertEqual(derived.listBadge(newStampWindow: .fourWeeks), 3)
            XCTAssertEqual(homeBadge(bills, profile: profile, newStampWindow: .fourWeeks), 3)
            XCTAssertEqual(derive(bills, profile: profile, historyWindow: .fourWeeks).listBadge(), 2)
            XCTAssertEqual(homeBadge(bills, profile: profile, historyWindow: .fourWeeks), 2)
        }
    }

    /// A group's card counts by its lead's stamp: NEW only when the lead was introduced inside the setting.
    func testAGroupCardCountsByItsLeadsStamp() {
        let group = BillCompanionGroup(primaryGuid: Self.primary, memberGuids: [Self.primary, Self.senate], relationship: "identical")
        let companions = CompanionGroupIndex(groups: [group])
        let insideLead = [bill(Self.primary, facts: facts(introduced: 60), hoursAgo: 5), bill(Self.senate, facts: facts(introduced: 1), hoursAgo: 1)]
        let derived = derive(insideLead, profile: reader, companions: companions)
        XCTAssertEqual(derived.liveBoardItems.first?.statusLead?.guid, Self.senate, "precondition: the Senate bill leads")
        XCTAssertEqual(derived.listBadge(), 1)
        XCTAssertEqual(homeBadge(insideLead, profile: reader, companions: companions), 1)

        let earlierLead = [bill(Self.primary, facts: facts(introduced: 1), hoursAgo: 5), bill(Self.senate, facts: facts(introduced: 60), hoursAgo: 1)]
        XCTAssertEqual(derive(earlierLead, profile: reader, companions: companions).listBadge(), 0)
        XCTAssertEqual(homeBadge(earlierLead, profile: reader, companions: companions), 0)

        // A lead that passed its chamber counts ("passed a chamber"); an outcome does not.
        XCTAssertTrue(StatusStamp.Kind.companionLead(number: "S. 456", status: .passed).countsOnBillsBadge)
        XCTAssertTrue(StatusStamp.Kind.companionLead(number: "S. 456", status: .updated).countsOnBillsBadge)
        XCTAssertFalse(StatusStamp.Kind.companionLead(number: "S. 456", status: .passed, vetoed: true).countsOnBillsBadge)
        XCTAssertFalse(StatusStamp.Kind.companionLead(number: "S. 456", status: .finalized).countsOnBillsBadge)
        XCTAssertFalse(StatusStamp.Kind.companionLead(number: "S. 456", status: .failed).countsOnBillsBadge)
        XCTAssertFalse(StatusStamp.Kind.ended(congress: 119).countsOnBillsBadge)
        let passedLead = [bill(Self.primary, facts: facts(introduced: 60), hoursAgo: 5), bill(Self.senate, status: .passed, facts: facts(introduced: 60), hoursAgo: 1)]
        XCTAssertEqual(derive(passedLead, profile: reader, companions: companions).listBadge(), 1, "S. 456 PASSED on the open House bill's card")
        XCTAssertEqual(homeBadge(passedLead, profile: reader, companions: companions), 1)
    }

    /// A group whose primary passed its chamber shows plain PASSED on its open member's card, and counts as when the
    /// other member leads: whichever bill is the primary, the same card counts.
    func testAGroupLedByItsPassedPrimaryCounts() throws {
        let group = BillCompanionGroup(primaryGuid: Self.primary, memberGuids: [Self.primary, Self.senate], relationship: "identical")
        let companions = CompanionGroupIndex(groups: [group])
        let bills = [
            bill(Self.primary, status: .passed, facts: facts(introduced: 60), hoursAgo: 1),
            bill(Self.senate, facts: facts(introduced: 60), hoursAgo: 5)
        ]
        let derived = derive(bills, profile: reader, companions: companions)
        let card = try XCTUnwrap(derived.liveBoardItems.first)
        XCTAssertEqual(derived.liveBoardItems.count, 1)
        XCTAssertEqual(card.bill.guid, Self.senate, "precondition: the open Senate bill is the card")
        XCTAssertEqual(card.statusLead?.guid, Self.primary, "precondition: the primary leads")
        XCTAssertEqual(
            StatusStamp.Kind.docket(DocketStampInputs(bill: card.bill, lead: card.statusLead, newWindow: .oneWeek, now: now)),
            .passed,
            "the slip stamps plain PASSED"
        )
        XCTAssertEqual(derived.listBadge(), 1)
        XCTAssertEqual(homeBadge(bills, profile: reader, companions: companions), 1)

        XCTAssertTrue(StatusStamp.Kind.passed.countsOnBillsBadge)
        XCTAssertFalse(StatusStamp.Kind.becameLaw.countsOnBillsBadge)
        XCTAssertFalse(StatusStamp.Kind.vetoed.countsOnBillsBadge)
        XCTAssertFalse(StatusStamp.Kind.failed.countsOnBillsBadge)
    }

    // MARK: - (j) The read state without the read alerts

    /// A file saved by 1.2 lists the alerts read; it still loads, keeps the skips, and drops the alerts.
    func testAReadStateSavedBy12StillLoads() throws {
        let skipped = UUID()
        let blob = #"{"readCongressUpdateIDs":["\#(UUID().uuidString)"],"dismissedBillIDs":["\#(skipped.uuidString)"]}"#
        let snapshot = try JSONDecoder().decode(ReadStateSnapshot.self, from: Data(blob.utf8))
        XCTAssertEqual(snapshot.dismissedBillIDs, [skipped])
    }

    /// The saved file still carries an empty "readCongressUpdateIDs", which 1.2 requires: a 1.2 build installed over
    /// this one reads the skips.
    func testTheSavedReadStateStillReadsIn12() throws {
        struct ReadStateIn12: Decodable {
            let readCongressUpdateIDs: Set<UUID>
            let dismissedBillIDs: Set<UUID>
        }
        let skipped = UUID()
        let data = try JSONEncoder().encode(ReadStateSnapshot(dismissedBillIDs: [skipped]))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((object["readCongressUpdateIDs"] as? [Any])?.count, 0)
        let in12 = try JSONDecoder().decode(ReadStateIn12.self, from: data)
        XCTAssertEqual(in12.dismissedBillIDs, [skipped])
        XCTAssertEqual(in12.readCongressUpdateIDs, [])
        XCTAssertEqual(try JSONDecoder().decode(ReadStateSnapshot.self, from: data), ReadStateSnapshot(dismissedBillIDs: [skipped]))

        // Through the store the app uses.
        let suite = "ceremonial-read-state-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let store = UserDefaultsReadStateStore(defaults: defaults)
        store.save(ReadStateSnapshot(dismissedBillIDs: [skipped]), scope: .user("reader"))
        XCTAssertEqual(store.load(scope: .user("reader")).dismissedBillIDs, [skipped])
    }

    // MARK: - (k) Their bills and the Weekly Brief

    /// The store answers a bill's introduction day by guid from its manifest row, for a bill outside the window and for
    /// a text-version guid too; else from a loaded copy of the bill; nil when neither says.
    func testTheStoreAnswersABillsIntroductionDayByGuid() async throws {
        let scope = "ceremonial-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let service = FakeBillsService()
        service.cachedManifest = []
        service.manifestResults = [.success([
            row(Self.house, updatedAt: iso(daysAgo: 200), facts: facts(introduced: 200)),
            row("BILLS-119hr9", updatedAt: iso(daysAgo: 1))
        ])]
        let store = BillsStore(bills: [], cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        await store.load(loadFullManifest: true, historyWindow: .oneWeek)
        XCTAssertNil(store.bill(forGUID: Self.house), "precondition: the row is outside the window, so no bill is held")

        XCTAssertEqual(store.introducedDate(forGUID: Self.house), day(200))
        XCTAssertEqual(store.introducedDate(forGUID: " BILLS-119hr1234ih "), day(200), "a text version stands for its bill")
        XCTAssertNil(store.introducedDate(forGUID: "BILLS-119hr9"), "its row does not say")
        XCTAssertNil(store.introducedDate(forGUID: "BILLS-119hr77"), "no row")
        XCTAssertNil(store.introducedDate(forGUID: ""))
        await settleBillsCache(scope: scope)

        let held = BillsStore(bills: [bill(Self.senate, facts: facts(introduced: 2))], service: FakeBillsService(), preferencesService: FakePreferencesService())
        XCTAssertEqual(held.introducedDate(forGUID: Self.senate), day(2), "a loaded copy says it")
    }

    /// Their bills on a member's page and the Weekly Brief's bills stamp NEW as the slips do: only on a New bill
    /// introduced inside the history-window setting, never on one whose day is not known. The line then reads without
    /// the status word; other stamps are unchanged.
    func testTheirBillsAndTheBriefStampNewOnlyInsideTheWindow() {
        func recordBill(_ status: BillStatus) -> MemberRecordBill {
            MemberRecordBill(guid: Self.house, congress: 119, typeCode: "hr", number: "H.R. 1234", title: "Clean Energy Reporting Act", status: status, vetoed: false)
        }
        XCTAssertEqual(
            CongressMemberRecordBillRow(bill: recordBill(.new), now: now, showsNewStamp: true).accessibilityLabel,
            "House bill 1234, Clean Energy Reporting Act. New."
        )
        XCTAssertEqual(CongressMemberRecordBillRow(bill: recordBill(.new), now: now).accessibilityLabel, "House bill 1234, Clean Energy Reporting Act.")
        XCTAssertEqual(
            CongressMemberRecordBillRow(bill: recordBill(.updated), now: now).accessibilityLabel,
            "House bill 1234, Clean Energy Reporting Act. Updated.",
            "only NEW waits on the day"
        )

        let item = WeeklyDigestItem(
            id: "bill|1234",
            kind: .bill,
            title: "Clean Energy Reporting Act",
            eyebrow: "New Nov 19",
            summary: "Introduced in the House.",
            detail: nil,
            reason: nil,
            accent: .attention,
            billState: .new,
            billGuid: "BILLS-119hr1234ih",
            primaryMemberBioguideID: nil
        )
        XCTAssertTrue(WeeklyBriefItemView(item: item, now: now, showsNewStamp: true).accessibilityText.contains("House bill 1234. New. "))
        let unstamped = WeeklyBriefItemView(item: item, now: now).accessibilityText
        XCTAssertTrue(unstamped.contains("House bill 1234. Last updated November 19."), unstamped)

        // The brief's page asks the day by the item's guid and measures it against the setting.
        let digest = WeeklyDigest(
            id: "2026-11-15",
            title: "Your week in Congress",
            summary: "One bill.",
            weekStart: now.addingTimeInterval(-6 * 24 * 60 * 60),
            weekEnd: now,
            publishedAt: now,
            source: .remote,
            isRead: false,
            stats: [],
            sections: [WeeklyDigestSection(kind: .needsAttention, title: "Needs Your Attention", subtitle: nil, items: [item])]
        )
        func page(introduced days: Int?, window: BillboardHistoryWindow = .oneWeek) -> String {
            let introducedDay = days.map { self.day($0) }
            return AccessibilityTreeText.text(
                of: NavigationStack {
                    WeeklyBriefDocument(digest: digest, introducedDate: { $0 == "BILLS-119hr1234ih" ? introducedDay : nil })
                        .environment(\.billNewStampWindow, window)
                },
                size: CGSize(width: 390, height: 3000)
            )
        }
        XCTAssertTrue(page(introduced: 1).contains("House bill 1234. New. "), page(introduced: 1))
        XCTAssertTrue(page(introduced: 30).contains("House bill 1234. Last updated"), page(introduced: 30))
        XCTAssertTrue(page(introduced: 30, window: BillboardHistoryWindow(rawValue: 35)).contains("House bill 1234. New. "))
        XCTAssertTrue(page(introduced: nil).contains("House bill 1234. Last updated"), page(introduced: nil))
    }
}

extension BillBoardDerivedCollections {
    /// The Bills badge for the list's cards (`BillsListBadge`), as the tab badge counts it with the history-window
    /// setting `newStampWindow` at `now`: the tests compare it with `TabBadgeCalculator`'s count.
    func listBadge(newStampWindow: BillboardHistoryWindow = .oneWeek, now: Date = CongressCalendar.now()) -> Int {
        BillsListBadge.count(liveBoardItems, newWindow: newStampWindow, now: now)
    }
}
