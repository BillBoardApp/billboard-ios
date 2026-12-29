import DeclaredAgeRange
import UIKit

/// Apple's own age tools: the age range and the notice here, the question to a parent in `AppleParentRequest.swift`. The only
/// files in the app that import Apple's frameworks: each answer is turned into the app's words for it here and then dropped,
/// so nothing else ever holds what Apple said.
struct AppleAgeRange: AgeRangeAsking {
    func duties() async -> AgeDuties? {
        await Self.answer {
            (try? await AgeRangeService.shared.requiredRegulatoryFeatures).map(AgeDuties.init)
        }
    }

    func ageRange(isAwaited: @escaping @MainActor () -> Bool) async -> AgeRangeAnswer {
        guard let presenter = await Self.presenter(isAwaited: isAwaited) else { return .noAnswer }
        return await Self.answer(isSheetUp: { Self.isCovered(presenter) }) {
            let answer = try? await AgeRangeService.shared.requestAgeRange(
                ageGates: AgeCheckRules.accountAge, AgeCheckRules.adultAge,
                in: presenter
            )
            guard case .sharing(let range)? = answer else { return .noAnswer }
            return .range(lowest: range.lowerBound)
        } ?? .noAnswer
    }

    func showChangeNotice(_ words: String) async -> Bool {
        guard let scene = await Self.presenter(isAwaited: { false })?.view.window?.windowScene else { return false }
        do {
            try await AgeRangeService.shared.showSignificantUpdateAcknowledgment(in: scene, updateDescription: words)
            return true
        } catch {
            return false
        }
    }

    /// Apple's answer, or nil once Apple has been silent for `limit` seconds: someone who tapped a button may be waiting,
    /// and a service that never answers must not keep them there. Time with Apple's sheet up does not count, because the
    /// person is reading it. An answer that comes after that is dropped, and the next launch asks again.
    static func answer<Answer>(
        within limit: TimeInterval = 10,
        isSheetUp: @escaping @MainActor () -> Bool = { false },
        to ask: @escaping @MainActor () async -> Answer?
    ) async -> Answer? {
        await withCheckedContinuation { continuation in
            var waiting: CheckedContinuation<Answer?, Never>? = continuation
            func end(with answer: Answer?) {
                waiting?.resume(returning: answer)
                waiting = nil
            }
            Task { end(with: await ask()) }
            Task {
                let step: TimeInterval = 0.1
                var silence: TimeInterval = 0
                while waiting != nil, silence < limit {
                    try? await Task.sleep(for: .seconds(step))
                    silence = isSheetUp() ? 0 : silence + step
                }
                end(with: nil)
            }
        }
    }
}

// MARK: - Where Apple's sheet goes

extension AppleAgeRange {
    /// The screen Apple's sheet goes on, once it can take one: the app is in front, and no sheet or alert of the app's is
    /// up, because iOS shows one at a time and the person faces one question at a time. When someone waits for the answer
    /// (`isAwaited`), the sheet their button is on stays, and Apple's goes on top of it.
    ///
    /// - Parameter window: The app's window while it is in front (tests give their own).
    /// - Returns: nil only when the task is cancelled.
    static func presenter(
        isAwaited: @MainActor () -> Bool,
        window: @MainActor () -> UIWindow? = { windowInFront }
    ) async -> UIViewController? {
        while !Task.isCancelled {
            if let root = window()?.rootViewController {
                let top = topmost(from: root)
                if top === root { return root }
                // The warning the person has just answered is on its way out.
                if isAwaited(), !(top is UIAlertController), !top.isBeingDismissed { return top }
            }
            try? await Task.sleep(for: .seconds(0.1))
        }
        return nil
    }

    /// Something of Apple's may be up for the person to read: a sheet over `presenter`, or a screen outside the app.
    static func isCovered(_ presenter: UIViewController, window: @MainActor () -> UIWindow? = { windowInFront }) -> Bool {
        presenter.presentedViewController != nil || window() == nil
    }

    private static var windowInFront: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .keyWindow
    }

    private static func topmost(from controller: UIViewController) -> UIViewController {
        controller.presentedViewController.map(topmost) ?? controller
    }
}

// MARK: - Apple's words in the app's

nonisolated extension AgeDuties {
    init(_ features: Set<AgeRangeService.RegulatoryFeature>) {
        self = []
        for feature in features {
            switch feature {
            case .declaredAgeRangeRequired: insert(.ageRange)
            case .significantAppChangeRequiresAdultNotification: insert(.changeNotice)
            case .significantAppChangeRequiresParentalConsent: insert(.parentConsent)
            // A duty Apple adds later: the app does not know what it asks for.
            @unknown default: break
            }
        }
    }
}
