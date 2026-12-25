import SwiftUI

/// What opens when someone without an account taps Yea, Nay, Abstain, Watch or a topic's Follow. Reading never opens it.
///
/// On a phone where Under 13 was the answer (`PhoneAgeMarkStore`) nobody can make an account, so the sheet says what Create
/// account says there and offers only to keep reading.
struct BrowseAccountSheet: View {
    var canMakeAccount = true
    let onCreateAccount: () -> Void
    let onSignIn: () -> Void
    let onKeepReading: () -> Void

    static let keepReading = "Keep reading"

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
                AgeScreenTitle(canMakeAccount ? BrowseCopy.accountTitle : AgeQuestionCopy.underThirteenTitle)
                AgeScreenText(canMakeAccount ? BrowseCopy.accountText : AgeQuestionCopy.underThirteenText)
                VStack(spacing: BillboardStyle.Space.m) {
                    if canMakeAccount {
                        BBActionButton(title: "Create account", action: onCreateAccount)
                            .accessibilityIdentifier("browse.account.create")
                        BBActionButton(title: "Sign in", action: onSignIn, kind: .secondary, expandToMaxWidth: true)
                            .accessibilityIdentifier("browse.account.signIn")
                        BBActionButton(title: Self.keepReading, action: onKeepReading, kind: .textButton)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .accessibilityIdentifier("browse.account.keepReading")
                    } else {
                        BBActionButton(title: Self.keepReading, action: onKeepReading)
                            .accessibilityIdentifier("browse.account.keepReading")
                    }
                }
            }
            .padding(.horizontal, BillboardStyle.Space.xl)
            // Clear of the sheet's drag indicator.
            .padding(.top, BillboardStyle.Space.xxl)
            .padding(.bottom, BillboardStyle.Space.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // There is no bar over the title for it to fade under.
        .scrollEdgeEffectHidden(true, for: .top)
        // Half the screen holds it, but not at the accessibility text sizes.
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(BillboardColors.background)
        .accessibilityIdentifier("browse.account")
    }
}
