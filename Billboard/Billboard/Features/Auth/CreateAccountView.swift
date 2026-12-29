import Amplify
import os
import SwiftUI

/// Create account (spec D 2.5.2): the age question, asked once, before anything else; then what Billboard is and
/// the sign-up form, the email code, and the first sign-in.
///
/// Until the question is answered nothing is asked, nothing is sent and this install is not registered (project
/// decision, 2026-12-23). Under 13 ends here: no account, and Create account stays closed on this phone for 30 days
/// (`PhoneAgeMark`).
///
/// Where Apple says that a law asks for an age check (`AgeCheckModel`), the younger answer holds on this phone: 18 or older
/// goes on as an account for ages 13 to 17, or stops, and Apple's under 13 ends here as the person's own does.
///
/// The age answer is stored on the device (`AdultAnswerStore`) when the form is submitted and sent
/// after the first sign-in. If that send fails, the signed-in bootstrap (`RootView`) resends it on
/// this and later launches; the age gate is never shown for it.
struct CreateAccountView: View {
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var userStore: UserStore
    @Environment(\.dismiss) private var dismiss

    @State private var email: String
    @State private var password: String
    @State private var confirmPassword: String
    /// The age question's choice: 13 to 17 or 18 or older once past it.
    @State private var ageChoice: AgeChoice?

    @State private var confirmationCode: String

    @State private var isBusy: Bool = false
    @State private var errorMessage: String?
    /// Counts the times Confirm or Resend found the sign-up gone (REL-53) and opened the form again: each
    /// scrolls the form down to the expired line under Create account (`restartSignUp`).
    @State private var expiredSignUpRestarts: Int
    @FocusState private var focusedField: Field?
    @AccessibilityFocusState private var ageFocus: AgeScreenFocus?

    private enum Field: Hashable {
        case email
        case password
        case confirmPassword
        case code
    }

    enum Step: Equatable {
        /// "How old are you?"
        case age
        /// Under 13: no account.
        case underThirteen
        /// The answer was 18 or older, and Apple says 13 to 17.
        case ages13To17Here
        /// Apple says under 13: no account.
        case underThirteenHere
        case enterDetails
        case confirmCode(details: AuthCodeDeliveryDetails?)
        case done
    }

    /// Where the screen started: Create account, or Sign in for an account whose email was never confirmed
    /// (UX-39), which opens straight on the code step.
    enum Origin: Equatable {
        case signUp
        case signIn
    }

    /// The code step's line when sign-in opened it and no code has been sent from this screen yet.
    static func unconfirmedSignInMessage(email: String) -> String {
        "Your email isn't confirmed yet. Enter the code we emailed to \(email) when you signed up. If you can't find it, or it has expired, tap Resend code."
    }

    /// The three lines under the title (spec D 2.5.2).
    static let valueBullets = [
        "Plain-English summaries of bills in Congress, written with AI from the official text",
        "Vote Yea, Nay or Abstain on any bill",
        // Results open only after the user votes (INT-11), and show only combined counts, never one person's vote
        // (UX-44). The words approved on 2026-11-19; no full stop, like the two lines above (2026-11-21).
        "See combined results after you vote, and how your representatives voted"
    ]

    @State private var step: Step
    private let origin: Origin
    private let phoneAgeMark: PhoneAgeMarkStore
    /// Opens reading without an account, for "Read bills" after Under 13; nil hides the button.
    private let onReadBills: (() -> Void)?

