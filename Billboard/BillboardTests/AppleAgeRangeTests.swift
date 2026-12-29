import DeclaredAgeRange
import UIKit
import XCTest
@testable import Billboard

/// Apple's duties in the app's own words, how long the app waits for Apple, and the screen Apple's sheet goes on. Apple
/// itself is not asked: on a simulator it has no answer, and the real one is checked on a phone.
@MainActor
final class AppleAgeRangeTests: XCTestCase {
    // MARK: - Apple's words

    func testEachOfApplesDutiesIsTheAppsOwn() {
        let duties: [(Set<AgeRangeService.RegulatoryFeature>, AgeDuties)] = [
            ([], []),
            ([.declaredAgeRangeRequired], [.ageRange]),
            ([.significantAppChangeRequiresAdultNotification], [.changeNotice]),
            ([.significantAppChangeRequiresParentalConsent], [.parentConsent]),
            (
                [.declaredAgeRangeRequired, .significantAppChangeRequiresAdultNotification, .significantAppChangeRequiresParentalConsent],
                [.ageRange, .changeNotice, .parentConsent]
            )
        ]
        for (features, expected) in duties {
            XCTAssertEqual(AgeDuties(features), expected, "\(features)")
        }
    }

    // MARK: - How long the app waits

    func testAnAnswerIsUsedAtOnce() async {
        let answer = await AppleAgeRange.answer(within: 5) { AgeRangeAnswer.range(lowest: 18) }
        XCTAssertEqual(answer, .range(lowest: 18))
        let none = await AppleAgeRange.answer(within: 5) { AgeDuties?.none }
        XCTAssertNil(none)
    }

    /// A service that never answers ends as no answer, and what it says after that is dropped.
    func testASilentServiceIsNoAnswer() async throws {
        let never = CancellableGate()
        let answer = await AppleAgeRange.answer(within: 0.2) { () -> AgeRangeAnswer? in
            try? await never.wait()
            return .range(lowest: nil)
        }
        XCTAssertNil(answer)
        never.open()
        try await Task.sleep(for: .milliseconds(100))
    }

    /// The person may take their time over Apple's sheet: only the time without it counts.
    func testReadingApplesSheetIsNotSilence() async {
        let read = CancellableGate()
        var looks = 0
        let answer = await AppleAgeRange.answer(within: 0.2, isSheetUp: {
            looks += 1
            if looks == 8 { read.open() }
            return true
        }) { () -> AgeRangeAnswer? in
            try? await read.wait()
            return .range(lowest: 13)
        }
        XCTAssertEqual(answer, .range(lowest: 13))
        XCTAssertGreaterThanOrEqual(looks, 8, "longer than the limit")
    }

    // MARK: - Where Apple's sheet goes

    func testApplesSheetGoesOnTheAppOnceItIsInFront() async throws {
        let window = try makeWindow()
        defer { close(window) }
        var looks = 0
        let presenter = await AppleAgeRange.presenter(isAwaited: { false }, window: {
            looks += 1
            return looks < 4 ? nil : window
        })
        XCTAssertIdentical(presenter, window.rootViewController)
        XCTAssertEqual(looks, 4, "it waited while the app was behind something else")
    }

    /// In the background it waits for a sheet or an alert of the app's to go, however long that takes.
    func testApplesSheetWaitsForTheAppsOwnToGoAway() async throws {
        for own in [UIViewController(), UIAlertController(title: "A question", message: nil, preferredStyle: .alert)] {
            let window = try makeWindow()
            defer { close(window) }
            let root = try XCTUnwrap(window.rootViewController)
            root.present(own, animated: false)
            XCTAssertNotNil(root.presentedViewController)
            var looks = 0
            let presenter = await AppleAgeRange.presenter(isAwaited: { false }, window: {
                looks += 1
                if looks == 6 { root.dismiss(animated: false) }
                return window
            })
            XCTAssertIdentical(presenter, root)
            XCTAssertNil(root.presentedViewController)
            XCTAssertGreaterThanOrEqual(looks, 6)
        }
    }

    /// The button someone tapped may be on a sheet of the app's: that sheet stays, and Apple's goes on top. A warning is a
    /// question of its own, so Apple's waits for it all the same.
    func testApplesSheetGoesOverTheSheetTheButtonIsOn() async throws {
        let sheet = Presenter(presenting: UIAlertController(title: "A question", message: nil, preferredStyle: .alert))
        let window = try makeWindow(Presenter(presenting: sheet))
        defer { close(window) }
        var looks = 0
        let presenter = await AppleAgeRange.presenter(isAwaited: { true }, window: {
            looks += 1
            if looks == 4 { sheet.presented = nil }
            return window
        })
        XCTAssertIdentical(presenter, sheet)
        XCTAssertGreaterThanOrEqual(looks, 4)
    }

    /// Says that it presents `presented`, without UIKit's own transitions.
    private final class Presenter: UIViewController {
        var presented: UIViewController?

        convenience init(presenting presented: UIViewController) {
            self.init(nibName: nil, bundle: nil)
            self.presented = presented
        }

        override var presentedViewController: UIViewController? { presented }
    }

    private func makeWindow(_ root: UIViewController? = nil) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root ?? UIViewController()
        window.makeKeyAndVisible()
        return window
    }

    private func close(_ window: UIWindow) {
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window.windowScene = nil
    }
}
