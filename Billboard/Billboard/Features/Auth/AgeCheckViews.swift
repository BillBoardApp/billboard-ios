import SwiftUI

/// The words where Apple's age check applies (project decision, 2026-12-23). Approved word for word: a change needs a new
/// approval. None of them tells anyone to change their age with Apple.
nonisolated enum AgeCheckCopy {
    /// On Create account's Continue while Apple answers.
    static let checkingTitle = "Checking…"

    /// 18 or older was chosen, and Apple says 13 to 17.
    static let ages13To17Title = "This account will be for ages 13 to 17"
    static let ages13To17Text = "Apple says a law where you live requires an age check, and that the Apple Account on this iPhone belongs to someone aged 13 to 17. You can vote and build your own civic record. Your votes won't be counted in results."
    static let notNowTitle = "Not now"

    /// Create account, and Apple says under 13. Its title is `AgeQuestionCopy.underThirteenTitle`.
    static let underThirteenText = "Accounts are for people 13 and older. Apple says the Apple Account on this iPhone belongs to someone under 13. You don't need an account to read bills."

    /// Signed in to an account for people 18 or older, and Apple says 13 to 17.
    static let whoseAccountTitle = "Who is this account for?"
    static let whoseAccountText = "Apple says a law where you live requires an age check, and that the Apple Account on this iPhone belongs to someone aged 13 to 17. This Billboard account says 18 or older."
    static let ages13To17Button = "I'm 13 to 17"
    static let ages13To17Note = "You keep the account. Its votes leave results."
    static let signOutTitle = "Sign out"
    static let signOutNote = "If this is your account and you're 18 or older, sign out here. Nothing in it changes. You can use it on an iPhone where Apple doesn't say 13 to 17."

    /// The confirm step after "I'm 13 to 17", because an iPhone can be shared.
    static let confirmTitle = "Take this account's votes out of results?"
    /// The account's email can be missing right after a sign-in that could not read it. The sentence that names it is then
    /// left out.
    static func confirmText(email: String?) -> String {
        let account = email.map { "This is the account for \($0). " } ?? ""
        return account + "All its votes will leave results, usually within a few minutes. They stay in its own record."
    }

    /// Signed in, and Apple says under 13.
    static let noAccountTitle = "This iPhone can't use an account"
    static let noAccountText = "Accounts are for people 13 and older. Apple says the Apple Account on this iPhone belongs to someone under 13. You can still read every bill."
    static let noAccountChoice = "If this Billboard account belongs to someone under 13, delete it. If it's yours and you share this iPhone, sign out. Signing out changes nothing in it."
    static let signOutAndReadTitle = "Sign out and read bills"

    /// Under 18, with an earlier version on this phone, and a law asks for a parent's agreement to this one.
    static let parentTitle = "A parent or guardian needs to agree"
    static let parentText = "Apple says a law where you live requires a parent or guardian to agree to this version of Billboard. It opens when they do."

    /// Where the question to the parent stands; nothing before it is asked.
    static func parentStatus(_ consent: ParentConsent) -> String? {
        switch consent {
        case .notAsked: return nil
        case .asked: return "Waiting for an answer from a parent or guardian."
        case .declined: return "A parent or guardian said no. You can ask again."
        }
    }

    static func parentButton(_ consent: ParentConsent) -> String {
        consent == .notAsked ? "Ask a parent or guardian" : "Ask again"
    }
}

/// "This account will be for ages 13 to 17": 18 or older was chosen, on Create account or for an account that exists, and
/// Apple says 13 to 17. Nothing is made or sent before Continue.
struct Ages13To17HereSection: View {
    var isBusy = false
    var titleFocus: AccessibilityFocusState<AgeScreenFocus?>.Binding? = nil
    let onContinue: () -> Void
    let onNotNow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
            AgeScreenTitle(AgeCheckCopy.ages13To17Title, focus: titleFocus)
            AgeScreenText(AgeCheckCopy.ages13To17Text)

            VStack(spacing: BillboardStyle.Space.m) {
                BBActionButton(
                    title: AgeQuestionCopy.continueTitle,
                    action: onContinue,
                    loadingTitle: AgeQuestionCopy.savingTitle,
                    isLoading: isBusy
                )
                .accessibilityIdentifier("ages13To17Here.continue")

                BBActionButton(
                    title: AgeCheckCopy.notNowTitle,
                    action: onNotNow,
                    isEnabled: !isBusy,
                    kind: .secondary,
                    expandToMaxWidth: true
                )
                .accessibilityIdentifier("ages13To17Here.notNow")
            }
        }
    }
}

