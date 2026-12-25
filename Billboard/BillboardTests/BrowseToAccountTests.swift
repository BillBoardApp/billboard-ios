import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// From reading to an account and back to the same bill: the one sheet for what needs an account, the bill that is
/// remembered, a shared link opened while signed out, and Under 13, who can't make an account.
@MainActor
final class BrowseToAccountTests: XCTestCase {
    private typealias Fixture = PublicBillsFixture

    private static let guid = "BILLS-119hr1234"
    private static let other = "BILLS-119s88"
    private static let title = "Extends the repair deadline for county bridges"
    private static let otherTitle = "Requires a warning before a phone plan's price goes up"
    private static let watch = "Watch this bill. Get notified when Congress acts on it."
    private static let sheetTitle = "Create a free account to vote"
    private static let sheetText = "You can read every bill without an account. To vote, see results and follow bills, create a free account."

    // MARK: - The sheet

    /// Yea, Nay, Abstain, Watch and a topic's Follow open the same sheet. Going from the list to the bill doesn't, and
    /// Keep reading goes back to the bill with nothing remembered.
    func testWhatNeedsAnAccountOpensOneSheetAndReadingDoesNot() throws {
        let signedInAPI = RecordingTransport()
        try APIClient.$current.withValue(signedInAPI.client) {
            let phone = try phone(path: [.browse])
            defer { phone.host.close() }
            let host = phone.host
            XCTAssertTrue(host.run(untilSettled: { host.text().contains(Self.title) }), host.text())
            XCTAssertTrue(host.activate(try XCTUnwrap(host.strings().first { $0.hasPrefix(Self.title) })))
            XCTAssertTrue(host.run(untilSettled: { host.strings().contains("Why it matters") }), host.text())
            XCTAssertNil(phone.sheet)

            for action in ["Vote Yea", "Vote Nay", "Abstain", Self.watch, "Follow Transportation"] {
                XCTAssertEqual(host.traits(of: action)?.contains(.button), true, action)
                XCTAssertTrue(host.activate(action), action)
                XCTAssertTrue(host.run(until: { phone.sheetStrings.contains("Keep reading") }), "\(action): \(phone.sheetStrings)")
                XCTAssertEqual(
                    phone.sheetStrings.filter { $0 != "Sheet Grabber" && !$0.contains("sheet") && !$0.contains("screen") },
                    [Self.sheetTitle, Self.sheetText, "Create account", "Sign in", "Keep reading"],
                    action
                )
                XCTAssertTrue(host.activate("Keep reading", under: phone.sheet?.view))
                XCTAssertTrue(host.run(until: { phone.sheet == nil }), action)
                XCTAssertTrue(host.strings().contains("Why it matters"), host.text())
                XCTAssertEqual(phone.kept, [], "\(action): nothing is kept")
            }
        }
        XCTAssertFalse(signedInAPI.requests.contains { $0.path.contains("vote") || $0.path.contains("feedback") }, "\(signedInAPI.requests)")
    }

    /// At the accessibility sizes the panel has one Vote button. It opens the sheet, not the choice nobody can make here.
    func testTheOneVoteButtonOpensTheSheet() throws {
        let phone = try phone(path: [.browse, .bill(guid: Self.guid)], size: .accessibilityLarge)
        defer { phone.host.close() }
        try openSheet("Vote", on: phone)
        XCTAssertTrue(phone.sheetStrings.contains(Self.sheetTitle), "\(phone.sheetStrings)")
        XCTAssertFalse(phone.host.strings().contains(BillVoteBarModel.compactHint), "it doesn't say \"Choose Yea, Nay or Abstain\"")
    }

    // MARK: - The bill that is remembered

    /// Create account remembers the bill and not what was tapped. Going back to reading forgets it.
    func testCreateAccountRemembersOnlyTheBillAndReadingOnForgetsIt() throws {
        let phone = try phone(path: [.browse, .bill(guid: Self.guid)])
        defer { phone.host.close() }
        try openSheet("Vote Nay", on: phone)
        XCTAssertTrue(phone.host.activate("Create account", under: phone.sheet?.view))
        XCTAssertTrue(phone.host.run(untilSettled: { phone.sheet == nil && phone.host.text().contains("How old are you?") }), phone.host.text())
        XCTAssertEqual(phone.waitingBill.billGuid(waitingFor: .account), Self.guid)
        XCTAssertEqual(phone.kept, [Self.guid, "account"], "no word of the Nay")

        try goBack(on: phone, to: "Why it matters")
        XCTAssertEqual(phone.kept, [])
    }

