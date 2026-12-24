import Amplify
import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// "Skip for now" on "Where do you vote?" (UX-40): it opens the tabs and starts the tour as a saved district does, this
/// account is not asked again on this device, and one reminder shows on Bills after the first vote, never together with
/// the topic prompt. What the other screens show is `SkippedLocationScreensTests`'.
@MainActor
final class SkipLocationTests: XCTestCase {
    // MARK: - The flag

    func testTheSkipIsKeptPerAccount() throws {
        let suite = "skip-location-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertNil(FirstRunStorage.locationSkip(userID: "user-a", defaults: defaults))
        FirstRunStorage.setLocationSkip(.skipped, userID: "user-a", defaults: defaults)
        XCTAssertEqual(FirstRunStorage.locationSkip(userID: "user-a", defaults: defaults), .skipped)
        XCTAssertNil(FirstRunStorage.locationSkip(userID: "user-b", defaults: defaults), "another account on this phone")
        XCTAssertEqual(defaults.string(forKey: "BillBoard.locationSkip.v1.user-a"), "skipped", "kept across launches under this name")

        // No account, no flag: one under an empty ID would be everybody's.
        FirstRunStorage.setLocationSkip(.skipped, userID: " ", defaults: defaults)
        XCTAssertNil(FirstRunStorage.locationSkip(userID: " ", defaults: defaults))
        XCTAssertNil(defaults.object(forKey: "BillBoard.locationSkip.v1. "))
    }

    // MARK: - The gate

    /// Both of the gate's location checks leave a skipped account in the tabs; everything before them still comes first.
    func testBothGateChecksRespectTheSkip() {
        func gate(skipped: Bool, requiresAdult: Bool = false, underage: Bool = false, setup: Bool = true, completing: Bool = false, refreshed: Bool = true) -> SignedInGate.Screen {
            SignedInGate(
                hasRefreshedOnce: refreshed,
                requiresAdultAnswer: requiresAdult,
                hasStoredAdultAnswer: requiresAdult,
                adultAnswerRetry: .finished,
                isUnderageBlocked: underage,
                shouldShowLocationSetup: setup,
                isCompletingLocationSetup: completing,
                lacksLocation: true,
                hasSkippedLocation: skipped
            ).screen
        }
        XCTAssertEqual(gate(skipped: false), .locationSetup)
        XCTAssertEqual(gate(skipped: true), .tabs)
        // The check for an account whose sign-up age answer has not reached the server.
        XCTAssertEqual(gate(skipped: false, requiresAdult: true, setup: false), .locationSetup)
        XCTAssertEqual(gate(skipped: true, requiresAdult: true, setup: false), .tabs)

        XCTAssertEqual(gate(skipped: true, refreshed: false), .loading)
        XCTAssertEqual(gate(skipped: true, underage: true), .ageGate)
        XCTAssertEqual(gate(skipped: true, completing: true), .locationSetup, "a setup on screen holds itself until it says it is done")
    }

    /// The root's gate for a new account whose sign-up age answer has not reached the server, so its writes look
    /// disallowed: it is asked "Where do you vote?" too, and Skip for now opens its tabs.
    func testAnAccountWhoseAgeAnswerIsStillWaitingCanSkip() throws {
        let user = try loadedUser(adultStatus: "unknown")
        func screen() -> SignedInGate.Screen {
            SignedInGate(userStore: user, hasStoredAdultAnswer: true, adultAnswerRetry: .finished).screen
        }
        XCTAssertTrue(user.requiresAdultAttestation, "precondition")
        XCTAssertFalse(user.shouldShowOnboarding, "precondition: only the gate's second check asks")
        XCTAssertEqual(screen(), .locationSetup)
        user.setCompletingOnboarding(true)

        user.skipLocationSetup()
        XCTAssertEqual(screen(), .tabs)
    }

