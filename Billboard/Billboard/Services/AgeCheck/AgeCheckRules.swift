import Foundation

/// The rules of Apple's age check: what follows from an answer. Plain functions, with no clock, no file and no Apple
/// framework, so every answer can be tested.
///
/// Apple says whether a law applies; the app never works it out. Nobody is kept out because an answer is missing, and
/// where the person and Apple disagree the younger answer holds on that phone (project decision, 2026-12-23).
nonisolated enum AgeCheckRules {
    /// The two ages the app asks Apple about.
    static let accountAge = 13
    static let adultAge = 18

    /// The number of the app's latest significant change, raised by hand, only for such a change and together with the words
    /// about it (`ChangeNotice`). A phone checked under a lower number is checked once more. Version 1.4, which opens
    /// Billboard to people under 18, is number 1.
    static let currentChange = 1

    /// What an age range leads to, by its lowest age alone: Apple may use a law's own age groups and not the app's.
    static func limit(lowestAge: Int?) -> PhoneAgeLimit? {
        guard let lowestAge, lowestAge >= accountAge else { return .readingOnly }
        return lowestAge >= adultAge ? nil : .votesNotCounted
    }

    /// Whether `limit` stands against using an account for `group` on the phone.
    static func limit(_ limit: PhoneAgeLimit?, stops group: AgeGroup) -> Bool {
        switch limit {
        case nil: return false
        case .votesNotCounted: return group == .adult
        case .readingOnly: return true
        }
    }

    /// What follows from Apple's `duties` for someone who had the app before its latest change. Apple's set can name what
    /// a law asks for people of any age, so the check's result says which part is about this person: `limit` is set only
    /// for someone Apple says is under 18.
    static func changeStep(duties: AgeDuties, limit: PhoneAgeLimit?) -> ChangeStep? {
        if limit != nil { return duties.contains(.parentConsent) ? .askParent : nil }
        return duties.contains(.changeNotice) ? .tell : nil
    }
}

/// What a law asks of the app about its latest significant change.
nonisolated enum ChangeStep: Equatable, Sendable {
    /// Tell the person what changed, once.
    case tell
    /// Wait for a parent or guardian to agree to it.
    case askParent
}

/// Where the question to a parent or guardian stands. The app stays closed meanwhile (`ParentConsentView`).
nonisolated enum ParentConsent: String, Codable, Sendable {
    case notAsked
    /// It was sent. Apple keeps no "still waiting" to look up, so this phone remembers that it asked.
    case asked
    /// The answer was no. They can be asked again.
    case declined
}

/// What a phone can do where Apple's check led to a limit. All the app keeps of the check's result: never the age range.
nonisolated enum PhoneAgeLimit: String, Codable, Sendable {
    /// An account can be used here only as one for ages 13 to 17.
    case votesNotCounted
    /// No account can be used here.
    case readingOnly
}
