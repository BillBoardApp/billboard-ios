import Combine
import Foundation
import os
import SwiftUI

/// Asks Apple about the age of the person whose Apple Account is on this phone, in the background, and keeps what follows
/// from it (`limit`). It shows no screen, and the app never waits for it. Only someone who tapped a button whose result
/// depends on Apple's answer does (`allows(_:isNewAccount:)`), and an account that an earlier launch's limit stands against,
/// which is closed on this phone either way (`askAboutLimit()`).
///
/// Apple is asked one question at a time, and never while one of the app's own questions is on the screen
/// (`setOwnQuestion(_:isUp:)`). No answer, for whatever reason, changes nothing: the next launch asks again.
final class AgeCheckModel: ObservableObject {
    /// What this phone can do, by Apple's last answer; nil without a limit.
    @Published private(set) var limit: PhoneAgeLimit?
    /// An earlier launch left the limit, and Apple can be asked whether it still holds: this launch has not asked yet, and no
    /// question in the last 12 months has used up the year's. No screen says that the limit stands against an account before
    /// that is done (`SignedInGate`).
    @Published private(set) var limitMayBeOver = false

    private let apple: (any AgeRangeAsking)?
    private let store: PhoneAgeMarkStore
    private let change: Int
    private let now: () -> Date
    private let log: (String) -> Void
    private var hasStarted = false
    private let isInFront = CurrentValueSubject<Bool, Never>(false)
    /// The question to Apple that is out.
    private var asking: Task<Void, Never>?
    /// How many taps wait for Apple's answer.
    private var waitingTaps = 0
    /// The app's own questions on the screen.
    private let ownQuestions = CurrentValueSubject<Set<UUID>, Never>([])

    /// - Parameters:
    ///   - apple: nil leaves the check out: Apple is never asked, and a limit kept earlier does not count.
    ///   - change: The number of the app's latest significant change.
    ///   - log: Writes a line to the app's log.
    init(
        apple: (any AgeRangeAsking)?,
        store: PhoneAgeMarkStore = PhoneAgeMarkStore(),
        change: Int = AgeCheckRules.currentChange,
        now: @escaping () -> Date = { Date() },
        log: @escaping (String) -> Void = { AppLog.auth.info("\($0, privacy: .public)") }
    ) {
        self.apple = apple
        self.store = store
        self.change = change
        self.now = now
        self.log = log
        guard apple != nil else { return }
        take(store.load(now: now()))
    }

    private func take(_ mark: PhoneAgeMark) {
        // Before the limit, so that nothing speaks of a limit Apple is about to be asked about.
        limitMayBeOver = mark.limit != nil && mark.askedAgainAt == nil
        limit = mark.limit
    }

    /// The app is in front, with a screen showing. Once a launch, asks Apple unless this phone was checked for the app's
    /// latest change already.
    func appBecameActive() {
        isInFront.value = true
        guard apple != nil, !hasStarted else { return }
        hasStarted = true
        // Read again: iOS can start the app before the phone is first unlocked, when the file can't be read yet.
        let mark = store.load(now: now())
        take(mark)
        guard (mark.checkedChange ?? 0) < change else { return }
        ask(isYearly: false)
    }

    /// The app is no longer in front, or something of the system's is over it.
    func appResignedActive() {
        isInFront.value = false
    }

    /// The limit stands against the account that is signed in, and a screen is about to say so. Asks Apple again first,
    /// because children turn 13 and teenagers turn 18: once in 12 months, the same once as for a change to 18 or older.
    /// Returns when that is done, or at once when there is nothing to ask. Without an answer the limit stays as it was.
    ///
    /// Waits until the app is in front: the root's launch steps go on in the background, and a question that got no answer
    /// there would be this launch's only one.
    func askAboutLimit() async {
        while limitMayBeOver, !Task.isCancelled {
            if isInFront.value {
                await (asking ?? ask(isYearly: true)).value
            } else {
                for await isInFront in isInFront.values where isInFront { break }
            }
        }
    }

    /// Whether an account for `group` can be used on this phone, asked by the button that needs to know. Waits for the
    /// launch's question if that is still out. Where a limit stands against `group`, asks Apple again first, because
    /// children turn 13 and teenagers turn 18: each time for a new account, and once in 12 months for a change to 18 or
    /// older. Without an answer the limit stays as it was.
    func allows(_ group: AgeGroup, isNewAccount: Bool) async -> Bool {
        waitingTaps += 1
        defer { waitingTaps -= 1 }
        if let asking {
            await asking.value
        } else if AgeCheckRules.limit(limit, stops: group), isNewAccount || askAgainAfter == nil {
            await ask(isYearly: !isNewAccount).value
        }
        return !AgeCheckRules.limit(limit, stops: group)
    }

