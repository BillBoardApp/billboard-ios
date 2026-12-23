import Amplify
import XCTest
@testable import Billboard

/// Whether the account's follows and watches are known is its own fact (`UserStore.isProfileLoaded`). Updates read it from
/// `errorMessage`, which a failed save sets too, so a district or topics that did not save made Updates treat a loaded
/// profile as one that never loaded (UX-48). A load that fails still leaves the follows unknown.
@MainActor
final class ProfileLoadedTests: XCTestCase {
    private static let watched = "BILLS-119hr901"
    private static let offline = URLError(.notConnectedToInternet)

    /// The preferences load of `UserStore.refresh`, held or failed as a test asks.
    private final class LoadingPreferencesService: PreferencesServicing {
        var items: [PreferencesItem] = []
        var loadError: Error?
        var saveError: Error?
        var hold: CancellableGate?
        private(set) var loads = 0

        func getPreferences() async throws -> [PreferencesItem] {
            loads += 1
            try await hold?.wait()
            if let loadError { throw loadError }
            return items
        }

        func putPreferences(_ items: [PreferencesItem]) async throws {
            if let saveError { throw saveError }
        }

        func deletePreferences(_ items: [PreferencesItem]) async throws {
            if let saveError { throw saveError }
        }
    }

    /// A user store on `preferences` and its account, whose caches are removed in teardown. Nothing is loaded yet.
    private func makeUser(_ preferences: LoadingPreferencesService) -> (store: UserStore, userId: String) {
        let userId = "profile-loaded-tests-\(UUID().uuidString)"
        addTeardownBlock { @MainActor in
            UserStore.clearCachedProfile(userId: userId)
            UserDefaults.standard.removeObject(forKey: "\(AccountComplianceStorage.cachedAdultStatusKeyPrefix)\(userId)")
        }
        return (UserStore(preferencesService: preferences, congressService: FakeCongressService()), userId)
    }

