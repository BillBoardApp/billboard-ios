import Amplify
import XCTest
@testable import Billboard

/// Followed members who left Congress (REL-46 A4; project decisions of 2026-11-23): the roster guard, the stored preference
/// values an unfollow sends, the device archive that keeps their names, the Profile count, and (UX-39b, approved 2026-11-23) the
/// representatives left out of Members you follow. No network: the stores run on fakes, and each test's archive and
/// cached profile are removed in teardown.
@MainActor
final class DepartedFollowsTests: XCTestCase {
    // MARK: - Fixture

    private static let senate = "Senate"
    private static let house = "House of Representatives"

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

    private func kaine() throws -> CongressMemberManifestItem {
        try member("K000384", "Tim Kaine", chamber: Self.senate, state: "VA", party: "D")
    }

    private func warner() throws -> CongressMemberManifestItem {
        try member("W000805", "Mark R. Warner", chamber: Self.senate, state: "VA", party: "D")
    }

    private func walkinshaw() throws -> CongressMemberManifestItem {
        try member("W000831", "James R. Walkinshaw", chamber: Self.house, state: "VA", district: "11", party: "D")
    }

    /// A member of the 119th Congress the newer list no longer names. Fictional.
    private func departing() throws -> CongressMemberManifestItem {
        try member("X000101", "Avery Quinn", chamber: Self.house, state: "OH", district: "3", party: "R")
    }

    private func secondDeparting() throws -> CongressMemberManifestItem {
        try member("X000102", "Morgan Lee", chamber: Self.senate, state: "MT", party: "D")
    }

    /// A whole Congress: every state's House seats and two senators (435 and 100), with Virginia's members as the
    /// real ones. `houseShort` and `senateShort` leave that many voting seats out, as a list in early January may.
    private func roster(
        houseShort: Int = 0,
        senateShort: Int = 0,
        plus extra: [CongressMemberManifestItem] = []
    ) throws -> [CongressMemberManifestItem] {
        var houseRows: [CongressMemberManifestItem] = []
        var senateRows: [CongressMemberManifestItem] = []
        for place in DistrictPickerModel.states where !place.hasDelegateOnly {
            for seat in 1...place.houseSeats where !(place.code == "VA" && seat == 11) {
                let district = place.isAtLarge ? "0" : "\(seat)"
                houseRows.append(try member("H-\(place.code)-\(seat)", "House \(place.code) \(seat)", chamber: Self.house, state: place.code, district: district, party: "R"))
            }
            guard place.code != "VA" else { continue }
            senateRows.append(try member("S-\(place.code)-1", "Senate \(place.code) 1", chamber: Self.senate, state: place.code, party: "D"))
            senateRows.append(try member("S-\(place.code)-2", "Senate \(place.code) 2", chamber: Self.senate, state: place.code, party: "R"))
        }
        houseRows.removeLast(houseShort)
        senateRows.removeFirst(senateShort)
        houseRows.append(try walkinshaw())
        senateRows.append(contentsOf: [try kaine(), try warner()])
        return CongressMemberManifestItem.rosterSorted(houseRows + senateRows + extra)
    }

    private func uuid(_ bioguideID: String) -> UUID {
        UUID.deterministic(from: bioguideID)
    }

    private func entry(_ member: CongressMemberManifestItem) -> FollowedMembersArchive.Entry {
        FollowedMembersArchive.Entry(member)
    }

    /// A user id no other test uses; its archive and cached profile go in teardown.
    private func testUserID() -> String {
        let userId = "departed-follows-tests-\(UUID().uuidString)"
        addTeardownBlock { @MainActor in
            FollowedMembersArchive.remove(userId: userId)
            UserStore.clearCachedProfile(userId: userId)
            UserDefaults.standard.removeObject(forKey: "\(AccountComplianceStorage.cachedAdultStatusKeyPrefix)\(userId)")
        }
        return userId
    }

