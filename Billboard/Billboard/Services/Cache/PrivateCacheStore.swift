import Foundation
import os

/// Small per-account caches that say how someone votes or which bills they act on (the votes, the Civic Score, Updates'
/// recent actions, the Weekly Brief), kept out of `UserDefaults` because iOS copies that file into every device backup.
///
/// Each value is one file in Application Support, readable only after the first unlock following a restart, in a folder
/// excluded from backups. Not in Caches (`DiskJSONCache`): iOS may empty that folder, and a vote not saved yet exists
/// nowhere else. After a restore on another phone the stores read everything from the server again.
///
/// The calls and keys are those of the `UserDefaults` the values were kept in up to 1.3. A value still there moves to
/// its file the first time it is read, and leaves `UserDefaults` only once the file is written.
struct PrivateCacheStore {
    private static let folderName = "PrivateCache"
    private static let suiteFolderKey = "PrivateCacheStore.folder"

    /// Where the values were kept up to 1.3.
    private let defaults: UserDefaults
    let folder: URL

    /// - Parameter defaults: `.standard` in the app. Any other suite (tests) gets a temporary folder of its own, named in
    ///   the suite, so two instances of one suite share it and two suites never do.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults === UserDefaults.standard {
            folder = URL.applicationSupportDirectory.appending(path: Self.folderName, directoryHint: .isDirectory)
        } else {
            let id = defaults.string(forKey: Self.suiteFolderKey) ?? UUID().uuidString
            defaults.set(id, forKey: Self.suiteFolderKey)
            folder = URL.temporaryDirectory.appending(path: "\(Self.folderName)-\(id)", directoryHint: .isDirectory)
        }
    }

    // MARK: - Read

    func data(forKey key: String) -> Data? { value(forKey: key) as? Data }
    func stringArray(forKey key: String) -> [String]? { value(forKey: key) as? [String] }
    func dictionary(forKey key: String) -> [String: Any]? { value(forKey: key) as? [String: Any] }

    /// Every key with a value, in a file or still in `UserDefaults`.
    func keys(withPrefix prefix: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return Set(files.compactMap(\.removingPercentEncoding))
            .union(defaults.dictionaryRepresentation().keys)
            .filter { $0.hasPrefix(prefix) }
            .sorted()
    }

    private func value(forKey key: String) -> Any? {
        let file = fileURL(forKey: key)
        if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
            guard let data = try? Data(contentsOf: file) else { return nil }
            return try? PropertyListSerialization.propertyList(from: data, format: nil)
        }
        guard let earlier = defaults.object(forKey: key) else { return nil }
        set(earlier, forKey: key)
        return earlier
    }

    // MARK: - Write

    /// Writes a property list value (`Data`, strings, dates, and arrays and dictionaries of them) and removes the copy
    /// in `UserDefaults`. False, with that copy left as it was, when the file could not be written.
    @discardableResult
    func set(_ value: Any, forKey key: String) -> Bool {
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
            try prepareFolder()
            try data.write(to: fileURL(forKey: key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            AppLog.store.error("PrivateCacheStore write failed: \(String(describing: error), privacy: .private)")
            return false
        }
        defaults.removeObject(forKey: key)
        return true
    }

    func removeObject(forKey key: String) {
        try? FileManager.default.removeItem(at: fileURL(forKey: key))
        defaults.removeObject(forKey: key)
    }

    /// Removes every file, for a UI test that starts from a fresh install (`AppLaunchOptions`).
    func removeAllFiles() {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Files

    /// The key with everything but letters, digits, ".", "_" and "-" percent-encoded, so `keys(withPrefix:)` can read
    /// it back.
    private func fileURL(forKey key: String) -> URL {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        let name = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
        return folder.appending(component: name, directoryHint: .notDirectory)
    }

    /// Nothing is written until the folder is excluded from backups: a failure here fails the write.
    private func prepareFolder() throws {
        try FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        guard try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true else { return }
        var excluded = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
    }
}
