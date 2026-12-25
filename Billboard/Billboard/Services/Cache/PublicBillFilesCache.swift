import Foundation

/// The public bill files this phone has downloaded, as they came, so each is downloaded again only when the index names
/// another. They are public and the same for everyone: which bills someone opened is never here, or anywhere.
///
/// In Caches, which iOS leaves out of backups and may empty. Signing in empties it too (`AuthManager.signedIn()`), as an
/// account has a list of its own.
nonisolated struct PublicBillFilesCache: Sendable {
    static let indexName = "index.json"
    /// A newer index whose list is not here yet.
    static let newIndexName = "index-new.json"

    /// Nil saves nothing.
    let directory: URL?

    init(directory: URL? = Self.standardDirectory) {
        self.directory = directory
    }

    static var standardDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("PublicBills", isDirectory: true)
    }

    func data(_ name: String) -> Data? {
        directory.flatMap { try? Data(contentsOf: $0.appendingPathComponent(name)) }
    }

    func has(_ name: String) -> Bool {
        directory.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) } ?? false
    }

    /// Best effort: a file that could not be saved is downloaded again next time.
    func save(_ data: Data, as name: String) {
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    /// Deletes every file but `names`: the ones an older index named.
    func keepOnly(_ names: Set<String>) {
        guard let directory, let saved = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in saved where !names.contains(name) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    func removeAll() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
    }
}
