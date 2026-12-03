import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// UX-39j (approved 2026-11-23): Choose your district offers "Not sure of your district? Find it on house.gov", a
/// text link under the District menu to house.gov's Find Your Representative, which opens in Safari. Only in
/// Choose your district; at least 44 pt tall; its `arrow.up.right` is hidden from VoiceOver, which hears the hint
/// "Opens house.gov in Safari."; the sentence wraps at AX5. The form is as it was when the person comes back.
@MainActor
final class FindDistrictLinkTests: XCTestCase {
    private static let linkID = "location.findDistrictLink"
    private static let title = "Not sure of your district? Find it on house.gov"

    /// The address, checked with a read-only request on 2026-12-03: it answered 200 with no redirect.
    func testTheLinkOpensHouseGovsFindYourRepresentative() {
        XCTAssertEqual(LocationEditorView.findDistrictURL.absoluteString, "https://www.house.gov/representatives/find-your-representative")
        XCTAssertEqual(LocationEditorView.findDistrictURL.scheme, "https")
        XCTAssertEqual(LocationEditorView.findDistrictURL.host, "www.house.gov")
        XCTAssertEqual(LocationEditorView.findDistrictLinkTitle, Self.title)
        XCTAssertEqual(LocationEditorView.findDistrictLinkHint, "Opens house.gov in Safari.")
        XCTAssertNotNil(UIImage(systemName: "arrow.up.right"))
    }

