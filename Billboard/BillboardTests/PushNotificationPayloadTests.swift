import SwiftUI
import XCTest
@testable import Billboard

/// `PushNotificationPayload` parses APNs `userInfo` from the notifier (new schema) and
/// older payloads (legacy `event` / `guid` / `alert_id` keys).
final class PushNotificationPayloadTests: XCTestCase {
    // MARK: - Domain

    @MainActor
    func testDomainParsingIsTrimmedAndCaseInsensitive() {
        let expectations: [(raw: String?, domain: PushNotificationPayload.Domain)] = [
            ("bill", .bill),
            (" BILL ", .bill),
            ("bill_alert", .billAlert),
            ("billAlert", .billAlert),
            ("alerts", .billAlert),
            ("Bill-Alert", .billAlert),
            ("weekly_digest", .weeklyDigest),
            ("weekly-digest", .weeklyDigest),
            ("member", .unknown),
            ("", .unknown),
            (nil, .unknown)
        ]

        for (raw, domain) in expectations {
            let userInfo: [AnyHashable: Any] = raw.map { ["domain": $0] } ?? [:]
            XCTAssertEqual(PushNotificationPayload(userInfo: userInfo).domain, domain, String(describing: raw))
        }
    }

    // MARK: - Bill payloads (shape sent by userNotifier)

    @MainActor
    func testSingleBillPayload() {
        let payload = PushNotificationPayload(userInfo: [
            "aps": ["alert": ["title": "A bill you follow changed", "body": "Open BillBoard"]],
            "domain": "bill",
            "billId": "BILLS-119hr1234ih",
            "billIds": ["BILLS-119hr1234ih"],
            "notificationType": "Updated"
        ])

        XCTAssertEqual(payload.domain, .bill)
        XCTAssertEqual(payload.notificationType, .updated)
        XCTAssertEqual(payload.normalizedBillGuid, "BILLS-119hr1234ih")
        XCTAssertEqual(payload.allBillIds, ["BILLS-119hr1234ih"])
        XCTAssertTrue(payload.isBillsManifestRelevant)
        XCTAssertFalse(payload.isBillAlertRelevant)
        XCTAssertFalse(payload.isWeeklyDigestRelevant)
        XCTAssertEqual(payload.apsTitle, "A bill you follow changed")
        XCTAssertEqual(payload.apsBody, "Open BillBoard")
        XCTAssertNil(payload.apsSubtitle)
    }

    @MainActor
    func testMultiBillPayloadTrimsAndDropsBlankIds() {
        let payload = PushNotificationPayload(userInfo: [
            "domain": "bill",
            "billIds": [" BILLS-119hr1234ih ", "", "BILLS-119s567is"],
            "notificationType": "new"
        ])

        XCTAssertEqual(payload.allBillIds, ["BILLS-119hr1234ih", "BILLS-119s567is"])
        XCTAssertEqual(payload.normalizedBillGuid, "BILLS-119hr1234ih")
        XCTAssertTrue(payload.isBillsManifestRelevant)
        XCTAssertFalse(payload.isWeeklyDigestRelevant)
    }

    @MainActor
    func testBillAlertViaNotificationType() {
        let payload = PushNotificationPayload(userInfo: [
            "domain": "bill",
            "billIds": ["BILLS-119hr2312rh"],
            "notificationType": "alert",
            "alertId": "da0cdd34-4324-4331-b0e0-fa6ee08bf118",
            "alert": [
                "text": "On Passage (Passed)",
                "actionDate": "2025-01-03",
                "actionCode": "pass",
                "actionType": "vote"
            ]
        ])

        XCTAssertTrue(payload.isBillAlertRelevant)
        XCTAssertEqual(payload.normalizedAlertId, "da0cdd34-4324-4331-b0e0-fa6ee08bf118")
        XCTAssertEqual(payload.alertText, "On Passage (Passed)")
        XCTAssertEqual(payload.alertActionDate, "2025-01-03")
        XCTAssertEqual(payload.alertActionCode, "pass")
        XCTAssertEqual(payload.alertActionType, "vote")
    }

