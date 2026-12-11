import SwiftUI

/// The notice above Members you follow when followed members have left Congress (REL-46 A4, project decisions
/// of 2026-11-23): a RecordNotice with the NOT FOUND stamp, "1 member you follow left Congress.", and, when one or two left
/// and this device kept their names, "Jane Doe is no longer in Congress."; then Unfollow, which unfollows them all in
/// one save, and, when the user has an address and a representative they do not follow, Follow your representatives.
/// Nothing is followed or unfollowed without a tap. A save that fails says so under the buttons (UX-48).
struct CongressDepartedFollowsNotice: View {
    struct Content: Equatable {
        /// How many followed members left.
        let count: Int
        /// Their names, where this device kept them.
        let names: [String]
        /// The representatives Follow your representatives follows; empty hides it.
        var representativesToFollow: [String] = []
        /// Follow your representatives is saving.
        var isFollowingRepresentatives = false
        /// Under the buttons, said to VoiceOver: a save that failed.
        var errorText: String?
    }

    let content: Content
    let onUnfollow: () -> Void
    let onFollowRepresentatives: () -> Void

    static let identifier = "congress.followed.departed"
    static let unfollowIdentifier = "congress.followed.departed.unfollow"
    static let followIdentifier = "congress.followed.departed.followRepresentatives"
    static let errorIdentifier = "congress.followed.departed.error"

    static let unfollowTitle = "Unfollow"
    static let unfollowSpokenLabel = "Unfollow members who left Congress"
    static let followTitle = "Follow your representatives"
    /// While the follow saves, as the location editor's Follow your representatives says it.
    static let followingTitle = "Following…"
    static let unfollowFailedText = "Couldn't unfollow those members."
    static let followFailedText = "Couldn't follow your representatives."

    /// "1 member you follow left Congress." / "2 members you follow left Congress."
    static func title(count: Int) -> String {
        count == 1 ? "1 member you follow left Congress." : "\(count) members you follow left Congress."
    }

    /// "Jane Doe is no longer in Congress." / "Jane Doe and John Roe are no longer in Congress.", only when one or
    /// two members left and this device kept every one's name; with more, or fewer names than members (a follow made
    /// on another device), the title alone.
    static func message(names: [String], count: Int) -> String? {
        guard names.count == count else { return nil }
        switch count {
        case 1: return "\(names[0]) is no longer in Congress."
        case 2: return "\(names[0]) and \(names[1]) are no longer in Congress."
        default: return nil
        }
    }

    /// "Follow your representatives: Tim Kaine, Mark R. Warner and James R. Walkinshaw".
    static func followSpokenLabel(names: [String]) -> String {
        guard !names.isEmpty else { return followTitle }
        return "\(followTitle): \(BillDisplayFormatting.naturalList(names))"
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
            RecordNotice(.notFound, title: Self.title(count: content.count), message: Self.message(names: content.names, count: content.count))
                .accessibilityIdentifier(Self.identifier)

            Button(Self.unfollowTitle, action: onUnfollow)
                .buttonStyle(BillboardButtonStyle(kind: .secondary, fullWidth: false))
                .fixedSize()
                .padding(.top, BillboardStyle.Space.xs)
                .accessibilityLabel(Self.unfollowSpokenLabel)
                .accessibilityInputLabels([Self.unfollowTitle, Self.unfollowSpokenLabel])
                .accessibilityIdentifier(Self.unfollowIdentifier)

            if !content.representativesToFollow.isEmpty {
                followButton
            }

            if let errorText = content.errorText {
                RecordErrorText(errorText, announces: true)
                    .accessibilityIdentifier(Self.errorIdentifier)
            }
        }
        // A container, so the controls inside keep their own ids.
        .accessibilityElement(children: .contain)
    }

    /// A secondary capsule, or from AX4 the ink text button, so "representatives" stays whole in a 375 pt column
    /// (`LocationSavedPanel.followButtonKind`, project decision of 2026-10-29); at AX5 with Bold Text the label is set
    /// at 93%.
    private var followButton: some View {
        let kind = LocationSavedPanel.followButtonKind(at: dynamicTypeSize)
        let scale = TextRole.boldTextAX5Scale(at: dynamicTypeSize, legibilityWeight: legibilityWeight)
        let isSaving = content.isFollowingRepresentatives
        let title = isSaving ? Self.followingTitle : Self.followTitle
        return Button(action: onFollowRepresentatives) {
            HStack(spacing: BillboardStyle.Space.s) {
                if isSaving {
                    // The title says it; VoiceOver does not also read "In progress".
                    ProgressView()
                        .tint(kind.progressTint)
                        .accessibilityHidden(true)
                }
                if scale == 1 {
                    Text(title)
                } else {
                    Text(title)
                        .textRole(.button, scale: scale)
                }
            }
        }
        .buttonStyle(BillboardButtonStyle(kind: kind, fullWidth: false, drawsAsEnabled: isSaving))
        .disabled(isSaving)
        .frame(maxWidth: kind.isCapsule ? nil : .infinity, alignment: .leading)
        .accessibilityLabel(isSaving ? Self.followingTitle : Self.followSpokenLabel(names: content.representativesToFollow))
        .accessibilityInputLabels([Self.followTitle])
        .accessibilityIdentifier(Self.followIdentifier)
    }
}
