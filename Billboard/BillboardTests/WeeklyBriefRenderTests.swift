import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// Renders "Your bills this week" (UX-41 concept 4), the brief's end line and the front page's bill titles (UX-28 C)
/// with fixture data, in light and dark at the default size and at AX5 on a 375 pt phone, and attaches each image for
/// review. Checked: the section comes first in the page and in the contents, its title is a header a contents row
/// moves to, its reason lines say the reader's vote, the end line wraps in full; the front page names up to three
/// bills (Your bills first, a pair once, member items skipped), two lines each at the default sizes and in full at
/// accessibility sizes, read in one "Includes …" sentence, with no titles line for a brief without a bill; the
/// published line on both is in `caption` as written (UX-39h). No network, no credentials, no baselines.
@MainActor
final class WeeklyBriefRenderTests: XCTestCase {
    private struct Variant {
        let scheme: ColorScheme
        let size: DynamicTypeSize
        let width: CGFloat

        var name: String {
            "\(scheme == .dark ? "dark" : "light")-\(size == .accessibility5 ? "AX5" : "default")"
        }
    }

    private static let variants = [
        Variant(scheme: .light, size: .large, width: 390),
        Variant(scheme: .dark, size: .large, width: 390),
        Variant(scheme: .light, size: .accessibility5, width: 375)
    ]

    // MARK: - Fixtures

    private func eastern(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        WeeklyDigestSchedule.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// H.R. 900 and S. 456, one identical pair.
    private let companions = CompanionGroupIndex(groups: [
        BillCompanionGroup(primaryGuid: "BILLS-119hr900", memberGuids: ["BILLS-119hr900", "BILLS-119s456"], relationship: "identical")
    ])

    /// The reader voted Yea on the pair (the vote is held on H.R. 900; the brief names S. 456).
    private func heldVote(_ guid: String) -> VoteType? {
        CompanionGroupIndex.plainGuid(guid) == "BILLS-119s456" || CompanionGroupIndex.plainGuid(guid) == "BILLS-119hr900" ? .yea : nil
    }

    private var longTitle: String {
        "Medicare Prescription Drug Price Negotiation Improvement and Transparency Act, with the Rural Pharmacy Access and Community Health Center Modernization Amendments of 2026"
    }

    private func bill(_ guid: String, _ title: String, reason: String? = "You voted on this", eyebrow: String = "Updated Nov 19") -> WeeklyDigestItem {
        WeeklyDigestItem(
            id: "bill|\(guid)",
            kind: .bill,
            title: title,
            eyebrow: eyebrow,
            summary: "Nov 19: Reported by the Committee on Energy and Commerce.",
            detail: nil,
            reason: reason,
            accent: .movement,
            billState: .updated,
            billGuid: guid,
            primaryMemberBioguideID: nil
        )
    }

    private var member: WeeklyDigestItem {
        WeeklyDigestItem(
            id: "member|K000384",
            kind: .member,
            title: "Tim Kaine",
            eyebrow: "1 bill this week",
            summary: "Sponsored S. 456, which moved this week.",
            detail: nil,
            reason: "Member you follow",
            accent: .representative,
            billState: nil,
            billGuid: "BILLS-119s456is",
            primaryMemberBioguideID: "K000384"
        )
    }

    private func brief(
        sections: [WeeklyDigestSection],
        yourBills: [WeeklyDigestItem]?,
        summary: String = "Two bills need your attention, and one member you follow took action."
    ) -> WeeklyDigest {
        WeeklyDigest(
            id: "2026-11-22T15:00:00.000Z",
            title: "Your Week in Congress | Nov 15-21, 2026",
            summary: summary,
            weekStart: eastern(2026, 11, 15),
            weekEnd: eastern(2026, 11, 21),
            publishedAt: eastern(2026, 11, 22, hour: 10),
            source: .remote,
            isRead: false,
            stats: [WeeklyDigestStat(id: "attention", label: "Need attention", value: "2", accent: .attention)],
            sections: sections,
            yourBills: yourBills
        )
    }

    /// Your bills (the pair, named by S. 456, and a single bill), then Needs attention (the pair again, by H.R. 900,
    /// and another bill), Members you follow and Worth a quick look.
    private var digest: WeeklyDigest {
        brief(
            sections: [
                WeeklyDigestSection(kind: .needsAttention, title: "Needs Your Attention", subtitle: nil, items: [
                    bill("BILLS-119hr900ih", "Wildfire Resilience Act", reason: "You voted on this before"),
                    bill("BILLS-119hr77ih", "Rural Broadband Access Act of 2026", reason: "You're watching this")
                ]),
                WeeklyDigestSection(kind: .representatives, title: "Members You Follow", subtitle: nil, items: [member]),
                WeeklyDigestSection(kind: .worthQuickLook, title: "Worth A Quick Look", subtitle: nil, items: [
                    bill("BILLS-119s88is", "Emergency Communications Modernization Act", reason: "Matches your topic: Emergency Response")
                ])
            ],
            yourBills: [
                bill("BILLS-119s456is", "Wildfire Resilience Act"),
                bill("BILLS-119hr204ih", longTitle)
            ]
        )
    }

    private var userStore: UserStore {
        UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService())
    }

