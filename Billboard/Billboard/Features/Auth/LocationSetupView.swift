import SwiftUI

/// First-run "Where do you vote?" (spec D 2.5.3), shown by `RootView` while the profile has no
/// state or district. It replaces R1's `OnboardingView`: no topics, party or life areas here (topics
/// are asked after the first vote).
///
/// The screen holds itself (`UserStore.isCompletingOnboarding`) from the moment it appears until
/// Continue, because the profile has a district as soon as it is saved and the success panel still
/// has to show. Saving the district also asks for the tour, which starts once the tabs are usable. "Skip for now"
/// (UX-40) saves no district: it asks for the tour too and stops the hold, and this account is not asked again on this
/// device (`UserStore.skipLocationSetup()`).
///
/// Someone who came from a bill in Browse gets that bill in place of the tour (`askForTourOrBill()`).
struct LocationSetupView: View {
    @EnvironmentObject private var auth: AuthManager
    @EnvironmentObject private var userStore: UserStore
    @AppStorage(ProductTutorialStorage.pendingAutoShowKey) private var shouldAutoShowTutorial = false
    @AppStorage(FirstRunStorage.voteCoachMarkPendingKey) private var voteCoachMarkPending = false
    private let waitingBill: PendingAppDeepLink

    /// `waitingBill` is for tests.
    init(waitingBill: PendingAppDeepLink = PendingAppDeepLink()) {
        self.waitingBill = waitingBill
    }

    var body: some View {
        LocationEditorView(
            context: .setup,
            onSkip: {
                askForTourOrBill()
                userStore.skipLocationSetup()
            },
            // A plain text button at the end of the content (Civic Record spec 4.16), not a slab in a
            // safe-area inset.
            onSignOut: {
                userStore.setCompletingOnboarding(false)
                Task { await auth.signOut() }
            },
            isSignOutDisabled: auth.isBusy,
            onSaved: { _ in
                // A new account's district is set: show the tour once the tabs appear, even if the
                // app is closed on the success panel.
                askForTourOrBill()
            },
            onDone: { _ in
                userStore.setCompletingOnboarding(false)
            }
        )
        .preTabBar()
        .task {
            // Hold the screen through the success panel (see the type's note).
            userStore.setCompletingOnboarding(true)
            await userStore.refreshComplianceStatus()
        }
        .onDisappear {
            // Replaced by another root screen (signed out, or a compliance gate): stop holding.
            userStore.setCompletingOnboarding(false)
        }
    }

    /// What comes once the tabs are usable: the tour, whose job is to get people to a first bill. Someone who tapped Vote,
    /// Watch or Follow on a bill in Browse and then made an account has theirs. That bill opens
    /// (`PushDeepLinkRouter`), with the pointer to the vote buttons the tour ends with. The tour stays in App Settings.
    private func askForTourOrBill() {
        let hasBill = waitingBill.billGuid(waitingFor: .account) != nil
        shouldAutoShowTutorial = !hasBill
        if hasBill, FeatureFlags.voteBarCoachMark {
            voteCoachMarkPending = true
        }
    }
}
