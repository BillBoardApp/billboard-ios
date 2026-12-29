import Foundation

/// Whether the app was on this phone before this launch, so that a new install is never told what changed. The age check
/// uses it at a new install's first launch, and remembers it (`PhoneAgeMarkStore.settle(change:now:)`).
enum EarlierVersion {
    /// Amplify leaves this setting the first time it is configured in an install, and the app configures it at every launch.
    /// So it is there for someone who never signed in too, whom the app's own settings would miss. iOS removes it with the
    /// app.
    static let amplifySetting = "amplify_secure_storage_scopes.awsCognitoAuthPlugin.isKeychainConfigured"

    /// Read before this launch configures Amplify (`BillBoardApp`).
    static func wasHere(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: amplifySetting) != nil
    }
}
