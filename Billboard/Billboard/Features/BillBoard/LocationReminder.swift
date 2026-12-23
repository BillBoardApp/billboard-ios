import SwiftUI

/// When someone who skipped is reminded (UX-40). Pure, for `SkipLocationTests`.
enum LocationReminderPolicy {
    /// What `skip` becomes once a bill page ends after a vote saved there (`FirstVoteTopicPromptTrigger`, the event the
    /// topic prompt waits for too), and again when the prompt that vote brought closes. While the prompt is up the
    /// reminder waits, so nobody is asked for both at once.
    static func skip(_ skip: LocationSkip?, isTopicPromptUp: Bool) -> LocationSkip? {
        switch skip {
        case .skipped, .reminding: return isTopicPromptUp ? .skipped : .reminding
        case .reminded, nil: return skip
        }
    }
}

/// The one reminder for someone who skipped "Where do you vote?" (UX-40): what a location adds, then "Add where you
/// vote", which opens the location editor, and "Not now", which ends it. It stands in for the starter banner over the
/// Bills list and looks like it: on paper, with a hairline under it.
struct LocationReminderCard: View {
    let onAdd: () -> Void
    let onNotNow: () -> Void

    static let message = "See how your state and district voted, and who represents you."
    static let addTitle = "Add where you vote"
    static let notNowTitle = "Not now"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Self.message)
                .textRole(.name)
                .foregroundStyle(BillboardColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, BillboardStyle.Space.xs)

            // Side by side while they fit, else one under the other (the accessibility sizes).
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: BillboardStyle.Space.m) {
                    addButton
                    notNowButton
                }
                VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
                    addButton
                    notNowButton
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 14)

            HairlineRule()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Never shorter than its words and buttons, whatever height a stack offers.
        .fixedSize(horizontal: false, vertical: true)
        // A container, so the buttons inside keep their own ids.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.locationReminder")
    }

    private var addButton: some View {
        Button(Self.addTitle, action: onAdd)
            .buttonStyle(BillboardButtonStyle(kind: .secondary, fullWidth: false))
            .accessibilityIdentifier("home.locationReminder.add")
    }

    private var notNowButton: some View {
        Button(Self.notNowTitle, action: onNotNow)
            .buttonStyle(BillboardButtonStyle(kind: .textButton))
            .accessibilityIdentifier("home.locationReminder.notNow")
    }
}