    /// Starts on `step` with these values (render tests); the app opens the age question with nothing picked.
    /// `signUpExpired` opens the form as `restartSignUp` leaves it: the expired line, scrolled into view.
    /// `errorMessage` starts the step with that line under it.
    init(
        step: Step = .age,
        origin: Origin = .signUp,
        ageChoice: AgeChoice? = nil,
        email: String = "",
        password: String = "",
        confirmPassword: String = "",
        code: String = "",
        signUpExpired: Bool = false,
        errorMessage: String? = nil,
        phoneAgeMark: PhoneAgeMarkStore = PhoneAgeMarkStore(),
        onReadBills: (() -> Void)? = nil
    ) {
        _step = State(initialValue: step)
        self.origin = origin
        _email = State(initialValue: email)
        _password = State(initialValue: password)
        _confirmPassword = State(initialValue: confirmPassword)
        _ageChoice = State(initialValue: ageChoice)
        self.phoneAgeMark = phoneAgeMark
        self.onReadBills = onReadBills
        _confirmationCode = State(initialValue: code)
        _errorMessage = State(initialValue: signUpExpired ? AuthErrorMessages.signUpExpired : errorMessage)
        _expiredSignUpRestarts = State(initialValue: signUpExpired ? 1 : 0)
    }

    /// The top of the screen, where the age question and the form after it start.
    private static let topID = "signup.top"
    /// The error line's scroll target.
    private static let errorLineID = "signup.error"

    /// The code step for an account sign-in found unconfirmed (UX-39): Confirm, then sign in with the password
    /// just typed; Resend code; Back to sign in.
    init(confirming pending: PendingSignUpConfirmation) {
        self.init(step: .confirmCode(details: nil), origin: .signIn, email: pending.email, password: pending.password)
    }

    private var trimmedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func deliveryMessage(for details: AuthCodeDeliveryDetails) -> String {
        switch details.destination {
        case .email(let destination):
            return "A code was sent to \(destination ?? "your email")."
        case .sms(let destination):
            return "A code was sent via SMS to \(destination ?? "your phone")."
        case .phone(let destination):
            return "A code was sent to \(destination ?? "your phone")."
        case .unknown(let destination):
            return "A code was sent to \(destination ?? "your account destination")."
        }
    }

    private var createAccountButton: FormButtonState {
        CreateAccountForm.createAccountButton(
            email: email,
            password: password,
            confirmPassword: confirmPassword,
            isBusy: isBusy
        )
    }

    private var confirmButton: FormButtonState {
        CreateAccountForm.confirmButton(code: confirmationCode, isBusy: isBusy)
    }

    /// The error line while the code step shows, else nil.
    private var codeStepError: String? {
        if case .confirmCode = step { return errorMessage }
        return nil
    }

    private var showsPasswordMismatch: Bool {
        !confirmPassword.isEmpty && password != confirmPassword
    }

    /// The done step's Sign in is Sign in's form with the email kept from sign-up (valid by then).
    private var signInButton: FormButtonState {
        SignInForm.signInButton(email: trimmedEmail, password: password, isBusy: isBusy || auth.isBusy)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
                    switch step {
                    case .age:
                        AgeQuestionSection(
                            note: AgeQuestionCopy.signUpNote,
                            choice: $ageChoice,
                            isBusy: isBusy,
                            busyTitle: AgeCheckCopy.checkingTitle,
                            titleFocus: $ageFocus
                        ) {
                            Task { await continueFromAge(proxy) }
                        }

                    case .underThirteen:
                        UnderThirteenSection(titleFocus: $ageFocus, onReadBills: onReadBills)

                    case .ages13To17Here:
                        Ages13To17HereSection(titleFocus: $ageFocus) {
                            ageChoice = .ages13To17
                            showForm(proxy)
                        } onNotNow: {
                            dismiss()
                        }

                    case .underThirteenHere:
                        UnderThirteenSection(text: AgeCheckCopy.underThirteenText, titleFocus: $ageFocus, onReadBills: onReadBills)

                    case .enterDetails:
                        AgeScreenTitle("Create your account", focus: $ageFocus)

                        if ageChoice == .ages13To17 {
                            VStack(alignment: .leading, spacing: 0) {
                                AgeScreenText(AgeQuestionCopy.ages13To17Note)
                                Button(AgeQuestionCopy.changeTitle) {
                                    show(.age, proxy)
                                }
                                .buttonStyle(BillboardButtonStyle(kind: .textLink))
                                .disabled(isBusy)
                                .frame(minHeight: 44)
                                .accessibilityLabel("Change your age")
                                .accessibilityIdentifier("signup.changeAge")
                            }
                        }

                        // A plain list with dotted rules between the lines (spec 4.11); no check glyphs. The
                        // first line is the approved AI line and the last INT-11's, both word for word.
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(Self.valueBullets.enumerated()), id: \.offset) { index, line in
                                if index > 0 {
                                    DottedRule()
                                }
                                Text(line)
                                    .textRole(.body)
                                    .foregroundStyle(BillboardColors.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, BillboardStyle.Space.s)
                            }
                        }