    private func document(_ digest: WeeklyDigest, scrollToSection: @escaping (WeeklyBriefPage.SectionID) -> Void = { _ in }) -> WeeklyBriefDocument {
        WeeklyBriefDocument(digest: digest, companions: companions, heldVote: heldVote, scrollToSection: scrollToSection)
    }

    // MARK: - The document

    /// The page with Your bills and the end line in light, dark and AX5 on a 375 pt phone, on the document ground.
    func testTheYourBillsSectionAndTheEndLineRender() throws {
        for variant in Self.variants {
            let view = document(digest)
                .environmentObject(userStore)
                .background(BillboardColors.document)
            let image = try render(view, variant: variant)
            attach(image, name: "weekly-brief-your-bills-\(variant.name)")
            XCTAssertGreaterThan(image.height, variant.size.isAccessibilitySize ? 2500 : 900, variant.name)
        }
    }

    /// Your bills comes first, in the contents and on the page; each bill shows once (the pair under Your bills only);
    /// the section's title is a header; its items read the reader's vote ("You voted Yea") or the server's line; and
    /// the end line closes the page.
    func testYourBillsReadsFirstWithItsHeaderAndReasons() throws {
        let host = AccessibilityTreeText.Host(NavigationStack { document(digest).environmentObject(userStore) }, size: CGSize(width: 390, height: 4000))
        defer { host.close() }
        let strings = host.strings()
        let text = strings.joined(separator: " | ")

        let contents = ["Your bills this week, 2 items", "Needs attention, 1 item", "Your representatives, 1 item", "Worth a quick look, 1 item"]
        let positions = contents.map { label in strings.firstIndex(of: label) }
        XCTAssertFalse(positions.contains(nil), text)
        XCTAssertEqual(positions.compactMap { $0 }, positions.compactMap { $0 }.sorted(), "the contents in page order")
        XCTAssertEqual(host.hint(of: "Your bills this week, 2 items"), WeeklyBriefContentsRow.accessibilityHint)

        XCTAssertEqual(host.traits(of: "Your bills this week")?.contains(.header), true)
        XCTAssertTrue(text.contains("Wildfire Resilience Act. Senate bill 456. Updated. Last updated November 19. Nov 19: Reported by the Committee on Energy and Commerce. You voted Yea."), text)
        XCTAssertTrue(text.contains("\(longTitle). House bill 204. Updated. Last updated November 19. Nov 19: Reported by the Committee on Energy and Commerce. You voted on this."), text)
        XCTAssertFalse(text.contains("House bill 900"), "the pair shows once, under Your bills: \(text)")
        XCTAssertEqual(strings.filter { $0.hasPrefix("Open bill: Wildfire Resilience Act") }.count, 1, text)

        let endLine = "That's this week's Weekly Brief. The next one comes out Sunday, November 29."
        let endIndex = try XCTUnwrap(strings.firstIndex(of: endLine), text)
        let lastItem = try XCTUnwrap(strings.lastIndex { $0.hasPrefix("Open bill: ") || $0.hasPrefix("View member: ") })
        XCTAssertGreaterThan(endIndex, lastItem, "the end line closes the page, after the last item")
        XCTAssertEqual(host.label(ofIdentifier: "weeklyBrief.endLine"), endLine)
    }