    /// The account's refresh at launch; the account may write (an attested adult). `attributes` hold its location, nil
    /// when they could not be read.
    private func refresh(_ store: UserStore, _ userId: String, attributes: [AuthUserAttribute]? = []) async {
        let me = Data(#"{"userId":"\#(userId)","adultStatus":"attested_adult","deletionStatus":"not_requested","canWrite":true}"#.utf8)
        await APIClient.$current.withValue(APIClient(transport: { _ in me })) {
            await store.refresh(userId: userId, attributes: attributes)
        }
    }

    private func followsAreKnown(_ store: UserStore) -> Bool {
        NotificationsView.followsAreKnown(userStore: store)
    }

    // MARK: - A failed save

    /// Every save that sets the shared message leaves the follows known: Updates keeps this device's word on Watching,
    /// and still knows the person follows nothing.
    func testAFailedSaveDoesNotMakeALoadedProfileUnknown() async throws {
        let preferences = LoadingPreferencesService()
        let (user, userId) = makeUser(preferences)
        await refresh(user, userId)
        XCTAssertTrue(followsAreKnown(user), "precondition: the profile loaded")
        preferences.saveError = Self.offline
        let (billsStore, _, scope) = await makeCompanionStore(bills: [], groups: [])
        // Updates' list was read while the bill was watched; it is not any more.
        let row = RecentActionsStoreTests.row("r1", guid: Self.watched, watched: true)

        let saves: [(name: String, message: String, save: () async throws -> Void)] = [
            ("topics", "Couldn't update the topics you follow.", { try await user.updateFollowedTopics(topics: ["Energy"], lifeAreas: []) }),
            ("setup's topics", "Couldn't save your topics.", { try await user.setInitialPreferences(subCategories: ["Energy"], lifeAreas: []) }),
            ("members", "Couldn't follow those members.", { try await user.subscribeToCongressMembers(manifestIds: ["K000384"]) })
        ]
        for (name, message, save) in saves {
            do {
                try await save()
                XCTFail("\(name): the save failed")
            } catch {}
            XCTAssertEqual(user.errorMessage, message, "precondition")
            XCTAssertTrue(followsAreKnown(user), name)
            XCTAssertFalse(NotificationsView.followsSomething(userStore: user), "\(name): put back, so nothing is followed")
            let shown = RecentActionsStore.shown(
                row,
                billsStore: billsStore,
                watchedGUIDs: user.profile.watchedBillGUIDs,
                followsAreKnown: followsAreKnown(user)
            )
            XCTAssertFalse(shown.isWatched, "\(name): this device knows it is not watched")
        }
        await settleBillsCache(scope: scope)
    }

    // MARK: - A failed load

    /// A first load that failed left the account's id with no follows. They stay unknown while the next try runs, when
    /// it is cancelled and after a save that works, until a load works.
    func testAFailedLoadIsUnknownUntilOneWorks() async throws {
        let preferences = LoadingPreferencesService()
        preferences.items = PreferencesMutations.watchItems(for: [Self.watched])
        preferences.loadError = Self.offline
        let (user, userId) = makeUser(preferences)
        XCTAssertFalse(followsAreKnown(user), "nothing loaded yet")
        await refresh(user, userId)
        XCTAssertEqual(user.profile.id, userId, "precondition: the account's id")
        XCTAssertFalse(followsAreKnown(user))
        XCTAssertTrue(NotificationsView.followsSomething(userStore: user), "never told to follow topics")

        preferences.loadError = nil
        let hold = CancellableGate()
        preferences.hold = hold
        let retry = Task { await refresh(user, userId) }
        for _ in 0..<10_000 where preferences.loads < 2 { await Task.yield() }
        XCTAssertEqual(preferences.loads, 2, "precondition: the next try is out")
        XCTAssertFalse(followsAreKnown(user), "while it runs")
        retry.cancel()
        await retry.value
        XCTAssertNil(user.errorMessage, "precondition: a cancelled load is not reported")
        XCTAssertFalse(followsAreKnown(user), "a cancelled load loaded nothing")

        try await user.updateFollowedTopics(topics: ["Energy"], lifeAreas: [])
        XCTAssertFalse(followsAreKnown(user), "a save is not a load")

        preferences.hold = nil
        await refresh(user, userId)
        XCTAssertTrue(followsAreKnown(user))
        XCTAssertEqual(user.profile.watchedBillGUIDs, [Self.watched])
    }

    /// The copy saved on the device counts as loaded until a load over it fails, as before.
    func testTheSavedCopyIsKnownUntilALoadFails() async {
        let preferences = LoadingPreferencesService()
        preferences.items = PreferencesMutations.watchItems(for: [Self.watched])
        let (earlier, userId) = makeUser(preferences)
        await refresh(earlier, userId)

        let user = UserStore(preferencesService: preferences, congressService: FakeCongressService())
        user.prepareForRefreshBootstrap()
        user.hydrateCachedProfileIfAvailable(userId: userId)
        XCTAssertEqual(user.profile.watchedBillGUIDs, [Self.watched], "precondition: the saved copy")
        XCTAssertTrue(followsAreKnown(user))

        preferences.loadError = Self.offline
        await refresh(user, userId)
        XCTAssertFalse(followsAreKnown(user))
    }

    // MARK: - "Where do you vote?"

    /// Whether the account has no location is read from the loaded profile, not from the shared message: a save that
    /// failed (the topics here) leaves an account with no location still lacking one.
    func testAFailedSaveDoesNotHideAMissingLocation() async {
        let preferences = LoadingPreferencesService()
        let (user, userId) = makeUser(preferences)
        await refresh(user, userId)
        XCTAssertTrue(user.shouldShowOnboarding, "precondition: loaded, with no state or district")

        preferences.saveError = Self.offline
        do {
            try await user.updateFollowedTopics(topics: ["Energy"], lifeAreas: [])
            XCTFail("the save failed")
        } catch {}
        XCTAssertNotNil(user.errorMessage, "precondition")
        XCTAssertTrue(user.lacksLocationAfterRefresh)
        XCTAssertTrue(user.shouldShowOnboarding)
    }

    /// A first load that failed knows no location, and the next try clears the message as it starts. Cancelled (the
    /// launch screen's Try again), it leaves no message and no profile, which must not look like an account to ask.
    func testAFailedLoadNeverLooksLikeAMissingLocation() async {
        let preferences = LoadingPreferencesService()
        preferences.loadError = Self.offline
        let (user, userId) = makeUser(preferences)
        await refresh(user, userId)
        XCTAssertFalse(user.lacksLocationAfterRefresh)

        preferences.loadError = nil
        preferences.hold = CancellableGate()
        let retry = Task { await refresh(user, userId) }
        for _ in 0..<10_000 where preferences.loads < 2 { await Task.yield() }
        XCTAssertEqual(preferences.loads, 2, "precondition: the next try is out")
        retry.cancel()
        await retry.value
        XCTAssertNil(user.errorMessage, "precondition: a cancelled load is not reported")
        XCTAssertFalse(user.lacksLocationAfterRefresh, "nothing loaded, so nothing is known to be missing")
        XCTAssertFalse(user.shouldShowOnboarding)

        preferences.hold = nil
        await refresh(user, userId)
        XCTAssertTrue(user.shouldShowOnboarding, "the profile loaded, with no location")
    }

    /// The state and district are in the account's attributes. When those can't be read at launch, the copy saved on the
    /// device keeps its location; without a copy the location is not known, so the account is not asked for one, and no
    /// copy without it is saved for the next launch, not even by a later watch. The follows loaded all the same: Updates
    /// knows them.
    func testAttributesThatDidNotLoadAreNotAMissingLocation() async {
        let preferences = LoadingPreferencesService()
        let (earlier, userId) = makeUser(preferences)
        await refresh(earlier, userId, attributes: [
            AuthUserAttribute(.custom("state"), value: "VA"),
            AuthUserAttribute(.custom("district"), value: "11")
        ])
        let user = UserStore(preferencesService: preferences, congressService: FakeCongressService())
        user.prepareForRefreshBootstrap()
        user.hydrateCachedProfileIfAvailable(userId: userId)
        preferences.items = PreferencesMutations.watchItems(for: [Self.watched])
        await refresh(user, userId, attributes: nil)
        XCTAssertEqual([user.profile.state, user.profile.district], ["VA", "11"])
        XCTAssertEqual(user.profile.watchedBillGUIDs, [Self.watched], "the follows are the server's")
        XCTAssertTrue(followsAreKnown(user))
        XCTAssertFalse(user.shouldShowOnboarding)

        let (newPhone, otherId) = makeUser(preferences)
        await refresh(newPhone, otherId, attributes: nil)
        XCTAssertTrue(newPhone.hasRefreshedOnce, "precondition: the refresh finished")
        XCTAssertEqual(newPhone.profile.watchedBillGUIDs, [Self.watched])
        XCTAssertTrue(followsAreKnown(newPhone))
        XCTAssertFalse(newPhone.lacksLocationAfterRefresh)
        XCTAssertFalse(newPhone.shouldShowOnboarding)

        let unwatched = await newPhone.removeWatch(guid: Self.watched)?.value
        XCTAssertEqual(unwatched, true, "precondition: saved")
        let (billsStore, _, scope) = await makeCompanionStore(bills: [], groups: [])
        let shown = RecentActionsStore.shown(
            RecentActionsStoreTests.row("r1", guid: Self.watched, watched: true),
            billsStore: billsStore,
            watchedGUIDs: newPhone.profile.watchedBillGUIDs,
            followsAreKnown: followsAreKnown(newPhone)
        )
        XCTAssertFalse(shown.isWatched, "this device knows it is not watched")
        XCTAssertFalse(NotificationsView.followsSomething(userStore: newPhone), "told how to get a Weekly Brief")
        await settleBillsCache(scope: scope)

        let nextLaunch = UserStore(preferencesService: preferences, congressService: FakeCongressService())
        nextLaunch.hydrateCachedProfileIfAvailable(userId: otherId)
        XCTAssertFalse(nextLaunch.hasRefreshedOnce, "no saved copy")

        await refresh(newPhone, otherId)
        XCTAssertTrue(newPhone.shouldShowOnboarding, "read now, and there is none")
    }

    /// A read that fails once at launch does not cost a new account "Where do you vote?": it is tried again, as the user
    /// ID is. With a saved copy one try is enough. A cancelled launch stops trying.
    func testTheLaunchReadsTheAttributesAgainUnlessACopyHasTheLocation() async {
        func read(failures: Int, isLocationKnown: Bool = false, cancelledAt: TimeInterval? = nil) async -> (values: [String]?, waits: [TimeInterval], tries: Int) {
            var waits: [TimeInterval] = []
            var tries = 0
            let attributes = await LaunchAttributes.read(isLocationKnown: isLocationKnown, sleep: { delay in
                if delay == cancelledAt { throw CancellationError() }
                waits.append(delay)
            }, fetch: {
                tries += 1
                if tries <= failures { throw Self.offline }
                return [AuthUserAttribute(.custom("state"), value: "VA")]
            })
            return (attributes?.map(\.value), waits, tries)
        }
        let first = await read(failures: 0)
        XCTAssertEqual(first.values, ["VA"])
        XCTAssertEqual(first.waits, [0], "no wait when it works")
        let third = await read(failures: 2)
        XCTAssertEqual(third.values, ["VA"])
        XCTAssertEqual(third.waits, [0, 0.3, 1])
        let never = await read(failures: 9)
        XCTAssertNil(never.values, "not read is nil, not none")
        XCTAssertEqual(never.tries, 3)
        let copy = await read(failures: 9, isLocationKnown: true)
        XCTAssertNil(copy.values)
        XCTAssertEqual(copy.tries, 1)
        let cancelled = await read(failures: 9, cancelledAt: 0.3)
        XCTAssertNil(cancelled.values)
        XCTAssertEqual(cancelled.tries, 1)
    }

    func testSignOutForgetsTheProfile() async {
        let (user, userId) = makeUser(LoadingPreferencesService())
        await refresh(user, userId)
        XCTAssertTrue(followsAreKnown(user))
        user.clearForSignOut()
        XCTAssertFalse(followsAreKnown(user))
    }
}