                        RecordField(
                            label: "Email",
                            text: $email,
                            prompt: "you@example.com",
                            identifier: "signup.email",
                            focus: $focusedField,
                            focusValue: .email
                        )
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .onSubmit { focusedField = .password }

                        VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
                            RecordField(
                                label: "Password",
                                text: $password,
                                prompt: "At least 8 characters",
                                isSecure: true,
                                identifier: "signup.password",
                                focus: $focusedField,
                                focusValue: .password
                            )
                            .textContentType(.newPassword)
                            .submitLabel(.next)
                            .onSubmit { focusedField = .confirmPassword }

                            PasswordRequirementsHint(password: password)
                        }

                        RecordField(
                            label: "Confirm password",
                            text: $confirmPassword,
                            prompt: "Type it again",
                            isSecure: true,
                            errorMessage: showsPasswordMismatch ? PasswordMismatchHint.message : nil,
                            identifier: "signup.confirmPassword",
                            focus: $focusedField,
                            focusValue: .confirmPassword
                        )
                        .textContentType(.newPassword)
                        .submitLabel(.go)
                        .onSubmit { submitDetailsFromKeyboard(proxy) }

                        // The hint line names the first thing still missing, top to bottom.
                        BBActionButton(
                            title: "Create account",
                            action: { Task { await signUp(proxy) } },
                            loadingTitle: "Creating…",
                            state: createAccountButton
                        )
                        .accessibilityIdentifier("signup.submit")

                    case .confirmCode(let details):
                        Text("Confirm your account")
                            .textRole(.title)
                            .foregroundStyle(BillboardColors.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)

                        if let details {
                            Text(deliveryMessage(for: details))
                                .textRole(.body)
                                .foregroundStyle(BillboardColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("signup.code.sent")
                        } else if origin == .signIn {
                            Text(Self.unconfirmedSignInMessage(email: trimmedEmail))
                                .textRole(.body)
                                .foregroundStyle(BillboardColors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("signup.code.unconfirmed")
                        }

                        RecordField(
                            label: "Confirmation code",
                            text: $confirmationCode,
                            prompt: "123456",
                            identifier: "signup.code",
                            focus: $focusedField,
                            focusValue: .code
                        )
                        .textInputAutocapitalization(.never)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .submitLabel(.go)
                        .onSubmit {
                            guard confirmButton.isEnabled else { return }
                            Task { await confirmSignUp() }
                        }

                        BBActionButton(
                            title: "Confirm",
                            action: { Task { await confirmSignUp() } },
                            loadingTitle: "Confirming…",
                            state: confirmButton
                        )

                        // Each link stands on its own full-width 44 pt row (spec 2.8, UX-46), as on the age gate: the
                        // style's 44 pt target does not add height, so stacked bare they overlapped, and a tap on the
                        // lower half of Resend code went back to Sign in.
                        VStack(spacing: 0) {
                            Button("Resend code") {
                                Task { await resendCode() }
                            }
                            .buttonStyle(BillboardButtonStyle(kind: .textLink))
                            .disabled(isBusy)
                            .frame(maxWidth: .infinity, minHeight: 44)

                            Button("Back to sign in") {
                                dismiss()
                            }
                            .buttonStyle(BillboardButtonStyle(kind: .textLink))
                            .disabled(isBusy)
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .frame(maxWidth: .infinity)

                    case .done:
                        Text("Account ready")
                            .textRole(.title)
                            .foregroundStyle(BillboardColors.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)

                        Text("Sign in to finish setting up Billboard.")
                            .textRole(.body)
                            .foregroundStyle(BillboardColors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Email")
                                .textRole(.subheadline)
                                .foregroundStyle(BillboardColors.primaryText)
                                .accessibilityHidden(true)
                            Text(trimmedEmail)
                                .textRole(.body)
                                .foregroundStyle(BillboardColors.primaryText)
                                .modifier(RecordFieldChrome())
                                .accessibilityLabel("Email: \(trimmedEmail)")
                        }

                        RecordField(
                            label: "Password",
                            text: $password,
                            prompt: "Your password",
                            isSecure: true,
                            focus: $focusedField,
                            focusValue: .password
                        )
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit {
                            guard signInButton.isEnabled else { return }
                            Task { await signInToNewAccount() }
                        }

                        BBActionButton(
                            title: "Sign in",
                            action: { Task { await signInToNewAccount() } },
                            loadingTitle: "Signing in…",
                            state: signInButton
                        )

                        Button("Back to sign in") {
                            dismiss()
                        }
                        .buttonStyle(BillboardButtonStyle(kind: .textLink))
                        .frame(maxWidth: .infinity)
                        .disabled(isBusy)
                    }

                    if let errorMessage {
                        RecordErrorText(errorMessage, announces: true)
                            .accessibilityIdentifier("signup.error")
                            .id(Self.errorLineID)
                    }
                }
                // The 20 pt gutter of the screens before the tabs (spec 4.10).
                .padding(.horizontal, BillboardStyle.Space.xl)
                .padding(.vertical, BillboardStyle.Space.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(Self.topID)
            }
            .scrollDismissesKeyboard(.interactively)
            .billboardBackground()
            .preTabBar()
            .onAppear {
                // Under 13 was the answer here less than 30 days ago.
                if step == .age { step = firstStep }
                // Children turn 13: Apple is asked again each time someone wants an account.
                if step == .underThirteenHere {
                    Task {
                        if await userStore.ageCheck.allows(.ages13To17, isNewAccount: true), step == .underThirteenHere {
                            show(.age, proxy)
                        }
                    }
                }
            }
            .holdsApplesQuestion(userStore.ageCheck, while: step == .age && !isBusy)
            // The form opened again after an expired sign-up: down to the expired line under Create account,
            // which is below the fold on every phone (on an iPhone SE, Create account ends at 775 pt of 667).
            .task(id: expiredSignUpRestarts) {
                guard expiredSignUpRestarts > 0 else { return }
                // Once the form has replaced the code step.
                await Task.yield()
                proxy.scrollTo(Self.errorLineID, anchor: .bottom)
            }
            // The code step's error sits under Resend code and Back to sign in, below the fold at large text sizes:
            // just far enough to show it whenever it appears or changes (UX-45).
            .task(id: codeStepError) {
                guard codeStepError != nil else { return }
                // Once the line is laid out.
                await Task.yield()
                proxy.scrollTo(Self.errorLineID)
            }
        }
    }

    /// The age question's Continue.
    private func continueFromAge(_ proxy: ScrollViewProxy) async {
        guard let ageChoice, !isBusy else { return }
        guard let group = ageChoice.group else {
            // Nothing is sent, and no email is asked.
            phoneAgeMark.rememberUnderThirteen()
            show(.underThirteen, proxy)
            return
        }
        isBusy = true
        let isAllowed = await userStore.ageCheck.allows(group, isNewAccount: true)
        isBusy = false
        if isAllowed {
            showForm(proxy)
        } else {
            showApplesLimit(proxy)
        }
    }

    /// The form, for the age group chosen. From here on this install is registered.
    private func showForm(_ proxy: ScrollViewProxy) {
        auth.prepareAppAttest()
        show(.enterDetails, proxy)
    }

    /// Apple's age check stands against an account for the age group chosen.
    private func showApplesLimit(_ proxy: ScrollViewProxy) {
        show(userStore.phoneAgeLimit == .readingOnly ? .underThirteenHere : .ages13To17Here, proxy)
    }

    /// Goes to `next` from its top, with VoiceOver on its title.
    private func show(_ next: Step, _ proxy: ScrollViewProxy) {
        errorMessage = nil
        focusedField = nil
        ageFocus = nil
        step = next
        Task {
            // Once the new step is laid out.
            await Task.yield()
            proxy.scrollTo(Self.topID, anchor: .top)
            try? await Task.sleep(for: AgeScreenFocus.delay)
            ageFocus = .title
        }
    }

    private func submitDetailsFromKeyboard(_ proxy: ScrollViewProxy) {
        focusedField = nil
        guard createAccountButton.isEnabled else { return }
        Task { await signUp(proxy) }
    }

    @MainActor
    private func signUp(_ proxy: ScrollViewProxy) async {
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }

        guard let ageGroup = ageChoice?.group else {
            step = .age
            return
        }
        // The form also opens without the question, after a sign-up that expired (`restartSignUp`).
        guard !AgeCheckRules.limit(userStore.phoneAgeLimit, stops: ageGroup) else {
            showApplesLimit(proxy)
            return
        }

        do {
            // Asked once: kept on the device until the server records it after the first sign-in.
            let result = try await AdultAnswerStore().save(ageGroup, email: trimmedEmail) {
                try await auth.signUp(username: trimmedEmail, password: password)
            }
            switch result.nextStep {
            case .confirmUser(let details, _, _):
                step = .confirmCode(details: details)
            case .completeAutoSignIn, .done:
                // Try to sign in immediately.
                await finalizeNewAccountSignIn()
            }
        } catch {
            errorMessage = AuthErrorMessages.message(for: error, context: .signUp)
        }
    }

    @MainActor
    private func confirmSignUp() async {
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }

        let trimmedCode = confirmationCode.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let result = try await auth.confirmSignUp(username: trimmedEmail, code: trimmedCode)
            if result.isSignUpComplete {
                await finalizeNewAccountSignIn()
            } else {
                step = .done
            }
        } catch let error where AuthErrorMessages.isUserNotFound(error) {
            restartSignUp()
        } catch {
            errorMessage = AuthErrorMessages.message(for: error, context: .confirmSignUp)
        }
    }

    /// The account behind the code step is gone (an unconfirmed sign-up is deleted after a while, REL-53):
    /// back to the form with the email and password kept, so the person can sign up again. The form scrolls
    /// down to the expired line under Create account, and VoiceOver says it, as it says every error line here
    /// (UX-45): otherwise the long form opened at its top with no reason given.
    ///
    /// A code step opened from Sign in knows the age only when that sign-up was made on this phone; otherwise the
    /// question comes first, with the same line under it.
    @MainActor
    private func restartSignUp() {
        AppLog.auth.info("Code step: the unconfirmed sign-up no longer exists; back to the form")
        confirmationCode = ""
        ageChoice = ageChoice ?? AdultAnswerStore().waitingAnswer(email: trimmedEmail).map { AgeChoice($0.group) }
        step = ageChoice == nil ? firstStep : .enterDetails
        guard step == .age || step == .enterDetails else { return }
        errorMessage = AuthErrorMessages.signUpExpired
        expiredSignUpRestarts += 1
    }

    /// The age question, or its end on a phone where Under 13 was the answer less than 30 days ago, or is Apple's.
    private var firstStep: Step {
        if phoneAgeMark.blocksNewAccounts() { return .underThirteen }
        return userStore.phoneAgeLimit == .readingOnly ? .underThirteenHere : .age
    }

    /// Sign-in from the "Account ready" step, keeping the email from sign-up.
    @MainActor
    private func signInToNewAccount() async {
        focusedField = nil
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }

        await finalizeNewAccountSignIn()
    }

    @MainActor
    private func finalizeNewAccountSignIn() async {
        let outcome = await auth.signIn(username: trimmedEmail, password: password)
        if outcome == .needsEmailConfirmation {
            // Cognito still has the email unconfirmed: the code step again, not "Account ready".
            step = .confirmCode(details: nil)
            return
        }
        guard case .signedIn = auth.status else {
            // Keep the email and offer sign-in right here instead of sending
            // the user back to an empty sign-in form.
            step = .done
            if case .error(let message) = auth.status {
                errorMessage = message
            }
            return
        }

        // Send the answer given on the form. On failure the signed-in bootstrap resends the stored
        // answer (up to three times per launch) instead of asking again (spec D 2.5.2).
        if await !userStore.saveSignUpAgeAnswer(email: trimmedEmail) {
            AppLog.auth.error("Sign-up age answer not sent yet; the signed-in bootstrap retries it")
        }
        dismiss()
    }

    @MainActor
    private func resendCode() async {
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }

        do {
            let details = try await auth.resendSignUpCode(username: trimmedEmail)
            // Say where the new code went ("A code was sent to y***@e***."); Resend used to give no sign.
            step = .confirmCode(details: details)
            AccessibilityNotification.Announcement(deliveryMessage(for: details)).post()
        } catch let error where AuthErrorMessages.isUserNotFound(error) {
            restartSignUp()
        } catch {
            errorMessage = AuthErrorMessages.message(for: error, context: .resendCode)
        }
    }
}