    /// A contents row for Your bills goes to its section.
    func testTheYourBillsContentsRowGoesToItsSection() {
        var target: WeeklyBriefPage.SectionID?
        let host = AccessibilityTreeText.Host(NavigationStack {
            document(digest, scrollToSection: { target = $0 }).environmentObject(userStore)
        }, size: CGSize(width: 390, height: 4000))
        defer { host.close() }
        XCTAssertTrue(host.activate("Your bills this week, 2 items"))
        XCTAssertEqual(target, .yourBills)
    }

    /// At AX5 on a 375 pt phone the contents row, the reason line and the end line wrap in full: the end line's frame
    /// is as tall as its words set in full at the page's width, and the contents row stacks its count under its title.
    func testTheEndLineAndTheContentsRowWrapInFullAtAX5() throws {
        let width: CGFloat = 375
        let host = AccessibilityTreeText.Host(
            NavigationStack {
                ScrollView { document(digest).environmentObject(userStore) }
            }
            .environment(\.dynamicTypeSize, .accessibility5),
            size: CGSize(width: width, height: 12000)
        )
        defer { host.close() }
        let endLine = WeeklyDigestDateFormatter.endLine(weekEnd: digest.weekEnd)
        let frame = try XCTUnwrap(host.frame(ofIdentifier: "weeklyBrief.endLine"))
        let full = try height(of: Text(endLine).textRole(.caption), width: width - 2 * BillboardStyle.Space.xl, size: .accessibility5)
        XCTAssertGreaterThanOrEqual(frame.height + 1, full, "the end line wraps in full")
        XCTAssertGreaterThan(full, 100, "at AX5 the end line takes several lines")

        let row = try XCTUnwrap(host.frame(of: "Your bills this week, 2 items"))
        let title = try height(of: Text(WeeklyBriefPage.yourBillsTitle).textRole(.body), width: width - 2 * BillboardStyle.Space.xl, size: .accessibility5)
        XCTAssertGreaterThan(row.height, title, "the count goes under the title")

        let image = try render(document(digest).environmentObject(userStore).background(BillboardColors.document), variant: Self.variants[2])
        attach(image, name: "weekly-brief-your-bills-AX5-375")
    }

    /// A brief with `sections: []` and only Your bills renders whole: its front page, its contents and its section.
    func testABriefWithOnlyYourBillsRendersEverywhere() throws {
        let only = brief(sections: [], yourBills: [bill("BILLS-119hr77ih", "Rural Broadband Access Act of 2026")], summary: "Here is your week in Congress.")
        for variant in Self.variants {
            let page = VStack(alignment: .leading, spacing: 16) {
                WeeklyDigestPreviewCard(digest: only)
                document(only)
            }
            .padding(.vertical, 16)
            .environmentObject(userStore)
            .background(BillboardColors.document)
            attach(try render(page, variant: variant), name: "weekly-brief-your-bills-only-\(variant.name)")
        }
        let text = AccessibilityTreeText.text(of: NavigationStack { document(only).environmentObject(userStore) }, size: CGSize(width: 390, height: 3000))
        XCTAssertTrue(text.contains("Here is your week in Congress."), text)
        XCTAssertTrue(text.localizedCaseInsensitiveContains("In this brief | Your bills this week, 1 item | Goes to the section | Published"), "one contents row: \(text)")
        XCTAssertTrue(text.contains("You voted on this."), text)
        XCTAssertTrue(text.contains("That's this week's Weekly Brief."), text)
        XCTAssertEqual(WeeklyBriefFrontPage(digest: only).titles, ["Rural Broadband Access Act of 2026"])
    }