    /// A user store on fakes, signed in as `userId` (an attested adult) with the follows `preferences` holds, in
    /// `state` and `district`. The members list on disk is `cachedManifest`.
    private func signedInUser(
        userId: String,
        preferences: any PreferencesServicing,
        cachedManifest: [CongressMemberManifestItem]? = nil,
        state: String = "VA",
        district: String = "11"
    ) async -> UserStore {
        let congress = FakeCongressService()
        congress.cachedManifest = cachedManifest
        let user = UserStore(preferencesService: preferences, congressService: congress)
        let me = Data(#"{"userId":"\#(userId)","adultStatus":"attested_adult","deletionStatus":"not_requested","canWrite":true}"#.utf8)
        let transport = RecordingTransport()
        transport.responses = [me, me]
        await APIClient.$current.withValue(transport.client) {
            await user.refresh(userId: userId, attributes: [
                AuthUserAttribute(.custom("state"), value: state),
                AuthUserAttribute(.custom("district"), value: district)
            ])
        }
        XCTAssertTrue(user.hasRefreshedOnce, "precondition: the profile loaded")
        return user
    }

    // MARK: - The roster guard

    func testTheRosterLooksCompleteFrom400HouseMembersAnd90Senators() throws {
        XCTAssertEqual(CongressTabModel.completeRosterMinimum.house, 400)
        XCTAssertEqual(CongressTabModel.completeRosterMinimum.senate, 90)
        XCTAssertTrue(CongressTabModel.rosterLooksComplete(try roster()))
        XCTAssertTrue(CongressTabModel.rosterLooksComplete(try roster(houseShort: 35, senateShort: 10)), "400 and 90")
        XCTAssertFalse(CongressTabModel.rosterLooksComplete(try roster(houseShort: 36)), "399 House members")
        XCTAssertFalse(CongressTabModel.rosterLooksComplete(try roster(senateShort: 11)), "89 senators")
        XCTAssertFalse(CongressTabModel.rosterLooksComplete([]))
    }

    func testDepartedFollowsAreTheFollowsTheWholeListNoLongerNames() throws {
        let gone = try departing()
        let followed = [uuid("K000384"), uuid(gone.id), uuid(gone.id)]

        let departed = try XCTUnwrap(CongressTabModel.departedFollows(
            followedIDs: followed,
            manifest: try roster(),
            archive: [entry(try kaine()), entry(gone)],
            manifestLoadedWithoutError: true
        ))

        XCTAssertEqual(departed.memberIDs, [uuid(gone.id)], "each once; Tim Kaine is still listed")
        XCTAssertEqual(departed.names, ["Avery Quinn"])
        XCTAssertEqual(departed.count, 1)
        XCTAssertNil(CongressTabModel.departedFollows(
            followedIDs: [uuid("K000384")],
            manifest: try roster(),
            archive: [],
            manifestLoadedWithoutError: true
        ), "nobody left")
    }

    /// In early January the list may hold part of the new Congress, and a list from the cache after a failed load may
    /// be out of date: neither may say that a member left.
    func testNoNoticeFromAShortRosterOrAListThatFailedToLoad() throws {
        let followed = [uuid(try departing().id)]
        for (name, manifest, loaded) in [
            ("399 House members", try roster(houseShort: 36), true),
            ("89 senators", try roster(senateShort: 11), true),
            ("the load failed", try roster(), false),
            ("no list", [], true)
        ] {
            XCTAssertNil(
                CongressTabModel.departedFollows(followedIDs: followed, manifest: manifest, archive: [], manifestLoadedWithoutError: loaded),
                name
            )
        }
        XCTAssertNotNil(CongressTabModel.departedFollows(
            followedIDs: followed,
            manifest: try roster(houseShort: 35, senateShort: 10),
            archive: [],
            manifestLoadedWithoutError: true
        ), "400 and 90")
    }

    /// A list kept from the cache after a failed load cannot tell who left while a retry runs: the retry clears the
    /// error message before its request, and the failed load already set `hasLoadedOnce`. Once the retry gets the list
    /// it can.
    func testAListKeptAfterAFailedLoadCannotTellWhileARetryRuns() async throws {
        let service = HeldCongressService(cachedManifest: try roster(plus: [try departing()]))
        service.result = .failure(URLError(.notConnectedToInternet))
        let store = CongressMembersManifestStore(service: service)
        await store.load()
        XCTAssertNotNil(store.errorMessage, "precondition: the load failed")
        XCTAssertFalse(store.canTellWhoLeft)

        service.result = .success(try roster())
        service.hold = CancellableGate()
        let retry = Task { await store.load() }
        try await waitUntil { store.isLoading }
        XCTAssertNil(store.errorMessage, "precondition: the retry cleared the message")
        XCTAssertTrue(store.hasLoadedOnce)
        XCTAssertFalse(store.loadedWithoutError)
        XCTAssertFalse(store.canTellWhoLeft, "the list kept from the cache, while the retry runs")

        service.hold?.open()
        await retry.value
        XCTAssertTrue(store.loadedWithoutError)
        XCTAssertTrue(store.canTellWhoLeft, "the retry got the list")
    }

    /// A cancelled retry is not a failure (APPF-22) and sets no message, but it got no list either: a list kept from
    /// the cache after a failed load still cannot tell who left, and neither can a stale cache whose first load was
    /// cancelled.
    func testAListKeptAfterAFailedLoadCannotTellAfterACancelledRetry() async throws {
        let service = HeldCongressService(cachedManifest: try roster(plus: [try departing()]))
        service.result = .failure(URLError(.notConnectedToInternet))
        let store = CongressMembersManifestStore(service: service)
        await store.load()
        XCTAssertNotNil(store.errorMessage, "precondition: the load failed")

        service.result = .success(try roster())
        service.hold = CancellableGate()
        let retry = Task { await store.load() }
        try await waitUntil { store.isLoading }
        retry.cancel()
        await retry.value
        XCTAssertFalse(store.isLoading)
        XCTAssertNil(store.errorMessage, "a cancelled load says nothing")
        XCTAssertTrue(store.hasLoadedOnce)
        XCTAssertFalse(store.canTellWhoLeft, "the list kept from the cache, after the cancelled retry")

        let stale = HeldCongressService(cachedManifest: try roster())
        stale.result = .failure(CancellationError())
        let fromStaleCache = CongressMembersManifestStore(service: stale)
        await fromStaleCache.load()
        XCTAssertNil(fromStaleCache.errorMessage)
        XCTAssertTrue(fromStaleCache.hasLoadedOnce)
        XCTAssertFalse(fromStaleCache.canTellWhoLeft, "a stale cache whose load was cancelled")

        stale.result = .success(try roster())
        await fromStaleCache.load()
        XCTAssertTrue(fromStaleCache.canTellWhoLeft)
    }

    /// An answer with no members leaves an older list on disk. A later load puts that stale list on hand before its
    /// request; if the request is cancelled, the stale list has not loaded, though the empty answer had.
    func testAStaleListTakenAfterAnEmptyAnswerHasNotLoaded() async throws {
        let service = HeldCongressService(cachedManifest: try roster())
        service.result = .success([])
        let store = CongressMembersManifestStore(service: service)
        await store.load()
        XCTAssertTrue(store.items.isEmpty, "precondition: the empty answer")
        XCTAssertTrue(store.loadedWithoutError)

        service.hold = CancellableGate()
        let retry = Task { await store.load() }
        try await waitUntil { store.isLoading }
        retry.cancel()
        await retry.value

        XCTAssertFalse(store.items.isEmpty, "the stale list from disk")
        XCTAssertFalse(store.loadedWithoutError)
        XCTAssertFalse(store.canTellWhoLeft, "a stale list cannot say who left")
    }

    /// A list kept after a failed load counts as loaded only as the fresh list another load put on disk: the store
    /// takes that list, so a member the stale list lacks is not said to have left, and the failure is over.
    func testAFreshCacheAfterAFailedLoadReplacesTheListKept() async throws {
        let newcomer = try departing()
        let service = HeldCongressService(cachedManifest: try roster())
        service.result = .failure(URLError(.notConnectedToInternet))
        let store = CongressMembersManifestStore(service: service)
        await store.load()
        XCTAssertNotNil(store.errorMessage, "precondition: the load failed")
        XCTAssertFalse(store.canTellWhoLeft)

        let current = try roster(plus: [newcomer])
        service.freshCache = current
        await store.load()

        XCTAssertEqual(store.items, CongressMemberManifestItem.rosterSorted(current), "the fresh list, not the one kept")
        XCTAssertTrue(store.loadedWithoutError)
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(store.canTellWhoLeft)
        XCTAssertNil(CongressTabModel.departedFollows(
            followedIDs: [uuid(newcomer.id)],
            manifest: store.items,
            archive: [entry(newcomer)],
            manifestLoadedWithoutError: store.loadedWithoutError
        ), "the fresh list names the member")
    }

    /// Waits, on the main actor, until `condition` holds.
    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    // MARK: - Stored values

    /// The profile keeps what each follow's row stores: a bioguide ID, or the UUID string an older build wrote.
    func testTheInterpreterKeepsTheStoredValues() {
        let legacy = uuid("W000805").uuidString
        let summary = PreferencesInterpreter.summarize(
            PreferencesMutations.congressMemberItems(values: ["K000384", legacy, "K000384", " "])
                + PreferencesMutations.watchItems(for: ["BILLS-119hr1ih"])
        )

        XCTAssertEqual(Set(summary.subscribedMemberIDs), [uuid("K000384"), uuid("W000805")])
        XCTAssertEqual(summary.memberPreferenceValues, [uuid("K000384"): ["K000384"], uuid("W000805"): [legacy]])
        XCTAssertEqual(UserProfile.placeholder().applying(summary).memberPreferenceValues, summary.memberPreferenceValues)
    }

    /// A member followed under both values gives both, so one unfollow removes both rows.
    func testBothStoredValuesOfOneMemberAreKept() {
        let legacy = uuid("K000384").uuidString
        let summary = PreferencesInterpreter.summarize(PreferencesMutations.congressMemberItems(values: [legacy, "K000384"]))

        XCTAssertEqual(summary.subscribedMemberIDs, [uuid("K000384")])
        XCTAssertEqual(summary.memberPreferenceValues[uuid("K000384")].map(Set.init), [legacy, "K000384"])
        XCTAssertEqual(
            Set(PreferencesMutations.congressMemberDeleteValues(storedValues: [legacy, "K000384"], manifestId: "K000384", uuid: uuid("K000384"))),
            [legacy, "K000384"]
        )
    }

    /// The stored values go on the cached profile, and a profile cached before 1.3, without them, still loads.
    func testTheCachedProfileKeepsTheStoredValues() throws {
        let legacy = uuid("W000805").uuidString
        let profile = UserProfile.placeholder().updating(
            id: "cached-profile",
            subscribedMemberIDs: [uuid("W000805")],
            memberPreferenceValues: [uuid("W000805"): [legacy]]
        )
        let decoded = try JSONDecoder().decode(UserProfile.self, from: try JSONEncoder().encode(profile))
        XCTAssertEqual(decoded, profile)

        var object = try XCTUnwrap(try JSONSerialization.jsonObject(with: try JSONEncoder().encode(profile)) as? [String: Any])
        object.removeValue(forKey: "memberPreferenceValues")
        let older = try JSONDecoder().decode(UserProfile.self, from: try JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(older.subscribedMemberIDs, [uuid("W000805")])
        XCTAssertEqual(older.memberPreferenceValues, [:])
    }

    /// What a bulk unfollow names: each member's stored values, else its id in the list or the archive, else its UUID
    /// string; and a saved follow or unfollow notes or forgets the values.
    func testTheBulkUnfollowValuesAndTheNotedValues() throws {
        let gone = try departing()
        let legacy = uuid("W000805").uuidString
        let stranger = uuid("X000999")
        let manifestIDs = FollowedMembersArchive.manifestIDs(
            for: [uuid("K000384"), uuid(gone.id), stranger],
            manifest: try roster(),
            entries: [entry(gone)]
        )
        XCTAssertEqual(manifestIDs, [uuid("K000384"): "K000384", uuid(gone.id): gone.id], "the list, else the archive")

        let profile = UserProfile.placeholder().updating(memberPreferenceValues: [uuid("W000805"): [legacy]])
        let values = profile.congressMemberDeleteValues(
            for: [uuid("K000384"), uuid("W000805"), uuid(gone.id), stranger],
            manifestIDs: manifestIDs
        )
        XCTAssertEqual(Set(values), ["K000384", legacy, gone.id, stranger.uuidString])
        XCTAssertEqual(values.count, 4, "each once")

        let noted = profile.rememberingMemberPreferenceValues(["K000384", "W000805"])
        XCTAssertEqual(noted.memberPreferenceValues[uuid("K000384")], ["K000384"])
        XCTAssertEqual(noted.memberPreferenceValues[uuid("W000805")].map(Set.init), [legacy, "W000805"], "both rows")
        XCTAssertEqual(noted.forgettingMemberPreferenceValues([uuid("W000805")]).memberPreferenceValues, [uuid("K000384"): ["K000384"]])
    }

    // MARK: - The archive

    func testTheArchiveAddsAndUpdatesTheFollowedMembersTheListNames() throws {
        let original = try walkinshaw()
        let first = FollowedMembersArchive.upserting(
            [],
            followedIDs: [uuid("K000384"), uuid(original.id)],
            manifest: [try kaine(), try warner(), original]
        )
        XCTAssertEqual(first.map(\.bioguideId), ["K000384", "W000831"], "followed only, in roster order")
        let stored = try XCTUnwrap(first.last)
        XCTAssertEqual(stored, FollowedMembersArchive.Entry(
            bioguideId: "W000831",
            name: "James R. Walkinshaw",
            party: "D",
            chamber: Self.house,
            state: "VA",
            district: "11"
        ))

        // A newer list with a new district for the same member: updated, not added again.
        let redistricted = try member("W000831", "James R. Walkinshaw", chamber: Self.house, state: "VA", district: "8", party: "D")
        let second = FollowedMembersArchive.upserting(first, followedIDs: [uuid("K000384"), uuid(original.id)], manifest: [redistricted])
        XCTAssertEqual(second.map(\.bioguideId), ["K000384", "W000831"])
        XCTAssertEqual(second.last?.district, "8")

        XCTAssertEqual(FollowedMembersArchive.upserting(first, followedIDs: [], manifest: [redistricted]), first, "follows not known")
        XCTAssertEqual(FollowedMembersArchive.upserting(first, followedIDs: [uuid("K000384")], manifest: []), first, "list not known")
    }

    func testTheArchiveIsKeptPerAccountOnDisk() throws {
        let first = testUserID()
        let second = testUserID()
        let entries = [entry(try kaine())]

        FollowedMembersArchive.store(entries, userId: first)
        FollowedMembersArchive.store([entry(try warner())], userId: second)

        XCTAssertEqual(FollowedMembersArchive.entries(userId: first), entries)
        XCTAssertEqual(FollowedMembersArchive.entries(userId: second).map(\.bioguideId), ["W000805"])
        FollowedMembersArchive.store([], userId: first)
        XCTAssertEqual(FollowedMembersArchive.entries(userId: first), [])
        XCTAssertEqual(FollowedMembersArchive.entries(userId: second).map(\.bioguideId), ["W000805"], "the other account's stay")
    }

    /// Both sign-out paths: the account's own, and the one that does not know the account.
    func testTheArchiveIsPurgedAtSignOut() throws {
        let first = testUserID()
        let second = testUserID()
        FollowedMembersArchive.store([entry(try kaine())], userId: first)
        FollowedMembersArchive.store([entry(try warner())], userId: second)

        UserLocalDataPurge.purge(userId: first)
        XCTAssertEqual(FollowedMembersArchive.entries(userId: first), [])
        XCTAssertEqual(FollowedMembersArchive.entries(userId: second).map(\.bioguideId), ["W000805"])

        UserLocalDataPurge.purge(userId: nil)
        XCTAssertEqual(FollowedMembersArchive.entries(userId: second), [])
    }

    /// The 119th list names the member; the newer one does not. The archive keeps the name, and the notice gives it.
    func testAMemberMissingFromANewerListKeepsTheirArchivedName() async throws {
        let userId = testUserID()
        let gone = try departing()
        let preferences = FakePreferencesService()
        preferences.preferences = PreferencesMutations.congressMemberItems(values: ["K000384", gone.id])
        let user = await signedInUser(userId: userId, preferences: preferences, cachedManifest: try roster(plus: [gone]))
        XCTAssertEqual(user.archivedFollowedMembers.map(\.bioguideId), ["K000384", gone.id], "roster order: Kaine, Quinn")

        let newer = try roster()
        user.archiveFollowedMembers(listedIn: newer)

        XCTAssertEqual(Set(user.archivedFollowedMembers.map(\.bioguideId)), ["K000384", gone.id], "kept")
        XCTAssertEqual(Set(FollowedMembersArchive.entries(userId: userId).map(\.bioguideId)), ["K000384", gone.id], "on disk")
        let departed = try XCTUnwrap(CongressTabModel.departedFollows(
            followedIDs: user.profile.subscribedMemberIDs,
            manifest: newer,
            archive: user.archivedFollowedMembers,
            manifestLoadedWithoutError: true
        ))
        XCTAssertEqual(departed.names, ["Avery Quinn"])
        XCTAssertEqual(CongressDepartedFollowsNotice.title(count: departed.count), "1 member you follow left Congress.")
        XCTAssertEqual(CongressDepartedFollowsNotice.message(names: departed.names, count: departed.count), "Avery Quinn is no longer in Congress.")
    }

    /// The message names the members only when one or two left and every one's name is kept: "2 members you follow
    /// left Congress. Avery Quinn is no longer in Congress." would leave one out.
    func testTheNoticeNamesOneOrTwoMembersAndCountsMore() {
        XCTAssertEqual(CongressDepartedFollowsNotice.title(count: 1), "1 member you follow left Congress.")
        XCTAssertEqual(CongressDepartedFollowsNotice.title(count: 2), "2 members you follow left Congress.")
        XCTAssertEqual(CongressDepartedFollowsNotice.title(count: 5), "5 members you follow left Congress.")
        XCTAssertEqual(CongressDepartedFollowsNotice.message(names: ["Avery Quinn"], count: 1), "Avery Quinn is no longer in Congress.")
        XCTAssertEqual(
            CongressDepartedFollowsNotice.message(names: ["Morgan Lee", "Avery Quinn"], count: 2),
            "Morgan Lee and Avery Quinn are no longer in Congress."
        )
        XCTAssertNil(CongressDepartedFollowsNotice.message(names: [], count: 1), "a new device has no names")
        XCTAssertNil(CongressDepartedFollowsNotice.message(names: ["Avery Quinn"], count: 2), "one of two names: the title only")
        XCTAssertNil(CongressDepartedFollowsNotice.message(names: ["Morgan Lee", "Avery Quinn"], count: 3), "two of three")
        XCTAssertNil(CongressDepartedFollowsNotice.message(names: ["A", "B", "C"], count: 3), "the title only")
    }

    /// An unfollow takes the member's entry out; a failed one keeps it.
    func testAnUnfollowRemovesTheEntry() async throws {
        let userId = testUserID()
        let gone = try departing()
        let other = try secondDeparting()
        let preferences = FakePreferencesService()
        preferences.preferences = PreferencesMutations.congressMemberItems(values: ["K000384", gone.id, other.id])
        let user = await signedInUser(userId: userId, preferences: preferences, cachedManifest: try roster(plus: [gone, other]))
        XCTAssertEqual(Set(user.archivedFollowedMembers.map(\.bioguideId)), ["K000384", gone.id, other.id], "precondition")

        preferences.deleteError = URLError(.notConnectedToInternet)
        let failed = await user.removeMembers([uuid(gone.id)]).value
        XCTAssertFalse(failed)
        XCTAssertEqual(Set(user.archivedFollowedMembers.map(\.bioguideId)), ["K000384", gone.id, other.id], "kept on a failed save")

        preferences.deleteError = nil
        let saved = await user.removeMembers([uuid(gone.id)]).value
        XCTAssertTrue(saved)
        XCTAssertEqual(Set(user.archivedFollowedMembers.map(\.bioguideId)), ["K000384", other.id])
        XCTAssertEqual(Set(FollowedMembersArchive.entries(userId: userId).map(\.bioguideId)), ["K000384", other.id], "on disk")

        // The member page's toggle too.
        let toggled = await user.toggleMemberSubscription(manifestId: "K000384").value
        XCTAssertTrue(toggled)
        XCTAssertEqual(user.archivedFollowedMembers.map(\.bioguideId), [other.id])
    }

    /// The tab shell shows only the open tab, so the names must be kept from where the follows load: the cached
    /// members list fills the archive with no Congress tab, and a follow adds the member.
    func testTheArchiveFillsWithTheCongressTabNeverOpened() async throws {
        let userId = testUserID()
        let preferences = FakePreferencesService()
        preferences.preferences = PreferencesMutations.congressMemberItems(values: ["K000384"])
        let user = await signedInUser(userId: userId, preferences: preferences, cachedManifest: try roster())

        XCTAssertEqual(user.archivedFollowedMembers.map(\.bioguideId), ["K000384"])
        XCTAssertEqual(FollowedMembersArchive.entries(userId: userId).map(\.bioguideId), ["K000384"], "on disk")

        let followed = await user.toggleMemberSubscription(manifestId: "W000805").value
        XCTAssertTrue(followed)
        XCTAssertEqual(user.archivedFollowedMembers.map(\.bioguideId), ["K000384", "W000805"])

        // The next session reads it back before the refresh.
        let restored = UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService())
        restored.hydrateCachedProfileIfAvailable(userId: userId)
        XCTAssertEqual(restored.archivedFollowedMembers.map(\.bioguideId), ["K000384", "W000805"])

        restored.clearForSignOut()
        XCTAssertEqual(restored.archivedFollowedMembers, [], "nothing shows once signed out")
    }

    /// The profile read from the disk cache at launch does not count as follows loaded from the server; a refresh
    /// that loads them does, and sign-out forgets it.
    func testOnlyARefreshFromTheServerLoadsTheFollows() async throws {
        let userId = testUserID()
        let preferences = FakePreferencesService()
        preferences.preferences = PreferencesMutations.congressMemberItems(values: ["K000384"])
        let user = await signedInUser(userId: userId, preferences: preferences, cachedManifest: try roster())
        XCTAssertTrue(user.hasLoadedPreferences)

        let nextLaunch = UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService())
        nextLaunch.prepareForRefreshBootstrap()
        nextLaunch.hydrateCachedProfileIfAvailable(userId: userId)
        XCTAssertTrue(nextLaunch.hasRefreshedOnce, "the cached profile is shown")
        XCTAssertEqual(nextLaunch.profile.subscribedMemberIDs, [uuid("K000384")])
        XCTAssertFalse(nextLaunch.hasLoadedPreferences)

        user.clearForSignOut()
        XCTAssertFalse(user.hasLoadedPreferences)
    }

