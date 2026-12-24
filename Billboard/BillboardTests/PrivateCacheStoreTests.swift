import Security
import XCTest
@testable import Billboard

/// The caches that say how someone votes are files kept out of device backups (`PrivateCacheStore`), not
/// `UserDefaults`; what 1.3 left there moves over without losing a vote.
@MainActor
final class PrivateCacheStoreTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let suite = "PrivateCacheStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let folder = PrivateCacheStore(defaults: defaults).folder
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        return defaults
    }

    // MARK: - Files

    func testValuesReadBackAsTheyWereSet() throws {
        let defaults = try makeDefaults()
        let store = PrivateCacheStore(defaults: defaults)
        let day = Date(timeIntervalSinceReferenceDate: 800_000_000)
        store.set(Data("votes".utf8), forKey: "data")
        store.set(["b", "a"], forKey: "strings")
        store.set(["BILLS-119hr1": day], forKey: "dates")

        let relaunched = PrivateCacheStore(defaults: defaults)
        XCTAssertEqual(relaunched.data(forKey: "data"), Data("votes".utf8))
        XCTAssertEqual(relaunched.stringArray(forKey: "strings"), ["b", "a"])
        XCTAssertEqual(relaunched.dictionary(forKey: "dates") as? [String: Date], ["BILLS-119hr1": day])
        XCTAssertNil(relaunched.data(forKey: "strings"), "another type reads as nothing")
        XCTAssertNil(relaunched.data(forKey: "never set"))
    }

    /// The app's own folder: in Application Support, which iOS never empties (unlike Caches), and out of backups.
    func testTheAppsFolderIsExcludedFromBackups() throws {
        let store = PrivateCacheStore()
        let key = "PrivateCacheStoreTests.\(UUID().uuidString)"
        addTeardownBlock { @MainActor in store.removeObject(forKey: key) }
        XCTAssertTrue(store.set(Data("vote".utf8), forKey: key))

        XCTAssertEqual(store.folder.deletingLastPathComponent().standardizedFileURL, URL.applicationSupportDirectory.standardizedFileURL)
        let values = try store.folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
        XCTAssertNil(UserDefaults.standard.object(forKey: key))
    }

    /// A folder that lost its mark (a crash between creating and marking it) gets it back at the next write.
    func testAFolderWithoutTheMarkIsMarkedAtTheNextWrite() throws {
        let store = PrivateCacheStore(defaults: try makeDefaults())
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)

        store.set(Data("vote".utf8), forKey: "key")

        XCTAssertEqual(try store.folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testKeysReadBackWhateverTheirCharactersAre() throws {
        let store = PrivateCacheStore(defaults: try makeDefaults())
        let keys = ["cache.v1.a/b", "cache.v1.a_b", "cache.v1.50% é"]
        for key in keys { store.set(Data(key.utf8), forKey: key) }

        XCTAssertEqual(store.keys(withPrefix: "cache.v1."), keys.sorted())
        for key in keys { XCTAssertEqual(store.data(forKey: key), Data(key.utf8), key) }
        store.removeObject(forKey: keys[0])
        XCTAssertEqual(store.keys(withPrefix: "cache.v1."), keys.dropFirst().sorted())
    }

    // MARK: - What 1.3 left in UserDefaults

    func testAValueLeftInUserDefaultsMovesToItsFileOnce() throws {
        let defaults = try makeDefaults()
        defaults.set(["earlier"], forKey: "key")
        let store = PrivateCacheStore(defaults: defaults)
        XCTAssertEqual(store.keys(withPrefix: "key"), ["key"], "a purge finds it before it moves")

        XCTAssertEqual(store.stringArray(forKey: "key"), ["earlier"])

        XCTAssertNil(defaults.object(forKey: "key"), "gone from UserDefaults")
        XCTAssertEqual(PrivateCacheStore(defaults: defaults).stringArray(forKey: "key"), ["earlier"])
    }

    func testRemovingAValueRemovesTheCopyInUserDefaultsToo() throws {
        let defaults = try makeDefaults()
        defaults.set(["earlier"], forKey: "key")
        PrivateCacheStore(defaults: defaults).removeObject(forKey: "key")
        XCTAssertNil(PrivateCacheStore(defaults: defaults).stringArray(forKey: "key"))
    }

    /// The file cannot be written (a full disk; here a file sits where the folder goes): the value still reads, stays
    /// in `UserDefaults`, and moves at a later launch.
    func testAValueThatCannotMoveIsNotLost() throws {
        let defaults = try makeDefaults()
        defaults.set(["earlier"], forKey: "key")
        let store = PrivateCacheStore(defaults: defaults)
        try Data().write(to: URL(filePath: store.folder.path(percentEncoded: false).trimmingSuffix("/")))

        XCTAssertEqual(store.stringArray(forKey: "key"), ["earlier"])
        XCTAssertEqual(defaults.stringArray(forKey: "key"), ["earlier"], "kept until the file is written")

        try FileManager.default.removeItem(at: store.folder)
        XCTAssertEqual(store.stringArray(forKey: "key"), ["earlier"])
        XCTAssertNil(defaults.object(forKey: "key"))
    }

    /// The upgrade from 1.3: rows, a vote not saved yet and a bill asked again, all in UserDefaults, load in the first
    /// launch and in the next, and none stays in UserDefaults.
    func testTheVotesOf13SurviveTheUpgrade() throws {
        let defaults = try makeDefaults()
        let key = "BillVoteCache.v1.account"
        let now = Date()
        let mark = BillVoteCache.UnsavedVote(vote: .nay, sentAt: now, reasons: ["education"], autoResent: false)
        defaults.set(try JSONEncoder().encode(["BILLS-119hr1": BillVoteCache.Entry.voted(BillVote(vote: .nay, votedAt: now, cachedAt: now))]), forKey: key)
        defaults.set(try JSONEncoder().encode(["BILLS-119hr1": mark]), forKey: BillVoteCache.unsavedVotesKey(for: key))
        defaults.set(["BILLS-119hr2": now], forKey: BillVoteCache.askedAgainKey(for: key))
        defaults.set(true, forKey: BillVoteCache.earlierAbstainsDroppedKey(for: key))

        for launch in ["first", "second"] {
            let cache = BillVoteCache(scope: "account", defaults: defaults)
            XCTAssertEqual(cache.getState(for: "BILLS-119hr1"), .voted(.nay), launch)
            XCTAssertEqual(cache.unsavedVote(for: "BILLS-119hr1"), mark, launch)
            XCTAssertTrue(cache.isAskedAgain(billId: "BILLS-119hr2"), launch)
            XCTAssertEqual(
                defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("BillVoteCache") },
                [BillVoteCache.earlierAbstainsDroppedKey(for: key)],
                "\(launch): only the mark, which names no bill"
            )
        }
    }

    /// Signing out right after the upgrade, before a store read its cache, clears what 1.3 left as well.
    func testSignOutClearsWhatNoStoreHasReadYet() throws {
        let defaults = try makeDefaults()
        let keys = [
            "BillVoteCache.v1.account", "BillVoteCache.v1.account.unconfirmed", "BillVoteCache.v1.account.askedAgain",
            "billboard.civicScore.latest.v2.account", "BillBoard.weeklyDigest.v1.digest.account",
            RecentActionsStore.listStorageName(scope: "account"), RecentActionsStore.seenStorageName(scope: "account")
        ]
        for key in keys { defaults.set(Data("{}".utf8), forKey: key) }

        UserLocalDataPurge.purge(userId: "account", defaults: defaults)

        let store = PrivateCacheStore(defaults: defaults)
        for key in keys { XCTAssertNil(store.data(forKey: key), key) }
    }

    // MARK: - The address draft

    /// Only the items under the prefix change, and their values stay.
    func testAnItemSavedUpTo13IsKeptToThisDevice() throws {
        let service = "PrivateCacheStoreTests.\(UUID().uuidString)"
        let earlier = KeychainStore(service: service, accessibility: .systemDefault)
        addTeardownBlock { earlier.deleteAll(accountPrefix: "") }
        earlier.set("draft", account: "address.one")
        earlier.set("other", account: "device")
        XCTAssertEqual(try accessibility(service, "address.one"), kSecAttrAccessibleWhenUnlocked as String, "precondition")

        let current = KeychainStore(service: service, accessibility: .whenUnlockedThisDeviceOnly)
        current.applyAccessibility(accountPrefix: "address")

        XCTAssertEqual(try accessibility(service, "address.one"), kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertEqual(try accessibility(service, "device"), kSecAttrAccessibleWhenUnlocked as String)
        XCTAssertEqual(current.string(account: "address.one"), "draft")
    }

    func testAnAddressDraftIsSavedForThisDeviceOnly() throws {
        let user = UUID().uuidString
        let defaults = try makeDefaults()
        addTeardownBlock { @MainActor in VerificationAddressStore.clear(userId: user, defaults: defaults) }
        VerificationAddressStore.save(line1: "1 Example St", line2: nil, city: "Springfield", state: "IL", zip: "00000", userId: user, defaults: defaults)

        XCTAssertEqual(
            try accessibility(KeychainStore.appServiceName, "verification_address_draft.\(user)"),
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
        )
        XCTAssertEqual(VerificationAddressStore.load(userId: user, defaults: defaults)?.line1, "1 Example St")
    }

    private func accessibility(_ service: String, _ account: String) throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true
        ]
        var item: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &item), errSecSuccess)
        return try XCTUnwrap((item as? [String: Any])?[kSecAttrAccessible as String] as? String)
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