/// "Who is this account for?" (project decision, 2026-12-23): signed in to an account for people 18 or older, and Apple says
/// 13 to 17 about the Apple Account on this phone. An iPhone can be shared, so Apple's answer alone changes nothing. The
/// person says that the account is theirs and they are 13 to 17, then confirms it for the account named, or signs out,
/// which leaves the account as it was. The two buttons look the same: neither answer is suggested.
struct WhoseAccountView: View {
    @EnvironmentObject private var userStore: UserStore
    let onSignOut: () async -> Void

    @State private var isConfirming = false
    @State private var isSaving = false
    @State private var isSigningOut = false
    @State private var errorMessage: String?
    @AccessibilityFocusState private var focus: AgeScreenFocus?

    /// Starts with `errorMessage` under the buttons (tests).
    init(errorMessage: String? = nil, onSignOut: @escaping () async -> Void) {
        _errorMessage = State(initialValue: errorMessage)
        self.onSignOut = onSignOut
    }

    /// The error line's scroll target.
    private static let errorLineID = "whoseAccount.error"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
                    AgeScreenTitle(AgeCheckCopy.whoseAccountTitle, focus: $focus)
                    AgeScreenText(AgeCheckCopy.whoseAccountText)

                    choice(
                        AgeCheckCopy.ages13To17Button,
                        note: AgeCheckCopy.ages13To17Note,
                        isLoading: isSaving,
                        identifier: "whoseAccount.ages13To17"
                    ) {
                        isConfirming = true
                    }

                    if let errorMessage {
                        RecordErrorText(errorMessage, announces: true)
                            .accessibilityIdentifier(Self.errorLineID)
                            .id(Self.errorLineID)
                    }

                    choice(AgeCheckCopy.signOutTitle, note: AgeCheckCopy.signOutNote, identifier: "whoseAccount.signOut") {
                        Task {
                            isSigningOut = true
                            await onSignOut()
                            isSigningOut = false
                        }
                    }
                }
                .ageScreenGutter()
            }
            // The line can be below the fold at large text sizes: just far enough to show it, as on Create account.
            .task(id: errorMessage) {
                guard errorMessage != nil else { return }
                // Once the line is laid out.
                await Task.yield()
                proxy.scrollTo(Self.errorLineID)
            }
        }
        .billboardBackground()
        .preTabBar()
        .focusesTitle($focus)
        .confirmsAges13To17(isPresented: $isConfirming, email: userStore.accountEmail) {
            Task { await save() }
        }
    }

    private func choice(
        _ title: String,
        note: String,
        isLoading: Bool = false,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
            BBActionButton(
                title: title,
                action: action,
                loadingTitle: AgeQuestionCopy.savingTitle,
                isEnabled: !isSaving && !isSigningOut,
                isLoading: isLoading,
                kind: .secondary,
                expandToMaxWidth: true
            )
            .accessibilityIdentifier(identifier)
            Text(note)
                .textRole(.subheadline)
                .foregroundStyle(BillboardColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Sends what the person confirmed, exactly as an answer to the age question: nothing says that Apple was asked.
    @MainActor
    private func save() async {
        guard !isSaving else { return }
        errorMessage = nil
        isSaving = true
        defer { isSaving = false }
        do {
            try await userStore.submitAgeAnswer(.group(.ages13To17))
        } catch {
            errorMessage = AuthErrorMessages.message(for: error, context: .ageAttestation)
        }
    }
}

/// "This iPhone can't use an account" (project decision, 2026-12-23): signed in, and Apple says under 13 about the Apple
/// Account on this phone. The person deletes the account or signs out; until then nothing in it changes.
struct NoAccountHereView: View {
    let onSignOut: () async -> Void

    @State private var isSigningOut = false
    @AccessibilityFocusState private var focus: AgeScreenFocus?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
                AgeScreenTitle(AgeCheckCopy.noAccountTitle, focus: $focus)
                AgeScreenText(AgeCheckCopy.noAccountText)
                AgeScreenText(AgeCheckCopy.noAccountChoice)

                VStack(spacing: BillboardStyle.Space.m) {
                    NavigationLink(DeleteAccountCopy.buttonTitle) {
                        DeleteAccountDataView()
                    }
                    .buttonStyle(BillboardButtonStyle(kind: .destructiveFill))
                    .disabled(isSigningOut)
                    .accessibilityIdentifier("noAccountHere.deleteAccount")

                    BBActionButton(
                        title: AgeCheckCopy.signOutAndReadTitle,
                        action: {
                            Task {
                                isSigningOut = true
                                await onSignOut()
                                isSigningOut = false
                            }
                        },
                        isEnabled: !isSigningOut,
                        kind: .secondary,
                        expandToMaxWidth: true
                    )
                    .accessibilityIdentifier("noAccountHere.signOut")
                }
            }
            .ageScreenGutter()
        }
        .billboardBackground()
        .preTabBar()
        .focusesTitle($focus)
    }
}

