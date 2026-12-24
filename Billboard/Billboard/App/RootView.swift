import SwiftUI
import Amplify
import Combine
import os

struct RootView: View {
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var userStore: UserStore
    @AppStorage(AppNotificationStorage.notificationsEnabledKey) private var notificationsEnabled = true
    @State private var userScope: String?
    /// Bumped by the loading screen's Try Again to rerun the signed-in bootstrap.
    @State private var bootstrapAttempt = 0
    /// Where this launch's resubmission of a stored age answer stands (spec D 2.5.2).
    @State private var adultAnswerRetry: SignedInGate.AdultAnswerRetryState = .notStarted

    private var signedInGate: SignedInGate {
        SignedInGate(
            userStore: userStore,
            hasStoredAdultAnswer: userStore.unsavedAgeAnswer != nil,
            adultAnswerRetry: adultAnswerRetry
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            // Full-screen navy background for loading states and status bar area.
            BillboardColors.navy
                .ignoresSafeArea()

            Group {
                switch auth.status {
            case .loading:
                LaunchLoadingView {
                    Task { await auth.refresh() }
                }
                .task { await auth.refresh() }

            case .signedIn:
                Group {
                    if userScope == nil {
                        // Waiting for Cognito user lookup.
                        LaunchLoadingView { bootstrapAttempt += 1 }
                    } else if let userScope {
                        let screen = signedInGate.screen
                        ZStack {
                            // Mount TabsBar as soon as we know the signed-in scope so the
                            // heavy bill cache restore/load can start while profile refresh
                            // is still in flight. Interaction stays blocked until compliance
                            // and the location setup are done.
                            TabsBar(userScope: userScope, isInteractive: screen == .tabs)
                                .opacity(screen == .tabs ? 1 : 0)
                                .allowsHitTesting(screen == .tabs)
                                .accessibilityHidden(screen != .tabs)

                            switch screen {
                            case .loading:
                                LaunchLoadingView { bootstrapAttempt += 1 }
                            case .ageGate:
                                NavigationStack {
                                    AgeQuestionGateView()
                                }
                            case .ineligible:
                                NavigationStack {
                                    AccountIneligibleView(deletionStatus: userStore.compliance.deletionStatus)
                                }
                            case .newVotesCount:
                                NavigationStack {
                                    NewVotesCountView { userStore.dismissNewVotesCount() }
                                }
                            case .locationSetup:
                                NavigationStack {
                                    LocationSetupView()
                                }
                            case .tabs:
                                EmptyView()
                            }
                        }
                    }
                }
                .task(id: bootstrapAttempt) {
                    // A sign-out from here on stops this bootstrap's Weekly Brief copy (step 5).
                    let weeklyBriefSwitch = WeeklyBriefPushSwitch()
                    let signOutsAtStart = weeklyBriefSwitch.signOutCount

                    // R1 set this flag to show the age gate after a failed sign-up answer; R2
                    // retries the stored answer instead, so a value left by R1 is dropped.
                    UserDefaults.standard.removeObject(forKey: AccountComplianceStorage.pendingSignupAgeGateKey)

                    // 1. Resolve userScope (fast — usually cached, ~200ms if not).
                    //    Caches are keyed by this scope, so never fall back to a
                    //    shared placeholder: if no per-account id can be found,
                    //    sign out instead.
                    guard let userId = await resolveSignedInUserId() else {
                        guard !Task.isCancelled else { return }
                        AppLog.auth.error("Could not resolve the signed-in user id; signing out rather than sharing a cache scope")
                        await auth.recoverFromInvalidSession(message: "We couldn't load your account. Please sign in again.")
                        return
                    }
                    userScope = userId

                    // Show the last known signed-in snapshot immediately while fresh profile
                    // attributes and preferences load in the background.
                    userStore.prepareForRefreshBootstrap(signInEmail: auth.username)
                    userStore.hydrateCachedProfileIfAvailable(userId: userId)

                    // Keep APNs registration in sync once we know a signed-in user exists,
                    // but avoid kicking this off from multiple lifecycle hooks.
                    if notificationsEnabled {
                        NotificationCenter.default.post(name: .billboardShouldSyncPushRegistration, object: nil)
                    }

                    // 2. Fetch user attributes + preferences via fast-path
                    //    (skips redundant fetchAuthSession/getCurrentUser calls).
                    //    Attributes that could not be read are nil, not none: the location is among them.
                    let attributes = await LaunchAttributes.read(isLocationKnown: userStore.isLocationKnown) {
                        try await Amplify.Auth.fetchUserAttributes()
                    }
                    await userStore.refresh(userId: userId, attributes: attributes)

                    // 3. An age answer the server has not recorded yet: resubmit it
                    //    instead of asking again (spec D 2.5.2).
                    await resubmitStoredAdultAnswerIfNeeded()

                    // 4. Best-effort push registration (non-blocking).
                    if notificationsEnabled, userStore.canPerformUserWrites, let token = PushTokenStore.load() {
                        try? await PushRegistrationService().registerDeviceIfSignedIn(apnsTokenHex: token)
                    }

                    // 5. The Weekly Brief push switch (UX-28 B): the choice kept from this account's last sign-out
                    //    here, else once app 1.2's switch. Whatever is not stored yet is tried again next launch.
                    //    Nothing is sent once a sign-out has begun since this bootstrap started.
                    if !Task.isCancelled, userStore.canPerformUserWrites {
                        await weeklyBriefSwitch.syncAtSignIn(accountID: userId, signOutsAtBootstrap: signOutsAtStart)
                    }
                }
                .onChange(of: auth.status) { _, newStatus in
                    if newStatus != .signedIn {
                        adultAnswerRetry = .notStarted
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .billboardDidRegisterPushToken)) { note in
                    guard let token = note.userInfo?["token"] as? String else { return }
                    PushTokenStore.save(token)
                    guard notificationsEnabled else { return }
                    guard userStore.canPerformUserWrites else { return }

                    // Best-effort immediate registration (only succeeds when signed-in).
                    Task {
                        do {
                            try await PushRegistrationService().registerDeviceIfSignedIn(apnsTokenHex: token)
                        } catch {
                            // Best-effort; errors are logged by PushRegistrationService.
                        }
                    }
                }
                .onChange(of: notificationsEnabled) { _, enabled in
                    guard enabled else { return }
                    NotificationCenter.default.post(name: .billboardShouldSyncPushRegistration, object: nil)
                    guard auth.status == .signedIn else { return }
                    guard userStore.canPerformUserWrites else { return }
                    guard let token = PushTokenStore.load() else { return }

                    Task {
                        do {
                            try await PushRegistrationService().registerDeviceIfSignedIn(apnsTokenHex: token)
                        } catch {
                            // Best-effort; errors are logged by PushRegistrationService.
                        }
                    }
                }
                .onChange(of: userStore.compliance) {
                    // The server has an answer now (from sign-up, a retry or the gate): the stored
                    // one is no longer needed.
                    userStore.clearSavedAgeAnswer()
                }

            case .newPasswordRequired:
                NavigationStack {
                    NewPasswordRequiredView()
                }

            case .signedOut, .error:
                NavigationStack {
                    LoginView()
                }
                .onAppear {
                    userScope = nil
                    adultAnswerRetry = .notStarted
                    userStore.clearForSignOut()
                }
            }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .billboardAuthSessionInvalidated)) { note in
            guard auth.status == .signedIn else { return }
            let message = (note.userInfo?["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedMessage = message?.isEmpty == false
                ? message!
                : "Your session expired. Please sign in again."
            Task {
                await auth.recoverFromInvalidSession(message: resolvedMessage)
            }
        }
        // Controls on the screens before the tabs (sign-in, the age gate, "Where do you vote?") take the
        // app's interactive ink, as the tabs do (`TabsBar`); without it a menu picker drew in system blue.
        // Links and buttons are navy ink app-wide; teal means only Yea.
        .tint(BillboardColors.interactive)
        // The blocking "Update Billboard" alert after a 426 `APP_UPDATE_REQUIRED` or a sign-up refused with it
        // (spec D 2.8.1). Applied once, here, so it covers sign-in, setup and the tabs.
        .appUpdateRequiredAlert()
    }

    /// Resubmits the age answer kept on this device when the server still does not have it: up to three
    /// attempts this launch (`AdultAnswerRetry`). The root shows the loading screen meanwhile, never the
    /// age question. A failure keeps the answer for the next launch. 13 to 17 is also sent again when an
    /// older server left its group out; the tabs are open meanwhile.
    private func resubmitStoredAdultAnswerIfNeeded() async {
        guard !Task.isCancelled else { return }

        guard userStore.hasLoadedCompliance, let answer = userStore.unsavedAgeAnswer else {
            userStore.clearSavedAgeAnswer()
            adultAnswerRetry = .finished
            return
        }

        adultAnswerRetry = .running
        let outcome = await AdultAnswerRetry.run(
            sleep: AdultAnswerRetry.taskSleep,
            isStillNeeded: { userStore.unsavedAgeAnswer != nil },
            attempt: { try await userStore.submitAgeAnswer(.group(answer)) }
        )

        switch outcome {
        case .confirmed, .noLongerNeeded:
            userStore.clearSavedAgeAnswer()
            adultAnswerRetry = .finished
        case .failed(let attempts):
            AppLog.auth.error("Stored age answer not accepted after \(attempts, privacy: .public) attempts; retrying next launch")
            adultAnswerRetry = .finished
        case .cancelled:
            // A restarted bootstrap runs it again.
            adultAnswerRetry = .notStarted
        }
    }

    /// The Cognito user id for the signed-in session, retried briefly because the
    /// lookup can fail transiently right after sign-in. Falls back to the username
    /// captured during this session's sign-in (still unique to the account).
    /// Returns nil when neither is available or the task was cancelled.
    private func resolveSignedInUserId() async -> String? {
        let retryDelaysNanoseconds: [UInt64] = [0, 300_000_000, 1_000_000_000]
        for delay in retryDelaysNanoseconds {
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return nil }

            do {
                let currentUser = try await Amplify.Auth.getCurrentUser()
                if let userId = currentUser.userId.trimmedNonEmpty {
                    return userId
                }
            } catch {
                AppLog.auth.error("getCurrentUser failed: \(String(describing: error), privacy: .private)")
            }
        }

        return auth.username.trimmedNonEmpty
    }
}

/// What the signed-in root shows over the (always mounted, hidden) tabs. Pure, for
/// `OnboardingGateTests`.
struct SignedInGate: Equatable {
    enum Screen: Equatable {
        /// The first profile refresh has not finished, a stored age answer is being resubmitted, or only this phone's copy
        /// says that the account is marked as under 18 and the server has not answered yet.
        case loading
        /// "How old are you?": only for an account with no answer on the server, or one marked as under 18
        /// with no age group, and no other answer stored on this device.
        case ageGate
        /// The account is deleted, or being deleted.
        case ineligible
        /// "Your new votes count in results", after 18 or older on an account marked as under 18.
        case newVotesCount
        /// "Where do you vote?"
        case locationSetup
        case tabs
    }