    /// Sign in goes to the first screen, with the bill remembered until someone signs in or reads on.
    func testSignInGoesToSignInAndBrowsingAgainForgetsTheBill() throws {
        let phone = try phone(path: [.browse, .bill(guid: Self.guid)])
        defer { phone.host.close() }
        try openSheet(Self.watch, on: phone)
        XCTAssertTrue(phone.host.activate("Sign in", under: phone.sheet?.view))
        XCTAssertTrue(phone.host.run(untilSettled: { phone.sheet == nil && phone.stack == 1 }), phone.host.text())
        XCTAssertEqual(phone.host.identifier(of: "Email"), "login.email")
        XCTAssertEqual(phone.waitingBill.billGuid(waitingFor: .account), Self.guid)

        XCTAssertTrue(phone.host.activate("Browse bills"))
        XCTAssertTrue(phone.host.run(untilSettled: { phone.stack == 2 }))
        XCTAssertEqual(phone.kept, [])
    }

    /// "Back to sign in" on the code step goes to Sign in, also for someone whose last screen was a bill.
    func testBackToSignInGoesWhereItSays() {
        var went = 0
        let host = AccessibilityTreeText.Host(
            NavigationStack {
                CreateAccountView(
                    step: .confirmCode(details: nil), email: "voter@example.com", phoneAgeMark: PhoneAgeMarkStore(directory: nil),
                    onBackToSignIn: { went += 1 }
                )
            }
            .environmentObject(signedOut())
            .environmentObject(UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())),
            settle: 0.3
        )
        defer { host.close() }
        XCTAssertTrue(host.activate("Back to sign in"), host.text())
        XCTAssertEqual(went, 1)
    }

    // MARK: - After the account is made

    /// From Yea in Browse through the account to the same bill: after "Where do you vote?" is skipped the tabs open it, with
    /// the pointer to the vote buttons in place of the tour, and no vote is cast. A later launch has nothing left to open.
    func testTheBillOpensAfterTheAccountIsMade() throws {
        let phone = try phone(path: [.browse, .bill(guid: Self.guid)])
        try openSheet("Vote Yea", on: phone)
        XCTAssertTrue(phone.host.activate("Create account", under: phone.sheet?.view))
        XCTAssertTrue(phone.host.run(untilSettled: { phone.sheet == nil && phone.host.text().contains("How old are you?") }), phone.host.text())
        phone.host.close()

        let user = try loadedUser()
        try skipLocationSetup(user, on: phone.storage)
        XCTAssertFalse(phone.storage.defaults.bool(forKey: ProductTutorialStorage.pendingAutoShowKey), "no tour")
        XCTAssertTrue(FirstRunStorage.isVoteCoachMarkPending(defaults: phone.storage.defaults), "the pointer the tour ends with")

        let votes = FakeBillVotesService()
        XCTAssertEqual(try openedByTheTabs(user, on: phone.storage, votes: votes), [Self.guid])
        XCTAssertEqual(votes.setFeedbackCalls, [])
        XCTAssertEqual(try openedByTheTabs(user, on: phone.storage, votes: votes), [])
    }

    /// An account made without a bill gets the tour, as before, and so does one with a link from before it.
    func testWithoutATappedBillTheTourStarts() throws {
        for link in [nil, Self.guid] {
            let storage = try phoneStorage()
            if let link { storage.waitingBill.save(link) }
            try skipLocationSetup(try loadedUser(), on: storage)
            XCTAssertTrue(storage.defaults.bool(forKey: ProductTutorialStorage.pendingAutoShowKey))
            XCTAssertFalse(FirstRunStorage.isVoteCoachMarkPending(defaults: storage.defaults))
        }
    }

    // MARK: - A shared link

    /// A link opened while signed out goes straight to its bill, with the list behind it, and is then forgotten.
    func testALinkOpensItsBillInBrowse() throws {
        let phone = try phone(link: Self.guid)
        defer { phone.host.close() }
        XCTAssertTrue(phone.host.run(untilSettled: { phone.host.strings().contains("Why it matters") }), phone.host.text())
        XCTAssertEqual(phone.kept, [])
        try goBack(on: phone, to: "Headlines and summaries are written with AI from the official text.")
        XCTAssertEqual(phone.stack, 2)
    }

    /// The same link tapped again, with its bill still open: nothing opens and nothing is left waiting, or the next account
    /// to sign in here would get a bill that was read long before.
    func testALinkToTheBillThatIsOpenIsForgotten() throws {
        let phone = try phone(link: Self.guid)
        defer { phone.host.close() }
        XCTAssertTrue(phone.host.run(untilSettled: { phone.host.strings().contains("Why it matters") }), phone.host.text())
        sendLink(Self.guid, to: phone)
        XCTAssertEqual(phone.stack, 3)
        XCTAssertEqual(phone.kept, [])

        // Another bill's link, and then the first one's with its bill under that: it opens on top.
        sendLink(Self.other, to: phone)
        XCTAssertTrue(phone.host.run(untilSettled: { phone.stack == 4 && phone.host.text().contains(Self.otherTitle) }), phone.host.text())
        sendLink(Self.guid, to: phone)
        XCTAssertTrue(phone.host.run(untilSettled: { phone.stack == 5 && phone.host.text().contains(Self.title) }), phone.host.text())
        XCTAssertEqual(phone.kept, [])
    }

    /// A link that comes in later opens over the screen that is up, and closes the account sheet.
    func testALinkOpensOverTheAccountSheet() throws {
        let phone = try phone(path: [.browse, .bill(guid: Self.guid)])
        defer { phone.host.close() }
        try openSheet("Abstain", on: phone)
        sendLink(Self.other, to: phone)
        XCTAssertTrue(phone.host.run(untilSettled: { phone.sheet == nil && phone.host.text().contains(Self.otherTitle) }), phone.host.text())
        XCTAssertEqual(phone.stack, 4)
        XCTAssertEqual(phone.kept, [])
    }

    /// Create account from a bill that a link opened over Create account goes back to the form that was started.
    func testALinkOverCreateAccountLeavesTheFormThere() throws {
        let phone = try phone(path: [.createAccount], link: Self.guid)
        defer { phone.host.close() }
        XCTAssertTrue(phone.host.run(untilSettled: { phone.host.strings().contains("Why it matters") }), phone.host.text())
        XCTAssertEqual(phone.stack, 3)
        try openSheet("Vote Yea", on: phone)
        XCTAssertTrue(phone.host.activate("Create account", under: phone.sheet?.view))
        XCTAssertTrue(phone.host.run(untilSettled: { phone.stack == 2 && phone.host.text().contains("How old are you?") }), phone.host.text())
        XCTAssertEqual(phone.waitingBill.billGuid(waitingFor: .account), Self.guid)
    }

    /// With browsing switched off or no connection the page says so, and the link waits for a sign-in as it always did. The
    /// next launch doesn't open it here again.
    func testALinkThatCannotOpenWaitsForASignIn() throws {
        for (reply, words) in [
            (PublicBillsServer.Reply.ok(Fixture.index(browseEnabled: false)), "Browsing is off right now. Please try again later."),
            (.failure(URLError(.notConnectedToInternet)), "Can't reach Billboard right now. Check your connection and try again.")
        ] {
            let server = server()
            server["v1/index.json"] = reply
            let phone = try phone(server, link: Self.guid)
            XCTAssertTrue(phone.host.run(untilSettled: { phone.host.text().contains(words) }), phone.host.text())
            // Tapped again: the bill has still not been here.
            sendLink(Self.guid, to: phone)
            phone.host.close()
            XCTAssertEqual(phone.waitingBill.billGuid(waitingFor: .tabs), Self.guid)

            let next = try self.phone(storage: phone.storage)
            defer { next.host.close() }
            next.host.run(0.5)
            XCTAssertEqual(next.stack, 1)
            XCTAssertEqual(phone.waitingBill.consume(), Self.guid)
        }
    }

    /// A bill that waits from when someone was signed in here, such as a tapped push, is that account's: Browse leaves it.
    /// So is the bill someone tapped Vote on before the app was closed.
    func testBrowseLeavesABillThatWaitsForAnAccount() throws {
        for wait in [PendingAppDeepLink.Wait.tabs, .account] {
            let storage = try phoneStorage()
            storage.waitingBill.save(Self.guid, waitingFor: wait)
            let phone = try phone(storage: storage)
            defer { phone.host.close() }
            phone.host.run(0.5)
            XCTAssertEqual(phone.stack, 1)
            XCTAssertEqual(phone.waitingBill.billGuid(waitingFor: wait), Self.guid)
        }
    }

    /// Signing out during setup ends that account's wait: the next one here may be someone else's. A link still waits.
    func testSigningOutForgetsTheBillTheAccountWasMadeFor() throws {
        for account in ["account-a", nil] {
            let storage = try phoneStorage()
            let waitingBill = storage.waitingBill
            waitingBill.save(Self.guid, waitingFor: .account)
            UserLocalDataPurge.purge(userId: account, defaults: storage.defaults, waitingBill: waitingBill)
            XCTAssertNil(waitingBill.consume(), account ?? "unknown")

            waitingBill.save(Self.guid)
            UserLocalDataPurge.purge(userId: account, defaults: storage.defaults, waitingBill: waitingBill)
            XCTAssertEqual(waitingBill.consume(), Self.guid, account ?? "unknown")
        }
    }

    func testOneBillWaitsAtATime() throws {
        let waitingBill = try phoneStorage().waitingBill
        waitingBill.save(Self.guid, waitingFor: .account)
        waitingBill.save("not a bill", waitingFor: .browse)
        XCTAssertEqual(waitingBill.billGuid(waitingFor: .account), Self.guid)
        waitingBill.save(Self.other)
        XCTAssertNil(waitingBill.billGuid(waitingFor: .account))
        waitingBill.clear(billGuid: Self.guid)
        XCTAssertEqual(waitingBill.consume(), Self.other)
        XCTAssertNil(waitingBill.billGuid(waitingFor: .tabs))
    }

    /// The bill stays on this phone: its file is left out of backups, and nothing about it is in UserDefaults, which iOS
    /// backs up.
    func testTheWaitingBillIsLeftOutOfBackups() throws {
        let storage = try phoneStorage()
        storage.waitingBill.save(Self.guid, waitingFor: .account)
        XCTAssertEqual(storage.kept, [Self.guid, "account"])
        XCTAssertNil(storage.defaults.persistentDomain(forName: storage.suite))
        XCTAssertEqual(try storage.directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    /// A sign-up that was dropped doesn't open its bill for whoever signs in here weeks later. A link waits as long as it did.
    func testABillWaitsADayForAnAccount() throws {
        let storage = try phoneStorage()
        let waitingBill = storage.waitingBill
        let tapped = Date(timeIntervalSince1970: 1_800_000_000)
        waitingBill.save(Self.guid, waitingFor: .account, now: tapped)
        XCTAssertEqual(waitingBill.billGuid(waitingFor: .account, now: tapped.addingTimeInterval(23 * 60 * 60)), Self.guid)
        XCTAssertNil(waitingBill.billGuid(waitingFor: .account, now: tapped.addingTimeInterval(24 * 60 * 60)))
        XCTAssertEqual(storage.kept, [], "it is deleted, not only passed over")

        waitingBill.save(Self.guid, now: tapped)
        XCTAssertEqual(waitingBill.consume(now: tapped.addingTimeInterval(30 * 24 * 60 * 60)), Self.guid)
    }

    /// A link that was waiting when the app was updated from 1.3 or earlier, which kept its guid in UserDefaults.
    func testALinkFromAnOlderVersionStillOpensAfterASignIn() throws {
        let storage = try phoneStorage()
        storage.defaults.set(Self.guid, forKey: "BillBoard.pendingAppDeepLink.billGuid.v1")
        XCTAssertNil(storage.waitingBill.billGuid(waitingFor: .browse))
        XCTAssertEqual(storage.waitingBill.consume(), Self.guid)
        XCTAssertNil(storage.waitingBill.consume())
        XCTAssertEqual(storage.kept, [])
    }

    // MARK: - Under 13

    /// "Read bills" after Under 13 opens Browse, and Back from there is Sign in, not the age question. The bill that brought
    /// them to Create account is forgotten, as there will be no account to open it for.
    func testReadBillsAfterUnderThirteenOpensBrowse() throws {
        let phone = try phone(path: [.browse, .bill(guid: Self.guid)])
        defer { phone.host.close() }
        try openSheet("Vote Yea", on: phone)
        XCTAssertTrue(phone.host.activate("Create account", under: phone.sheet?.view))
        XCTAssertTrue(phone.host.run(untilSettled: { phone.host.text().contains("How old are you?") }), phone.host.text())
        XCTAssertTrue(phone.host.activate("Under 13"))
        XCTAssertTrue(phone.host.activate("Continue"))
        XCTAssertTrue(phone.host.run(until: { phone.host.strings().contains("Read bills") }), phone.host.text())
        XCTAssertEqual(phone.kept, [])

        XCTAssertTrue(phone.host.activate("Read bills"))
        XCTAssertTrue(phone.host.run(untilSettled: { phone.stack == 2 && phone.host.text().contains(Self.title) }), phone.host.text())
    }

    /// On that phone the sheet offers no account and no sign-in, only to read on. Nothing on it leads back to Create
    /// account, and nothing is remembered.
    func testTheSheetOffersNoAccountAfterUnderThirteen() throws {
        let mark = try temporaryMark()
        mark.rememberUnderThirteen()
        let phone = try phone(path: [.browse, .bill(guid: Self.guid)], mark: mark)
        defer { phone.host.close() }
        try openSheet("Vote Yea", on: phone)
        for action in ["Create account", "Sign in", Self.sheetTitle] {
            XCTAssertFalse(phone.sheetStrings.contains(action), action)
        }
        XCTAssertTrue(phone.sheetStrings.contains("You can read every bill"), "\(phone.sheetStrings)")
        XCTAssertTrue(phone.sheetStrings.contains("Accounts are for people 13 and older. You don't need one to read bills. Your answer stays on this iPhone."))
        XCTAssertTrue(phone.host.activate("Keep reading", under: phone.sheet?.view))
        XCTAssertTrue(phone.host.run(until: { phone.sheet == nil }))
        XCTAssertEqual(phone.stack, 3)
        XCTAssertEqual(phone.kept, [])
    }

    // MARK: - Drawings

    /// The sheet, whole and over the bill page as it opens, and Watch and Follow, in light and dark, at the default and the
    /// largest text size, for review.
    func testRenders() throws {
        func keep(_ image: UIImage, _ name: String) {
            let attachment = XCTAttachment(image: image)
            attachment.name = "browse-to-account-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func sheet(_ canMakeAccount: Bool) -> AnyView {
            AnyView(BrowseAccountSheet(canMakeAccount: canMakeAccount, onCreateAccount: {}, onSignIn: {}, onKeepReading: {})
                .background(BillboardColors.background))
        }
        let watchAndFollow = ScrollView { BrowseWatchSection(topic: "Transportation", onNeedsAccount: {}) }.background(BillboardColors.document)
        let screens: [(name: String, view: AnyView, height: (normal: CGFloat, largest: CGFloat))] = [
            ("sheet", sheet(true), (420, 1300)),
            ("sheet-under-13", sheet(false), (420, 1100)),
            ("watch-and-follow", AnyView(watchAndFollow), (200, 700))
        ]
        for (name, view, height) in screens {
            for (style, styleName) in [(UIUserInterfaceStyle.light, "light"), (.dark, "dark")] {
                for (size, sizeName, tall) in [(DynamicTypeSize.large, "default", height.normal), (.accessibility5, "AX5", height.largest)] {
                    let image = try HostedRender.image(view.environment(\.dynamicTypeSize, size), width: 390, height: tall, style: style, settle: 0.3)
                    keep(UIImage(cgImage: image), "\(name)-\(styleName)-\(sizeName)")
                }
            }
        }

        for (size, sizeName, action) in [(UIContentSizeCategory.large, "default", "Vote Yea"), (.accessibilityExtraExtraExtraLarge, "AX5", "Vote")] {
            let phone = try phone(path: [.browse, .bill(guid: Self.guid)], size: size)
            defer { phone.host.close() }
            let window = phone.host.window
            func draw(_ name: String) {
                for (style, styleName) in [(UIUserInterfaceStyle.light, "light"), (.dark, "dark")] {
                    window.overrideUserInterfaceStyle = style
                    phone.host.run(0.5)
                    let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                    }
                    keep(image, "\(name)-\(styleName)-\(sizeName)")
                }
            }
            XCTAssertTrue(phone.host.run(untilSettled: { phone.host.strings().contains(action) }), phone.host.text())
            draw("bill")
            try openSheet(action, on: phone)
            phone.host.run(0.5)
            // Half the screen, or all of it where the words need the room.
            let height = try XCTUnwrap(phone.sheet?.view).frame.height
            XCTAssertEqual(height > window.bounds.height * 0.8, size.isAccessibilityCategory, "\(height) of \(window.bounds.height)")
            draw("bill-with-sheet")
        }
    }

    // MARK: - Helpers

    /// What the app keeps on a phone: its settings, and the file of the waiting bill.
    private struct Storage {
        let defaults: UserDefaults
        let suite: String
        let directory: URL

        var waitingBill: PendingAppDeepLink { PendingAppDeepLink(directory: directory, defaults: defaults) }

        /// Every value kept, as text, but for the time the bill was saved.
        var kept: Set<String> {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            let files = names.compactMap { try? Data(contentsOf: directory.appendingPathComponent($0)) }
                .map { (try? JSONSerialization.jsonObject(with: $0) as? [String: Any]) ?? ["unreadable": $0] }
            return Set((files + [defaults.persistentDomain(forName: suite) ?? [:]]).flatMap { values in
                values.filter { $0.key != "savedAt" }.map { "\($0.value)" }
            })
        }
    }

    /// The signed-out app on the phone's screen, and what it keeps on the phone.
    @MainActor
    private struct Phone {
        let host: AccessibilityTreeText.Host
        let storage: Storage

        var waitingBill: PendingAppDeepLink { storage.waitingBill }
        var kept: Set<String> { storage.kept }
        var sheet: UIViewController? { host.window.rootViewController?.presentedViewController }
        var sheetStrings: [String] { sheet.map { host.strings(under: $0.view) } ?? [] }
        /// How many screens are on the stack, Sign in included.
        var stack: Int { host.navigationController?.viewControllers.count ?? 0 }
    }

    private func phone(
        _ server: PublicBillsServer? = nil,
        path: [SignedOutRoute] = [],
        link: String? = nil,
        mark: PhoneAgeMarkStore? = nil,
        size: UIContentSizeCategory = .large,
        storage: Storage? = nil
    ) throws -> Phone {
        let storage = try storage ?? phoneStorage()
        if let link { storage.waitingBill.save(link, waitingFor: .browse) }
        let store = BrowseStore(
            service: (server ?? self.server()).service(), ignoresSwitch: { false }, now: { BillboardTestBundle.pinnedCongressDate }
        )
        let user = UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = AccessibilityTreeText.Host(
            SignedOutView(store: store, path: path, phoneAgeMark: try mark ?? temporaryMark(), waitingBill: storage.waitingBill)
                .environmentObject(signedOut())
                .environmentObject(user),
            size: scene.screen.bounds.size,
            scene: scene
        )
        // On the window, as the phone's own setting is: a sheet doesn't take SwiftUI's from the page under it.
        host.window.traitOverrides.preferredContentSizeCategory = size
        host.run(0.5)
        return Phone(host: host, storage: storage)
    }

    /// A bill link opened while the app is up, as the app receives it.
    private func sendLink(_ guid: String, to phone: Phone) {
        phone.waitingBill.save(guid, waitingFor: .browse)
        // Without the guid the app under the tests, which hears this too, opens nothing.
        NotificationCenter.default.post(name: .billboardDidReceiveBillDeepLink, object: nil)
        phone.host.run(0.3)
    }

    private func signedOut() -> AuthManager {
        let auth = AuthManager(appAttest: FakeAppAttestManager())
        auth.cancelSignIn()
        return auth
    }

    private func server() -> PublicBillsServer {
        PublicBillsServer([
            "v1/index.json": .ok(Fixture.index()),
            "v1/\(Fixture.recentFile)": .ok(Fixture.file([
                Fixture.row(Self.guid, title: Self.title, updatedAt: "2026-11-19T15:00:00.000Z"),
                Fixture.row(Self.other, title: Self.otherTitle, updatedAt: "2026-11-18T15:00:00.000Z")
            ])),
            Self.guid: .ok(Fixture.bill(Self.guid, title: Self.title)),
            Self.other: .ok(Fixture.bill(Self.other, title: Self.otherTitle))
        ])
    }

    private func phoneStorage() throws -> Storage {
        let suite = "browse-to-account-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        return Storage(defaults: defaults, suite: suite, directory: directory)
    }

    private func temporaryMark() throws -> PhoneAgeMarkStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("age-mark-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return PhoneAgeMarkStore(directory: directory)
    }

    /// Taps `action` on the bill page, once it shows, and waits for the sheet.
    private func openSheet(_ action: String, on phone: Phone) throws {
        XCTAssertTrue(phone.host.run(untilSettled: { phone.host.strings().contains(action) }), phone.host.text())
        // The panel around the one Vote button has the same label.
        XCTAssertTrue(action == "Vote" ? phone.host.activate(identifier: BillVoteBarModel.compactIdentifier) : phone.host.activate(action), action)
        XCTAssertTrue(phone.host.run(until: { phone.sheetStrings.contains("Keep reading") }), "\(phone.sheetStrings)")
    }

    private func goBack(on phone: Phone, to words: String) throws {
        try XCTUnwrap(phone.host.navigationController).popViewController(animated: true)
        XCTAssertTrue(phone.host.run(untilSettled: { phone.host.strings().contains(words) }), phone.host.text())
    }

    /// "Where do you vote?" for `user`, ended with Skip for now.
    private func skipLocationSetup(_ user: UserStore, on storage: Storage) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        APIClient.$current.withValue(Self.offlineButForMe) {
            let host = AccessibilityTreeText.Host(
                NavigationStack { LocationSetupView(waitingBill: storage.waitingBill) }
                    .environmentObject(signedOut())
                    .environmentObject(user)
                    .defaultAppStorage(storage.defaults),
                size: scene.screen.bounds.size,
                settle: 0.5,
                scene: scene
            )
            defer { host.close() }
            XCTAssertTrue(host.activate(LocationEditorView.skipTitle), host.text())
        }
    }

    /// The bills the tabs' own router opens for `user` once the tabs are usable, by the rule the tabs use.
    private func openedByTheTabs(_ user: UserStore, on storage: Storage, votes: FakeBillVotesService) throws -> [String] {
        let scope = "browse-to-account-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let bills = BillsStore(bills: [], cacheScope: scope, service: FakeBillsService(), preferencesService: FakePreferencesService())
        let voteStore = BillVoteStore(cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)), service: votes)
        bills.connect(voteStore: voteStore)
        let isReady = DeepLinkGate.isReady(
            tabsInteractive: SkipLocationTests.screen(for: user) == .tabs,
            isCompletingOnboarding: user.isCompletingOnboarding,
            isProfileLoading: user.isLoading,
            isShowingTour: false,
            pendingAutoShowTour: storage.defaults.bool(forKey: ProductTutorialStorage.pendingAutoShowKey),
            replayTourRequested: false
        )
        let tabs = Tabs(bills: bills, votes: voteStore, isReady: isReady, waitingBill: storage.waitingBill)
        let host = AccessibilityTreeText.Host(tabs, settle: 0.5)
        defer { host.close() }
        host.run(until: { !tabs.opened.guids.isEmpty }, timeout: 2)
        return tabs.opened.guids
    }

    /// The Bills tab's stack under the tabs' router (`TabsBar`, which needs a live session).
    private struct Tabs: View {
        final class Opened {
            var guids: [String] = []
        }

        let bills: BillsStore
        let votes: BillVoteStore
        let isReady: Bool
        let waitingBill: PendingAppDeepLink
        let opened = Opened()
        @State private var path = NavigationPath()
        @State private var updatesPath = NavigationPath()
        @State private var profilePath = NavigationPath()

        var body: some View {
            NavigationStack(path: $path) {
                Text("Bills")
                    .navigationDestination(for: TabsBar.AppRoute.self) { route in
                        Text("A bill").onAppear {
                            if case .billDetail(let target) = route { opened.guids.append(target.guid) }
                        }
                    }
            }
            .modifier(PushDeepLinkRouter(
                billsStore: bills,
                billAlertsStore: BillAlertsStore(alerts: []),
                readState: AppReadState(scope: .user("browse-to-account-tests"), store: InMemoryReadStateStore()),
                appState: AppState(),
                voteStore: votes,
                billBoardPath: $path,
                updatesPath: $updatesPath,
                profilePath: $profilePath,
                isReadyForDeepLinks: isReady,
                onCacheRestoreReady: {},
                onOpenWeeklyBriefFromPush: {},
                waitingBill: waitingBill
            ))
        }
    }
}
