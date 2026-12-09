import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// The test reader itself: it reads what VoiceOver reads in the hosted view and nothing from other windows,
/// and a closed host leaves the test host's screen. A loading spinner is drawn by a UIKit view under SwiftUI's
/// tree; that view reports UIKit's own words ("In progress", and "1" while it spins) even where the view hides
/// the spinner from VoiceOver, and twice in gate runs (2026-12-03 and 2026-12-04) text drawn in other windows
/// came in straight after it. A test that checked a loading screen had no "0" or no Try again then failed on
/// words that were not on that screen.
@MainActor
final class AccessibilityTreeTextTests: XCTestCase {
    /// A loading line whose spinner VoiceOver skips reads as its words alone.
    func testASpinnerAddsNothingToWhatIsRead() {
        let strings = AccessibilityTreeText.strings(
            of: CongressLoadingLine(text: "Loading the record…").padding(16),
            size: CGSize(width: 390, height: 200)
        )
        XCTAssertEqual(strings, ["Loading the record…"])
    }

    /// A host on the test host's screen leaves it when closed, rather than when the test lets go of it.
    func testCloseTakesTheWindowOffTheScene() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let host = AccessibilityTreeText.Host(Text("Probe"), size: CGSize(width: 390, height: 200), scene: scene)
        XCTAssertTrue(scene.windows.contains(host.window))
        host.close()
        XCTAssertFalse(scene.windows.contains(host.window))
        XCTAssertNil(host.window.windowScene)
        XCTAssertTrue(host.window.isHidden)
    }

    /// A drawn image leaves no window behind on the test host's screen.
    func testHostedRenderLeavesNoWindowOnTheScene() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let before = scene.windows.count
        _ = try HostedRender.image(Text("Probe"), width: 390, height: 200, style: .light)
        XCTAssertEqual(scene.windows.count, before)
    }
}
