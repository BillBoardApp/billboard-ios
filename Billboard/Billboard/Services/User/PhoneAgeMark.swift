import Foundation
import os

/// What this phone remembers about an age (project decision, 2026-12-23): that someone here answered Under 13, what Apple's
/// check led to, and whether what changed in the app is told. Never an age range. The server is never told "under 13", nor
/// anything else in this file.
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
    /// What this phone can do where a law asks for an age check (`AgeCheckModel`); nil without a limit.
    var limit: PhoneAgeLimit?
    /// The app's significant change (`AgeCheckRules.currentChange`) this phone was checked for; nil when it was not.
    var checkedChange: Int?
    /// When Apple last answered the question it is asked once in 12 months: for a change to 18 or older, or at a launch where
    /// `limit` stands against the account (`AgeCheckModel.askAboutLimit()`).
    var askedAgainAt: Date?
    /// The app's significant change nobody here has to hear about any more: the person was told of it (`ChangeNotice`), a
    /// parent or guardian agreed to it, or the app was first installed with it. Kept in the app's settings too
    /// (`PhoneAgeMarkStore.settle(change:now:)`).
    var settledChange: Int?
    /// Where the question to a parent or guardian stands; nil when the app waits for none.
    var parentConsent: ParentConsent?

    /// How long the two dates of an Under 13 are kept.
    static let underThirteenLasts: TimeInterval = 30 * 24 * 60 * 60

    /// No account can be made on this phone.
    var blocksNewAccounts: Bool { underThirteenAt != nil || accountUnderThirteenAt != nil }

    var isEmpty: Bool { self == PhoneAgeMark() }

    /// The day after which Apple can be asked again, when it last answered at `date`: 12 months later.
    static func askAgainDay(after date: Date) -> Date {
        Calendar(identifier: .gregorian).date(byAdding: .year, value: 1, to: date) ?? date
    }

    /// The mark without a date that is over. One in the future is over too: the phone's clock was wrong.
    func dropping(expiredAt now: Date) -> PhoneAgeMark {
        func current(_ date: Date?) -> Date? {
            date.flatMap { (0..<Self.underThirteenLasts).contains(now.timeIntervalSince($0)) ? $0 : nil }
        }
        var kept = self
        kept.underThirteenAt = current(underThirteenAt)
        kept.accountUnderThirteenAt = current(accountUnderThirteenAt)
        kept.askedAgainAt = askedAgainAt.flatMap { $0 <= now && now < Self.askAgainDay(after: $0) ? $0 : nil }
        return kept
    }
}

/// Keeps the mark in one small file in Application Support, left out of backups like the profile cache
/// (`UserProfileDiskCache`): a new phone may belong to someone else. Not in the Keychain, which would outlive a deleted
/// app. The mark is about the phone, so signing out leaves it.
nonisolated struct PhoneAgeMarkStore: Sendable {
    private let directory: URL?
    /// The app's settings, where the settled change is kept as well (`settle(change:now:)`). Nil leaves them out: only the age
    /// check needs them. `UserDefaults` can be used from any thread, though it is not marked `Sendable`.
    nonisolated(unsafe) private let settings: UserDefaults?

    /// `directory` holds the file (tests give their own).
    init(directory: URL? = Self.standardDirectory, settings: UserDefaults? = nil) {
        self.directory = directory
        self.settings = settings
    }

    static var standardDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("AgeCheck", isDirectory: true)
    }

    private static let settledChangeSetting = "ageCheck.settledChange"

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

    /// What Apple's check led to: `limit`, for the app's change number `change`. Both are nil when no law applies here.
    /// `askedAgainAt` is set when that was the question of the year; without it the earlier date stays.
    func rememberCheck(limit: PhoneAgeLimit?, change: Int?, askedAgainAt: Date?, now: Date = Date()) {
        var mark = load(now: now)
        mark.limit = limit
        mark.checkedChange = change
        mark.askedAgainAt = askedAgainAt ?? mark.askedAgainAt
        save(mark)
    }

    /// Where the question to a parent or guardian stands; nil when the app waits for none.
    func rememberParentConsent(_ consent: ParentConsent?, now: Date = Date()) {
        var mark = load(now: now)
        mark.parentConsent = consent
        save(mark)
    }

    /// Nobody here has to hear about the app's change number `change` any more, so no parent is waited for either.
    ///
    /// The app's settings keep it too. A backup brings those to a new phone, with the one that tells an earlier version
    /// (`EarlierVersion`) and without this file, and whoever had heard of the change would hear of it again there. The file
    /// comes first: until the phone has been unlocked once neither can be read, so an update looks like a new install, and
    /// the file can't be written.
    func settle(change: Int, now: Date = Date()) {
        var mark = load(now: now)
        mark.settledChange = change
        mark.parentConsent = nil
        guard save(mark) else { return }
        settings?.set(change, forKey: Self.settledChangeSetting)
    }

    /// The saved mark, empty when there is none or the file is damaged. A mark that is over is deleted here, and the app
    /// loads the mark at every start.
    @discardableResult
    func load(now: Date = Date()) -> PhoneAgeMark {
        var mark = loadFile(now: now)
        mark.settledChange = mark.settledChange ?? settings?.object(forKey: Self.settledChangeSetting) as? Int
        return mark
    }

    private func loadFile(now: Date) -> PhoneAgeMark {
        guard let file, let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(PhoneAgeMark.self, from: data) else { return PhoneAgeMark() }
        let mark = saved.dropping(expiredAt: now)
        if mark != saved { save(mark) }
        return mark
    }

    /// False when it could not be written.
    @discardableResult
    private func save(_ mark: PhoneAgeMark) -> Bool {
        guard var directory, let file else { return false }
        guard !mark.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            return true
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
            return true
        } catch {
            AppLog.store.error("The phone's age mark was not saved: \(String(describing: error), privacy: .private)")
            return false
        }
    }
}

#if DEBUG
extension PhoneAgeMarkStore {
    /// The check's file in a debug launch with a stand-in (`-bbAgeCheck`): apart from the real one, and new each time, so
    /// that no launch finds what another one led to.
    static var standIn: PhoneAgeMarkStore {
        PhoneAgeMarkStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("AgeCheck-\(UUID().uuidString)", isDirectory: true))
    }
}
#endif
