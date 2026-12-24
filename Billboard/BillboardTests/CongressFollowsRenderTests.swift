import Amplify
import CoreGraphics
import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// Members you follow on the Congress tab with the departed-follows notice (REL-46 A4; project decisions of 2026-11-23) and
/// without the user's representatives (UX-39b, approved 2026-11-23): the notice with and without names at the default size and AX5,
/// with its VoiceOver labels; each representative shown once, the counter, the quiet line and the new empty notice;
/// the notice's Unfollow and Follow your representatives on the real path, failures included; and the UX-48 Unfollow
/// failure for a member who is not a representative. Renders are attached to the result bundle for review; no
/// network, no baselines.
@MainActor
final class CongressFollowsRenderTests: XCTestCase {
    private static let senate = "Senate"
    private static let house = "House of Representatives"
    private static let offline = URLError(.notConnectedToInternet)
    /// The narrowest phone Billboard supports.
    private static let narrowWidth: CGFloat = 375

    // MARK: - Fixture

    private func member(
        _ id: String,
        _ name: String,
        chamber: String,
        state: String,
        district: String? = nil,
        party: String
    ) throws -> CongressMemberManifestItem {
        var fields = [
            #""bioguideId":"\#(id)""#,
            #""name":"\#(name)""#,
            #""chamber":"\#(chamber)""#,
            #""state":"\#(state)""#,
            #""party":"\#(party)""#
        ]
        if let district { fields.append(#""district":"\#(district)""#) }
        let json = "{\(fields.joined(separator: ","))}"
        return try JSONDecoder().decode(CongressMemberManifestItem.self, from: Data(json.utf8))
    }

    private func sanders() throws -> CongressMemberManifestItem {
        try member("S000033", "Bernard Sanders", chamber: Self.senate, state: "VT", party: "I")
    }

    /// A member of the 119th Congress the newer list no longer names. Fictional.
    private func departing() throws -> CongressMemberManifestItem {
        try member("X000101", "Avery Quinn", chamber: Self.house, state: "OH", district: "3", party: "R")
    }

    /// A whole Congress (435 House seats, 100 senators) with Virginia's and Vermont's first senator as the real ones,
    /// plus `extra`.
    private func roster(plus extra: [CongressMemberManifestItem] = []) throws -> [CongressMemberManifestItem] {
        var rows: [CongressMemberManifestItem] = []
        for place in DistrictPickerModel.states where !place.hasDelegateOnly {
            for seat in 1...place.houseSeats where !(place.code == "VA" && seat == 11) {
                let district = place.isAtLarge ? "0" : "\(seat)"
                rows.append(try member("H-\(place.code)-\(seat)", "House \(place.code) \(seat)", chamber: Self.house, state: place.code, district: district, party: "R"))
            }
            switch place.code {
            case "VA":
                break
            case "VT":
                rows.append(try sanders())
                rows.append(try member("S-VT-2", "Senate VT 2", chamber: Self.senate, state: "VT", party: "D"))
            default:
                rows.append(try member("S-\(place.code)-1", "Senate \(place.code) 1", chamber: Self.senate, state: place.code, party: "D"))
                rows.append(try member("S-\(place.code)-2", "Senate \(place.code) 2", chamber: Self.senate, state: place.code, party: "R"))
            }
        }
        rows += [
            try member("K000384", "Tim Kaine", chamber: Self.senate, state: "VA", party: "D"),
            try member("W000805", "Mark R. Warner", chamber: Self.senate, state: "VA", party: "D"),
            try member("W000831", "James R. Walkinshaw", chamber: Self.house, state: "VA", district: "11", party: "D")
        ]
        return CongressMemberManifestItem.rosterSorted(rows + extra)
    }

    // MARK: - The notice

    private func notice(names: [String], count: Int, toFollow: [String] = [], error: String? = nil) -> CongressDepartedFollowsNotice.Content {
        CongressDepartedFollowsNotice.Content(count: count, names: names, representativesToFollow: toFollow, errorText: error)
    }

    /// Members you follow on paper in the tab's gutter. `ImageRenderer` draws SwiftUI views only, so the renders take
    /// it bare; the accessibility reads put it in a navigation stack, as the tab does.
    private func section(_ content: CongressDepartedFollowsNotice.Content?, members: [CongressMemberManifestItem]) -> some View {
        CongressFollowedMembersSection(members: members, isLoading: false, departed: content, onUnfollow: { _ in })
            .padding(.horizontal, CongressTabLayout.gutter)
            .padding(.vertical, 16)
            .background(BillboardColors.background)
    }

    func testTheNoticeWithAndWithoutNamesAtTheDefaultSizeAndAX5() throws {
        let others = [try sanders()]
        let representatives = ["Tim Kaine", "Mark R. Warner", "James R. Walkinshaw"]
        let cases: [(String, CongressDepartedFollowsNotice.Content)] = [
            ("one-name", notice(names: ["Avery Quinn"], count: 1, toFollow: representatives)),
            ("two-names", notice(names: ["Morgan Lee", "Avery Quinn"], count: 2)),
            ("title-only", notice(names: ["A", "B", "C"], count: 3)),
            ("no-names", notice(names: [], count: 2, toFollow: ["Tim Kaine"])),
            ("unfollow-failed", notice(names: ["Avery Quinn"], count: 1, error: CongressDepartedFollowsNotice.unfollowFailedText))
        ]
        for (name, content) in cases {
            for (variantName, size, width) in [("default", DynamicTypeSize.large, 390.0), ("AX5", .accessibility5, Self.narrowWidth)] {
                for scheme in [ColorScheme.light, .dark] {
                    let image = try render(section(content, members: others), size: size, scheme: scheme, width: width)
                    attach(image, name: "congress-departed-\(name)-\(scheme == .dark ? "dark" : "light")-\(variantName)")
                }
            }
        }
    }

    func testTheNoticeSaysWhoLeftAndWhatItsButtonsDo() throws {
        let content = notice(names: ["Avery Quinn"], count: 1, toFollow: ["Tim Kaine", "Mark R. Warner", "James R. Walkinshaw"])
        let others = [try sanders()]
        for size in [DynamicTypeSize.large, .accessibility5] {
            let host = AccessibilityTreeText.Host(
                NavigationStack { section(content, members: others) }.environment(\.dynamicTypeSize, size),
                size: CGSize(width: size == .large ? 390 : Self.narrowWidth, height: 3000),
                settle: 0.2
            )
            defer { host.close() }
            let strings = host.strings()
            XCTAssertTrue(strings.contains("Not found. 1 member you follow left Congress. Avery Quinn is no longer in Congress."), host.text())
            XCTAssertEqual(host.label(ofIdentifier: CongressDepartedFollowsNotice.unfollowIdentifier), "Unfollow members who left Congress")
            XCTAssertEqual(host.inputLabels(of: "Unfollow members who left Congress"), ["Unfollow", "Unfollow members who left Congress"])
            XCTAssertEqual(
                host.label(ofIdentifier: CongressDepartedFollowsNotice.followIdentifier),
                "Follow your representatives: Tim Kaine, Mark R. Warner and James R. Walkinshaw"
            )
            XCTAssertTrue(host.text().contains("Members you follow, 1 member"), "the counter counts the listed members: \(host.text())")

            // The Follow button keeps its words whole in a 375 pt column at AX5: the text button, inside the gutter.
            if size == .accessibility5 {
                let frame = try XCTUnwrap(host.frame(ofIdentifier: CongressDepartedFollowsNotice.followIdentifier), host.text())
                XCTAssertLessThanOrEqual(frame.maxX, Self.narrowWidth - CongressTabLayout.gutter + 0.5)
                XCTAssertEqual(LocationSavedPanel.followButtonKind(at: size), .textButton)
            }
        }

        let titleOnly = AccessibilityTreeText.strings(of: NavigationStack { section(notice(names: [], count: 2), members: []) })
        XCTAssertTrue(titleOnly.contains("Not found. 2 members you follow left Congress."), titleOnly.joined(separator: " | "))
        XCTAssertFalse(titleOnly.contains { $0.hasPrefix("Follow your representatives") }, "no representatives to follow")
    }

    // MARK: - The Congress tab

    private struct Tab {
        let view: AnyView
        let user: UserStore
        let preferences: FakePreferencesService
    }

    /// The Congress tab for a user in VA-11 who follows `follows` (bioguide IDs), on fakes. The user store's members
    /// list on disk is `archived` (an older list, which fills the archive), the tab's is `manifest`.
    private func congressTab(
        follows: [String],
        manifest: [CongressMemberManifestItem],
        archived: [CongressMemberManifestItem]? = nil,
        adultStatus: String = "attested_adult",
        spoken: SpokenLines
    ) -> Tab {
        let preferences = FakePreferencesService()
        preferences.preferences = PreferencesMutations.congressMemberItems(values: follows)
        let userId = "congress-follows-tests-\(UUID().uuidString)"
        addTeardownBlock { @MainActor in
            FollowedMembersArchive.remove(userId: userId)
            UserStore.clearCachedProfile(userId: userId)
            UserDefaults.standard.removeObject(forKey: "\(AccountComplianceStorage.cachedAdultStatusKeyPrefix)\(userId)")
        }
        let userCongress = FakeCongressService()
        userCongress.cachedManifest = archived ?? manifest
        let user = UserStore(preferencesService: preferences, congressService: userCongress)
        let me = Data(#"{"userId":"\#(userId)","adultStatus":"\#(adultStatus)","deletionStatus":"not_requested","canWrite":true}"#.utf8)
        let transport = RecordingTransport()
        transport.responses = [me, me]
        APIClient.$current.withValue(transport.client) {
            Task {
                await user.refresh(userId: userId, attributes: [
                    AuthUserAttribute(.custom("state"), value: "VA"),
                    AuthUserAttribute(.custom("district"), value: "11")
                ])
            }
        }
        let deadline = Date().addingTimeInterval(5)
        while !user.hasRefreshedOnce, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(user.hasRefreshedOnce, "precondition: the profile loaded")
        return Tab(view: tabView(user: user, manifest: manifest, spoken: spoken), user: user, preferences: preferences)
    }

    /// The Congress tab for `user`, with `manifest` as its members list, fresh in the cache.
    private func tabView(user: UserStore, manifest: [CongressMemberManifestItem], spoken: SpokenLines) -> AnyView {
        let congress = FakeCongressService()
        congress.cachedManifest = manifest
        congress.cacheIsFresh = true
        let scope = "congress-follows-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let billsService = FakeBillsService()
        billsService.cachedManifest = []
        let billsStore = BillsStore(bills: [], cacheScope: scope, service: billsService, preferencesService: FakePreferencesService())
        let view = NavigationStack { CongressTab(isActive: true, search: .constant(CongressSearchState())) }
            .environmentObject(CongressMembersManifestStore(service: congress))
            .environmentObject(AppState())
            .environmentObject(user)
            .environmentObject(billsStore)
            .environment(\.announceToVoiceOver, spoken.announce)
        return AnyView(view)
    }

    private func host(_ tab: Tab) -> AccessibilityTreeText.Host {
        AccessibilityTreeText.Host(tab.view, size: CGSize(width: 390, height: 4000), settle: 0.5)
    }

    /// Following the senators, the House member and Bernard Sanders: the three are in Your representatives only, the
    /// counter counts Bernard Sanders alone, and Your representatives says they are followed.
    func testEachRepresentativeAppearsOnceAndTheCounterCountsTheOthers() throws {
        let tab = congressTab(follows: ["K000384", "W000805", "W000831", "S000033"], manifest: try roster(), spoken: SpokenLines())
        let host = host(tab)
        defer { host.close() }
        let strings = host.strings()

        for name in ["Tim Kaine", "Mark R. Warner", "James R. Walkinshaw"] {
            XCTAssertEqual(strings.filter { $0.contains(name) }.count, 1, "\(name) once: \(host.text())")
        }
        XCTAssertTrue(host.label(ofIdentifier: "congress.followed.member.0")?.contains("Bernard Sanders") == true, host.text())
        XCTAssertNil(host.label(ofIdentifier: "congress.followed.member.1"), host.text())
        XCTAssertTrue(host.text().contains("Members you follow, 1 member"), host.text())
        XCTAssertTrue(strings.contains(YourRepresentativesContent.followsRepresentativesText), host.text())
        XCTAssertFalse(strings.contains { $0.contains("left Congress") }, "nobody left: \(host.text())")
    }

    /// Following only the representatives: the empty notice asks for other members, and the quiet line says they are
    /// followed. Following two of three: no quiet line.
    func testTheQuietLineAndTheNewEmptyNotice() throws {
        let all = congressTab(follows: ["K000384", "W000805", "W000831"], manifest: try roster(), spoken: SpokenLines())
        let host = host(all)
        let strings = host.strings()
        XCTAssertTrue(strings.contains("Nothing yet. Follow other members to see their bills on your Bills tab."), host.text())
        XCTAssertFalse(strings.contains { $0.contains("Follow members to see their bills") }, host.text())
        XCTAssertTrue(strings.contains("You follow your representatives."), host.text())
        XCTAssertFalse(host.text().contains("Members you follow, "), "no counter for an empty list: \(host.text())")
        host.close()

        let some = congressTab(follows: ["K000384", "W000805"], manifest: try roster(), spoken: SpokenLines())
        let partial = self.host(some)
        defer { partial.close() }
        XCTAssertTrue(partial.strings().contains("Nothing yet. Follow other members to see their bills on your Bills tab."), partial.text())
        XCTAssertFalse(partial.strings().contains("You follow your representatives."), partial.text())

        for variant in [(DynamicTypeSize.large, 390.0, "default"), (.accessibility5, Self.narrowWidth, "AX5")] {
            let reps = CongressTabModel.representatives(state: "VA", district: "11", in: try roster())
            let content = VStack(alignment: .leading, spacing: CongressTabLayout.sectionSpacing) {
                YourRepresentativesContent(
                    state: .members(reps),
                    billCounts: ["K000384": 2],
                    historyWindow: .oneWeek,
                    districtCode: "VA-11",
                    onAddAddress: {},
                    followsRepresentatives: true
                )
                CongressFollowedMembersSection(members: [], isLoading: false, followsOnlyRepresentatives: true, onUnfollow: { _ in })
            }
            let page = content.padding(.horizontal, CongressTabLayout.gutter).background(BillboardColors.background)
            attach(try render(page, size: variant.0, scheme: .light, width: variant.1), name: "congress-only-representatives-light-\(variant.2)")
        }
    }

    /// A followed member the newer list no longer names: the notice names them from the archive and offers to follow
    /// the representatives not followed. Unfollow sends their stored value in one DELETE; a failed save puts them back
    /// and says so; one that saves takes the notice away.
    func testTheNoticeUnfollowsTheMembersWhoLeft() throws {
        let gone = try departing()
        let spoken = SpokenLines()
        let tab = congressTab(follows: ["K000384", "S000033", gone.id], manifest: try roster(), archived: try roster(plus: [gone]), spoken: spoken)
        let host = host(tab)
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.strings().contains("Not found. 1 member you follow left Congress. Avery Quinn is no longer in Congress.") }), host.text())
        XCTAssertEqual(
            host.label(ofIdentifier: CongressDepartedFollowsNotice.followIdentifier),
            "Follow your representatives: Mark R. Warner and James R. Walkinshaw"
        )
        XCTAssertNil(host.label(ofIdentifier: CongressDepartedFollowsNotice.errorIdentifier))

        tab.preferences.deleteError = Self.offline
        XCTAssertTrue(host.activate(identifier: CongressDepartedFollowsNotice.unfollowIdentifier), host.text())
        XCTAssertTrue(host.run(until: { host.label(ofIdentifier: CongressDepartedFollowsNotice.errorIdentifier) != nil }), host.text())
        XCTAssertEqual(host.label(ofIdentifier: CongressDepartedFollowsNotice.errorIdentifier), "Couldn't unfollow those members.")
        XCTAssertEqual(spoken.lines, ["Couldn't unfollow those members."])
        XCTAssertEqual(tab.preferences.deleteCalls.map { $0.map(\.value) }, [[gone.id]], "one DELETE with the stored value")
        XCTAssertTrue(tab.user.profile.subscribedMemberIDs.contains(UUID.deterministic(from: gone.id)), "followed again")
        XCTAssertNil(tab.user.errorMessage)

        tab.preferences.deleteError = nil
        XCTAssertTrue(host.activate(identifier: CongressDepartedFollowsNotice.unfollowIdentifier), host.text())
        XCTAssertTrue(host.run(until: { !host.strings().contains { $0.contains("left Congress") } }), host.text())
        XCTAssertEqual(tab.preferences.deleteCalls.count, 2)
        XCTAssertEqual(Set(tab.user.profile.subscribedMemberIDs), [UUID.deterministic(from: "K000384"), UUID.deterministic(from: "S000033")])
        XCTAssertNil(host.label(ofIdentifier: CongressDepartedFollowsNotice.errorIdentifier))
        host.run(0.3)
        XCTAssertEqual(spoken.lines, ["Couldn't unfollow those members."], "said once")
    }