    // MARK: - The front page (UX-28 C)

    /// The front page with no title (a brief of member items only), one, and three, and Your bills alone, in light,
    /// dark and AX5: each title takes a line of its own, and a brief without a bill has no titles line.
    func testTheFrontPageRendersWithNoneOneAndThreeTitles() throws {
        let memberOnly = brief(
            sections: [WeeklyDigestSection(kind: .representatives, title: "Members You Follow", subtitle: nil, items: [member])],
            yourBills: nil
        )
        let one = brief(sections: [WeeklyDigestSection(kind: .needsAttention, title: "Needs Your Attention", subtitle: nil, items: [
            bill("BILLS-119hr77ih", "Rural Broadband Access Act of 2026")
        ])], yourBills: nil)
        let yourBillsOnly = brief(sections: [], yourBills: [bill("BILLS-119s456is", "Wildfire Resilience Act")], summary: "Here is your week in Congress.")
        let cases: [(name: String, digest: WeeklyDigest, titles: Int)] = [
            ("member-only", memberOnly, 0), ("one", one, 1), ("three", digest, 3), ("your-bills-only", yourBillsOnly, 1)
        ]
        for variant in Self.variants {
            var heights: [String: Int] = [:]
            for (name, digest, count) in cases {
                let frontPage = WeeklyBriefFrontPage(digest: digest, companions: companions)
                XCTAssertEqual(frontPage.titles.count, count, name)
                let image = try render(frontPage.padding(16).background(BillboardColors.background), variant: variant)
                attach(image, name: "weekly-brief-front-page-\(name)-\(variant.name)")
                heights[name] = image.height
            }
            XCTAssertGreaterThan(heights["one", default: 0], heights["member-only", default: 0], "\(variant.name): a titles line")
            XCTAssertGreaterThan(heights["three", default: 0], heights["one", default: 0], "\(variant.name): three titles")
        }
        XCTAssertNil(WeeklyBriefPage.spokenTitles(WeeklyBriefFrontPage(digest: memberOnly).titles))
        XCTAssertFalse(WeeklyBriefFrontPage(digest: memberOnly).accessibilityText.contains("Includes"))
    }

    /// Each title takes at most 2 lines at the default sizes (a longer title does not make the page taller) and is set
    /// in full at accessibility sizes (it does).
    func testTitlesTakeTwoLinesAtDefaultSizesAndAllTheirLinesAtAccessibilitySizes() throws {
        func page(_ title: String) -> some View {
            WeeklyBriefFrontPage(digest: brief(sections: [], yourBills: [bill("BILLS-119hr204ih", title)]))
                .padding(16)
                .background(BillboardColors.background)
        }
        let longer = longTitle + ", and the Community Pharmacy Fairness, Transparency and Rural Access Improvement Amendments of 2026"
        let width: CGFloat = 375
        let shortHeight = try height(of: page("Clean Water Act"), width: width, size: .large)
        let longHeight = try height(of: page(longTitle), width: width, size: .large)
        let longerHeight = try height(of: page(longer), width: width, size: .large)
        XCTAssertGreaterThan(longHeight, shortHeight, "a long title takes its second line")
        XCTAssertEqual(longerHeight, longHeight, "and no more than two")

        let longAX = try height(of: page(longTitle), width: width, size: .accessibility5)
        let longerAX = try height(of: page(longer), width: width, size: .accessibility5)
        XCTAssertGreaterThan(longerAX, longAX, "at AX5 the title is set in full")
        let fullAX = try height(of: Text(longer).textRole(.body), width: width - 2 * 16 - 2 * BillboardStyle.Space.l, size: .accessibility5)
        XCTAssertGreaterThan(longerAX, fullAX, "every line of the title is on the page")
    }

