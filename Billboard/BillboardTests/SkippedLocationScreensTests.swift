import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// What someone who chose "Skip for now" (UX-40) sees on each screen that uses a location, on the real screens: every
/// one says what is missing, and the rest of the screen is there. How Congress voted and What happens next are read on
/// the bill page in `BillDetailRenderTests`.
@MainActor
final class SkippedLocationScreensTests: XCTestCase {
    private func skippedUser(preferences: (any PreferencesServicing)? = nil) throws -> UserStore {
        let user = try loadedUser(preferences: preferences)
        user.skipLocationSetup()
        XCTAssertEqual(SkipLocationTests.screen(for: user), .tabs, "precondition: in the tabs with no location")
        return user
    }

    // MARK: - Congress

    /// Your representatives and the My state filter each ask for an address with a button; search finds every member.
    func testTheCongressTabAsksForAnAddress() throws {
        let user = try skippedUser()
        let requests = LocationEditorRequests()
        defer { requests.stop() }
        for filter in [CongressMemberFilter.all, .myState] {
            let congress = FakeCongressService()
            congress.cachedManifest = [Self.member("K000384", "Tim Kaine", chamber: "Senate"), Self.member("W000831", "James R. Walkinshaw", chamber: "House", district: "11")]
            congress.cacheIsFresh = true
            let scope = "skipped-location-tests-\(UUID().uuidString)"
            addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
            let view = NavigationStack {
                CongressTab(isActive: true, search: .constant(CongressSearchState(text: filter == .all ? "Kaine" : "", filter: filter)))
            }
            .environmentObject(CongressMembersManifestStore(service: congress))
            .environmentObject(AppState())
            .environmentObject(user)
            .environmentObject(BillsStore(bills: [], cacheScope: scope, service: FakeBillsService(), preferencesService: FakePreferencesService()))
            let host = AccessibilityTreeText.Host(view, size: CGSize(width: 390, height: 4000), settle: 0.5)
            defer { host.close() }
            let before = requests.count

            XCTAssertTrue(host.text().contains(YourRepresentativesContent.needsLocationText), host.text())
            XCTAssertTrue(host.activate(identifier: "congress.representatives.addAddress"), host.text())
            XCTAssertEqual(requests.count, before + 1)
            if filter == .all {
                XCTAssertTrue(host.label(ofIdentifier: "congress.search.member.0")?.contains("Tim Kaine") == true, host.text())
            } else {
                XCTAssertTrue(host.text().contains("Add your address to see the members from your state."), host.text())
                XCTAssertTrue(host.activate(identifier: "congress.search.addAddress"), host.text())
                XCTAssertEqual(requests.count, before + 2)
            }
        }
    }

    /// The full list of members asks under Mine too, whether or not the members could be loaded.
    func testTheListOfMembersAsksForAnAddressUnderMine() throws {
        let user = try skippedUser()
        let requests = LocationEditorRequests()
        defer { requests.stop() }
        APIClient.$current.withValue(Self.offlineButForMe) {
            let host = AccessibilityTreeText.Host(
                NavigationStack { CongressMembersDirectoryView(initialSelection: .myReps) }.environmentObject(user),
                size: CGSize(width: 390, height: 1200),
                settle: 0.5
            )
            defer { host.close() }
            XCTAssertTrue(host.run(until: { host.text().contains(YourRepresentativesContent.needsLocationText) }), host.text())
            XCTAssertTrue(host.activate(identifier: "congress.directory.addAddress"), host.text())
        }
        XCTAssertEqual(requests.count, 1)
    }

    // MARK: - Results and the map

