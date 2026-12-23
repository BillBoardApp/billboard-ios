import XCTest
@testable import Billboard

/// "Your bills this week" in the Weekly Brief (UX-41 concept 4, approved 2026-11-23) and the brief's end line.
///
/// The server adds a top-level `yourBills` list (billboard-backend #36): the bills the reader voted on that moved in
/// the week. It keeps those bills in the sections too, so apps 1.1 and 1.2 still see a complete brief, and serves a
/// brief with `sections: []` and only `yourBills` to app 1.3 and later alone. App 1.3 shows Your bills first and each
/// bill once, matching a section's bill to a Your bills item by companion group, never by billGuid alone (a project
/// decision of 2026-11-25), and words each item's reason line from the reader's own vote. Your bills is not filtered by
/// the bill-type setting or the ceremonial rule (2026-11-26). A section of a kind the app does not know is left out;
/// anything else that does not map still fails the brief.
///
/// The end line's date is computed, never written in: the brief's release Sunday plus 7 days, on New York's calendar,
/// checked across a month, a year and both clock changes. No network, no credentials.
@MainActor
final class WeeklyBriefYourBillsTests: XCTestCase {
    // MARK: - Fixtures

    /// billboard-backend `contracts/fixtures/entities/weekly-digest.v1.valid.json` at a0a9384, inlined.
    private static let contractFixture = #"""
    {
      "id": "2026-03-22T14:00:00.000Z",
      "title": "Your Week in Congress | Mar 15-21, 2026",
      "summary": "One bill needs your attention, one more moved, one member you follow had a bill move, and 2 more are worth a look.",
      "weekStart": "2026-03-15T04:00:00.000Z",
      "weekEnd": "2026-03-21T04:00:00.000Z",
      "publishedAt": "2026-03-22T14:00:00.000Z",
      "isRead": false,
      "stats": [
        { "id": "attention", "label": "Need attention", "value": "1", "accent": "attention" },
        { "id": "representatives", "label": "Members active", "value": "1", "accent": "representative" },
        { "id": "quicklook", "label": "Worth a look", "value": "2", "accent": "discovery" }
      ],
      "sections": [
        {
          "kind": "needs_attention",
          "title": "Needs Your Attention",
          "subtitle": "Bills you watch, changes since your vote, and outcomes on your topics.",
          "items": [
            {
              "id": "bill|BILLS-119hr204ih",
              "kind": "bill",
              "title": "Clean Water Infrastructure Act",
              "eyebrow": "Updated Mar 20",
              "summary": "Mar 20: Reported by the Committee on Transportation and Infrastructure.",
              "detail": "Funds upgrades to local drinking water and wastewater systems.",
              "reason": "You voted on this before",
              "accent": "attention",
              "billState": "updated",
              "billGuid": "BILLS-119hr204ih"
            }
          ]
        },
        {
          "kind": "moved_this_week",
          "title": "What Moved This Week",
          "subtitle": "Other bills that moved this week.",
          "items": [
            {
              "id": "bill|BILLS-119s512es",
              "kind": "bill",
              "title": "Affordable Child Care Access Act",
              "eyebrow": "Passed Mar 19",
              "summary": "Mar 19: Vetoed by President.",
              "detail": "Expands child care grants and adds rural providers to those who qualify.",
              "reason": "Matches your topic: Child Care",
              "accent": "movement",
              "billState": "passed",
              "vetoed": true,
              "billGuid": "BILLS-119s512es"
            }
          ]
        },
        {
          "kind": "representatives",
          "title": "Members You Follow",
          "subtitle": "Members you follow who sponsor or cosponsor a bill that moved this week.",
          "items": [
            {
              "id": "member|D000001|BILLS-119s512es",
              "kind": "member",
              "title": "Rep. Jane Doe",
              "eyebrow": "1 bill this week",
              "summary": "Sponsored S. 512, which moved this week.",
              "detail": "S. 512: Affordable Child Care Access Act",
              "reason": "Member you follow",
              "accent": "representative",
              "billGuid": "BILLS-119s512es",
              "primaryMemberBioguideId": "D000001"
            }
          ]
        },
        {
          "kind": "worth_quick_look",
          "title": "Worth A Quick Look",
          "subtitle": "More new or updated bills on your topics.",
          "items": [
            {
              "id": "bill|BILLS-119hr991ih",
              "kind": "bill",
              "title": "Community Health Workforce Act",
              "eyebrow": "New Mar 20",
              "summary": "Mar 20: Introduced in House",
              "detail": "Expands training grants for community health workers at local clinics.",
              "reason": "Matches your life area: Health",
              "accent": "discovery",
              "billState": "new",
              "billGuid": "BILLS-119hr991ih"
            },
            {
              "id": "bill|BILLS-119s88is",
              "kind": "bill",
              "title": "Emergency Communications Modernization Act",
              "eyebrow": "Updated Mar 21",
              "summary": "Ties federal emergency communications grants to new resilience benchmarks.",
              "detail": "Local 911 centers could get money to keep working through outages.",
              "reason": "Matches your topic: Emergency Response",
              "accent": "discovery",
              "billState": "updated",
              "billGuid": "BILLS-119s88is"
            }
          ]
        }
      ],
      "yourBills": [
        {
          "id": "bill|BILLS-119hr1285ih",
          "kind": "bill",
          "title": "Rural Broadband Access Act",
          "eyebrow": "Passed Mar 18",
          "summary": "Mar 18: Passed the House.",
          "detail": "Funds broadband lines to rural homes and schools.",
          "reason": "You voted on this",
          "accent": "movement",
          "billState": "passed",
          "billGuid": "BILLS-119hr1285ih"
        }
      ]
    }
    """#

    /// The fixture as a JSON object, to change before encoding it again.
    private func fixtureObject() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.contractFixture.utf8)) as? [String: Any])
    }

    private func data(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    /// The brief as `GET /weekly-digests/latest` answers it, through the service's own decoding.
    private func fetch(_ body: Data) async throws -> WeeklyDigest? {
        let transport = RecordingTransport()
        transport.responses = [body]
        return try await APIClient.$current.withValue(transport.client) {
            try await WeeklyDigestService.fetchLatest()
        }
    }

    /// `fetch(_:)` for a body that holds a brief.
    private func fetchBrief(_ body: Data) async throws -> WeeklyDigest {
        let digest = try await fetch(body)
        return try XCTUnwrap(digest, "the service found no brief")
    }

    private func dto(_ body: Data) throws -> UserAPIContractsV1.WeeklyDigest {
        try JSONDecoder.convertingFromSnakeCase().decode(UserAPIContractsV1.WeeklyDigest.self, from: body)
    }

    private func item(_ guid: String, title: String, kind: WeeklyDigestItem.Kind = .bill, reason: String? = "You voted on this") -> WeeklyDigestItem {
        WeeklyDigestItem(
            id: "\(kind.rawValue)|\(guid)",
            kind: kind,
            title: title,
            eyebrow: "Updated Oct 14",
            summary: "Reported by the committee.",
            detail: nil,
            reason: reason,
            accent: .movement,
            billState: kind == .bill ? .updated : nil,
            billGuid: guid,
            primaryMemberBioguideID: kind == .member ? "D000001" : nil
        )
    }

    private func eastern(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        WeeklyDigestSchedule.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func brief(sections: [WeeklyDigestSection], yourBills: [WeeklyDigestItem]?, summary: String = "Here is your week in Congress.") -> WeeklyDigest {
        WeeklyDigest(
            id: "2026-10-18T14:00:00.000Z",
            title: "Your Week in Congress | Oct 11-17, 2026",
            summary: summary,
            weekStart: eastern(2026, 10, 11),
            weekEnd: eastern(2026, 10, 17),
            publishedAt: eastern(2026, 10, 18, hour: 10),
            source: .remote,
            isRead: false,
            stats: [],
            sections: sections,
            yourBills: yourBills
        )
    }

    /// H.R. 900 and S. 456, one identical pair; H.R. 900 is the primary.
    private let pair = BillCompanionGroup(primaryGuid: "BILLS-119hr900", memberGuids: ["BILLS-119hr900", "BILLS-119s456"], relationship: "identical")

    // MARK: - Decoding

    /// The contract's fixture decodes through the service with Your bills, its one item as the server wrote it, and
    /// every section in order.
    func testTheContractFixtureDecodesWithYourBills() async throws {
        let digest = try await fetchBrief(Data(Self.contractFixture.utf8))

        XCTAssertEqual(digest.sections.map(\.kind), [.needsAttention, .movedThisWeek, .representatives, .worthQuickLook])
        let yourBills = try XCTUnwrap(digest.yourBills)
        XCTAssertEqual(yourBills.count, 1)
        let first = try XCTUnwrap(yourBills.first)
        XCTAssertEqual(first.id, "bill|BILLS-119hr1285ih")
        XCTAssertEqual(first.kind, .bill)
        XCTAssertEqual(first.title, "Rural Broadband Access Act")
        XCTAssertEqual(first.reason, "You voted on this")
        XCTAssertEqual(first.billState, .passed)
        XCTAssertEqual(first.billGuid, "BILLS-119hr1285ih")

        // The page sets Your bills first, then the sections (none of them lists that bill).
        let page = WeeklyBriefPage(digest: digest)
        XCTAssertEqual(page.sections.map(\.id), [
            .yourBills, .section(.needsAttention), .section(.movedThisWeek), .section(.representatives), .section(.worthQuickLook)
        ])
        XCTAssertEqual(page.sections.first?.title, "Your bills this week")
        XCTAssertEqual(page.sections.first?.items.map(\.title), ["Rural Broadband Access Act"])
    }

    /// A brief without `yourBills` (a week the reader's bills did not move) decodes as before, with no Your bills
    /// section and never a "Nothing happened" line.
    func testABriefWithoutYourBillsDecodesAndShowsNoSection() async throws {
        var object = try fixtureObject()
        object["yourBills"] = nil
        let digest = try await fetchBrief(try data(object))

        XCTAssertNil(digest.yourBills)
        XCTAssertEqual(digest.sections.count, 4)
        let page = WeeklyBriefPage(digest: digest)
        XCTAssertEqual(page.sections.first?.id, .section(.needsAttention))
        XCTAssertFalse(page.sections.contains { $0.id == .yourBills })

        // An empty list is the same: no section.
        object["yourBills"] = []
        let empty = try await fetchBrief(try data(object))
        XCTAssertEqual(empty.yourBills, [])
        XCTAssertFalse(WeeklyBriefPage(digest: empty).sections.contains { $0.id == .yourBills })
    }

    /// A brief saved on the device before app 1.3 (no `yourBills` key) still loads, and one saved with Your bills keeps
    /// it, through the store's own encoding.
    func testASavedBriefDecodesWithAndWithoutYourBills() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder.usingDefaultKeys(dates: .iso8601)

        let withoutList = brief(sections: [], yourBills: nil)
        let savedWithout = try encoder.encode(withoutList)
        XCTAssertFalse(String(decoding: savedWithout, as: UTF8.self).contains("yourBills"), "app 1.2 saved no such key")
        XCTAssertNil(try decoder.decode(WeeklyDigest.self, from: savedWithout).yourBills)

        let withList = brief(sections: [], yourBills: [item("BILLS-119hr77ih", title: "Rural Broadband Access Act of 2026")])
        XCTAssertEqual(try decoder.decode(WeeklyDigest.self, from: try encoder.encode(withList)), withList)
    }

    /// A section of a kind this app does not know is left out, items and all, and the rest of the brief decodes;
    /// app 1.2 failed the whole brief on one.
    func testAnUnknownSectionKindIsLeftOutAndTheRestDecodes() async throws {
        var object = try fixtureObject()
        var sections = try XCTUnwrap(object["sections"] as? [[String: Any]])
        sections.insert([
            "kind": "results_open",
            "title": "Results Are Open",
            "items": [["id": "event|1", "kind": "event", "title": "A later kind of item", "summary": "", "accent": "neutral"]]
        ], at: 1)
        object["sections"] = sections

        let digest = try await fetchBrief(try data(object))
        XCTAssertEqual(digest.sections.map(\.kind), [.needsAttention, .movedThisWeek, .representatives, .worthQuickLook])
        XCTAssertEqual(digest.yourBills?.count, 1)
        XCTAssertEqual(try WeeklyDigest(dto: dto(try data(object))).sections.count, 4)
    }

    /// Only an unknown section kind is forgiven: an item that does not map in a section the app knows, or in Your
    /// bills, and a date that does not parse, still fail the brief, and the service reports an unreadable brief.
    func testAnythingElseThatDoesNotMapStillFailsTheBrief() async throws {
        var badSectionItem = try fixtureObject()
        var sections = try XCTUnwrap(badSectionItem["sections"] as? [[String: Any]])
        var first = sections[0]
        var items = try XCTUnwrap(first["items"] as? [[String: Any]])
        items[0]["kind"] = "event"
        first["items"] = items
        sections[0] = first
        badSectionItem["sections"] = sections

        var badYourBillsItem = try fixtureObject()
        var yourBills = try XCTUnwrap(badYourBillsItem["yourBills"] as? [[String: Any]])
        yourBills[0]["kind"] = "event"
        badYourBillsItem["yourBills"] = yourBills

        var badDate = try fixtureObject()
        badDate["weekEnd"] = "next Saturday"

        for (name, object) in [("section item", badSectionItem), ("Your bills item", badYourBillsItem), ("date", badDate)] {
            let body = try data(object)
            XCTAssertThrowsError(try WeeklyDigest(dto: dto(body)), name)
            do {
                _ = try await fetch(body)
                XCTFail("\(name): the brief should not decode")
            } catch {
                XCTAssertEqual(error as? APIServiceError, .invalidPayload("weekly-digests/latest"), name)
            }
        }
        XCTAssertThrowsError(try WeeklyDigest(dto: dto(try data(badYourBillsItem)))) { error in
            XCTAssertEqual(error as? WeeklyDigestContractError, .invalidItemKind("event"))
        }
    }

    /// The brief app 1.3 alone is served: `sections: []` and only Your bills. It decodes and sets out a whole page,
    /// Your bills alone, with the server's headline kept as it is.
    func testABriefWithOnlyYourBills() async throws {
        var object = try fixtureObject()
        object["sections"] = []
        object["summary"] = "Here is your week in Congress."
        var yourBills = try XCTUnwrap(object["yourBills"] as? [[String: Any]])
        yourBills.append([
            "id": "bill|BILLS-119s88is", "kind": "bill", "title": "Emergency Communications Modernization Act",
            "eyebrow": "Updated Mar 21", "summary": "Mar 21: Reported by the committee.", "reason": "You voted on this",
            "accent": "movement", "billState": "updated", "billGuid": "BILLS-119s88is"
        ])
        object["yourBills"] = yourBills

        let digest = try await fetchBrief(try data(object))
        XCTAssertEqual(digest.sections, [])
        XCTAssertEqual(digest.summary, "Here is your week in Congress.")
        let page = WeeklyBriefPage(digest: digest)
        XCTAssertEqual(page.sections.map(\.id), [.yourBills])
        XCTAssertEqual(page.sections.first?.items.count, 2)
        XCTAssertEqual(page.frontPageTitles, ["Rural Broadband Access Act", "Emergency Communications Modernization Act"])

        let frontPage = WeeklyBriefFrontPage(digest: digest)
        XCTAssertTrue(frontPage.accessibilityText.contains(
            "Here is your week in Congress. Includes Rural Broadband Access Act and Emergency Communications Modernization Act."
        ), frontPage.accessibilityText)
    }

    // MARK: - Each bill once, by companion group

    /// A pair in Your bills and in a section shows once, under Your bills, matched by companion group although the two
    /// lists name its two bills (S. 456 here, H.R. 900 there, one with its text version). A section left empty is not
    /// shown; a member item naming the bill stays. Matched by billGuid alone, the pair would show twice.
    func testAPairInYourBillsAndASectionShowsOnceUnderYourBills() async throws {
        let (store, _, _) = await makeCompanionStore(bills: [], groups: [pair])
        XCTAssertFalse(store.companionGroupIndex.isEmpty)

        let digest = brief(
            sections: [
                WeeklyDigestSection(kind: .needsAttention, title: "Needs Your Attention", subtitle: nil, items: [
                    item("BILLS-119hr900ih", title: "Wildfire Resilience Act (House)"),
                    item("BILLS-119hr77ih", title: "Rural Broadband Access Act of 2026")
                ]),
                WeeklyDigestSection(kind: .movedThisWeek, title: "What Moved This Week", subtitle: nil, items: [
                    item("BILLS-119hr900", title: "Wildfire Resilience Act (House)")
                ]),
                WeeklyDigestSection(kind: .representatives, title: "Members You Follow", subtitle: nil, items: [
                    item("BILLS-119hr900", title: "Rep. Jane Doe", kind: .member)
                ])
            ],
            yourBills: [item("BILLS-119s456is", title: "Wildfire Resilience Act")]
        )

        let page = WeeklyBriefPage(digest: digest, companions: store.companionGroupIndex)
        XCTAssertEqual(page.sections.map(\.id), [.yourBills, .section(.needsAttention), .section(.representatives)])
        XCTAssertEqual(page.sections[0].items.map(\.billGuid), ["BILLS-119s456is"])
        XCTAssertEqual(page.sections[1].items.map(\.billGuid), ["BILLS-119hr77ih"], "the pair's House bill is left out")
        XCTAssertEqual(page.sections[2].items.map(\.kind), [.member], "a member item stays")
        XCTAssertEqual(page.frontPageTitles, ["Wildfire Resilience Act", "Rural Broadband Access Act of 2026"], "named once")

        // By billGuid alone the pair's House bill would stay, and Moved this week with it.
        let byGuid = WeeklyBriefPage(digest: digest)
        XCTAssertEqual(byGuid.sections.map(\.id), [.yourBills, .section(.needsAttention), .section(.movedThisWeek), .section(.representatives)])
    }

    /// A bill in no group matches by its plain guid, so the text version on one side and none on the other still match;
    /// Your bills itself lists a bill (or a pair) once.
    func testABillInNoGroupMatchesByItsPlainGuid() async throws {
        let (store, _, _) = await makeCompanionStore(bills: [], groups: [pair])
        let digest = brief(
            sections: [
                WeeklyDigestSection(kind: .worthQuickLook, title: "Worth A Quick Look", subtitle: nil, items: [
                    item("BILLS-119hr204", title: "Clean Water Infrastructure Act")
                ])
            ],
            yourBills: [
                item("BILLS-119hr204ih", title: "Clean Water Infrastructure Act"),
                item("BILLS-119hr900", title: "Wildfire Resilience Act"),
                item("BILLS-119s456is", title: "Wildfire Resilience Act")
            ]
        )
        let page = WeeklyBriefPage(digest: digest, companions: store.companionGroupIndex)
        XCTAssertEqual(page.sections.map(\.id), [.yourBills])
        XCTAssertEqual(page.sections[0].items.map(\.billGuid), ["BILLS-119hr204ih", "BILLS-119hr900"])
    }

    /// Your bills shows every item the server lists, in its order (newest action first), with no bill-type or
    /// ceremonial filter (a project decision of 2026-11-26): a simple resolution and a ceremonial-sounding title stay.
    func testYourBillsIsNotFiltered() {
        let items = [
            item("BILLS-119hres12ih", title: "Designating October 2026 as National Library Month"),
            item("BILLS-119sconres4is", title: "Expressing support for National Rural Health Day"),
            item("BILLS-119hr77ih", title: "Rural Broadband Access Act of 2026")
        ]
        let page = WeeklyBriefPage(digest: brief(sections: [], yourBills: items))
        XCTAssertEqual(page.sections.first?.items.map(\.id), items.map(\.id))
    }

    // MARK: - The reason line

    /// The held-vote lookup reads a plain-guid index of the loaded bills: a plain guid asked for finds a vote held under
    /// the loaded text-version bill's own guid, and a text version asked for finds it too, before and after the loaded
    /// bills change.
    func testTheHeldVoteLookupFindsAVoteHeldUnderTheLoadedBillsOwnGuid() async throws {
        let textVersion = Bill(
            id: UUID.deterministic(from: "BILLS-119hr204ih"),
            title: "Clean Water Infrastructure Act",
            category: "Environment",
            soWhat: "",
            billStatus: .new,
            guid: "BILLS-119hr204ih",
            congress: "119",
            billType: "hr",
            billID: "204",
            userVoted: false
        )
        let (store, voteStore, _) = await makeCompanionStore(bills: [textVersion], groups: [pair])
        await voteStore.setVote(billId: "BILLS-119hr204ih", vote: .nay)

        XCTAssertEqual(store.heldVote(forBillGUID: "BILLS-119hr204"), VoteType.nay, "the plain guid finds the text version's row")
        XCTAssertEqual(store.heldVote(forBillGUID: "BILLS-119hr204ih"), VoteType.nay, "the text version's own guid")
        XCTAssertEqual(store.loadedBills(ofPlainGuid: "BILLS-119hr204").count, 1)
        XCTAssertTrue(store.loadedBills(ofPlainGuid: "BILLS-119hr999").isEmpty)
        XCTAssertNil(store.heldVote(forBillGUID: "BILLS-119hr999"))
    }

    /// The reason line is the reader's own vote, looked up by companion group: a vote on H.R. 900 words the item that
    /// names S. 456. Yea, Nay and Abstain have their own words; a bill this device knows no vote on keeps the
    /// server's "You voted on this".
    func testTheReasonFollowsTheLocalVoteByCompanionGroup() async throws {
        let cached = Bill(
            id: UUID.deterministic(from: "BILLS-119hr991ih"),
            title: "Community Health Workforce Act",
            category: "Health",
            soWhat: "",
            billStatus: .new,
            guid: "BILLS-119hr991ih",
            congress: "119",
            billType: "hr",
            billID: "991",
            userVoted: true,
            userVote: .nay
        )
        let (store, voteStore, _) = await makeCompanionStore(bills: [cached], groups: [pair])
        await voteStore.setVote(billId: "BILLS-119hr900", vote: .yea)
        await voteStore.setVote(billId: "BILLS-119hr77", vote: .abstain)

        XCTAssertEqual(store.heldVote(forBillGUID: "BILLS-119s456is"), .yea, "the pair's other bill, by group")
        XCTAssertEqual(store.heldVote(forBillGUID: "BILLS-119hr77ih"), .abstain, "a text version finds the plain guid's row")
        XCTAssertEqual(store.heldVote(forBillGUID: "BILLS-119hr991"), .nay, "a loaded bill's own vote")
        XCTAssertNil(store.heldVote(forBillGUID: "BILLS-119hr204ih"))

        let digest = brief(sections: [], yourBills: [
            item("BILLS-119s456is", title: "Wildfire Resilience Act"),
            item("BILLS-119hr77ih", title: "Rural Broadband Access Act of 2026"),
            item("BILLS-119hr991", title: "Community Health Workforce Act"),
            item("BILLS-119hr204ih", title: "Clean Water Infrastructure Act")
        ])
        let page = WeeklyBriefPage(digest: digest, companions: store.companionGroupIndex, heldVote: store.heldVote(forBillGUID:))
        XCTAssertEqual(page.sections.first?.items.map(\.reason), ["You voted Yea", "You abstained", "You voted Nay", "You voted on this"])

        // A change of vote on the pair changes the line.
        await voteStore.setVote(billId: "BILLS-119hr900", vote: .nay)
        let changed = WeeklyBriefPage(digest: digest, companions: store.companionGroupIndex, heldVote: store.heldVote(forBillGUID:))
        XCTAssertEqual(changed.sections.first?.items.first?.reason, "You voted Nay")

        // Only Your bills is worded from any vote: a section's reason stays the server's unless the vote was cast since
        // the brief came out (`WeeklyBriefVotesSinceTests`), and here nothing says when it was.
        let sectioned = brief(
            sections: [WeeklyDigestSection(kind: .needsAttention, title: "Needs Your Attention", subtitle: nil, items: [
                item("BILLS-119hr77ih", title: "Rural Broadband Access Act of 2026", reason: "You voted on this before")
            ])],
            yourBills: nil
        )
        let sectionPage = WeeklyBriefPage(digest: sectioned, companions: store.companionGroupIndex, heldVote: store.heldVote(forBillGUID:))
        XCTAssertEqual(sectionPage.sections.first?.items.first?.reason, "You voted on this before")
    }

    /// Without a vote store or a vote, every Your bills item keeps the server's line.
    func testTheReasonFallsBackToTheServersLine() {
        let page = WeeklyBriefPage(digest: brief(sections: [], yourBills: [item("BILLS-119hr77ih", title: "Rural Broadband Access Act of 2026")]))
        XCTAssertEqual(page.sections.first?.items.first?.reason, "You voted on this")
        XCTAssertEqual(WeeklyBriefPage.reason(for: item("BILLS-119hr77ih", title: "A bill", reason: nil), heldVote: { _ in nil }), nil)
        XCTAssertEqual(WeeklyBriefPage.reason(for: item("BILLS-119hr77ih", title: "A bill"), heldVote: { _ in .abstain }), "You abstained")
    }

    // MARK: - The end line

    /// The approved example: the brief for November 15 to 21 comes out Sunday, November 22, and the next one a week on.
    func testTheEndLineNamesTheNextSunday() {
        XCTAssertEqual(
            WeeklyDigestDateFormatter.endLine(weekEnd: eastern(2026, 11, 21)),
            "That's this week's Weekly Brief. The next one comes out Sunday, November 29."
        )
        XCTAssertEqual(WeeklyDigestDateFormatter.nextReleaseDay(afterWeekEnding: eastern(2026, 11, 21)), eastern(2026, 11, 29))
    }

    /// The date across a month boundary, a year boundary and both clock changes, from New York days. Adding 7 × 24
    /// hours to the release day would land on Saturday, November 7 after the clocks go back on November 1.
    func testTheEndLineDateAcrossBoundaries() {
        let cases: [(weekEnd: Date, next: String, name: String)] = [
            (eastern(2026, 11, 28), "Sunday, December 6", "month"),
            (eastern(2026, 12, 26), "Sunday, January 3", "year"),
            (eastern(2026, 10, 24), "Sunday, November 1", "to the day the clocks go back"),
            (eastern(2026, 10, 31), "Sunday, November 8", "from the day the clocks go back"),
            (eastern(2026, 2, 28), "Sunday, March 8", "to the day the clocks go forward"),
            (eastern(2026, 3, 7), "Sunday, March 15", "from the day the clocks go forward"),
            (eastern(2027, 3, 13), "Sunday, March 21", "from the day the clocks go forward, 2027"),
            (eastern(2027, 10, 30), "Sunday, November 7", "to the day the clocks go back, 2027")
        ]
        for (weekEnd, next, name) in cases {
            XCTAssertEqual(
                WeeklyDigestDateFormatter.endLine(weekEnd: weekEnd),
                "That's this week's Weekly Brief. The next one comes out \(next).",
                name
            )
        }
        XCTAssertEqual(WeeklyDigestDateFormatter.nextReleaseDay(afterWeekEnding: eastern(2026, 10, 31)), eastern(2026, 11, 8))
        XCTAssertEqual(WeeklyDigestDateFormatter.nextReleaseDay(afterWeekEnding: eastern(2026, 3, 7)), eastern(2026, 3, 15))
    }

    /// The server's `weekEnd` (Saturday 00:00 in New York, written in UTC) and a time late on Saturday in New York, which
    /// is already Sunday in UTC, both name the Sunday a week after the release, whatever the phone's own time zone.
    func testTheEndLineReadsTheWeekInNewYorkTime() throws {
        let original = NSTimeZone.default
        addTeardownBlock { NSTimeZone.default = original }
        for zone in ["America/Los_Angeles", "Pacific/Guam", "UTC"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
            for (written, next) in [
                ("2026-03-21T04:00:00.000Z", "Sunday, March 29"),
                ("2026-10-31T04:00:00.000Z", "Sunday, November 8"),
                ("2026-11-07T05:00:00.000Z", "Sunday, November 15"),
                ("2026-11-22T04:30:00.000Z", "Sunday, November 29")
            ] {
                let weekEnd = try XCTUnwrap(FlexibleISO8601.parse(written))
                XCTAssertEqual(
                    WeeklyDigestDateFormatter.endLine(weekEnd: weekEnd),
                    "That's this week's Weekly Brief. The next one comes out \(next).",
                    "\(written) in \(zone)"
                )
            }
        }
    }
}