    @MainActor
    func testBillAlertViaDomain() {
        let payload = PushNotificationPayload(userInfo: ["domain": "bill_alert"])

        XCTAssertTrue(payload.isBillAlertRelevant)
        XCTAssertFalse(payload.isBillsManifestRelevant)
    }

    // MARK: - Alert id precedence

    @MainActor
    func testNestedAlertIdWinsOverTopLevel() {
        let payload = PushNotificationPayload(userInfo: [
            "alert": ["id": "nested"],
            "alertId": "top"
        ])

        XCTAssertEqual(payload.normalizedAlertId, "nested")
    }

    @MainActor
    func testBlankNestedAlertIdFallsBackToTopLevelKeys() {
        let camel = PushNotificationPayload(userInfo: ["alert": ["id": "  "], "alertId": "top"])
        XCTAssertEqual(camel.normalizedAlertId, "top")

        let legacy = PushNotificationPayload(userInfo: ["alert_id": " legacy "])
        XCTAssertEqual(legacy.normalizedAlertId, "legacy")
    }

    @MainActor
    func testBlankAlertIdIsNil() {
        let payload = PushNotificationPayload(userInfo: ["alertId": "   "])
        XCTAssertNil(payload.normalizedAlertId)
    }

    // MARK: - Legacy events

    @MainActor
    func testLegacyBillEventsAreManifestRelevant() {
        for event in ["bill.new", "bill.updated"] {
            let payload = PushNotificationPayload(userInfo: ["event": event, "guid": " BILLS-118s5is "])

            XCTAssertEqual(payload.domain, .unknown, event)
            XCTAssertTrue(payload.isBillsManifestRelevant, event)
            XCTAssertEqual(payload.normalizedBillGuid, "BILLS-118s5is", event)
        }
    }

    @MainActor
    func testLegacyAlertEventIsAlertRelevant() {
        let payload = PushNotificationPayload(userInfo: ["event": "bill_alert.new", "alert_id": "a-1"])

        XCTAssertTrue(payload.isBillAlertRelevant)
        XCTAssertFalse(payload.isBillsManifestRelevant)
        XCTAssertEqual(payload.normalizedAlertId, "a-1")
    }

    @MainActor
    func testMalformedBillGuidsAreSkipped() {
        let payload = PushNotificationPayload(userInfo: [
            "domain": "bill",
            "billIds": ["../../etc/passwd", "BILLS-119hr1234ih"],
            "guid": "not-a-guid"
        ])

        XCTAssertEqual(payload.allBillIds, ["BILLS-119hr1234ih"])
        XCTAssertEqual(payload.normalizedBillGuid, "BILLS-119hr1234ih")

        let legacyOnly = PushNotificationPayload(userInfo: ["event": "bill.new", "guid": "not-a-guid"])
        XCTAssertNil(legacyOnly.normalizedBillGuid)
    }

    @MainActor
    func testEmptyBillIdsFallBackToLegacyGuid() {
        let payload = PushNotificationPayload(userInfo: ["billIds": [String](), "guid": "BILLS-118s5is"])

        XCTAssertEqual(payload.normalizedBillGuid, "BILLS-118s5is")
        XCTAssertEqual(payload.allBillIds, [])
    }

    // MARK: - Renamed topics (LLM-10)

    @MainActor
    func testLegacyTopicNamesAreReadUnderTheirNewNames() {
        let payload = PushNotificationPayload(userInfo: [
            "domain": "bill",
            "billIds": ["BILLS-119hr1234ih"],
            "notificationType": "alert",
            "category": "Social Policy",
            "subCategory": "Social Justice"
        ])

        XCTAssertEqual(payload.subCategory, "Civil Rights and Liberties")
        XCTAssertEqual(payload.category, "Social Policy")

        let other = PushNotificationPayload(userInfo: ["subCategory": "Identity Politics", "category": "Identity Politics"])
        XCTAssertEqual(other.subCategory, "Heritage and Identity")
        XCTAssertEqual(other.category, "Heritage and Identity")
    }