    /// Results count everyone and verified voters; the state and district line asks for an address with a button. The map
    /// draws the nation, and its own-state side says what is missing in a link that asks for the same editor.
    func testResultsAndTheMapShowTheNationAndAskForAnAddress() throws {
        let user = try skippedUser()
        let requests = LocationEditorRequests()
        defer { requests.stop() }
        let stats = try VoteResultsFormattingTests.stats(
            totals: VoteResultsFormattingTests.totals(yea: 706, nay: 451, abstain: 127, yeaPct: 61.0),
            comparison: #"{"allUsers":{"votes":1284,"yea":706,"nay":451,"abstain":127,"decisionVotes":1157,"yeaPct":61.0},"verified":{"votes":383,"yea":241,"nay":142,"abstain":0,"decisionVotes":383,"yeaPct":62.9},"verifiedWithheld":false,"minDecisionVotes":5}"#,
            byState: ["VA": VoteResultsFormattingTests.totals(yea: 38, nay: 29, abstain: 2, yeaPct: 56.7)]
        )
        let host = AccessibilityTreeText.Host(
            BillResultsSection(
                billStats: stats,
                isLoadingBillStats: false,
                billStatsError: nil,
                userStateCode: user.profile.state,
                userDistrictValue: user.profile.district,
                congress: 119,
                yourVote: .yea
            ),
            settle: 0.5
        )
        defer { host.close() }
        XCTAssertEqual(host.label(ofIdentifier: "bill.results.everyone"), "Everyone: 61 percent Yea, 39 percent Nay, 1157 Yea or Nay votes. You voted Yea.")
        XCTAssertNil(host.label(ofIdentifier: "bill.results.local"), "no state or district line: \(host.text())")
        XCTAssertTrue(host.text().contains(VoteResultsFormatting.seeStateAndDistrictText), host.text())
        XCTAssertTrue(host.activate(identifier: "bill.results.addAddress"), host.text())
        XCTAssertEqual(requests.count, 1)

        XCTAssertTrue(host.run(until: { host.text().contains("Map of verified voters by state") }), host.text())
        XCTAssertFalse(host.text().contains("dashed outline"), "no state is outlined as theirs: \(host.text())")
        XCTAssertFalse(host.text().contains(VoteResultsFormatting.addressForStateText), host.text())
        let level = try XCTUnwrap(Self.segmentedControl(in: host.window), "the map's National / Your state control")
        XCTAssertEqual(level.titleForSegment(at: 1), "Your state")
        level.selectedSegmentIndex = 1
        level.sendActions(for: .valueChanged)
        XCTAssertTrue(host.run(until: { host.text().contains(VoteResultsFormatting.addressForStateText) }), host.text())
        XCTAssertEqual(host.traits(of: VoteResultsFormatting.addressForStateText)?.contains(.button), true)
        XCTAssertTrue(host.activate(identifier: "bill.results.mapAddAddress"), host.text())
        XCTAssertEqual(requests.count, 2)
    }

    // MARK: - Profile and notifications

    /// Where you vote says what is missing, and Add opens the editor, which has no Skip for now of its own. The sections
    /// under it, Notifications among them, are the ones an account with a location has.
    func testProfileOffersToAddALocation() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let user = try skippedUser()
        XCTAssertTrue(user.canPerformUserWrites, "this phone registers for pushes, and votes, follows and watches are saved")
        let host = try profileHost(user, scene: scene)
        let skipped = host.elements().map(\.label)
        XCTAssertTrue(skipped.contains(WhereYouVoteSummary.missingLocationText), host.text())
        XCTAssertEqual(host.identifier(of: "Add where you vote"), "profile.location.change")

        XCTAssertTrue(host.activate("Add where you vote"))
        XCTAssertTrue(host.run(until: { host.window.rootViewController?.presentedViewController != nil }), "the editor opens")
        let editor = try XCTUnwrap(host.window.rootViewController?.presentedViewController)
        XCTAssertTrue(host.run(until: { host.strings(under: editor.view).contains("Find my district") }))
        XCTAssertFalse(host.strings(under: editor.view).contains(LocationEditorView.skipTitle))
        host.close()

