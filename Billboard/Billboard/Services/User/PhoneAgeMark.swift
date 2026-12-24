import Foundation
import os

/// What this phone remembers about an age: only that someone here answered Under 13 (project decision, 2026-12-23).
/// The server is never told "under 13".
nonisolated struct PhoneAgeMark: Codable, Equatable, Sendable {
    /// When someone last answered Under 13 on Create account here. No account can be made on this phone for 30 days after
    /// it, so a second try with another answer does not work.
    var underThirteenAt: Date?
    /// The same for an account that was signed in, apart from the other: putting this one right leaves that one.
    var accountUnderThirteenAt: Date?
    /// For that account: the date the server gave the under-18 answer sent for it. It tells that answer from any other
    /// one, so the phone keeps no account here. Kept for as long as the account may be opened here, because it has to be
    /// deleted until it gets another answer.
    var underThirteenAnswer: String?

    /// How long the two dates are kept.
    static let underThirteenLasts: TimeInterval = 30 * 24 * 60 * 60

    /// No account can be made on this phone.
    var blocksNewAccounts: Bool { underThirteenAt != nil || accountUnderThirteenAt != nil }

    var isEmpty: Bool { !blocksNewAccounts && underThirteenAnswer == nil }

    /// The mark without a date that is over. One in the future is over too: the phone's clock was wrong.
    func dropping(expiredAt now: Date) -> PhoneAgeMark {
        func current(_ date: Date?) -> Date? {
            date.flatMap { (0..<Self.underThirteenLasts).contains(now.timeIntervalSince($0)) ? $0 : nil }
        }
        var kept = self
        kept.underThirteenAt = current(underThirteenAt)
        kept.accountUnderThirteenAt = current(accountUnderThirteenAt)
        return kept
    }
}

/// Keeps the mark in one small file in Application Support, left out of backups like the profile cache
/// (`UserProfileDiskCache`): a new phone may belong to someone else. Not in the Keychain, which would outlive a deleted
/// app. The mark is about the phone, so signing out leaves it.
nonisolated struct PhoneAgeMarkStore: Sendable {
    private let directory: URL?

    /// `directory` holds the file (tests give their own).
    init(directory: URL? = Self.standardDirectory) {
        self.directory = directory
    }

    static var standardDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("AgeCheck", isDirectory: true)
    }

    private var file: URL? { directory?.appendingPathComponent("mark.json") }

    /// Create account is closed on this phone.
    func blocksNewAccounts(now: Date = Date()) -> Bool {
        load(now: now).blocksNewAccounts
    }

    /// The account's under-18 answer, which the server stored at `answer`, was Under 13 on this phone.
    func isUnderThirteen(answer: String?) -> Bool {
        guard let answer else { return false }
        return load().underThirteenAnswer == answer
    }

    /// Someone answered Under 13 here; `answer` is the date the server gave it for a signed-in account.
    func rememberUnderThirteen(answer: String? = nil, now: Date = Date()) {
        var mark = load(now: now)
        if let answer {
            mark.accountUnderThirteenAt = now
            mark.underThirteenAnswer = answer
        } else {
            mark.underThirteenAt = now
        }
        save(mark)
    }

    /// The account whose Under 13 the server stored at `answer` has another answer now: the tap was a slip. An Under 13
    /// on Create account stays.
    func forgetUnderThirteen(answer: String?) {
        guard isUnderThirteen(answer: answer) else { return }
        var mark = load()
        mark.accountUnderThirteenAt = nil
        mark.underThirteenAnswer = nil
        save(mark)
    }

    /// The account whose under-18 answer the server stored at `answer` was deleted. No account can be made here for the
    /// rest of the 30 days.
    func forgetAccount(answer: String?) {
        guard isUnderThirteen(answer: answer) else { return }
        var mark = load()
        mark.underThirteenAnswer = nil
        save(mark)
    }

    /// The saved mark, empty when there is none or the file is damaged. A mark that is over is deleted here, and the app
    /// loads the mark at every start.
    @discardableResult
    func load(now: Date = Date()) -> PhoneAgeMark {
        guard let file, let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(PhoneAgeMark.self, from: data) else { return PhoneAgeMark() }
        let mark = saved.dropping(expiredAt: now)
        if mark != saved { save(mark) }
        return mark
    }

    private func save(_ mark: PhoneAgeMark) {
        guard var directory, let file else { return }
        guard !mark.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            )
            // On the folder: an atomic write replaces the file, and its own setting with it.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try JSONEncoder().encode(mark)
                .write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            AppLog.store.error("The phone's age mark was not saved: \(String(describing: error), privacy: .private)")
        }
    }
}