    /// VoiceOver reads the titles in one sentence: "Includes A.", "Includes A and B.", "Includes A, B, and C."; the
    /// visible titles have no element of their own, and the figures are no longer read.
    func testTheFrontPageReadsItsTitlesInOneSentence() {
        XCTAssertNil(WeeklyBriefPage.spokenTitles([]))
        XCTAssertEqual(WeeklyBriefPage.spokenTitles(["Clean Water Act"]), "Includes Clean Water Act")
        XCTAssertEqual(WeeklyBriefPage.spokenTitles(["Clean Water Act", "Grid Act"]), "Includes Clean Water Act and Grid Act")
        XCTAssertEqual(
            WeeklyBriefPage.spokenTitles(["Clean Water Act", "Grid Act", "Farm Act"]),
            "Includes Clean Water Act, Grid Act, and Farm Act"
        )

        let one = brief(sections: [], yourBills: [bill("BILLS-119hr77ih", "Rural Broadband Access Act of 2026")])
        let two = brief(sections: [], yourBills: [bill("BILLS-119hr77ih", "Rural Broadband Access Act of 2026"), bill("BILLS-119hr204ih", "Clean Water Infrastructure Act")])
        let expected = [
            (one, "Weekly Brief, November 15 to 21. Unread. Two bills need your attention, and one member you follow took action. Includes Rural Broadband Access Act of 2026. Published Sunday, November 22 at 10:00 AM ET."),
            (two, "Weekly Brief, November 15 to 21. Unread. Two bills need your attention, and one member you follow took action. Includes Rural Broadband Access Act of 2026 and Clean Water Infrastructure Act. Published Sunday, November 22 at 10:00 AM ET."),
            (digest, "Weekly Brief, November 15 to 21. Unread. Two bills need your attention, and one member you follow took action. Includes Wildfire Resilience Act, \(longTitle), and Rural Broadband Access Act of 2026. Published Sunday, November 22 at 10:00 AM ET.")
        ]
        for (digest, label) in expected {
            let frontPage = WeeklyBriefFrontPage(digest: digest, companions: companions)
            XCTAssertEqual(frontPage.accessibilityText, label)
            let strings = AccessibilityTreeText.strings(of: frontPage)
            XCTAssertEqual(strings.first, label)
            for title in frontPage.titles {
                XCTAssertFalse(strings.contains(title), "\(title) has no element of its own")
            }
            XCTAssertFalse(strings.joined().localizedCaseInsensitiveContains("need attention,"), "the figures are not read")
        }
    }

    /// The titles come from Your bills first, then the sections' bills in page order; a pair in both lists is named
    /// once, member items are skipped, and no more than three are named.
    func testTitlesComeFromYourBillsFirstAndNameAPairOnce() {
        let frontPage = WeeklyBriefFrontPage(digest: digest, companions: companions)
        XCTAssertEqual(frontPage.titles, ["Wildfire Resilience Act", longTitle, "Rural Broadband Access Act of 2026"])

        // Without the groups the House bill would be a second "Wildfire Resilience Act".
        XCTAssertEqual(WeeklyBriefFrontPage(digest: digest).titles, ["Wildfire Resilience Act", longTitle, "Wildfire Resilience Act"])

        let members = brief(sections: [
            WeeklyDigestSection(kind: .representatives, title: "Members You Follow", subtitle: nil, items: [member]),
            WeeklyDigestSection(kind: .worthQuickLook, title: "Worth A Quick Look", subtitle: nil, items: [
                bill("BILLS-119s88is", "Emergency Communications Modernization Act")
            ])
        ], yourBills: nil)
        XCTAssertEqual(WeeklyBriefFrontPage(digest: members).titles, ["Emergency Communications Modernization Act"], "the member item is skipped")
    }

