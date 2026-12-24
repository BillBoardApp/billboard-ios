import Foundation

/// How the app asks an account where it votes, and the words each place asks with. An account for ages 13 to 17 is never
/// asked for a home address (project decision, 2026-12-23): it chooses its state and district, so every "Add your
/// address" is that choice there, and opens the same list (`LocationEditorView`). The words are approved word for word.
enum LocationAsk: Equatable {
    case address
    case stateAndDistrict

    init(isAges13To17: Bool) {
        self = isAges13To17 ? .stateAndDistrict : .address
    }

    // MARK: Results, the map and What happens next

    var toSeeYourState: String {
        self == .address ? VoteResultsFormatting.addressForStateText : "Choose your state and district in Profile to see your state"
    }

    var toSeeYourDistrict: String {
        self == .address ? VoteResultsFormatting.addressForDistrictText : "Choose your state and district in Profile to see your district"
    }

    /// Results' button.
    var resultsButtonTitle: String {
        self == .address ? VoteResultsFormatting.addAddressTitle : "Choose your state and district"
    }

    var toSeeHowRepresentativesVoted: String {
        self == .address ? AfterVoteCopy.addAddress : "Choose your state and district in Profile to see how your representatives voted."
    }

    // MARK: Profile

    var toSeeYourRepresentatives: String {
        self == .address ? WhereYouVoteSummary.missingLocationText : "Choose your state and district to see your representatives."
    }

    // MARK: Congress

    var toSeeWhoRepresentsYou: String {
        self == .address ? YourRepresentativesContent.needsLocationText : "Choose your state and district to see who represents you."
    }

    var toSeeMembersFromYourState: String {
        self == .address ? "Add your address to see the members from your state." : "Choose your state and district to see the members from your state."
    }

    /// The button of a notice on Congress.
    var congressButtonTitle: String {
        self == .address ? "Add address" : "Choose district"
    }

    /// `region` is "VA-11", or as VoiceOver says it.
    func membersNotFound(for region: String) -> String {
        "We couldn't find the members for \(region). Check your \(checkedThing)."
    }

    var checkButtonTitle: String { "Check \(checkedThing)" }

    /// In the full list of members.
    var representativesNotFound: String {
        "We couldn't find your representatives. Check your \(checkedThing) in Profile."
    }

    private var checkedThing: String {
        self == .address ? "address" : "district"
    }
}

extension UserStore {
    /// An account whose age answer could not be read (`isAgeNotRead`) may be one for ages 13 to 17, so it isn't asked for an
    /// address either. A state and district can be asked of anyone.
    var locationAsk: LocationAsk { LocationAsk(isAges13To17: isAges13To17 || isAgeNotRead) }
}