    /// The day after which Apple can be asked the year's question again; nil when it can be now.
    var askAgainAfter: Date? {
        store.load(now: now()).askedAgainAt.map(PhoneAgeMark.askAgainDay(after:))
    }

    /// One of the app's own questions came on the screen or left it. Apple's waits while there is one, so that nobody
    /// ever faces two.
    func setOwnQuestion(_ id: UUID, isUp: Bool) {
        if isUp {
            ownQuestions.value.insert(id)
        } else {
            ownQuestions.value.remove(id)
        }
    }

    /// - Parameter isYearly: Apple may be asked this once in 12 months, so an answer uses that up: for a change to 18 or older,
    ///   and at a launch that finds a limit in the way (`askAboutLimit()`).
    @discardableResult
    private func ask(isYearly: Bool) -> Task<Void, Never> {
        let question = Task {
            let isAnswered = await check(isYearly: isYearly)
            asking = nil
            // Answered or not, this launch has asked: the limit holds until the next one.
            limitMayBeOver = false
            // Never the answer, only whether there was one.
            log(isAnswered ? "Age check finished" : "Age check failed")
        }
        asking = question
        return question
    }

    /// Whether a law asks for the age range and, only if one does, the range. False when Apple gave no answer.
    private func check(isYearly: Bool) async -> Bool {
        guard let apple, let duties = await apple.duties() else { return false }
        guard duties.contains(.ageRange) else {
            // No law applies here now. The next launch asks again: people move, and laws start.
            keep(limit: nil, checkedChange: nil)
            return true
        }
        await ownQuestionsAnswered()
        guard case .range(let lowest) = await apple.ageRange(isAwaited: { self.waitingTaps > 0 }) else { return false }
        keep(limit: AgeCheckRules.limit(lowestAge: lowest), checkedChange: change, askedAgainAt: isYearly ? now() : nil)
        return true
    }

    /// Looks again after each wait: one question can have given way to the next by the time this goes on.
    private func ownQuestionsAnswered() async {
        while !ownQuestions.value.isEmpty, !Task.isCancelled {
            for await questions in ownQuestions.values where questions.isEmpty { break }
        }
    }

    private func keep(limit: PhoneAgeLimit?, checkedChange: Int?, askedAgainAt: Date? = nil) {
        store.rememberCheck(limit: limit, change: checkedChange, askedAgainAt: askedAgainAt, now: now())
        self.limit = limit
    }
}

extension AgeCheckModel {
    /// The check for this launch, and the one place that decides who answers it.
    ///
    /// Unit tests, UI tests and previews go without it. A debug launch with `-bbAgeCheck <answer>` gets a stand-in, with a
    /// file of its own so that a later launch does not find its limit.
    static func forThisLaunch(
        apple: any AgeRangeAsking,
        isOn: Bool = FeatureFlags.ageCheck,
        store: PhoneAgeMarkStore = PhoneAgeMarkStore(),
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AgeCheckModel {
        #if DEBUG
        if let standIn = AppLaunchOptions.ageCheckStandIn(arguments: arguments) {
            return AgeCheckModel(apple: standIn, store: .standIn)
        }
        if AppLaunchOptions.leavesOutAgeCheck(arguments: arguments, environment: environment) {
            return AgeCheckModel(apple: nil, store: store)
        }
        #endif
        return AgeCheckModel(apple: isOn ? apple : nil, store: store)
    }
}

// MARK: - The app's own questions

extension View {
    /// Apple's question waits while this view is on the screen and `isUp`: one question at a time.
    func holdsApplesQuestion(_ ageCheck: AgeCheckModel, while isUp: Bool) -> some View {
        modifier(ApplesQuestionHold(ageCheck: ageCheck, isUp: isUp))
    }
}

private struct ApplesQuestionHold: ViewModifier {
    let ageCheck: AgeCheckModel
    let isUp: Bool
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { ageCheck.setOwnQuestion(id, isUp: isUp) }
            .onChange(of: isUp) { _, isUp in ageCheck.setOwnQuestion(id, isUp: isUp) }
            .onDisappear { ageCheck.setOwnQuestion(id, isUp: false) }
    }
}