    @MainActor
    func testCurrentAndNotifierTopicValuesAreKeptAsSent() {
        let expectations: [(category: String, subCategory: String)] = [
            ("Cultural and Ethical Issues", "Heritage and Identity"),
            ("Priority Bill", "Priority Bill"),
            ("Bill Alert", " Energy ")
        ]

        for (category, subCategory) in expectations {
            let payload = PushNotificationPayload(userInfo: ["category": category, "subCategory": subCategory])
            XCTAssertEqual(payload.category, category)
            XCTAssertEqual(payload.subCategory, subCategory)
        }
        XCTAssertNil(PushNotificationPayload(userInfo: [:]).subCategory)
        XCTAssertNil(PushNotificationPayload(userInfo: ["subCategory": 42]).subCategory)
    }

    // MARK: - Weekly digest

    @MainActor
    func testWeeklyDigestNeedsDigestIdAndNoBills() {
        let digest = PushNotificationPayload(userInfo: ["domain": "weekly_digest", "digestId": " 2026-W39 "])
        XCTAssertTrue(digest.isWeeklyDigestRelevant)
        XCTAssertEqual(digest.normalizedDigestID, "2026-W39")

        let snakeCase = PushNotificationPayload(userInfo: ["domain": "weekly_digest", "digest_id": "2026-W39"])
        XCTAssertTrue(snakeCase.isWeeklyDigestRelevant)

        let byType = PushNotificationPayload(userInfo: ["notificationType": "digest", "digestId": "2026-W39"])
        XCTAssertTrue(byType.isWeeklyDigestRelevant)

        let missingId = PushNotificationPayload(userInfo: ["domain": "weekly_digest", "digestId": "  "])
        XCTAssertFalse(missingId.isWeeklyDigestRelevant)
        XCTAssertNil(missingId.normalizedDigestID)

        let withBills = PushNotificationPayload(userInfo: [
            "domain": "weekly_digest",
            "digestId": "2026-W39",
            "billIds": ["BILLS-119hr1234ih"]
        ])
        XCTAssertFalse(withBills.isWeeklyDigestRelevant)
    }

    /// The Sunday push exactly as the server sends it (billboard-backend `weeklyBriefPushMessage`, its payload test):
    /// a Weekly Brief, never a bill push.
    @MainActor
    func testTheServersSundayPushIsTheWeeklyBriefAndNoBillPush() throws {
        let payload = PushNotificationPayload(userInfo: try Self.serversSundayPush())

        XCTAssertTrue(payload.isWeeklyDigestRelevant)
        XCTAssertEqual(payload.normalizedDigestID, "2026-11-22T15:00:00.000Z")
        XCTAssertEqual(payload.domain, .weeklyDigest)
        XCTAssertEqual(payload.allBillIds, [])
        XCTAssertNil(payload.normalizedBillGuid)
        XCTAssertFalse(payload.isBillAlertRelevant)
        XCTAssertFalse(payload.isBillsManifestRelevant)
        XCTAssertFalse(payload.isDistrictCheck)
        XCTAssertEqual(payload.apsTitle, "Weekly Brief \u{00B7} Nov 15\u{2013}21")
    }