        let located = try profileHost(try loadedUser(state: "VA", district: "11"), scene: scene)
        defer { located.close() }
        let withLocation = located.elements().map(\.label)
        XCTAssertFalse(withLocation.contains(WhereYouVoteSummary.missingLocationText), located.text())
        func afterWhereYouVote(_ labels: [String]) throws -> [String] {
            Array(labels[try XCTUnwrap(labels.firstIndex(of: "Topics you follow"), "\(labels)")...])
        }
        XCTAssertEqual(try afterWhereYouVote(skipped), try afterWhereYouVote(withLocation))
        XCTAssertTrue(skipped.contains("Notifications"), "\(skipped)")
    }

    // MARK: - Updates and the Weekly Brief

    /// The Weekly Brief is built from follows and votes, never from a location: someone who skipped is told the same about
    /// it as someone who did not, and Updates reads the same for both.
    func testUpdatesAndTheWeeklyBriefDoNotDependOnALocation() throws {
        for topics in [[], [SubscriptionsConfig.subHousing]] {
            func preferences() -> StaticPreferencesService {
                StaticPreferencesService(items: PreferencesMutations.categoryItems(for: topics))
            }
            let skipped = try skippedUser(preferences: preferences())
            let located = try loadedUser(state: "VA", district: "11", preferences: preferences())
            XCTAssertTrue(NotificationsView.followsAreKnown(userStore: skipped))
            XCTAssertEqual(NotificationsView.followsSomething(userStore: skipped), !topics.isEmpty)

            let suite = "skipped-location-tests-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let score = CivicScoreStore(scope: suite, userDefaults: defaults, service: FakeCivicService())
            XCTAssertEqual(
                NotificationsView.isBriefExpected(userStore: skipped, civicScoreStore: score),
                NotificationsView.isBriefExpected(userStore: located, civicScoreStore: score)
            )

            let texts = try [skipped, located].map { try updatesStrings($0) }
            XCTAssertEqual(texts[0], texts[1])
            XCTAssertEqual(texts[0].contains(NotificationsView.weeklyBriefHowToGetOne), topics.isEmpty, "\(texts[0])")
            XCTAssertFalse(texts[0].contains { $0.localizedCaseInsensitiveContains("address") }, "\(texts[0])")
        }
    }

    // MARK: - Helpers

    private static func member(_ id: String, _ name: String, chamber: String, district: String? = nil) -> CongressMemberManifestItem {
        CongressMemberManifestItem(dto: UserAPIContractsV1.CongressMemberManifestItem(
            bioguideId: id,
            name: name,
            chamber: chamber,
            state: "VA",
            party: "Democratic",
            district: district,
            depictionImageUrl: nil,
            updatedAt: nil,
            currentCongressBillsSupportedCount: nil,
            trackedSponsoredCount: nil,
            trackedSupportedCount: nil,
            currentCongressCounts: nil
        ))
    }

    private static func segmentedControl(in view: UIView) -> UISegmentedControl? {
        if let control = view as? UISegmentedControl { return control }
        return view.subviews.lazy.compactMap { segmentedControl(in: $0) }.first
    }

    /// The real Profile tab for `user`, on fakes.
    private func profileHost(_ user: UserStore, scene: UIWindowScene) throws -> AccessibilityTreeText.Host {
        let suite = "skipped-location-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let civic = FakeCivicService()
        let profile = NavigationStack {
            ProfileView(isActive: false, notificationSettings: NotificationSettingsStore(defaults: defaults, service: FakeDeviceNotificationSettingsService()))
        }
        .environmentObject(AppState())
        .environmentObject(user)
        .environmentObject(CivicProfileStore(service: civic))
        .environmentObject(CivicScoreStore(scope: suite, userDefaults: defaults, service: civic))
        .environmentObject(CongressMembersManifestStore(service: FakeCongressService()))
        let host = AccessibilityTreeText.Host(profile, size: CGSize(width: 390, height: 2400), settle: 0.5, scene: scene)
        host.run(until: { host.text().contains("Notifications") })
        host.run(0.5)
        return host
    }

    /// What Updates says for `user`, with no brief and no recent actions, once this week's brief was looked for.
    private func updatesStrings(_ user: UserStore) throws -> [String] {
        let scope = "skipped-location-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: scope))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: scope) }
        // A Wednesday: on Sunday morning an empty answer leaves the week unchecked.
        let wednesday = try XCTUnwrap(FlexibleISO8601.parse("2026-10-21T16:00:00Z"))
        let digests = WeeklyDigestStore(scope: scope, defaults: defaults, digestService: EmptyWeeklyDigestService(), now: { wednesday })
        let actions = RecentActionsStore(scope: scope, defaults: defaults, service: FakeRecentActionsService(rows: []))
        let loaded = expectation(description: "Updates' stores are loaded")
        Task { @MainActor in
            await digests.refresh(profile: user.profile)
            await actions.refresh()
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 10)
        let billsStore = BillsStore(bills: [], cacheScope: scope, service: FakeBillsService(), preferencesService: FakePreferencesService())
        let voteStore = BillVoteStore(cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)), service: FakeBillVotesService())
        billsStore.connect(voteStore: voteStore)
        return AccessibilityTreeText.strings(
            of: NavigationStack { NotificationsView(isActive: false) }
                .environmentObject(billsStore)
                .environmentObject(voteStore)
                .environmentObject(user)
                .environmentObject(CivicScoreStore(scope: scope, userDefaults: defaults, service: FakeCivicService()))
                .environmentObject(digests)
                .environmentObject(actions),
            settle: 0.5
        )
    }
}