    /// Skip opens the tabs at once, though the setup screen was holding itself, and at the next launch, from the profile
    /// saved on the device and after the refresh. Nothing is sent.
    func testSkippingOpensTheTabsNowAndAtTheNextLaunch() throws {
        let preferences = StaticPreferencesService(items: [])
        let user = try loadedUser(preferences: preferences)
        XCTAssertEqual(Self.screen(for: user), .locationSetup)
        user.setCompletingOnboarding(true)

        user.skipLocationSetup()
        XCTAssertFalse(user.isCompletingOnboarding, "the hold is released")
        XCTAssertEqual(Self.screen(for: user), .tabs)
        XCTAssertTrue(user.lacksLocationAfterRefresh, "the location is still missing")
        XCTAssertEqual(preferences.putCalls.count, 0)

        let relaunched = UserStore(preferencesService: preferences, congressService: FakeCongressService())
        relaunched.prepareForRefreshBootstrap()
        relaunched.hydrateCachedProfileIfAvailable(userId: user.profile.id)
        XCTAssertEqual(Self.screen(for: relaunched), .tabs, "from the saved profile")
        try load(relaunched, userId: user.profile.id)
        XCTAssertEqual(Self.screen(for: relaunched), .tabs, "after the refresh")
    }

    /// Two accounts on one phone: the second is asked although the first skipped, and the first is still not asked when
    /// it signs in again.
    func testAnotherAccountOnThisPhoneIsStillAsked() throws {
        let user = try loadedUser()
        let first = user.profile.id
        user.skipLocationSetup()

        user.clearForSignOut()
        XCTAssertNil(user.locationSkip, "signed out")
        let second = Self.newUserID()
        forget(second)
        try load(user, userId: second)
        XCTAssertNil(user.locationSkip)
        XCTAssertEqual(Self.screen(for: user), .locationSetup)

        user.clearForSignOut()
        try load(user, userId: first)
        XCTAssertEqual(user.locationSkip, .skipped)
        XCTAssertEqual(Self.screen(for: user), .tabs)
    }

    // MARK: - An account with a location

    /// It never sees the setup or the reminder: not after votes, nor with a skip left from before it had a location.
    func testAnAccountWithALocationSeesNoneOfThis() throws {
        let user = try loadedUser(state: "VA", district: "11")
        XCTAssertEqual(Self.screen(for: user), .tabs)
        XCTAssertTrue(asksForTopics(user), "precondition: the vote's other request is unchanged")
        user.updateLocationReminder(isTopicPromptUp: false)
        XCTAssertNil(user.locationSkip, "it never skipped, so a vote starts nothing")
        XCTAssertFalse(user.showsLocationReminder)

        user.skipLocationSetup()
        XCTAssertFalse(asksForTopics(user))
        XCTAssertEqual(user.locationSkip, .reminding, "precondition: a skip left from before")
        XCTAssertFalse(user.showsLocationReminder)
    }

    // MARK: - The reminder

    /// After a vote it shows, but not while the topic prompt is up. Not now is final.
    func testTheReminderWaitsWhileTheTopicPromptIsUp() {
        let cases: [(LocationSkip?, isTopicPromptUp: Bool, LocationSkip?)] = [
            (nil, false, nil), (nil, true, nil),
            (.skipped, true, .skipped), (.skipped, false, .reminding),
            (.reminding, true, .skipped), (.reminding, false, .reminding),
            (.reminded, true, .reminded), (.reminded, false, .reminded)
        ]
        for (skip, isTopicPromptUp, next) in cases {
            XCTAssertEqual(LocationReminderPolicy.skip(skip, isTopicPromptUp: isTopicPromptUp), next, "\(String(describing: skip)), \(isTopicPromptUp)")
        }
    }