    // MARK: - The published line (UX-39h)

    /// "Published Sunday, November 22 at 10:00 AM ET" is a sentence, so the front page and the Brief page set it in
    /// `caption` as written, not in the docket's capitals (UX-39h, approved 2026-11-23). On the Brief page it is
    /// exactly as wide as its words in `caption`. The front page is one VoiceOver element, so it is measured by its
    /// height: where the line fits in `caption` but its capitals would take two lines, the slip is as tall as where
    /// even the capitals fit on one. Drawn in light and dark at the default size, AX3 and AX5.
    func testThePublishedLineIsSetInCaptionAsWritten() throws {
        let short = brief(sections: [], yourBills: nil, summary: "Here is your week.")
        let label = short.publishedLabel
        XCTAssertEqual(label, "Published Sunday, November 22 at 10:00 AM ET")
        let printed = WeeklyBriefText.unbrokenTime(label)
        let caption = try naturalWidth(of: Text(printed).textRole(.caption))
        let docket = try naturalWidth(of: Text(printed).textRole(.docket))
        XCTAssertGreaterThan(docket, caption + 40, "the docket's capitals are wider")

        let host = AccessibilityTreeText.Host(
            NavigationStack { ScrollView { document(short).environmentObject(userStore) } },
            size: CGSize(width: 700, height: 2000)
        )
        defer { host.close() }
        let frame = try XCTUnwrap(host.frame(of: label), host.text())
        XCTAssertEqual(frame.width, caption, accuracy: 1, "the Brief page sets it in caption")

        let frontPage = WeeklyBriefFrontPage(digest: short, companions: companions)
        let gutters = 2 * BillboardStyle.Space.l
        XCTAssertEqual(
            try height(of: frontPage, width: caption + 10 + gutters, size: .large),
            try height(of: frontPage, width: docket + 10 + gutters, size: .large),
            "the front page sets it on one line, in caption"
        )

        for scheme in [ColorScheme.light, .dark] {
            for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
                let variant = Variant(scheme: scheme, size: size, width: size == .accessibility5 ? 375 : 390)
                let look = "\(scheme == .dark ? "dark" : "light")-\(size == .large ? "default" : size == .accessibility3 ? "AX3" : "AX5")"
                let card = frontPage.padding(16).background(BillboardColors.background)
                attach(try render(card, variant: variant), name: "weekly-brief-published-front-page-\(look)")
                let page = document(short).environmentObject(userStore).background(BillboardColors.document)
                attach(try render(page, variant: variant), name: "weekly-brief-published-page-\(look)")
            }
        }
    }

    // MARK: - Helpers

    /// The width a view takes on one line at the default text size, in points.
    private func naturalWidth<Content: View>(of view: Content) throws -> CGFloat {
        let renderer = ImageRenderer(content: view.fixedSize().environment(\.dynamicTypeSize, .large))
        renderer.scale = 1
        return CGFloat(try XCTUnwrap(renderer.cgImage, "render failed").width)
    }

    private func render<Content: View>(_ view: Content, variant: Variant) throws -> CGImage {
        let renderer = ImageRenderer(
            content: view
                .frame(width: variant.width)
                .environment(\.colorScheme, variant.scheme)
                .environment(\.dynamicTypeSize, variant.size)
        )
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: variant.width, height: nil)
        return try XCTUnwrap(renderer.cgImage, "render failed for \(variant.name)")
    }

    /// The height a view takes at `width` and a Dynamic Type size, in points.
    private func height<Content: View>(of view: Content, width: CGFloat, size: DynamicTypeSize) throws -> CGFloat {
        let renderer = ImageRenderer(
            content: view
                .frame(width: width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .environmentObject(userStore)
                .environment(\.dynamicTypeSize, size)
        )
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        let image = try XCTUnwrap(renderer.cgImage, "render failed")
        return CGFloat(image.height)
    }

    private func attach(_ image: CGImage, name: String) {
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
