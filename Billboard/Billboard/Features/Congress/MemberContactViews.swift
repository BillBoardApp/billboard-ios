import SwiftUI

// MARK: - Contact your representatives (a project decision of 2026-12-22)
//
// The official website and Washington phone number of a member's office: on the member page, and for the person's own
// members in a sheet that What happens next opens. Billboard writes and sends nothing, and does not keep, send or log
// that anyone opened either.

enum MemberContactCopy {
    static let sectionTitle = "Contact"
    static let websiteTitle = "Website"
    static let callTitle = "Call"
    static let noneListed = "No phone or website listed yet."
    /// What happens next's link, and the title of the sheet it opens.
    static let representativesTitle = "Contact your representatives"
    static let representativesNote = "Billboard doesn't send anything for you. These open each office's own website or phone line, "
        + "where you can say what you think in your own words."

    static let sectionIdentifier = "member.contact"
    static let sheetDoneIdentifier = "contact.representatives.done"

    /// "Open Senator Tim Kaine's website".
    static func websiteAccessibilityLabel(name: String, chamber: CongressChamber?) -> String {
        "Open \(titledName(name, chamber))'s website"
    }

    /// "Call Senator Tim Kaine's office, 202-224-0001".
    static func callAccessibilityLabel(name: String, chamber: CongressChamber?, number: String) -> String {
        "Call \(titledName(name, chamber))'s office, \(number)"
    }

    /// "Senator Tim Kaine", as VoiceOver names a member everywhere.
    private static func titledName(_ name: String, _ chamber: CongressChamber?) -> String {
        CongressMemberLabel.spokenDescription(name: name, party: nil, state: nil, district: nil, chamber: chamber)
    }
}

/// One office's Website and Call, each a text link at least 44 pt tall, with the number in figures beside Call. What is
/// not listed has no link; with neither, one line says so. A tap on Call makes iOS ask before it dials.
struct MemberContactLinks: View {
    let contact: MemberContact
    let name: String
    let chamber: CongressChamber?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if contact.isEmpty {
            Text(MemberContactCopy.noneListed)
                .textRole(.body)
                .foregroundStyle(BillboardColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if let website = contact.website {
                    link(MemberContactCopy.websiteTitle, to: website) {
                        Image(systemName: "arrow.up.right")
                    }
                    .accessibilityLabel(MemberContactCopy.websiteAccessibilityLabel(name: name, chamber: chamber))
                }
                if let phoneURL = contact.phoneURL, let number = contact.phoneNumber {
                    // At the accessibility sizes the number takes a line of its own.
                    link(MemberContactCopy.callTitle, to: phoneURL, stacks: dynamicTypeSize.isAccessibilitySize) {
                        Text(number)
                            .textRole(.figure)
                            .foregroundStyle(BillboardColors.secondaryText)
                            .underline(false)
                    }
                    .accessibilityLabel(MemberContactCopy.callAccessibilityLabel(name: name, chamber: chamber, number: number))
                }
            }
        }
    }

    /// The title, then what stands beside it, or under it when `stacks`.
    private func link(_ title: String, to destination: URL, stacks: Bool = false, @ViewBuilder beside: () -> some View) -> some View {
        let layout = stacks
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: BillboardStyle.Space.xs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: BillboardStyle.Space.s))
        return Link(destination: destination) {
            layout {
                Text(title)
                beside()
            }
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(BillboardButtonStyle(kind: .textLink))
        // Voice Control takes the word on the screen.
        .accessibilityInputLabels([title])
    }
}

/// The person's own senators and House member, in roster order, each with their office's website and phone number. The
/// same whatever they voted and whatever their members did: it names no bill and no vote.
struct ContactRepresentativesSheet: View {
    let members: [CongressMemberManifestItem]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                ContactRepresentativesContent(members: members)
            }
            .billboardBackground()
            .navigationTitle(MemberContactCopy.representativesTitle)
            .navigationBarTitleDisplayMode(.inline)
            .glassNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier(MemberContactCopy.sheetDoneIdentifier)
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Paper under the sheet's glass bar (spec 4.7).
        .presentationBackground(BillboardColors.background)
    }
}

/// The sheet's words and offices, without its bar and scroll view so they can be drawn in tests.
struct ContactRepresentativesContent: View {
    let members: [CongressMemberManifestItem]

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
            Text(MemberContactCopy.representativesNote)
                .textRole(.body)
                .foregroundStyle(BillboardColors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(members) { member in
                HairlineRule()
                office(of: member)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BillboardStyle.Space.xl)
    }

    private func office(of member: CongressMemberManifestItem) -> some View {
        let party = CongressMemberLabel.party(of: member)
        let chamber = CongressMemberLabel.chamber(of: member)
        return VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
            VStack(alignment: .leading, spacing: 2) {
                Text(CongressMemberLabel.titledName(member.name, chamber: chamber))
                    .textRole(.name)
                    .foregroundStyle(BillboardColors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let affiliation = CongressMemberLabel.affiliation(party: party, state: member.state, district: member.district, chamber: chamber) {
                    Text(CongressMemberLabel.docketText(affiliation))
                        .textRole(.docket)
                        .foregroundStyle(BillboardColors.dimText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CongressMemberLabel.spokenDescription(
                name: member.name,
                party: party,
                state: member.state,
                district: member.district,
                chamber: chamber
            ))
            .accessibilityAddTraits(.isHeader)

            MemberContactLinks(contact: member.contact, name: member.name, chamber: chamber)
        }
    }
}
