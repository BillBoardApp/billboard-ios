import SwiftUI

/// The age question for an account that exists (project decision, 2026-12-23): one with no answer on the server and none
/// waiting on this device, or one an app before 1.4 marked as under 18. An adult who has answered never sees it.
///
/// 13 to 17 and 18 or older open the app. When the answer can't be saved now they open it too: the answer waits, reading
/// works, and voting and other saves wait with it (`UserStore.savesWaitForAge`). Under 13 is sent as under 18 at once,
/// which stops voting, and only then does this screen say that the account has to be deleted, at each start on this
/// phone until the question gets another answer.
///
/// On a phone where Apple says 13 to 17, 18 or older is not sent: the account can go on as one for ages 13 to 17, or the
/// person goes back. The votes of an account with no answer are in results, so there the first asks once more before they
/// leave, as "Who is this account for?" does.
struct AgeQuestionGateView: View {
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var userStore: UserStore

    enum Step {
        case question
        /// Under 13 is saved: the account has to be deleted.
        case deleteAccount
        /// The answer was 18 or older, and Apple says 13 to 17 (`AgeCheckModel`).
        case ages13To17Here
    }

    @State private var step: Step
    @State private var choice: AgeChoice?
    @State private var isBusy = false
    @State private var isConfirming = false
    @State private var errorMessage: String?
    /// For the root, which holds Apple's question until this one is answered (`SignedInGate.holdsApplesQuestion`).
    @Binding private var isAnswered: Bool
    @AccessibilityFocusState private var focus: AgeScreenFocus?

    /// Starts in this state (tests); the app opens the question with nothing picked.
    init(
        step: Step = .question,
        choice: AgeChoice? = nil,
        errorMessage: String? = nil,
        isAnswered: Binding<Bool> = .constant(false)
    ) {
        _step = State(initialValue: step)
        _choice = State(initialValue: choice)
        _errorMessage = State(initialValue: errorMessage)
        _isAnswered = isAnswered
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
                switch step {
                case .question: question
                case .deleteAccount: deleteAccount
                case .ages13To17Here: ages13To17Here
                }
            }
            .ageScreenGutter()
        }
        // A new step starts at its top, whatever the text size.
        .id(step)
        .billboardBackground()
        .preTabBar()
        .onAppear {
            if userStore.answeredUnderThirteen { step = .deleteAccount }
        }
        .onChange(of: step != .question || isBusy, initial: true) { _, isAnswered in self.isAnswered = isAnswered }
        .onDisappear { isAnswered = false }
        .confirmsAges13To17(isPresented: $isConfirming, email: userStore.accountEmail, onConfirm: answerAges13To17)
    }

    @ViewBuilder
    private var question: some View {
        AgeQuestionSection(note: AgeQuestionCopy.accountNote, choice: $choice, isBusy: isBusy, titleFocus: $focus) {
            Task { await answer() }
        }

        errorLine

        Button("Sign out") {
            Task { await auth.signOut() }
        }
        .buttonStyle(BillboardButtonStyle(kind: .textButton))
        .disabled(isBusy)
        .frame(maxWidth: .infinity, minHeight: 44)
        .accessibilityIdentifier("ageGate.signOut")
    }

    @ViewBuilder
    private var deleteAccount: some View {
        AgeScreenTitle(AgeQuestionCopy.deleteTitle, focus: $focus)
        AgeScreenText(AgeQuestionCopy.deleteText)

        VStack(spacing: BillboardStyle.Space.m) {
            NavigationLink(DeleteAccountCopy.buttonTitle) {
                DeleteAccountDataView()
            }
            .buttonStyle(BillboardButtonStyle(kind: .destructiveFill))
            .accessibilityIdentifier("ageGate.deleteAccount")

            BBActionButton(
                title: AgeQuestionCopy.goBackTitle,
                action: {
                    choice = nil
                    show(.question)
                },
                kind: .secondary,
                expandToMaxWidth: true
            )
            .accessibilityIdentifier("ageGate.goBack")
        }
    }

    @ViewBuilder
    private var ages13To17Here: some View {
        Ages13To17HereSection(isBusy: isBusy, titleFocus: $focus) {
            if userStore.requiresAdultAttestation {
                isConfirming = true
            } else {
                answerAges13To17()
            }
        } onNotNow: {
            choice = nil
            show(.question)
        }
        errorLine
    }

    @ViewBuilder
    private var errorLine: some View {
        if let errorMessage {
            RecordErrorText(errorMessage, announces: true)
                .accessibilityIdentifier("ageGate.error")
        }
    }

    private func show(_ next: Step) {
        errorMessage = nil
        focus = nil
        step = next
        Task {
            try? await Task.sleep(for: AgeScreenFocus.delay)
            focus = .title
        }
    }

    private func answerAges13To17() {
        choice = .ages13To17
        Task { await answer() }
    }

    @MainActor
    private func answer() async {
        guard let choice, !isBusy else { return }
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }

        if let group = choice.group, await !userStore.ageCheck.allows(group, isNewAccount: false) {
            // Where Apple says under 13 the root says so.
            if userStore.phoneAgeLimit == .votesNotCounted { show(.ages13To17Here) }
            return
        }
        do {
            // Saved, or waiting to be saved: the root moves on, except after Under 13.
            try await userStore.answerAgeQuestion(choice)
            if choice == .under13 { show(.deleteAccount) }
        } catch {
            errorMessage = AuthErrorMessages.message(for: error, context: .ageAttestation)
        }
    }
}

/// After "18 or older" on an account that was marked as under 18: what happens to its old and new votes.
struct NewVotesCountView: View {
    let onDone: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
                AgeScreenTitle(AgeQuestionCopy.newVotesCountTitle)
                AgeScreenText(AgeQuestionCopy.newVotesCountText)
                BBActionButton(title: AgeQuestionCopy.okTitle, action: onDone)
                    .accessibilityIdentifier("newVotesCount.ok")
            }
            .ageScreenGutter()
        }
        .billboardBackground()
        .preTabBar()
    }
}

/// "This account can't use Billboard" (spec 4.15), for an account that was deleted or is being deleted: the title, why,
/// then the destructive capsule "Delete account and data" (`danger` fill), which finishes a deletion that stopped, and
/// the primary "Sign out" 12 pt under it.
struct AccountIneligibleView: View {
    @EnvironmentObject private var auth: AuthManager
    let deletionStatus: AccountDeletionStatus

    /// The words `AuthErrorMessages` has for the server's refusal of such an account.
    private var reason: String {
        AuthErrorMessages.message(forBackendCode: deletionStatus == .completed ? "ACCOUNT_DELETED" : "ACCOUNT_DELETION_IN_PROGRESS") ?? AuthErrorMessages.generic
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
                AgeScreenTitle("This account can't use Billboard")
                AgeScreenText(reason)

                VStack(spacing: BillboardStyle.Space.m) {
                    NavigationLink(DeleteAccountCopy.buttonTitle) {
                        DeleteAccountDataView()
                    }
                    .buttonStyle(BillboardButtonStyle(kind: .destructiveFill))
                    .accessibilityIdentifier("ineligible.deleteAccount")

                    BBActionButton(
                        title: "Sign out",
                        action: { Task { await auth.signOut() } }
                    )
                }
            }
            .ageScreenGutter()
        }
        .billboardBackground()
        .preTabBar()
    }
}

extension View {
    /// The 20 pt gutter of the screens before the tabs (spec 4.14).
    func ageScreenGutter() -> some View {
        padding(BillboardStyle.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
