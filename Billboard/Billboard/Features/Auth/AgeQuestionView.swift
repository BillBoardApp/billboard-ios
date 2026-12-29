import SwiftUI

/// The words of the age question and what follows it (project decision, 2026-12-23). Approved word for word: a change
/// needs a new approval.
nonisolated enum AgeQuestionCopy {
    static let title = "How old are you?"
    /// Under the choices on Create account.
    static let signUpNote = "We ask everyone who makes an account. We never ask for your birthday."
    /// Under the choices for an account that exists.
    static let accountNote = "We need this once for your account. We never ask for your birthday."
    static let continueTitle = "Continue"
    /// On the button while an answer is sent, as on the app's other forms: VoiceOver hears it, not the spinner.
    static let savingTitle = "Saving…"
    static let nothingPickedHint = "Choose one to continue."

    /// At the top of the sign-up form after 13 to 17.
    static let ages13To17Note = "This account is for ages 13 to 17. You can vote and build your own civic record. Your votes are saved for you and aren't counted in results."
    static let changeTitle = "Change"

    /// Under 13 on Create account.
    static let underThirteenTitle = "You can read every bill"
    static let underThirteenText = "Accounts are for people 13 and older. You don't need one to read bills. Your answer stays on this iPhone."
    static let readBillsTitle = "Read bills"

    /// Under 13 on an account that exists.
    static let deleteTitle = "This account has to be deleted"
    static let deleteText = "Accounts are for people 13 and older. This account can't vote now, and its votes are leaving results. Deleting it removes its votes and settings, and can't be undone. You can still read every bill without an account."
    static let goBackTitle = "Go back"

    /// 18 or older on an account an older app marked as under 18.
    static let newVotesCountTitle = "Your new votes count in results"
    static let newVotesCountText = "Votes you cast before may not be counted. Each one that isn't says so on its bill, and you can vote again there."
    static let okTitle = "OK"

    /// Where someone tries to vote or save while the answer waits for the server.
    static let notSavedYet = "Your age isn't saved yet. Check your connection and try again. You can vote once it's saved."
}

/// The three choices of the age question, in the order they show.
nonisolated enum AgeChoice: CaseIterable, Identifiable, Sendable {
    case under13
    case ages13To17
    case adult

    var id: Self { self }

    var title: String {
        switch self {
        case .under13: return "Under 13"
        case .ages13To17: return AgeGroup.ages13To17.title
        case .adult: return AgeGroup.adult.title
        }
    }

    /// The account group; nil for Under 13, who can't have an account.
    var group: AgeGroup? {
        switch self {
        case .under13: return nil
        case .ages13To17: return .ages13To17
        case .adult: return .adult
        }
    }

    init(_ group: AgeGroup) {
        switch group {
        case .ages13To17: self = .ages13To17
        case .adult: self = .adult
        }
    }
}

extension AgeGroup {
    /// The group's name in the question and in Settings.
    nonisolated var title: String {
        switch self {
        case .ages13To17: return "13 to 17"
        case .adult: return "18 or older"
        }
    }
}

/// "How old are you?": three choices that look the same, none picked, then Continue. A neutral question: nothing hints
/// at an answer, and Continue waits for one. The first step of Create account, and the question for an account without
/// an answer (`AgeQuestionGateView`).
struct AgeQuestionSection: View {
    let note: String
    @Binding var choice: AgeChoice?
    var isBusy = false
    /// On the button while busy.
    var busyTitle = AgeQuestionCopy.savingTitle
    /// VoiceOver's focus on the title, when the question replaces another step.
    var titleFocus: AccessibilityFocusState<AgeScreenFocus?>.Binding? = nil
    let onContinue: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
            AgeScreenTitle(AgeQuestionCopy.title, focus: titleFocus)

            VStack(spacing: BillboardStyle.Space.s) {
                ForEach(AgeChoice.allCases) { option in
                    AgeChoiceRow(title: option.title, isSelected: choice == option) { choice = option }
                        .disabled(isBusy)
                        .accessibilityIdentifier("age.\(option)")
                }
            }

            AgeScreenText(note)

            BBActionButton(
                title: AgeQuestionCopy.continueTitle,
                action: onContinue,
                loadingTitle: busyTitle,
                state: FormButtonState(missing: choice == nil ? AgeQuestionCopy.nothingPickedHint : nil, isBusy: isBusy)
            )
            .accessibilityIdentifier("age.continue")
        }
    }
}

/// One choice: a slip with a radio mark and the words. Picked, the mark fills and the edge is heavier, so colour never
/// says it alone.
struct AgeChoiceRow: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static let minHeight: CGFloat = 52

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BillboardStyle.Radius.slip, style: .continuous)
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.m) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(TextRole.Face.text.font(size: TextRole.body.scaledSize(for: dynamicTypeSize), weight: .semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .textRole(.body)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(BillboardColors.primaryText)
            .padding(.horizontal, BillboardStyle.Space.l)
            .padding(.vertical, BillboardStyle.Space.m)
            .frame(maxWidth: .infinity, minHeight: Self.minHeight, alignment: .leading)
            .background(shape.fill(BillboardColors.cardBackground))
            .overlay(
                shape.strokeBorder(
                    isSelected ? BillboardColors.primaryText : BillboardColors.controlRule,
                    lineWidth: isSelected ? 2 : 1
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Under 13 on Create account, by the person's answer or, with its own `text`, by Apple's: no account and nothing asked.
/// "Read bills" shows only when there is somewhere to go: `onReadBills` opens reading without an account.
struct UnderThirteenSection: View {
    var text = AgeQuestionCopy.underThirteenText
    var titleFocus: AccessibilityFocusState<AgeScreenFocus?>.Binding? = nil
    let onReadBills: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
            AgeScreenTitle(AgeQuestionCopy.underThirteenTitle, focus: titleFocus)
            AgeScreenText(text)
            if let onReadBills {
                BBActionButton(title: AgeQuestionCopy.readBillsTitle, action: onReadBills)
                    .accessibilityIdentifier("age.readBills")
            }
        }
    }
}

/// Where VoiceOver goes when one step replaces another on the same screen: the new step's title.
enum AgeScreenFocus: Hashable {
    case title

    /// How long after a step changed its title takes the focus: once it is on the screen, where VoiceOver can find it.
    static let delay: Duration = .milliseconds(250)
}

/// The title of an age screen, a header VoiceOver can be moved to.
struct AgeScreenTitle: View {
    let title: String
    let focus: AccessibilityFocusState<AgeScreenFocus?>.Binding?

    init(_ title: String, focus: AccessibilityFocusState<AgeScreenFocus?>.Binding? = nil) {
        self.title = title
        self.focus = focus
    }

    var body: some View {
        Text(title)
            .textRole(.title)
            .foregroundStyle(BillboardColors.primaryText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocusTarget(focus, equals: .title)
    }
}

/// The words under an age screen's title.
struct AgeScreenText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .textRole(.body)
            .foregroundStyle(BillboardColors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}