    /// The first vote brings the reminder. An account that follows no topics gets the topic prompt from that vote first,
    /// and the reminder once the prompt has closed; one that follows a topic gets the reminder at once.
    func testTheFirstVoteBringsTheReminderNeverTogetherWithTheTopicPrompt() throws {
        for topics in [[], [SubscriptionsConfig.subHousing]] {
            let user = try loadedUser(preferences: StaticPreferencesService(items: PreferencesMutations.categoryItems(for: topics)))
            user.skipLocationSetup()
            XCTAssertFalse(user.showsLocationReminder, "not before a vote")

            XCTAssertEqual(asksForTopics(user), topics.isEmpty)
            if topics.isEmpty {
                XCTAssertFalse(user.showsLocationReminder, "the prompt is up")
                user.updateLocationReminder(isTopicPromptUp: false)
            }
            XCTAssertTrue(user.showsLocationReminder)
            XCTAssertFalse(asksForTopics(user), "a second vote asks for no topics")
            XCTAssertTrue(user.showsLocationReminder, "and leaves the reminder up")

            user.endLocationReminder()
            XCTAssertFalse(asksForTopics(user))
            XCTAssertFalse(user.showsLocationReminder, "Not now is final")
            XCTAssertEqual(FirstRunStorage.locationSkip(userID: user.profile.id), .reminded, "and kept")
            XCTAssertEqual(Self.screen(for: user), .tabs, "and does not bring the setup back")
        }
    }

    /// A vote during the tour brings no topic prompt, so the reminder needs no wait. The next vote does bring the prompt,
    /// and the reminder makes room for it.
    func testTheReminderMakesRoomForALaterTopicPrompt() throws {
        let user = try loadedUser()
        user.skipLocationSetup()
        XCTAssertFalse(asksForTopics(user, isShowingTour: true))
        XCTAssertTrue(user.showsLocationReminder)
        XCTAssertTrue(asksForTopics(user))
        XCTAssertFalse(user.showsLocationReminder)
    }

    /// A vote whose write ended after another account signed in is not that account's: it asks this one for nothing.
    func testAnotherAccountsVoteBringsNoReminder() throws {
        let user = try loadedUser()
        user.skipLocationSetup()
        XCTAssertFalse(asksForTopics(user, votedBy: "someone-else"))
        XCTAssertFalse(user.showsLocationReminder)
        XCTAssertFalse(FirstRunStorage.topicPromptShown(userID: user.profile.id))
    }

