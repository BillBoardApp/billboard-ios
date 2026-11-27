import Foundation
import os

/// On-disk cache of the last known `UserProfile` per user (email, birth year,
/// party, district), kept out of UserDefaults.
///
/// Files live in Application Support, are written with
/// `completeFileProtectionUntilFirstUserAuthentication`, and the directory is
/// excluded from backups because the profile is re-fetched after sign-in.
enum UserProfileDiskCache {
    private static let directoryName = "UserProfileCache"

    static func data(userId: String) -> Data? {
        guard let fileURL = fileURL(userId: userId) else { return nil }
        return try? Data(contentsOf: fileURL)
    }

    static func store(_ data: Data, userId: String) {
        guard let fileURL = fileURL(userId: userId) else { return }
        do {
            try prepareDirectory(at: fileURL.deletingLastPathComponent())
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            AppLog.store.error("UserProfileDiskCache write failed: \(String(describing: error), privacy: .private)")
        }
    }

    static func remove(userId: String) {
        guard let fileURL = fileURL(userId: userId) else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }

    static func removeAll() {
        guard let directory = directoryURL() else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    private static func directoryURL() -> URL? {
        guard let supportDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return supportDirectory.appendingPathComponent(directoryName, isDirectory: true)
    }

    private static func fileURL(userId: String) -> URL? {
        guard let userId = userId.trimmedNonEmpty, let directory = directoryURL() else { return nil }
        return directory
            .appendingPathComponent(safeFileName(for: userId))
            .appendingPathExtension("json")
    }

    private static func prepareDirectory(at url: URL) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        var directory = url
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try directory.setResourceValues(resourceValues)
    }

    /// Cognito user ids are UUIDs; anything else is reduced to a safe file name.
    private static func safeFileName(for userId: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let sanitized = String(userId.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return sanitized.isEmpty ? "profile" : sanitized
    }
}