    /// The notice keeps Unfollow while Follow your representatives saves. If that follow fails after the Unfollow
    /// saved, only the representatives it followed go: the members who left stay unfollowed, with their stored values
    /// forgotten.
    func testAFailedFollowLeavesAnUnfollowSavedMeanwhile() async throws {
        let userId = testUserID()
        let gone = try departing()
        let preferences = HeldPreferencesService()
        preferences.preferences = PreferencesMutations.congressMemberItems(values: ["K000384", gone.id])
        let user = await signedInUser(userId: userId, preferences: preferences, cachedManifest: try roster(plus: [gone]))
        XCTAssertEqual(Set(user.profile.subscribedMemberIDs), [uuid("K000384"), uuid(gone.id)], "precondition")

        preferences.putHold = CancellableGate()
        let follow = Task { try await user.subscribeToCongressMembers(manifestIds: ["W000805", "W000831"], reportsFailure: false) }
        try await waitUntil { user.profile.subscribedMemberIDs.contains(self.uuid("W000805")) }

        let unfollowed = await user.removeMembers([uuid(gone.id)]).value
        XCTAssertTrue(unfollowed)
        XCTAssertEqual(preferences.deleteCalls.map { $0.map(\.value) }, [[gone.id]])

        preferences.putError = URLError(.notConnectedToInternet)
        preferences.putHold?.open()
        do {
            try await follow.value
            XCTFail("the follow failed")
        } catch {}

        XCTAssertEqual(user.profile.subscribedMemberIDs, [uuid("K000384")], "the representatives go; the member who left stays unfollowed")
        XCTAssertNil(user.profile.memberPreferenceValues[uuid(gone.id)], "their stored value stays forgotten")
        XCTAssertNotNil(user.profile.memberPreferenceValues[uuid("K000384")])
        XCTAssertNil(user.errorMessage, "the notice says it")
    }