    /// The real topic prompt in a sheet, as the tabs present it: the reminder comes only once the sheet is gone, whether
    /// Not now closed it or UIKit took it down, which is how a swipe ends it (no swipe is made here).
    func testTheReminderFollowsTheTopicPromptHoweverItCloses() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for closing in ["Not now", "taken down by UIKit"] {
            let user = try loadedUser()
            user.skipLocationSetup()
            XCTAssertTrue(asksForTopics(user), "precondition")
            APIClient.$current.withValue(Self.offlineButForMe) {
                let host = AccessibilityTreeText.Host(TopicPromptSheet().environmentObject(user), size: scene.screen.bounds.size, settle: 0.5, scene: scene)
                defer { host.close() }
                let sheet = { host.window.rootViewController?.presentedViewController }
                XCTAssertTrue(host.run(until: { sheet().map { host.strings(under: $0.view).contains("Not now") } == true }), "\(closing): the prompt is up")
                XCTAssertEqual(user.locationSkip, .skipped, "\(closing): not while it is")

                if closing == "Not now" {
                    XCTAssertTrue(host.activate("Not now", under: sheet()?.view))
                } else {
                    sheet()?.dismiss(animated: true)
                }
                XCTAssertTrue(host.run(until: { user.showsLocationReminder }), closing)
                XCTAssertNil(sheet(), closing)
            }
        }
    }

    // MARK: - The setup screen

    /// The real setup screen under the root's gate: Skip for now takes it down, asks for the tour, and starts it once the
    /// tabs are usable, with links waiting for the tour's end as they do after a saved district.
    func testSkipForNowLeavesTheSetupScreenAndStartsTheTour() throws {
        let suite = "skip-location-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let auth = AuthManager()
        auth.cancelSignIn()
        let user = try loadedUser()
        // On the phone's scene, as the app's window is: off a scene UIKit keeps a removed screen's text fields.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        APIClient.$current.withValue(Self.offlineButForMe) {
            let host = AccessibilityTreeText.Host(
                Root().environmentObject(auth).environmentObject(user).defaultAppStorage(defaults),
                size: scene.screen.bounds.size,
                settle: 0.5,
                scene: scene
            )
            defer { host.close() }
            XCTAssertTrue(host.text().contains("Where do you vote?"), host.text())
            XCTAssertTrue(user.isCompletingOnboarding, "precondition: the screen holds itself")
            XCTAssertFalse(defaults.bool(forKey: ProductTutorialStorage.pendingAutoShowKey))

            XCTAssertTrue(host.activate(LocationEditorView.skipTitle), host.text())
            XCTAssertTrue(host.run(until: { host.text().contains(Root.tabs) }), host.text())
            host.run(0.5) // the setup's own tasks end without taking the screen back
            XCTAssertEqual(host.text(), Root.tabs)
        }
        XCTAssertFalse(user.isCompletingOnboarding)
        XCTAssertEqual(user.locationSkip, .skipped)

        let pending = defaults.bool(forKey: ProductTutorialStorage.pendingAutoShowKey)
        let tabsAreUsable = Self.screen(for: user) == .tabs
        XCTAssertTrue(ProductTutorialPolicy.shouldBegin(isShowing: false, pendingAutoShow: pending, replayRequested: false, canPresent: tabsAreUsable))
        func linksOpen(pendingTour: Bool) -> Bool {
            DeepLinkGate.isReady(
                tabsInteractive: tabsAreUsable, isCompletingOnboarding: user.isCompletingOnboarding, isProfileLoading: user.isLoading,
                isShowingTour: false, pendingAutoShowTour: pendingTour, replayTourRequested: false
            )
        }
        XCTAssertFalse(linksOpen(pendingTour: pending))
        XCTAssertTrue(linksOpen(pendingTour: false), "once the tour is over")
    }

    /// Setup's form has Skip for now in both of its modes, after its note and on a row clear of Sign out. Profile's
    /// editor and the success panel have neither.
    func testSkipForNowIsOnTheSetupFormOnly() throws {
        let user = UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())
        func host(_ editor: LocationEditorView, size: DynamicTypeSize = .large) -> AccessibilityTreeText.Host {
            AccessibilityTreeText.Host(
                NavigationStack { editor }.environmentObject(user).environment(\.dynamicTypeSize, size),
                size: CGSize(width: 375, height: 4000),
                settle: 0.3
            )
        }
        let onSkip = {}
        for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            let setup = host(LocationEditorView(context: .setup, congressService: FakeCongressService(), onSkip: onSkip, onSignOut: {}) { _ in }, size: size)
            defer { setup.close() }
            for mode in ["address", "choose your district"] {
                let strings = setup.strings()
                let note = try XCTUnwrap(strings.firstIndex(of: LocationEditorView.skipNote), "\(size), \(mode): \(setup.text())")
                let skip = try XCTUnwrap(strings.firstIndex(of: "Skip for now"), "\(size), \(mode): \(setup.text())")
                XCTAssertEqual(skip, note + 1, "\(size), \(mode): the note is read right before the button")
                XCTAssertEqual(setup.identifier(of: "Skip for now"), "setup.skip")
                let row = try XCTUnwrap(setup.frame(of: "Skip for now"))
                let signOut = try XCTUnwrap(setup.frame(of: "Sign out"))
                XCTAssertGreaterThanOrEqual(signOut.midY - row.midY, 44, "\(size), \(mode): the two 44 pt targets overlap")
                XCTAssertLessThanOrEqual(row.maxX, 375)
                setup.activate("Don't want to share your address? Choose your district", settle: 0.4)
            }
        }

        let profile = host(LocationEditorView(context: .profile, congressService: FakeCongressService()) { _ in })
        defer { profile.close() }
        XCTAssertFalse(profile.text().contains("Skip for now"), profile.text())
        let saved = host(LocationEditorView(
            context: .setup, congressService: FakeCongressService(), onSkip: onSkip, onSignOut: {}, savedResult: Self.savedDistrict
        ) { _ in })
        defer { saved.close() }
        XCTAssertEqual(saved.identifier(of: "Continue"), "location.continue", saved.text())
        XCTAssertFalse(saved.text().contains("Skip for now"), saved.text())
        XCTAssertFalse(saved.text().contains(LocationEditorView.skipNote), saved.text())
    }

    /// While a district is being saved Skip for now takes no taps, as the form's other controls; after a save that
    /// fails it does again, so nobody is held there.
    func testSkipForNowWaitsForASaveUnderWay() throws {
        let user = UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())
        let save = CancellableGate()
        var form = LocationForm()
        form.state = "VA"
        form.district = "11"
        var skips = 0
        let editor = LocationEditorView(
            context: .setup, congressService: FakeCongressService(), onSkip: { skips += 1 }, form: form,
            saveChosenLocation: { _, _ in
                try await save.wait()
                throw URLError(.notConnectedToInternet)
            }
        ) { _ in }
        let host = AccessibilityTreeText.Host(NavigationStack { editor }.environmentObject(user), settle: 0.3)
        defer { host.close() }
        XCTAssertTrue(host.activate("Don't want to share your address? Choose your district", settle: 0.4), host.text())
        XCTAssertTrue(host.activate("Continue"), host.text())
        XCTAssertTrue(host.run(until: { host.traits(of: "Skip for now")?.contains(.notEnabled) == true }), host.text())

        save.open()
        XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "location.error") != nil }), host.text())
        XCTAssertEqual(host.traits(of: "Skip for now")?.contains(.notEnabled), false)
        XCTAssertTrue(host.activate("Skip for now"))
        XCTAssertEqual(skips, 1)
    }

    // MARK: - The card on Bills

    /// The real Bills tab for someone who skipped: the starter banner alone before the reminder is due, the reminder in
    /// its place after, whose button asks for the location editor. Not now brings the banner back.
    func testTheReminderStandsInForTheStarterBannerOnBills() throws {
        let user = try loadedUser()
        user.skipLocationSetup()
        let requests = LocationEditorRequests()
        defer { requests.stop() }
        try withBillsTab(user) { host in
            XCTAssertTrue(host.text().contains("This week in Congress."), host.text())
            XCTAssertFalse(host.text().contains(LocationReminderCard.message), host.text())

            user.updateLocationReminder(isTopicPromptUp: false)
            XCTAssertTrue(host.run(until: { host.text().contains(LocationReminderCard.message) }), host.text())
            host.run(0.4)
            XCTAssertFalse(host.text().contains("This week in Congress."), "one request at a time: \(host.text())")
            XCTAssertTrue(host.activate("Add where you vote"), host.text())
            XCTAssertEqual(requests.count, 1)
            XCTAssertTrue(host.text().contains(LocationReminderCard.message), "it stays until a location is saved or Not now")

            // At a launch: neither while the profile refreshes, so the banner does not flash before the reminder.
            user.prepareForRefreshBootstrap()
            XCTAssertTrue(host.run(until: { !host.text().contains(LocationReminderCard.message) }), host.text())
            XCTAssertFalse(host.text().contains("This week in Congress."), host.text())
            try load(user, userId: user.profile.id)
            XCTAssertTrue(host.run(until: { host.text().contains(LocationReminderCard.message) }), host.text())

            XCTAssertTrue(host.activate("Not now"), host.text())
            XCTAssertTrue(host.run(until: { !host.text().contains(LocationReminderCard.message) }), host.text())
            XCTAssertTrue(host.run(until: { host.text().contains("This week in Congress.") }), host.text())
        }
        XCTAssertEqual(user.locationSkip, .reminded)
    }

    /// Saving a location takes the reminder down.
    func testTheReminderGoesOnceThereIsALocation() throws {
        let user = try loadedUser()
        user.skipLocationSetup()
        user.updateLocationReminder(isTopicPromptUp: false)
        try withBillsTab(user) { host in
            XCTAssertTrue(host.text().contains(LocationReminderCard.message), host.text())
            try load(user, userId: user.profile.id, state: "VA", district: "11")
            XCTAssertTrue(host.run(until: { !host.text().contains(LocationReminderCard.message) }), host.text())
        }
    }

    /// The card's words, ids and header at every size, inside a 375 pt phone's gutters, with its two targets apart.
    func testTheReminderCardReadsAndFitsAtEverySize() throws {
        XCTAssertEqual(LocationReminderCard.message, "See how your state and district voted, and who represents you.")
        let width = 375 - 2 * BillboardStyle.Space.l
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            let host = AccessibilityTreeText.Host(
                LocationReminderCard(onAdd: {}, onNotNow: {}).frame(width: width).environment(\.dynamicTypeSize, size),
                size: CGSize(width: width, height: 1600)
            )
            defer { host.close() }
            XCTAssertEqual(host.strings(), [LocationReminderCard.message, "Add where you vote", "Not now"], "\(size)")
            XCTAssertEqual(host.traits(of: LocationReminderCard.message)?.contains(.header), true)
            XCTAssertEqual(host.identifier(of: "Add where you vote"), "home.locationReminder.add")
            XCTAssertEqual(host.identifier(of: "Not now"), "home.locationReminder.notNow")
            let add = try XCTUnwrap(host.frame(of: "Add where you vote"))
            let notNow = try XCTUnwrap(host.frame(of: "Not now"))
            for frame in [add, notNow] {
                XCTAssertGreaterThanOrEqual(frame.minX, -0.5, "\(size): \(frame)")
                XCTAssertLessThanOrEqual(frame.maxX, width + 0.5, "\(size): \(frame)")
            }
            XCTAssertFalse(add.intersects(notNow), "\(size): \(add), \(notNow)")
            if size.isAccessibilitySize {
                XCTAssertGreaterThanOrEqual(notNow.minY, add.maxY - 0.5, "\(size): one under the other")
            }
        }
    }

    /// The setup form, the card and the bill page's two address links, drawn in light and dark at the default size, AX3
    /// and AX5, for review. At AX5 only the form's end is drawn, where Skip for now is: the whole form is taller than one
    /// window can draw, and came out blank.
    func testSkipForNowAndTheReminderRender() throws {
        let user = UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())
        for (styleName, scheme, style) in [("light", ColorScheme.light, UIUserInterfaceStyle.light), ("dark", .dark, .dark)] {
            for (sizeName, size, height) in [("default", DynamicTypeSize.large, CGFloat(900)), ("AX3", .accessibility3, 2200), ("AX5", .accessibility5, 1400)] {
                let form = LocationEditorView(context: .setup, congressService: FakeCongressService(), onSkip: {}, onSignOut: {}) { _ in }
                    .environmentObject(user)
                    .defaultScrollAnchor(size == .accessibility5 ? .bottom : .top)
                let card = LocationReminderCard(onAdd: {}, onNotNow: {})
                    .padding(BillboardStyle.Space.l)
                    .background(BillboardColors.background)
                let links = VStack(alignment: .leading, spacing: 0) {
                    ForEach([VoteResultsFormatting.addressForStateText, AfterVoteCopy.addAddress], id: \.self) { AddAddressLink(text: $0, identifier: $0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(BillboardStyle.Space.l)
                .background(BillboardColors.background)
                let screens: [(String, AnyView, CGFloat?)] = [
                    ("skip-for-now", AnyView(form), height), ("location-reminder", AnyView(card), nil), ("add-address-links", AnyView(links), nil)
                ]
                for (name, view, height) in screens {
                    let image = try HostedRender.image(
                        view.environment(\.colorScheme, scheme).environment(\.dynamicTypeSize, size),
                        width: 375, height: height, style: style
                    )
                    let attachment = XCTAttachment(image: UIImage(cgImage: image))
                    attachment.name = "\(name)-\(styleName)-\(sizeName)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                    // The app's paper in the bottom corner, in this appearance: a blank drawing is white.
                    let corner = try SlipPixels.pixel(of: image, x: image.width - 3, y: image.height - 3)
                    let paper = scheme == .dark ? BillboardPalette.background.dark : BillboardPalette.background.light
                    XCTAssertEqual(corner.red, paper.red, accuracy: 0.02, attachment.name ?? "")
                    XCTAssertEqual(corner.blue, paper.blue, accuracy: 0.02, attachment.name ?? "")
                }
            }
        }
    }

    // MARK: - Helpers

    /// The root's layers (`RootView`, which needs a live session): the tabs, hidden until they are usable, under the setup
    /// screen.
    private struct Root: View {
        static let tabs = "The tabs"
        @EnvironmentObject private var userStore: UserStore

        var body: some View {
            let screen = SkipLocationTests.screen(for: userStore)
            ZStack {
                Text(Self.tabs)
                    .opacity(screen == .tabs ? 1 : 0)
                    .accessibilityHidden(screen != .tabs)
                if screen == .locationSetup {
                    NavigationStack { LocationSetupView(waitingBill: PendingAppDeepLink(directory: nil)) }
                }
            }
        }
    }

    /// The tabs' sheet with the topic prompt (`TabsBar`, which needs every store).
    private struct TopicPromptSheet: View {
        @State private var isUp = true

        var body: some View {
            Text("Bills")
                .sheet(isPresented: $isUp) {
                    FirstVoteTopicPrompt(seedBill: nil) { isUp = false }
                }
        }
    }

    /// What the root shows for `user`, whose age answer the server has (`RootView` builds the same gate).
    static func screen(for user: UserStore) -> SignedInGate.Screen {
        SignedInGate(userStore: user, hasStoredAdultAnswer: false, adultAnswerRetry: .finished).screen
    }

    /// A bill page of `user`'s ended after a saved vote, over tabs in use: whether the topic prompt shows now.
    private func asksForTopics(_ user: UserStore, votedBy userID: String? = nil, isShowingTour: Bool = false) -> Bool {
        user.asksForTopics(
            afterVote: .init(userID: userID ?? user.profile.id, votedGUID: nil),
            isInteractive: true, isShowingTour: isShowingTour, isSheetUp: false
        )
    }

    /// Runs `body` with the real Bills tab for `user` on the screen, over an empty list.
    private func withBillsTab(_ user: UserStore, _ body: (AccessibilityTreeText.Host) throws -> Void) throws {
        let scope = "skip-location-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let billsStore = BillsStore(bills: [], cacheScope: scope, service: FakeBillsService(), preferencesService: FakePreferencesService())
        let voteStore = BillVoteStore(cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)), service: FakeBillVotesService())
        billsStore.connect(voteStore: voteStore)
        let appState = AppState()
        appState.hasCompletedHomeQueueReconciliation = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        try APIClient.$current.withValue(Self.offlineButForMe) {
            let host = AccessibilityTreeText.Host(
                NavigationStack { BillBoardTab() }
                    .environmentObject(AppReadState(scope: .user(scope), store: InMemoryReadStateStore()))
                    .environmentObject(billsStore)
                    .environmentObject(appState)
                    .environmentObject(user)
                    .environmentObject(voteStore)
                    .environmentObject(BillAlertsStore(alerts: [])),
                size: scene.screen.bounds.size,
                settle: 0.8,
                scene: scene
            )
            defer { host.close() }
            try body(host)
        }
    }

    /// VA-11 chosen on the form, with no representatives loaded.
    private static let savedDistrict = LocationEditorResult(
        state: "VA",
        district: "11",
        method: .chosenDistrict,
        verification: DistrictVerificationStatus(
            verified: false, status: "self_attested", method: DistrictVerificationStatus.methodManualStateDistrict, verifiedAt: nil,
            resolved: DistrictVerificationResolved(state: "VA", districtId: "11"), signals: nil, repsSignalEligible: nil, nextStep: nil
        ),
        representatives: [],
        followedRepresentatives: false
    )
}

