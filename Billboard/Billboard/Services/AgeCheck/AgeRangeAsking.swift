import Foundation

/// Apple's age tools, as much of them as Billboard uses. `AppleAgeRange` adopts this with Apple's frameworks; everything
/// else works through it, so the rules can be tested without asking Apple.
///
/// An answer is used once, in memory, and dropped: it is never saved, logged, printed or sent. No answer is only that:
/// the app does the same for a refusal, no Apple Account, no connection and a fault at Apple, so it does not keep which.
@MainActor
protocol AgeRangeAsking {
    /// What a law asks of the app for the person whose Apple Account is on this phone, or nil when Apple can't say.
    /// Shows nothing on screen.
    func duties() async -> AgeDuties?

    /// The person's age range, asked with the ages of `AgeCheckRules`. It may show Apple's own sheet, so it waits until
    /// the app is in front and none of the app's sheets is up.
    ///
    /// - Parameter isAwaited: True while someone who tapped a button waits for the answer: Apple's sheet may then go on
    ///   top of the sheet that button is on.
    func ageRange(isAwaited: @escaping @MainActor () -> Bool) async -> AgeRangeAnswer

    /// Shows Apple's own sheet about a significant change to the app, with these words, once the app is in front and none
    /// of its sheets is up. True once the person has closed it; false when Apple could not show it.
    func showChangeNotice(_ words: String) async -> Bool

    /// Asks a parent or guardian, with Apple's own screens, to agree to a significant change described in these words.
    func askParent(about words: String) async -> ParentRequest

    /// Calls `answer` with each yes or no from a parent or guardian, for as long as the app runs. One can come long after
    /// the request, also while the app was closed.
    func parentAnswers(_ answer: @escaping @MainActor (_ isYes: Bool) -> Void) async
}

/// What became of a request to a parent or guardian.
nonisolated enum ParentRequest: Equatable, Sendable {
    /// On its way. The answer comes through `AgeRangeAsking.parentAnswers`.
    case sent
    /// They agreed on this phone.
    case agreed
    /// The person did not send it after all.
    case notSent
    /// Apple takes no such request for this person: an adult, for one.
    case notForThisPerson
    case failed
}

/// What Apple says a law asks of the app for this person. Apple names neither the law nor the place. A duty Apple adds
/// later is left out until the app knows it.
nonisolated struct AgeDuties: OptionSet, Equatable, Sendable {
    let rawValue: Int

    /// The app must ask for the person's age range. The app never asks for it otherwise.
    static let ageRange = AgeDuties(rawValue: 1 << 0)
    /// An adult must be told about a significant change to the app.
    static let changeNotice = AgeDuties(rawValue: 1 << 1)
    /// A parent must agree to a significant change to the app.
    static let parentConsent = AgeDuties(rawValue: 1 << 2)
}

/// Apple's answer when the app asked for the age range.
nonisolated enum AgeRangeAnswer: Equatable, Sendable {
    /// The lowest age of the range. None means that the person is below the lowest age the app asked about.
    case range(lowest: Int?)
    case noAnswer
}

#if DEBUG
/// Answers in place of Apple, always the same way: for tests and debug launches.
struct AgeRangeStandIn: AgeRangeAsking {
    var dutiesAnswer: AgeDuties? = [.ageRange]
    var rangeAnswer: AgeRangeAnswer = .noAnswer
    /// What a parent answers, 15 seconds after the app starts to wait for one; nil for no answer.
    var parentAnswer: Bool?

    func duties() async -> AgeDuties? { dutiesAnswer }

    func ageRange(isAwaited: @escaping @MainActor () -> Bool) async -> AgeRangeAnswer { rangeAnswer }

    func showChangeNotice(_ words: String) async -> Bool { true }

    func askParent(about words: String) async -> ParentRequest { .sent }

    func parentAnswers(_ answer: @escaping @MainActor (_ isYes: Bool) -> Void) async {
        guard let parentAnswer else { return }
        try? await Task.sleep(for: .seconds(15))
        answer(parentAnswer)
    }
}

extension AgeRangeStandIn {
    /// The answers a debug launch can name (`-bbAgeCheck <answer>`); nil for any other word.
    init?(named name: String) {
        switch name {
        case "noLaw": self.init(dutiesAnswer: [])
        case "adult": self.init(rangeAnswer: .range(lowest: 18))
        case "ages13To17": self.init(rangeAnswer: .range(lowest: 13))
        case "under13": self.init(rangeAnswer: .range(lowest: nil))
        case "noAnswer": self.init()
        case "askParent": self.init(dutiesAnswer: [.ageRange, .parentConsent], rangeAnswer: .range(lowest: 13))
        case "parentAgrees":
            self.init(dutiesAnswer: [.ageRange, .parentConsent], rangeAnswer: .range(lowest: 13), parentAnswer: true)
        case "parentSaysNo":
            self.init(dutiesAnswer: [.ageRange, .parentConsent], rangeAnswer: .range(lowest: 13), parentAnswer: false)
        default: return nil
        }
    }
}
#endif