    enum AdultAnswerRetryState: Equatable {
        case notStarted
        case running
        /// Done for this launch (confirmed, not needed, or failed until the next launch).
        case finished
    }

    var hasRefreshedOnce: Bool
    /// `UserStore.requiresAdultAttestation`: the server reported no age answer.
    var requiresAdultAnswer: Bool
    /// An answer given on this device waits for the server (`UserStore.unsavedAgeAnswer`).
    var hasStoredAdultAnswer: Bool
    var adultAnswerRetry: AdultAnswerRetryState
    /// `UserStore.isUnderageBlocked`: marked as under 18 with no age group.
    var isUnderageBlocked: Bool
    /// `UserStore.isReadingAge`: the server's answer is still on its way.
    var isReadingAge: Bool = false
    /// `UserStore.isClosedByDeletion`.
    var isClosedByDeletion: Bool = false
    /// `UserStore.showsNewVotesCount`.
    var showsNewVotesCount: Bool = false
    /// `UserStore.shouldShowOnboarding`: no state or district.
    var shouldShowLocationSetup: Bool
    /// `UserStore.isCompletingOnboarding`: the setup screen holds itself until its Continue or Skip for now.
    var isCompletingLocationSetup: Bool
    /// `UserStore.lacksLocationAfterRefresh`: no state or district, whether or not writes are allowed.
    var lacksLocation: Bool = false
    /// `UserStore.hasSkippedLocationSetup`: this account chose Skip for now on this device, so it is not asked again
    /// here (UX-40).
    var hasSkippedLocation: Bool