/// Counts the requests for the tabs' location editor (`.billboardRequestLocationEditor`).
@MainActor
final class LocationEditorRequests {
    private(set) var count = 0
    private var observer: (any NSObjectProtocol)?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .billboardRequestLocationEditor, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.count += 1 }
        }
    }

    /// Ends the count. The test host is the app itself: signed in, its own tabs open the editor for the same requests, so
    /// it is taken down again.
    func stop() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for root in scene.windows.compactMap(\.rootViewController) where root.presentedViewController != nil {
                root.dismiss(animated: false)
            }
        }
    }
}

extension XCTestCase {
    /// `GET /me` for an attested adult; every other request fails as offline.
    @MainActor
    static var offlineButForMe: APIClient { offline() }

    /// The same with another age status, or for an account for ages 13 to 17. `hold` keeps every answer until it opens.
    @MainActor
    static func offline(
        butForMeWith adultStatus: String = "attested_adult",
        isAges13To17: Bool = false,
        hold: CancellableGate? = nil
    ) -> APIClient {
        let me = isAges13To17
            ? #"{"adultStatus":"self_reported_under18","adultStatusSetAt":"2027-03-02T15:00:00.000Z","ageGroup":"13_17","deletionStatus":"not_requested","canWrite":true}"#
            : #"{"adultStatus":"\#(adultStatus)","deletionStatus":"not_requested","canWrite":\#(adultStatus == "attested_adult")}"#
        return APIClient(transport: { request in
            try await hold?.wait()
            guard await request.path == "me" else { throw URLError(.notConnectedToInternet) }
            return Data(me.utf8)
        })
    }