    /// The next launch shows the profile cached on disk before the refresh: it can be out of date, and one an older
    /// build cached has no stored values for the Unfollow to name. The notice waits for a refresh that loads the follows
    /// from the server, and a refresh that fails is not one.
    func testTheNoticeWaitsForTheFollowsFromTheServer() throws {
        let gone = try departing()
        let follows = ["K000384", gone.id]
        let earlier = congressTab(follows: follows, manifest: try roster(), archived: try roster(plus: [gone]), spoken: SpokenLines())
        let userId = earlier.user.profile.id
        let noticeText = "Not found. 1 member you follow left Congress. Avery Quinn is no longer in Congress."

        let preferences = FakePreferencesService()
        preferences.getPreferencesError = Self.offline
        let user = UserStore(preferencesService: preferences, congressService: FakeCongressService())
        user.prepareForRefreshBootstrap()
        user.hydrateCachedProfileIfAvailable(userId: userId)
        XCTAssertTrue(user.hasRefreshedOnce, "precondition: the cached profile is shown")
        XCTAssertEqual(Set(user.profile.subscribedMemberIDs), Set(follows.map { UUID.deterministic(from: $0) }))
        XCTAssertFalse(user.hasLoadedPreferences)

        let host = AccessibilityTreeText.Host(
            tabView(user: user, manifest: try roster(), spoken: SpokenLines()),
            size: CGSize(width: 390, height: 4000),
            settle: 0.5
        )
        defer { host.close() }
        XCTAssertTrue(host.strings().contains { $0.contains("Tim Kaine") }, "precondition: the tab shows: \(host.text())")
        XCTAssertFalse(host.strings().contains { $0.contains("left Congress") }, "no refresh has loaded the follows: \(host.text())")

        let me = Data(#"{"userId":"\#(userId)","adultStatus":"attested_adult","deletionStatus":"not_requested","canWrite":true}"#.utf8)
        func startRefresh() {
            let transport = RecordingTransport()
            transport.responses = [me, me]
            APIClient.$current.withValue(transport.client) {
                Task {
                    await user.refresh(userId: userId, attributes: [
                        AuthUserAttribute(.custom("state"), value: "VA"),
                        AuthUserAttribute(.custom("district"), value: "11")
                    ])
                }
            }
        }

        startRefresh()
        XCTAssertTrue(host.run(until: { user.errorMessage != nil }), "precondition: the refresh failed")
        XCTAssertFalse(user.hasLoadedPreferences)
        host.run(0.3)
        XCTAssertFalse(host.strings().contains { $0.contains("left Congress") }, "a failed refresh: \(host.text())")

        preferences.getPreferencesError = nil
        preferences.preferences = PreferencesMutations.congressMemberItems(values: follows)
        startRefresh()
        XCTAssertTrue(host.run(until: { host.strings().contains(noticeText) }), host.text())
        XCTAssertTrue(user.hasLoadedPreferences)
    }

    /// Follow your representatives follows the ones not followed, only on a tap: a failed save says so and leaves
    /// the shared message alone; one that saves takes the button away and Your representatives says they are followed.
    func testTheNoticeFollowsYourRepresentatives() throws {
        let gone = try departing()
        let spoken = SpokenLines()
        let tab = congressTab(follows: ["K000384", gone.id], manifest: try roster(), archived: try roster(plus: [gone]), spoken: spoken)
        let host = host(tab)
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.label(ofIdentifier: CongressDepartedFollowsNotice.followIdentifier) != nil }), host.text())
        XCTAssertEqual(tab.preferences.putCalls.count, 0, "nothing is followed without a tap")

        tab.preferences.putError = Self.offline
        XCTAssertTrue(host.activate(identifier: CongressDepartedFollowsNotice.followIdentifier), host.text())
        XCTAssertTrue(host.run(until: { host.label(ofIdentifier: CongressDepartedFollowsNotice.errorIdentifier) != nil }), host.text())
        XCTAssertEqual(host.label(ofIdentifier: CongressDepartedFollowsNotice.errorIdentifier), "Couldn't follow your representatives.")
        XCTAssertEqual(spoken.lines, ["Couldn't follow your representatives."])
        XCTAssertEqual(tab.preferences.putCalls.map { Set($0.map(\.value)) }, [["W000805", "W000831"]])
        XCTAssertNil(tab.user.errorMessage, "Updates reads the shared message as a profile that didn't load")
        XCTAssertEqual(
            host.label(ofIdentifier: CongressDepartedFollowsNotice.followIdentifier),
            "Follow your representatives: Mark R. Warner and James R. Walkinshaw",
            "back after the failure"
        )

        tab.preferences.putError = nil
        XCTAssertTrue(host.activate(identifier: CongressDepartedFollowsNotice.followIdentifier), host.text())
        XCTAssertTrue(host.run(until: { host.strings().contains("You follow your representatives.") }), host.text())
        XCTAssertNil(host.label(ofIdentifier: CongressDepartedFollowsNotice.followIdentifier), "nobody left to follow")
        XCTAssertNil(host.label(ofIdentifier: CongressDepartedFollowsNotice.errorIdentifier))
        XCTAssertTrue(host.strings().contains("Not found. 1 member you follow left Congress. Avery Quinn is no longer in Congress."), "the notice stays until Unfollow")
    }

    /// While the account's age answer waits for the server, each of the tab's saves says that instead: trying again also
    /// sends the answer.
    func testTheTabsSavesSayThatTheAgeIsNotSaved() throws {
        let gone = try departing()
        let tab = congressTab(
            follows: ["K000384", "S000033", gone.id],
            manifest: try roster(),
            archived: try roster(plus: [gone]),
            adultStatus: "unknown",
            spoken: SpokenLines()
        )
        XCTAssertTrue(tab.user.savesWaitForAge, "precondition")
        APIClient.$current.withValue(APIClient(transport: { _ in throw URLError(.notConnectedToInternet) })) {
            let host = host(tab)
            defer { host.close() }
            for (button, error) in [
                (CongressDepartedFollowsNotice.followIdentifier, CongressDepartedFollowsNotice.errorIdentifier),
                (CongressDepartedFollowsNotice.unfollowIdentifier, CongressDepartedFollowsNotice.errorIdentifier),
                ("congress.followed.unfollow.0", CongressFollowedMembersSection.errorIdentifier)
            ] {
                XCTAssertTrue(host.run(until: { host.label(ofIdentifier: button) != nil }), "\(button): \(host.text())")
                XCTAssertTrue(host.activate(identifier: button), "\(button): \(host.text())")
                XCTAssertTrue(host.run(until: { host.label(ofIdentifier: error) != nil }), "\(button): \(host.text())")
                XCTAssertEqual(host.label(ofIdentifier: error), AgeQuestionCopy.notSavedYet, button)
            }
        }
        XCTAssertEqual(tab.preferences.putCalls.count, 0)
        XCTAssertEqual(tab.preferences.deleteCalls.count, 0)
    }

    /// The UX-48 Unfollow failure still works for a member who is not a representative.
    func testAFailedUnfollowOfAnotherMemberStillSaysSo() throws {
        let spoken = SpokenLines()
        let tab = congressTab(follows: ["K000384", "S000033"], manifest: try roster(), spoken: spoken)
        let host = host(tab)
        defer { host.close() }
        let unfollow = "congress.followed.unfollow.0"
        XCTAssertEqual(host.label(ofIdentifier: unfollow), "Unfollow Bernard Sanders", host.text())
        XCTAssertNil(host.label(ofIdentifier: "congress.followed.unfollow.1"), "the senator is not listed again")

        tab.preferences.deleteError = Self.offline
        XCTAssertTrue(host.activate(identifier: unfollow), host.text())
        XCTAssertTrue(host.run(until: { host.label(ofIdentifier: CongressFollowedMembersSection.errorIdentifier) != nil }), host.text())
        XCTAssertEqual(host.label(ofIdentifier: CongressFollowedMembersSection.errorIdentifier), "Couldn't unfollow Bernard Sanders.")
        XCTAssertEqual(spoken.lines, ["Couldn't unfollow Bernard Sanders."])
        XCTAssertEqual(tab.preferences.deleteCalls.map { $0.map(\.value) }, [["S000033"]])
        XCTAssertNotNil(host.label(ofIdentifier: unfollow), "back in the list")
    }

    // MARK: - Rendering

    private func render<Content: View>(_ view: Content, size: DynamicTypeSize, scheme: ColorScheme, width: CGFloat) throws -> CGImage {
        let renderer = ImageRenderer(
            content: view
                .frame(width: width)
                .environment(\.colorScheme, scheme)
                .environment(\.dynamicTypeSize, size)
        )
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        return try XCTUnwrap(renderer.cgImage, "render failed")
    }

    private func attach(_ image: CGImage, name: String) {
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// What VoiceOver was told, in order.
@MainActor
private final class SpokenLines {
    private(set) var lines: [String] = []

    var announce: @MainActor @Sendable (String) -> Void {
        { [self] line in lines.append(line) }
    }
}