extension View {
    /// The step before an account's counted votes leave results because Apple says 13 to 17. It names the account, because an
    /// iPhone can be shared.
    func confirmsAges13To17(isPresented: Binding<Bool>, email: String?, onConfirm: @escaping () -> Void) -> some View {
        alert(AgeCheckCopy.confirmTitle, isPresented: isPresented) {
            Button(AgeCheckCopy.ages13To17Button, action: onConfirm)
            Button(YourAgeCopy.cancelTitle, role: .cancel) {}
        } message: {
            Text(AgeCheckCopy.confirmText(email: email))
        }
    }
}

/// "A parent or guardian needs to agree" (project decision, 2026-12-23): in place of the whole app, signed in or not, for
/// someone under 18 who had an earlier version, where Apple says a parent has to agree to this one. The app opens when one
/// does. Apple sends the question and brings the answer; the app learns only yes or no. Deleting the account and signing
/// out stay possible meanwhile.
struct ParentConsentView: View {
    @EnvironmentObject private var userStore: UserStore
    let consent: ParentConsent
    /// Nil when nobody is signed in.
    let onSignOut: (() async -> Void)?

    @State private var isAsking = false
    @State private var isSigningOut = false
    @State private var errorMessage: String?
    @AccessibilityFocusState private var focus: AgeScreenFocus?

    /// Starts with `errorMessage` under the button (tests).
    init(consent: ParentConsent, errorMessage: String? = nil, onSignOut: (() async -> Void)?) {
        self.consent = consent
        _errorMessage = State(initialValue: errorMessage)
        self.onSignOut = onSignOut
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
                AgeScreenTitle(AgeCheckCopy.parentTitle, focus: $focus)
                AgeScreenText(AgeCheckCopy.parentText)

                if let status = AgeCheckCopy.parentStatus(consent) {
                    Text(status)
                        .textRole(.body)
                        .foregroundStyle(BillboardColors.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("parentConsent.status")
                }

                BBActionButton(
                    title: AgeCheckCopy.parentButton(consent),
                    action: { Task { await ask() } },
                    isEnabled: !isSigningOut,
                    isLoading: isAsking
                )
                .accessibilityIdentifier("parentConsent.ask")

                if let errorMessage {
                    RecordErrorText(errorMessage, announces: true)
                        .accessibilityIdentifier("parentConsent.error")
                }

                if let onSignOut {
                    accountChoices(onSignOut)
                }
            }
            .ageScreenGutter()
        }
        .billboardBackground()
        .preTabBar()
        .focusesTitle($focus)
        // The status changes above the button VoiceOver is on, and an answer can come at any time.
        .announcesToVoiceOver(AgeCheckCopy.parentStatus(consent))
    }

    /// Each on a full-width row of its own, so that their targets do not touch.
    private func accountChoices(_ onSignOut: @escaping () async -> Void) -> some View {
        VStack(spacing: BillboardStyle.Space.s) {
            NavigationLink {
                DeleteAccountDataView()
            } label: {
                Text(DeleteAccountCopy.buttonTitle)
                    .multilineTextAlignment(.center)
            }
            .buttonStyle(BillboardButtonStyle(kind: .destructive))
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("parentConsent.deleteAccount")

            Button(AgeCheckCopy.signOutTitle) {
                Task {
                    isSigningOut = true
                    await onSignOut()
                    isSigningOut = false
                }
            }
            .buttonStyle(BillboardButtonStyle(kind: .textButton))
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("parentConsent.signOut")
        }
        .disabled(isSigningOut)
    }

    @MainActor
    private func ask() async {
        guard !isAsking else { return }
        errorMessage = nil
        isAsking = true
        defer { isAsking = false }
        if await !userStore.ageCheck.askParent() { errorMessage = AuthErrorMessages.generic }
    }
}

private extension View {
    /// These screens take the tabs' place when Apple answers, so VoiceOver goes to their title.
    func focusesTitle(_ focus: AccessibilityFocusState<AgeScreenFocus?>.Binding) -> some View {
        task {
            try? await Task.sleep(for: AgeScreenFocus.delay)
            focus.wrappedValue = .title
        }
    }
}