    var screen: Screen {
        guard hasRefreshedOnce else { return .loading }

        if isClosedByDeletion {
            return .ineligible
        }
        let needsAgeAnswer = requiresAdultAnswer || isUnderageBlocked
        if needsAgeAnswer {
            if !hasStoredAdultAnswer {
                // This phone's copy alone asks nobody while the server may still have a newer answer.
                return isReadingAge ? .loading : .ageGate
            }
            // Never ask twice: wait for the stored answer to be resubmitted. If that fails the
            // account carries on without writes and the next launch tries again.
            if adultAnswerRetry != .finished {
                return .loading
            }
        }

        if showsNewVotesCount {
            return .newVotesCount
        }
        if (shouldShowLocationSetup && !hasSkippedLocation) || isCompletingLocationSetup {
            return .locationSetup
        }
        // The stored answer could not be resent this launch, so writes look disallowed
        // (`shouldShowLocationSetup` is false). A new account still gets "Where do you vote?" and then
        // the tour, instead of tabs with no district (unless it skipped that).
        if needsAgeAnswer && hasStoredAdultAnswer && lacksLocation && !hasSkippedLocation {
            return .locationSetup
        }
        return .tabs
    }
}

extension SignedInGate {
    /// The gate for the account in `userStore`. The tests read the same one (`SkipLocationTests.screen(for:)`).
    init(userStore: UserStore, hasStoredAdultAnswer: Bool, adultAnswerRetry: AdultAnswerRetryState) {
        self.init(
            hasRefreshedOnce: userStore.hasRefreshedOnce,
            requiresAdultAnswer: userStore.requiresAdultAttestation,
            hasStoredAdultAnswer: hasStoredAdultAnswer,
            adultAnswerRetry: adultAnswerRetry,
            isUnderageBlocked: userStore.isUnderageBlocked,
            isReadingAge: userStore.isReadingAge,
            isClosedByDeletion: userStore.isClosedByDeletion,
            showsNewVotesCount: userStore.showsNewVotesCount,
            shouldShowLocationSetup: userStore.shouldShowOnboarding,
            isCompletingLocationSetup: userStore.isCompletingOnboarding,
            lacksLocation: userStore.lacksLocationAfterRefresh,
            hasSkippedLocation: userStore.hasSkippedLocationSetup
        )
    }
}

/// The account's attributes at launch, which hold its state and district. For `ProfileLoadedTests`.
enum LaunchAttributes {
    /// Wait before each try, in seconds, as for the user ID (`RootView.resolveSignedInUserId`): a read can fail right
    /// after sign-in.
    static let delays: [TimeInterval] = [0, 0.3, 1]

