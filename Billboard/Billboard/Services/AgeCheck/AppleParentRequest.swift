import PermissionKit
import UIKit

/// The question to a parent or guardian, asked with Apple's PermissionKit. Apple finds out who that is and sends it; the app
/// learns only yes or no.
extension AppleAgeRange {
    func askParent(about words: String) async -> ParentRequest {
        guard let presenter = await Self.presenter(isAwaited: { true }) else { return .failed }
        return await Self.answer(isSheetUp: { Self.isCovered(presenter) }) {
            let question = PermissionQuestion(significantAppUpdateTopic: SignificantAppUpdateTopic(description: words))
            do {
                if #available(iOS 27.0, *) {
                    // Says whether it was sent, and offers a parent who is there to agree on this phone.
                    let result = try await AskCenter.shared.askSignificantChangePermission(
                        for: question, permissionFlow: .acknowledgmentAlert, in: presenter
                    )
                    return ParentRequest(result)
                }
                // Says nothing about a person who changed their mind.
                try await AskCenter.shared.ask(question, in: presenter)
                return .sent
            } catch {
                return ParentRequest(error)
            }
        } ?? .failed
    }

    func parentAnswers(_ answer: @escaping @MainActor (_ isYes: Bool) -> Void) async {
        for await response in AskCenter.shared.responses(for: SignificantAppUpdateTopic.self) {
            answer(response.choice.answer == .approval)
        }
    }
}

// MARK: - Apple's words in the app's

nonisolated extension ParentRequest {
    @available(iOS 27.0, *)
    init(_ result: PermissionResult) {
        switch result {
        case .askToApprove(let didSend): self = didSend ? .sent : .notSent
        case .approveInPerson(let approved): self = approved ? .agreed : .notSent
        case .cancel: self = .notSent
        // An outcome Apple adds later. The person is still held, and can ask again.
        @unknown default: self = .notSent
        }
    }

    init(_ error: any Error) {
        if case AskError.notAvailable = error {
            self = .notForThisPerson
        } else {
            self = .failed
        }
    }
}