/// When Create account (and the code step's Confirm) is enabled, and what the hint line under the disabled
/// button says (spec 3.16, 4.11). Pure, for tests: a button is enabled exactly when its hint is nil and
/// nothing is in progress (`FormButtonState`).
enum CreateAccountForm {
    static let missingEmailAndPassword = "Add your email and a password to continue."
    static let missingEmail = "Add your email to continue."
    /// The field's placeholder is the example.
    static let incompleteEmail = "Add your full email, like you@example.com, to continue."
    static let missingPassword = "Add a password to continue."
    /// "Confirm password" is the field's label.
    static let missingConfirmation = "Confirm your password to continue."
    static let missingCode = "Add the code to continue."

    /// An address with an "@" and a dot after it; Cognito checks the rest.
    static func isValidEmail(_ email: String) -> Bool {
        let e = email.trimmed
        guard let atIndex = e.firstIndex(of: "@") else { return false }
        return e[e.index(after: atIndex)...].contains(".")
    }

    /// One line naming the first thing still missing, in the order of the form: the email, the password, its
    /// requirements and the confirmation. Nil when the form is complete. The age question comes before the form.
    static func hint(email: String, password: String, confirmPassword: String) -> String? {
        let hasEmail = !email.trimmed.isEmpty
        if !hasEmail, password.isEmpty { return missingEmailAndPassword }
        if !hasEmail { return missingEmail }
        if !isValidEmail(email) { return incompleteEmail }
        switch NewPasswordHints.need(password: password, confirmation: confirmPassword) {
        case .password: return missingPassword
        case .requirements: return NewPasswordHints.unmetRequirements
        case .confirmation: return missingConfirmation
        case .match: return NewPasswordHints.mismatch
        case nil: return nil
        }
    }

    static func createAccountButton(
        email: String,
        password: String,
        confirmPassword: String,
        isBusy: Bool
    ) -> FormButtonState {
        FormButtonState(
            missing: hint(email: email, password: password, confirmPassword: confirmPassword),
            isBusy: isBusy
        )
    }

    /// What the code step's disabled Confirm says is missing; nil when a code is filled in.
    static func codeHint(code: String) -> String? {
        code.trimmed.isEmpty ? missingCode : nil
    }

    static func confirmButton(code: String, isBusy: Bool) -> FormButtonState {
        FormButtonState(missing: codeHint(code: code), isBusy: isBusy)
    }
}