    /// Nil when they could not be read, or the task was cancelled. With the copy saved on the device
    /// (`isLocationKnown`) one try is enough, as the copy keeps its location. Without it a new account would miss "Where
    /// do you vote?" and the tour until the next launch, so the read is tried again.
    static func read(
        isLocationKnown: Bool,
        sleep: (TimeInterval) async throws -> Void = AdultAnswerRetry.taskSleep,
        fetch: () async throws -> [AuthUserAttribute]
    ) async -> [AuthUserAttribute]? {
        for delay in isLocationKnown ? Array(delays.prefix(1)) : delays {
            do {
                try await sleep(delay)
            } catch {
                return nil
            }
            if let attributes = try? await fetch() { return attributes }
        }
        return nil
    }
}

/// Cold-start and bootstrap loading state (Civic Record spec 4.2): the wordmark and a white spinner on
/// navy, like the launch screen, then "Still loading…" and Try again after 15 seconds. No teal.
struct LaunchLoadingView: View {
    let onRetry: () -> Void

    @State private var showsSlowLoadingHelp: Bool
    @State private var attempt = 0

    private static let slowLoadingDelayNanoseconds: UInt64 = 15_000_000_000

    /// `showsSlowLoadingHelp` starts the screen in its 15-second state (render tests).
    init(showsSlowLoadingHelp: Bool = false, onRetry: @escaping () -> Void) {
        self.onRetry = onRetry
        _showsSlowLoadingHelp = State(initialValue: showsSlowLoadingHelp)
    }

    var body: some View {
        VStack(spacing: 20) {
            Wordmark(size: .compact)

            ProgressView()
                .tint(BillboardColors.textOnNavy)

            if showsSlowLoadingHelp {
                VStack(spacing: 12) {
                    Text("Still loading…")
                        .textRole(.body)
                        .foregroundStyle(BillboardColors.textOnNavyDim)
                        .multilineTextAlignment(.center)

                    BBActionButton(
                        title: "Try again",
                        action: {
                            showsSlowLoadingHelp = false
                            attempt += 1
                            onRetry()
                        },
                        kind: .primaryOnNavy
                    )
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(BillboardColors.navy.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.2), value: showsSlowLoadingHelp)
        .task(id: attempt) {
            guard !showsSlowLoadingHelp else { return }
            try? await Task.sleep(nanoseconds: Self.slowLoadingDelayNanoseconds)
            guard !Task.isCancelled else { return }
            showsSlowLoadingHelp = true
        }
    }
}
