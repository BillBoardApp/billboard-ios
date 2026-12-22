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

    /// The account's refresh at launch; the account may write (an attested adult).
    private func refresh(_ store: UserStore, _ userId: String) async {
        let me = Data(#"{"userId":"\#(userId)","adultStatus":"attested_adult","deletionStatus":"not_requested","canWrite":true}"#.utf8)
        await APIClient.$current.withValue(APIClient(transport: { _ in me })) {
            await store.refresh(userId: userId, attributes: [])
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

    func testSignOutForgetsTheProfile() async {
        let (user, userId) = makeUser(LoadingPreferencesService())
        await refresh(user, userId)
        XCTAssertTrue(followsAreKnown(user))
        user.clearForSignOut()
        XCTAssertFalse(followsAreKnown(user))
    }
}