    @MainActor
    static func newUserID() -> String {
        "skip-location-tests-\(UUID().uuidString)"
    }

    /// A user store for a new account whose profile has loaded, with this state and district (none by default). What it
    /// keeps on the device is removed in teardown.
    @MainActor
    func loadedUser(
        state: String? = nil,
        district: String? = nil,
        preferences: (any PreferencesServicing)? = nil,
        adultStatus: String = "attested_adult",
        isAges13To17: Bool = false
    ) throws -> UserStore {
        let userId = Self.newUserID()
        forget(userId)
        let store = UserStore(preferencesService: preferences ?? StaticPreferencesService(items: []), congressService: FakeCongressService())
        try load(store, userId: userId, state: state, district: district, adultStatus: adultStatus, isAges13To17: isAges13To17)
        return store
    }

    /// The account's refresh at launch, as the root runs it; `client` answers it in place of the account's own `GET /me`.
    @MainActor
    func load(
        _ store: UserStore,
        userId: String,
        state: String? = nil,
        district: String? = nil,
        adultStatus: String = "attested_adult",
        isAges13To17: Bool = false,
        client: APIClient? = nil
    ) throws {
        let attributes = [
            state.map { AuthUserAttribute(.custom("state"), value: $0) },
            district.map { AuthUserAttribute(.custom("district"), value: $0) }
        ].compactMap { $0 }
        let loaded = expectation(description: "the refresh ended")
        Task { @MainActor in
            await APIClient.$current.withValue(client ?? Self.offline(butForMeWith: adultStatus, isAges13To17: isAges13To17)) {
                await store.refresh(userId: userId, attributes: attributes)
            }
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 10)
        XCTAssertTrue(store.hasRefreshedOnce, "precondition: the refresh finished")
    }

    /// Removes what `userId` keeps on the device once the test ends.
    @MainActor
    func forget(_ userId: String) {
        addTeardownBlock { @MainActor in
            UserStore.clearCachedProfile(userId: userId)
            UserDefaults.standard.removeObject(forKey: "\(AccountComplianceStorage.cachedAdultStatusKeyPrefix)\(userId)")
            UserDefaults.standard.removeObject(forKey: FirstRunStorage.locationSkipPrefix + userId)
            UserDefaults.standard.removeObject(forKey: FirstRunStorage.topicPromptShownKey(userID: userId))
        }
    }
}