    // MARK: - Profile's count

    /// While the list loads every follow counts; once it has loaded whole, only the members it names.
    func testTheProfileCountWhileTheListLoadsAndAfter() throws {
        let gone = try departing()
        let followed = [uuid("K000384"), uuid("W000805"), uuid(gone.id)]
        let manifest = try roster()

        let loading = FollowedMembersSummary.make(subscribedIDs: followed, manifest: [])
        XCTAssertEqual(loading.countText, "You follow 3 members.")

        let unchecked = FollowedMembersSummary.make(subscribedIDs: followed, manifest: manifest)
        XCTAssertEqual(unchecked.count, 3, "the default keeps the total, as before")

        let loaded = FollowedMembersSummary.make(subscribedIDs: followed, manifest: manifest, manifestCanTellWhoLeft: true)
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded.countText, "You follow 2 members.")
        XCTAssertEqual(loaded.preview.map(\.id), ["K000384", "W000805"])
        XCTAssertEqual(loaded.remainingCount, 0)

        XCTAssertTrue(CongressTabModel.canTellWhoLeft(manifest: manifest, loadedWithoutError: true))
        XCTAssertFalse(CongressTabModel.canTellWhoLeft(manifest: manifest, loadedWithoutError: false), "the load failed")
        XCTAssertFalse(CongressTabModel.canTellWhoLeft(manifest: try roster(houseShort: 36), loadedWithoutError: true))
    }

    // MARK: - Representatives in Members you follow (UX-39b)

    func testANumberedDistrictLeavesOutBothSenatorsAndTheHouseMember() throws {
        let sanders = try member("S000033", "Bernard Sanders", chamber: Self.senate, state: "VT", party: "I")
        let manifest = try roster(plus: [sanders])
        let followed = ["K000384", "W000805", "W000831", "S000033", "H-VA-10"].map(uuid)

        let split = CongressTabModel.splitFollowedMembers(followedIDs: followed, state: "VA", district: "11", in: manifest)

        XCTAssertEqual(Set(split.others.map(\.id)), ["S000033", "H-VA-10"], "another Virginia district stays")
        XCTAssertEqual(split.representatives.map(\.id), ["K000384", "W000805", "W000831"])
        XCTAssertTrue(CongressTabModel.followsEveryRepresentative(split.representatives, followedIDs: followed))
        XCTAssertFalse(split.followsOnlyRepresentatives)
        XCTAssertEqual(split.unfollowedRepresentatives, [])
    }

    func testAnAtLargeDistrictLeavesOutItsOneHouseMember() throws {
        let manifest = try roster()
        for district in ["00", "0", "At-Large", "AL"] {
            let followed = ["H-WY-1", "S-WY-1", "H-VA-1"].map(uuid)
            let split = CongressTabModel.splitFollowedMembers(followedIDs: followed, state: "WY", district: district, in: manifest)
            XCTAssertEqual(split.others.map(\.id), ["H-VA-1"], district)
            XCTAssertEqual(Set(split.representatives.map(\.id)), ["S-WY-1", "S-WY-2", "H-WY-1"], district)
            XCTAssertEqual(split.unfollowedRepresentatives.map(\.id), ["S-WY-2"], district)
            XCTAssertFalse(CongressTabModel.followsEveryRepresentative(split.representatives, followedIDs: followed), district)
        }
    }

    /// A delegate's seat (DC and the territories): the delegate is the user's House member, and there are no senators.
    func testADelegatesSeatLeavesOutTheDelegate() throws {
        let delegate = try member("X000201", "Delegate DC", chamber: Self.house, state: "DC", district: "0", party: "D")
        let manifest = try roster(plus: [delegate])
        let followed = [delegate.id, "K000384"].map(uuid)
        for district in ["98", "0", "At-Large"] {
            let split = CongressTabModel.splitFollowedMembers(followedIDs: followed, state: "DC", district: district, in: manifest)
            XCTAssertEqual(split.others.map(\.id), ["K000384"], district)
            XCTAssertEqual(split.representatives.map(\.id), [delegate.id], district)
            XCTAssertTrue(CongressTabModel.followsEveryRepresentative(split.representatives, followedIDs: followed), district)
        }
        XCTAssertEqual(CongressTabModel.chamberCounts(in: manifest).house, 435, "the delegate is not a voting seat")
    }

    /// Without a district only the senators are the user's: every House member stays in Members you follow.
    func testNoDistrictLeavesOutTheSenatorsOnly() throws {
        let manifest = try roster()
        let followed = ["K000384", "W000805", "W000831"].map(uuid)

        let split = CongressTabModel.splitFollowedMembers(followedIDs: followed, state: "VA", district: "", in: manifest)

        XCTAssertEqual(split.others.map(\.id), ["W000831"])
        XCTAssertEqual(split.representatives.map(\.id), ["K000384", "W000805"])
        XCTAssertTrue(CongressTabModel.followsEveryRepresentative(split.representatives, followedIDs: followed))

        let noState = CongressTabModel.splitFollowedMembers(followedIDs: followed, state: "", district: "", in: manifest)
        XCTAssertEqual(noState.others.count, 3, "no address: nobody is left out")
        XCTAssertEqual(noState.representatives, [])
        XCTAssertFalse(CongressTabModel.followsEveryRepresentative(noState.representatives, followedIDs: followed), "no representatives")
    }

    func testFollowingOnlyYourRepresentatives() throws {
        let followed = ["K000384", "W000805"].map(uuid)
        let split = CongressTabModel.splitFollowedMembers(
            followedIDs: followed,
            state: "VA",
            district: "11",
            in: try roster()
        )

        XCTAssertEqual(split.others, [])
        XCTAssertTrue(split.followsOnlyRepresentatives)
        XCTAssertFalse(CongressTabModel.followsEveryRepresentative(split.representatives, followedIDs: followed), "not the House member")
        XCTAssertEqual(split.unfollowedRepresentatives.map(\.id), ["W000831"])
        XCTAssertEqual(CongressFollowedMembersSection.onlyRepresentativesEmptyText, "Follow other members to see their bills on your Bills tab.")
        XCTAssertEqual(YourRepresentativesContent.followsRepresentativesText, "You follow your representatives.")
    }
}