    /// The server's Sunday push, as APNs hands it to the app.
    static func serversSundayPush() throws -> [AnyHashable: Any] {
        let apns = #"{"aps":{"alert":{"title":"Weekly Brief \#u{00B7} Nov 15\#u{2013}21","body":"Includes Rural Broadband Access Act, Clean Water Act, and 1 more."},"sound":"default","thread-id":"weekly-brief"},"domain":"weekly_digest","notificationType":"digest","digestId":"2026-11-22T15:00:00.000Z"}"#
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(apns.utf8)) as? [AnyHashable: Any])
    }

    // MARK: - Malformed input

    @MainActor
    func testEmptyPayloadHasNoTargets() {
        let payload = PushNotificationPayload(userInfo: [:])

        XCTAssertEqual(payload.domain, .unknown)
        XCTAssertEqual(payload.notificationType, .unknown)
        XCTAssertNil(payload.normalizedBillGuid)
        XCTAssertNil(payload.normalizedAlertId)
        XCTAssertNil(payload.normalizedDigestID)
        XCTAssertEqual(payload.allBillIds, [])
        XCTAssertFalse(payload.isBillsManifestRelevant)
        XCTAssertFalse(payload.isBillAlertRelevant)
        XCTAssertFalse(payload.isWeeklyDigestRelevant)
    }

    @MainActor
    func testWrongValueTypesAreIgnored() {
        let payload = PushNotificationPayload(userInfo: [
            "domain": 1,
            "billIds": [1, 2],
            "guid": 42,
            "notificationType": 5,
            "aps": ["alert": "plain string alert"]
        ])

        XCTAssertEqual(payload.domain, .unknown)
        XCTAssertEqual(payload.allBillIds, [])
        XCTAssertNil(payload.normalizedBillGuid)
        XCTAssertEqual(payload.notificationType, .unknown)
        XCTAssertNil(payload.apsTitle)
    }

    @MainActor
    func testNotificationTypeIsTrimmedAndCaseInsensitive() {
        let payload = PushNotificationPayload(userInfo: ["notificationType": " PASSED "])

        XCTAssertEqual(payload.notificationType, .passed)
    }

    // MARK: - Foreground presentation settings

    /// The local toggles snapshot never stores the device id (it lives in the Keychain),
    /// and a snapshot from an earlier build that did is rewritten without it.
    @MainActor
    func testPresentationSnapshotOmitsDeviceID() throws {
        let suiteName = "PushPresentationSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var settings = DeviceNotificationSettings.allEnabled
        settings.deviceID = "device-123"
        settings.notifyPassed = false
        PushPresentationSettings.save(settings, defaults: defaults)

        let saved = try XCTUnwrap(defaults.data(forKey: PushPresentationSettings.snapshotKey))
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("device-123"))
        XCTAssertEqual(PushPresentationSettings.load(defaults: defaults)?.notifyPassed, false)
        XCTAssertFalse(PushPresentationSettings.allowsForegroundPresentation(
            of: PushNotificationPayload(userInfo: ["notificationType": "passed"]),
            defaults: defaults
        ))

        // Legacy snapshot that encoded the whole settings struct, device id included.
        defaults.set(try JSONEncoder().encode(settings), forKey: PushPresentationSettings.snapshotKey)
        XCTAssertEqual(PushPresentationSettings.load(defaults: defaults)?.notifyPassed, false)
        let rewritten = try XCTUnwrap(defaults.data(forKey: PushPresentationSettings.snapshotKey))
        XCTAssertFalse(String(decoding: rewritten, as: UTF8.self).contains("device"))
    }

    /// UX-28 B: a Weekly Brief push that arrives while the app is open shows only while the master switch is on and
    /// this device's Weekly Brief switch is not off. A switch the server has not stored yet (nil) shows it, as does
    /// a device with nothing saved; a snapshot app 1.2 saved, with no such field, decodes and shows it.
    @MainActor
    func testTheWeeklyBriefShowsInTheForegroundUnlessItsSwitchIsOff() throws {
        let suiteName = "PushPresentationSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let brief = PushNotificationPayload(userInfo: try Self.serversSundayPush())
        func shows() -> Bool { PushPresentationSettings.allowsForegroundPresentation(of: brief, defaults: defaults) }

        XCTAssertTrue(shows(), "nothing saved")

        var settings = DeviceNotificationSettings.allEnabled
        for (flag, expected) in [(true, true), (false, false), (nil, true)] as [(Bool?, Bool)] {
            settings.notifyWeeklyBrief = flag
            PushPresentationSettings.save(settings, defaults: defaults)
            XCTAssertEqual(PushPresentationSettings.load(defaults: defaults)?.notifyWeeklyBrief, flag)
            XCTAssertEqual(shows(), expected, "Weekly Brief \(String(describing: flag))")
        }

        // Every bill type off leaves the brief alone.
        settings.notifyWeeklyBrief = true
        settings.notifyNew = false
        settings.notifyUpdated = false
        settings.notifyAlert = false
        settings.notifyPassed = false
        settings.notifyFailed = false
        PushPresentationSettings.save(settings, defaults: defaults)
        XCTAssertTrue(shows(), "the bill types do not hide it")

        // The master switch off hides it, in the snapshot or under its own key.
        settings.notificationsEnabled = false
        PushPresentationSettings.save(settings, defaults: defaults)
        XCTAssertFalse(shows(), "master off in the snapshot")
        settings.notificationsEnabled = true
        PushPresentationSettings.save(settings, defaults: defaults)
        defaults.set(false, forKey: AppNotificationStorage.notificationsEnabledKey)
        XCTAssertFalse(shows(), "master off")
        defaults.removeObject(forKey: AppNotificationStorage.notificationsEnabledKey)

        // A snapshot app 1.2 saved has no Weekly Brief field.
        let snapshot12 = #"{"notifications_enabled":true,"notify_new":true,"notify_updated":true,"notify_alert":true,"notify_passed":true,"notify_failed":true}"#
        defaults.set(Data(snapshot12.utf8), forKey: PushPresentationSettings.snapshotKey)
        let old = try XCTUnwrap(PushPresentationSettings.load(defaults: defaults), "a 1.2 snapshot decodes")
        XCTAssertNil(old.notifyWeeklyBrief)
        XCTAssertTrue(old.notifyAlert)
        XCTAssertTrue(shows())
        XCTAssertNil(NotificationSettingsStore.savedSettings(defaults: defaults).notifyWeeklyBrief)
    }

    // MARK: - Where a tapped bill push lands (UX-35)

    /// A tapped push about several bills opens Updates, at its root list, for outcomes (`passed`, `failed`), whose rows
    /// Recent actions lists, and Bills, at its root, for new and updated bills and for `digest`, which the server sends
    /// for several bills' actions in Congress and for several bills of different types. A push with no type or one the
    /// app does not know opens Bills, as before. `alert` maps to Updates only as a safeguard: no bill push typed `alert`
    /// reaches this mapping (`testTheServersSeveralBillsActionPushOpensBills`).
    @MainActor
    func testATappedPushAboutSeveralBillsOpensUpdatesForOutcomesAndBillsOtherwise() {
        let expected: [(type: String?, tab: TabsBar.Tab)] = [
            ("passed", .updates),
            ("failed", .updates),
            (" PASSED ", .updates),
            ("alert", .updates),
            ("new", .home),
            ("updated", .home),
            ("digest", .home),
            (nil, .home),
            ("", .home),
            ("introduced", .home)
        ]
        for (type, tab) in expected {
            let appState = AppState()
            appState.selectedTab = TabsBar.Tab.profile.rawValue
            var billBoardPath = NavigationPath()
            billBoardPath.append("a bill page left open on Bills")
            var updatesPath = NavigationPath()
            updatesPath.append("a bill page left open on Updates")

            PushDeepLinkRouter.openBillPush(
                target: nil,
                notificationType: type,
                appState: appState,
                billBoardPath: &billBoardPath,
                updatesPath: &updatesPath
            )

            XCTAssertEqual(appState.selectedTab, tab.rawValue, String(describing: type))
            XCTAssertEqual(PushDeepLinkRouter.tab(forSeveralBillsOfType: type), tab, String(describing: type))
            if tab == .home {
                XCTAssertTrue(billBoardPath.isEmpty, "\(String(describing: type)): Bills at its root")
                XCTAssertEqual(updatesPath.count, 1, "\(String(describing: type)): Updates' own page is left as it was")
            } else {
                XCTAssertTrue(updatesPath.isEmpty, "\(String(describing: type)): Updates at its root list")
                XCTAssertEqual(billBoardPath.count, 1, "\(String(describing: type)): Bills' own page is left as it was")
            }
        }
    }

    /// A push about one bill, or the members of one companion group, still opens that bill on Bills, whatever its type.
    @MainActor
    func testATappedPushAboutOneBillStillOpensTheBill() {
        let target = BillLinkTarget(billID: UUID.deterministic(from: "BILLS-119hr77"), guid: "BILLS-119hr77")
        for type in ["passed", "failed", "alert", "new", "updated", "digest", nil] as [String?] {
            let appState = AppState()
            appState.selectedTab = TabsBar.Tab.updates.rawValue
            var billBoardPath = NavigationPath()
            var updatesPath = NavigationPath()
            updatesPath.append("a bill page left open on Updates")

            PushDeepLinkRouter.openBillPush(
                target: target,
                notificationType: type,
                appState: appState,
                billBoardPath: &billBoardPath,
                updatesPath: &updatesPath
            )

            XCTAssertEqual(appState.selectedTab, TabsBar.Tab.home.rawValue, String(describing: type))
            XCTAssertEqual(billBoardPath.count, 1, "\(String(describing: type)): the bill page")
            XCTAssertEqual(updatesPath.count, 1, "\(String(describing: type)): Updates' own page is left as it was")
        }
    }

    /// The server sends a push about several bills' actions in Congress as `digest` ("Action on 2 Bills"), so its tap
    /// opens Bills; a bill push typed `alert` takes the single-alert path, which names its first bill only.
    @MainActor
    func testTheServersSeveralBillsActionPushOpensBills() throws {
        let suite = "push-payload-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let payload = PushNotificationPayload(userInfo: [
            "domain": "bill",
            "billIds": ["BILLS-119hr77", "BILLS-119s570"],
            "billCount": 2,
            "notificationType": "digest"
        ])
        XCTAssertFalse(payload.isBillAlertRelevant)
        PendingPushDeepLink.save(.digest(billIds: payload.allBillIds, notificationType: payload.notificationType.rawValue), defaults: defaults)

        guard case .digest(let billIds, let notificationType) = try XCTUnwrap(PendingPushDeepLink.consume(defaults: defaults)) else {
            return XCTFail("a bill push")
        }
        XCTAssertEqual(billIds, ["BILLS-119hr77", "BILLS-119s570"])
        XCTAssertEqual(PushDeepLinkRouter.tab(forSeveralBillsOfType: notificationType), .home)

        let alert = PushNotificationPayload(userInfo: [
            "domain": "bill",
            "billIds": ["BILLS-119hr77", "BILLS-119s570"],
            "notificationType": "alert"
        ])
        XCTAssertTrue(alert.isBillAlertRelevant, "the single-alert path, not the mapping for several bills")
        XCTAssertEqual(alert.normalizedBillGuid, "BILLS-119hr77")
    }

    /// A push about several bills that passed, in the server's shape (`domain`, `billIds`, `billCount`,
    /// `notificationType`), as the tap saves it: the type survives the pending link, so the tap opens Updates.
    @MainActor
    func testTheServersSeveralBillsPassedPushOpensUpdates() throws {
        let suite = "push-payload-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let payload = PushNotificationPayload(userInfo: [
            "domain": "bill",
            "billIds": ["BILLS-119hr77", "BILLS-119s570"],
            "billCount": 2,
            "notificationType": "passed"
        ])
        XCTAssertFalse(payload.isBillAlertRelevant)
        PendingPushDeepLink.save(.digest(billIds: payload.allBillIds, notificationType: payload.notificationType.rawValue), defaults: defaults)

        guard case .digest(let billIds, let notificationType) = try XCTUnwrap(PendingPushDeepLink.consume(defaults: defaults)) else {
            return XCTFail("a bill push")
        }
        XCTAssertEqual(billIds, ["BILLS-119hr77", "BILLS-119s570"])
        XCTAssertEqual(PushDeepLinkRouter.tab(forSeveralBillsOfType: notificationType), .updates)
    }

    // MARK: - "Updated" pushes for companion groups (APPF-23)

    /// An "updated" push clears the vote and asks for a new one only when the pushed bill holds the
    /// vote that counts; an update to the other member of a group is information only.
    @MainActor
    func testUpdatedPushForTheMemberWithoutTheCountedVoteKeepsTheVote() async {
        let house = "BILLS-119hr900"
        let senate = "BILLS-119s456"
        let group = BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")
        let payload = PushNotificationPayload(userInfo: ["domain": "bill", "billIds": [senate], "notificationType": "updated"])
        XCTAssertEqual(payload.notificationType, .updated)
        XCTAssertEqual(payload.normalizedBillGuid, senate)
        let pushedGuid = senate

        let (store, voteStore, scope) = await makeCompanionStore(
            bills: [companionTestBill(house), companionTestBill(senate)],
            groups: [group]
        )
        XCTAssertEqual(store.revoteGUIDs(forUpdatedPushGUID: pushedGuid), [], "no vote held: information only")

        await voteStore.setVote(billId: house, vote: .yea)
        XCTAssertEqual(store.revoteGUIDs(forUpdatedPushGUID: pushedGuid), [], "the vote is on the House bill")
        XCTAssertEqual(store.revoteGUIDs(forUpdatedPushGUID: house), [house])

        await voteStore.setVote(billId: senate, vote: .nay)
        XCTAssertEqual(store.revoteGUIDs(forUpdatedPushGUID: pushedGuid), [], "the Senate row does not count while the House row exists")
        XCTAssertEqual(
            store.revoteGUIDs(forUpdatedPushGUID: house),
            [house, senate],
            "a revote clears every member's row, so the Senate row does not become the counted one"
        )

        let (ungrouped, _, ungroupedScope) = await makeCompanionStore(bills: [companionTestBill(senate)], groups: [])
        XCTAssertEqual(ungrouped.revoteGUIDs(forUpdatedPushGUID: pushedGuid), [senate], "no groups: every update asks again")

        // Votes set on the vote store alone do not write the bills cache.
        _ = (scope, ungroupedScope)
    }

    @MainActor
    func testUpdatedPushForTheMemberHoldingTheOnlyVoteAsksAgain() async {
        let house = "BILLS-119hr900"
        let senate = "BILLS-119s456"
        let group = BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")
        let (store, voteStore, scope) = await makeCompanionStore(
            bills: [companionTestBill(house), companionTestBill(senate)],
            groups: [group]
        )
        await voteStore.setVote(billId: senate, vote: .nay)

        XCTAssertEqual(store.revoteGUIDs(forUpdatedPushGUID: senate), [senate])
        XCTAssertEqual(store.revoteGUIDs(forUpdatedPushGUID: house), [])
        XCTAssertEqual(store.companionMemberBillIDs(forGUID: senate), [UUID.deterministic(from: senate), UUID.deterministic(from: house)])
        _ = scope
    }

    /// A new phone does not know the group's vote, so an "updated" push has no row to clear. The Bills list's own read
    /// must not take off, with the old vote, the card the push brought in; opening it reads the vote, and the card
    /// leaves. Any other push leaves the card to the list's read.
    @MainActor
    func testUpdatedPushForAGroupWhoseVoteIsNotKnownKeepsItsCardOutOfTheListsRead() async {
        let house = "BILLS-119hr900"
        let senate = "BILLS-119s456"
        let other = "BILLS-119hr1"
        let group = BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")

        /// The guids the list's read asks for after a push of `type` for `pushed`, and the held Abstains after that read
        /// and once the card is opened, when the server holds an Abstain on the House bill.
        func afterPush(
            of type: String,
            for pushed: String
        ) async -> (read: [[String]], listRead: Set<String>, opened: Set<String>) {
            let votes = FakeBillVotesService()
            votes.batchResult = .success([
                house: .voted(.init(vote: .abstain, votedAt: Date(timeIntervalSinceNow: -3600))),
                senate: .notVoted
            ])
            let (store, voteStore, scope) = await makeCompanionStore(
                bills: [companionTestBill(house), companionTestBill(senate), companionTestBill(other)],
                groups: [group],
                votes: votes
            )
            let revoteGuids = PushDeepLinkRouter.clearVotesForUpdatedPush(
                guids: [pushed],
                notificationType: type,
                billsStore: store,
                readState: AppReadState(scope: .user("updated-push-tests"), store: InMemoryReadStateStore()),
                voteStore: voteStore
            )
            XCTAssertEqual(revoteGuids, [], "no vote known: nothing to clear")

            await voteStore.readListedVotes([[house, senate], [other]])
            let read = votes.batchRequests
            let listRead = voteStore.abstainedGuids
            await voteStore.fetchVotes(for: group)
            _ = scope
            return (read, listRead, voteStore.abstainedGuids)
        }

        for pushed in [house, senate] {
            let updated = await afterPush(of: "updated", for: pushed)
            XCTAssertEqual(updated.read, [[other]], "the group's card is left out: \(pushed)")
            XCTAssertEqual(updated.listRead, [], "so it stays until it is opened: \(pushed)")
            XCTAssertEqual(updated.opened, [house], "opened: the old Abstain takes it off: \(pushed)")
        }

        let passed = await afterPush(of: "passed", for: house)
        XCTAssertEqual(passed.read, [[house, senate, other]])
        XCTAssertEqual(passed.listRead, [house])
    }

    /// Where the vote is known to sit on the other member, the push stays information only: nothing is marked, and the
    /// group stays off the list.
    @MainActor
    func testUpdatedPushForTheMemberWithoutAKnownAbstainKeepsTheGroupOffTheList() async {
        let house = "BILLS-119hr900"
        let senate = "BILLS-119s456"
        let group = BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")
        let votes = FakeBillVotesService()
        let (store, voteStore, scope) = await makeCompanionStore(
            bills: [companionTestBill(house), companionTestBill(senate)],
            groups: [group],
            votes: votes
        )
        let readState = AppReadState(scope: .user("updated-push-tests"), store: InMemoryReadStateStore())
        await voteStore.setVote(billId: house, vote: .abstain)
        store.dismiss(billID: UUID.deterministic(from: house), readState: readState)
        func push(_ guid: String) -> [String] {
            PushDeepLinkRouter.clearVotesForUpdatedPush(
                guids: [guid],
                notificationType: "updated",
                billsStore: store,
                readState: readState,
                voteStore: voteStore
            )
        }

        XCTAssertEqual(push(senate), [])
        XCTAssertEqual(voteStore.abstainedGuids, [house])
        XCTAssertEqual(readState.dismissedBillIDs.count, 2, "still dismissed")
        await voteStore.readListedVotes([[house, senate]])
        XCTAssertEqual(votes.batchRequests, [[senate]], "not marked: a card of the group would still be read")

        XCTAssertEqual(push(house), [house])
        XCTAssertEqual(voteStore.abstainedGuids, [])
        XCTAssertTrue(readState.dismissedBillIDs.isEmpty, "the push on the bill that holds the vote brings the card back")
        _ = scope
    }
}
