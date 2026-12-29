import Foundation
import UIKit

enum AppLaunchOptions {
    private static let uiTestingFlag = "-bbUITesting"
    private static let resetStateFlag = "-bbResetState"
    private static let disableAnimationsFlag = "-bbDisableAnimations"
    private static let maxHistoryWindowFlag = "-bbUseMaxHistoryWindow"
    private static let ageCheckFlag = "-bbAgeCheck"

    static var isUITesting: Bool {
        ProcessInfo.processInfo.arguments.contains(uiTestingFlag)
    }

    static var shouldStreamlineStartupForUITests: Bool {
        isUITesting
    }

    #if DEBUG
    /// `-bbAgeCheck <answer>`: who answers the age check in place of Apple (`AgeRangeStandIn.init(named:)`), so that its
    /// screens can be seen on a simulator.
    static func ageCheckStandIn(arguments: [String]) -> AgeRangeStandIn? {
        guard let flag = arguments.firstIndex(of: ageCheckFlag), arguments.indices.contains(flag + 1) else { return nil }
        return AgeRangeStandIn(named: arguments[flag + 1])
    }

    /// UI tests, the app that hosts the unit tests, and previews: no age check, so no call to Apple.
    static func leavesOutAgeCheck(arguments: [String], environment: [String: String]) -> Bool {
        arguments.contains(uiTestingFlag)
            || environment["XCTestConfigurationFilePath"] != nil
            || environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }
    #endif

    static func prepareAppForLaunch() {
        guard isUITesting else { return }

        if ProcessInfo.processInfo.arguments.contains(resetStateFlag),
           let bundleIdentifier = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleIdentifier)
            // State that no longer lives in UserDefaults.
            UserStore.clearAllCachedProfiles()
            PushTokenStore.clear()
            WeeklyBriefPushSwitch.forgetAllKeptChoices()
        }

        if ProcessInfo.processInfo.arguments.contains(maxHistoryWindowFlag) {
            UserDefaults.standard.set(
                BillboardHistoryWindow.maxExpanded.rawValue,
                forKey: BillboardDisplayStorage.historyWindowDaysKey
            )
        }

        if ProcessInfo.processInfo.arguments.contains(disableAnimationsFlag) {
            UIView.setAnimationsEnabled(false)
        }
    }
}