// MARK: - Fakes held mid-request

/// A members list whose cached copy is fresh only as `freshCache` (none until a test sets one), and whose request
/// waits for `hold` (when set) and then gives
/// `result`; a cancelled wait throws, as a cancelled request does.
@MainActor
private final class HeldCongressService: CongressServicing {
    var result: Result<[CongressMemberManifestItem], Error> = .success([])
    var hold: CancellableGate?
    private let cachedManifest: [CongressMemberManifestItem]?

    init(cachedManifest: [CongressMemberManifestItem]?) {
        self.cachedManifest = cachedManifest
    }

    func getCongressMembersManifest() async throws -> CongressMembersManifest {
        if let hold { try await hold.wait() }
        return CongressMembersManifest(members: try result.get())
    }

    func cachedCongressMembersManifest() -> CongressMembersManifest? { cachedManifest.map { CongressMembersManifest(members: $0) } }

    /// The list on disk while it is still fresh: none until a test sets one.
    var freshCache: [CongressMemberManifestItem]?

    func cachedCongressMembersManifest(maxAge: TimeInterval) -> CongressMembersManifest? {
        freshCache.map { CongressMembersManifest(members: $0) }
    }

    /// No test here reads a member's record.
    func getCongressMemberRecord(bioguideId: String, limit: Int, cursor: String?) async throws -> UserAPIContractsV1.CongressMemberRecord {
        throw FakeServiceError()
    }
}

/// Preferences whose PUT waits for `putHold` (when set), then throws `putError` when set.
@MainActor
private final class HeldPreferencesService: PreferencesServicing {
    var preferences: [PreferencesItem] = []
    var putHold: CancellableGate?
    var putError: Error?
    private(set) var deleteCalls: [[PreferencesItem]] = []

    func getPreferences() async throws -> [PreferencesItem] { preferences }

    func putPreferences(_ items: [PreferencesItem]) async throws {
        if let putHold { try await putHold.wait() }
        if let putError { throw putError }
    }

    func deletePreferences(_ items: [PreferencesItem]) async throws {
        deleteCalls.append(items)
    }
}
