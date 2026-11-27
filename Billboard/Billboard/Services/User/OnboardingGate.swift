import Foundation

/// Whether a profile needs "Where do you vote?" (spec D 2.5.3). Pure, for `OnboardingGateTests`.
enum OnboardingGate {
    /// True when the profile has no state or no district. Topics, life areas and followed members do
    /// not count: topics are asked after the first vote, and a profile without them gets the starter
    /// feed.
    static func needsLocationSetup(_ profile: UserProfile) -> Bool {
        let stateOk = profile.state.trimmedNonEmpty != nil
        let districtOk = profile.district.trimmedNonEmpty != nil
        return !(stateOk && districtOk)
    }
}