    /// The link is in Choose your district only, under the District menu and above the not-verified note: not on the
    /// address form, and gone again after "Use my address instead". VoiceOver reads the sentence, never the glyph, as a
    /// link with its hint; its target is at least 44 pt tall.
    func testTheLinkShowsOnlyInChooseYourDistrict() throws {
        for context in [LocationEditorView.Context.setup, .profile] {
            let host = Self.host(context: context)
            defer { host.close() }
            XCTAssertNil(host.label(ofIdentifier: Self.linkID), "\(context): not on the address form")
            XCTAssertFalse(host.text().contains(Self.title), "\(context): \(host.text())")

            try Self.openChooseYourDistrict(host)
            XCTAssertEqual(host.label(ofIdentifier: Self.linkID), Self.title, "\(context): the sentence alone, not the glyph")
            XCTAssertEqual(host.hint(of: Self.title), "Opens house.gov in Safari.", "\(context)")
            XCTAssertEqual(host.traits(of: Self.title)?.contains(.link), true, "\(context): a link")
            let strings = host.strings()
            XCTAssertFalse(strings.contains { $0.localizedCaseInsensitiveContains("arrow") }, "\(context): the glyph is hidden: \(strings)")

            let link = try XCTUnwrap(host.frame(ofIdentifier: Self.linkID), "\(context)")
            XCTAssertGreaterThanOrEqual(link.height, 44 - 0.5, "\(context): a 44 pt target")
            let district = try XCTUnwrap(host.frame(ofIdentifier: "location.district"), "\(context)")
            let note = try XCTUnwrap(host.frame(of: LocationEditorView.chosenDistrictNote), "\(context)")
            XCTAssertLessThanOrEqual(district.maxY, link.minY + 0.5, "\(context): under the District menu")
            XCTAssertLessThanOrEqual(link.maxY, note.minY + 0.5, "\(context): above the note")

            XCTAssertTrue(host.activate(identifier: "location.useAddress"), host.text())
            XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "location.find") != nil }), host.text())
            XCTAssertNil(host.label(ofIdentifier: Self.linkID), "\(context): gone with Use my address instead")
        }
    }

    /// At AX5 the sentence wraps inside the 20 pt gutters instead of running off the screen or being cut short. At
    /// this width the default-size link is already two lines; at AX5 it is more than twice as tall.
    func testTheLinkWrapsAtAX5() throws {
        let width: CGFloat = 375
        let defaultHost = Self.host(context: .setup, width: width)
        try Self.openChooseYourDistrict(defaultHost)
        let defaultSize = try XCTUnwrap(defaultHost.frame(ofIdentifier: Self.linkID))
        defaultHost.close()

        let host = Self.host(context: .setup, width: width, size: .accessibility5)
        defer { host.close() }
        try Self.openChooseYourDistrict(host)
        let link = try XCTUnwrap(host.frame(ofIdentifier: Self.linkID), host.text())
        XCTAssertEqual(host.label(ofIdentifier: Self.linkID), Self.title, "the whole sentence")
        XCTAssertGreaterThanOrEqual(link.minX, BillboardStyle.Space.xl - 0.5, "inside the leading gutter")
        XCTAssertLessThanOrEqual(link.maxX, width - BillboardStyle.Space.xl + 0.5, "inside the trailing gutter")
        XCTAssertGreaterThan(link.height, 2 * defaultSize.height, "more than twice the default-size link's height: \(link) against \(defaultSize)")
    }

    /// The link opens house.gov through `openURL`, as About's links do, which hands it to Safari. The form is the
    /// editor's own state: a scene-phase change (inactive, background and active again, as on a trip to Safari)
    /// finds it as it was, still Choose your district, with the same state and district. This guards only against
    /// the editor resetting itself on a scene-phase change; it is not a real round trip to Safari, in which a parent
    /// (setup's screen gate or Profile's sheet) could replace the editor. The device pass checks that.
    func testTheLinkOpensSafariAndTheFormIsKeptOnReturn() throws {
        for context in [LocationEditorView.Context.setup, .profile] {
            let opened = OpenedURLs()
            let phase = ScenePhaseBox()
            let host = Self.host(context: context, opened: opened, phase: phase)
            defer { host.close() }
            try Self.openChooseYourDistrict(host)
            let state = host.value(ofIdentifier: "location.state")
            let district = host.value(ofIdentifier: "location.district")
            XCTAssertNotNil(state, "\(context): \(host.text())")
            XCTAssertNotNil(district, "\(context): \(host.text())")

            XCTAssertTrue(host.activate(identifier: Self.linkID), "\(context): \(host.text())")
            XCTAssertEqual(opened.urls, [LocationEditorView.findDistrictURL], "\(context)")

            for next in [ScenePhase.inactive, .background, .inactive, .active] {
                phase.value = next
                host.run(0.2)
            }
            XCTAssertEqual(host.label(ofIdentifier: Self.linkID), Self.title, "\(context): still Choose your district")
            XCTAssertNotNil(host.label(ofIdentifier: "location.chooseDistrict.continue"), "\(context)")
            XCTAssertEqual(host.value(ofIdentifier: "location.state"), state, "\(context): the same state")
            XCTAssertEqual(host.value(ofIdentifier: "location.district"), district, "\(context): the same district")
            XCTAssertEqual(opened.urls.count, 1, "\(context): opened once")
        }
    }

    // MARK: - Helpers

    @MainActor
    private final class OpenedURLs {
        var urls: [URL] = []
    }

    @MainActor
    private final class ScenePhaseBox: ObservableObject {
        @Published var value: ScenePhase = .active
    }

    /// Hands `content` the scene phase in `box`, as the app's scene does.
    private struct ScenePhaseHost<Content: View>: View {
        @ObservedObject var box: ScenePhaseBox
        let content: Content

        var body: some View {
            content.environment(\.scenePhase, box.value)
        }
    }

    /// Where do you vote? for Virginia's 11th district, its links caught in `opened`, its scene phase from `phase`.
    private static func host(
        context: LocationEditorView.Context,
        width: CGFloat = 390,
        size: DynamicTypeSize = .large,
        opened: OpenedURLs? = nil,
        phase: ScenePhaseBox? = nil
    ) -> AccessibilityTreeText.Host {
        let opened = opened ?? OpenedURLs()
        let phase = phase ?? ScenePhaseBox()
        var form = LocationForm()
        form.state = "VA"
        form.district = "11"
        let userStore = UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())
        let editor = NavigationStack {
            LocationEditorView(
                context: context,
                congressService: FakeCongressService(),
                onSignOut: context == .setup ? {} : nil,
                form: form,
                saveChosenLocation: { _, _ in }
            ) { _ in }
        }
        .environmentObject(userStore)
        .environment(\.dynamicTypeSize, size)
        .environment(\.openURL, OpenURLAction { url in
            opened.urls.append(url)
            return .handled
        })
        return AccessibilityTreeText.Host(ScenePhaseHost(box: phase, content: editor), size: CGSize(width: width, height: 2400), settle: 0.3)
    }

    /// "Don't want to share your address? Choose your district", then waits for Continue.
    private static func openChooseYourDistrict(_ host: AccessibilityTreeText.Host) throws {
        XCTAssertTrue(host.activate(identifier: "location.chooseDistrict"), host.text())
        XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "location.chooseDistrict.continue") != nil }), host.text())
    }
}
