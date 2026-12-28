import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// "Where federal money goes" as drawn and as VoiceOver reads it: the first page, Everything else and the areas' pages
/// in light and dark, at the default size and at AX5 on a 375 pt phone; each row one sentence and a button; one bar
/// colour on one scale; and the loading and COULDN'T LOAD states. Made-up amounts, no network, no baselines; each image
/// is attached for review.
@MainActor
final class FederalSpendingRenderTests: XCTestCase {
    private typealias Copy = FederalSpendingCopy

    private struct Variant {
        let scheme: ColorScheme
        let size: DynamicTypeSize

        var width: CGFloat { size == .accessibility5 ? 375 : 390 }
        var name: String { "\(scheme == .dark ? "dark" : "light")-\(size == .accessibility5 ? "AX5" : "default")" }
    }

    private static let variants = [
        Variant(scheme: .light, size: .large),
        Variant(scheme: .dark, size: .large),
        Variant(scheme: .light, size: .accessibility5),
        Variant(scheme: .dark, size: .accessibility5)
    ]

    private var year: FederalSpending.Year { FederalSpendingTests.sampleYear }

    private func area(_ id: String) throws -> FederalSpending.Area {
        try XCTUnwrap(year.areas.first { $0.id == id }, id)
    }

    // MARK: - Drawn

    func testThePagesRenderInEveryVariant() throws {
        let sample = FederalSpendingTests.sample
        let noConnection = UserFacingLoadError.message(for: URLError(.notConnectedToInternet), loading: "spending")
        var pages: [(name: String, title: String, docket: String?, content: AnyView)] = [
            ("first", Copy.title, nil, first(.loaded(sample))),
            ("no-who-decides", Copy.title, nil, first(.loaded(FederalSpending(year: year, whoDecides: nil)))),
            ("no-areas", Copy.title, nil, first(.loaded(FederalSpending(year: nil, whoDecides: sample.whoDecides)))),
            ("loading", Copy.title, nil, first(.loading)),
            ("could-not-load", Copy.title, nil, first(.failed(message: noConnection))),
            ("everything-else", Copy.everythingElse, Copy.fiscalYear(2026), AnyView(FederalSpendingSmallerAreasContent(year: year)))
        ]
        for id in ["nationalDefense", "medicare", "agriculture", "netInterest", "commerceAndHousing", FederalSpending.Area.moneyThatComesBackID] {
            let area = try self.area(id)
            pages.append(("area-\(id)", area.name, Copy.fiscalYear(2026), AnyView(FederalSpendingAreaContent(area: area, year: year))))
        }
        for variant in Self.variants {
            for page in pages {
                let view = VStack(alignment: .leading, spacing: 0) {
                    CongressDocumentFrontMatter(title: page.title, docket: page.docket)
                    page.content
                }
                .background(BillboardColors.document)
                let image = try render(view, variant: variant)
                attach(image, name: "spending-\(page.name)-\(variant.name)")
                XCTAssertGreaterThan(image.height, 100, "\(page.name) \(variant.name)")
            }
            let section = CongressHowItWorksSection(houseCount: 435, senateCount: 100)
                .padding(16)
                .background(BillboardColors.background)
            attach(try render(section, variant: variant), name: "spending-congress-tab-\(variant.name)")
        }
    }

    private func first(_ state: FederalSpendingStore.State) -> AnyView {
        AnyView(FederalSpendingPageContent(state: state) {})
    }

    /// No word is wider than its column on a 375 pt phone at any accessibility size, so names, titles and amounts wrap
    /// between words and never inside one.
    func testNoWordBreaksAtAccessibilitySizes() throws {
        let page = 375 - 2 * BillboardStyle.Space.xl
        let row = page - RollRowInsets.leading - RollRowInsets.trailing + FederalSpendingRow.wordsOverhang
        let names = year.areas.map(\.name) + [Copy.everythingElse]
        let laws = year.areas.flatMap(\.laws)
        let set: [(texts: [String], role: TextRole, width: CGFloat)] = [
            (names + [Copy.title], .title, page),
            ([Copy.lawsTitle, Copy.whoDecidesTitle], .heading, page),
            (names + laws.map(\.title), .name, row),
            (laws.flatMap(\.parts), .caption, row),
            (year.areas.map { SpendingShare.money($0.amountCents) }, .figureLarge, page),
            ([FederalSpending.Area.SetBy.yearlyBills, .lastingLaws, .both].map { Copy.setBy($0) }, .body, page),
            (year.areas.compactMap { Copy.sourceName(of: $0) } + [Copy.sources(FederalSpendingTests.sample)], .caption, page)
        ]
        for size in [DynamicTypeSize.accessibility3, .accessibility4, .accessibility5] {
            for (texts, role, column) in set {
                for word in Set(texts.flatMap { $0.split(separator: " ").map(String.init) }) {
                    let width = try naturalWidth(of: Text(word).textRole(role), size: size)
                    XCTAssertLessThanOrEqual(width, column, "\(word) (\(role), \(width) pt) at \(size)")
                }
            }
        }
    }

    /// The bar starts at the leading edge, is as long as its share of the longest, and is the app's ink: no vote or
    /// party colour. The smallest amounts still show.
    func testABarIsAsLongAsItsShareOfTheLongestInOneColour() throws {
        for scheme in [ColorScheme.light, .dark] {
            let ink = BillboardPalette.controlOn.resolved(dark: scheme == .dark)
            for (fraction, width) in [(1.0, 200), (0.25, 50), (0.001, 2)] {
                let bar = FederalSpendingBar(fraction: fraction)
                    .frame(width: 200)
                    .background(BillboardColors.cardBackground)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: bar)
                renderer.scale = 1
                let image = try XCTUnwrap(renderer.cgImage, "render failed")
                XCTAssertEqual(image.width, 200)
                var inked: [Int] = []
                for x in 0..<image.width {
                    let pixel = try SlipPixels.pixel(of: image, x: x, y: image.height / 2)
                    if abs(pixel.red - ink.red) < 0.03, abs(pixel.green - ink.green) < 0.03, abs(pixel.blue - ink.blue) < 0.03 {
                        inked.append(x)
                    }
                }
                XCTAssertEqual(inked, Array(0..<width), "\(scheme) \(fraction)")
            }
        }
    }

    /// At every size the bars of a page start and end at the same places, so their lengths compare.
    func testEveryRowGivesItsBarTheSameRoom() throws {
        let longest = year.longestBarCents
        for size in [DynamicTypeSize.large, .accessibility5] {
            let widths = try ["Energy", "Law enforcement, courts and prisons"].map { title -> Int in
                let row = FederalSpendingRow(title: title, amountCents: longest, year: year)
                    .background(BillboardColors.cardBackground)
                let image = try render(row, variant: Variant(scheme: .light, size: size))
                let ink = BillboardPalette.controlOn.resolved(dark: false)
                // The bar is the only line of the row that is ink for more than half of its width.
                var longestRun = 0
                for y in 0..<image.height {
                    var run = 0
                    for x in stride(from: Int(RollRowInsets.leading), to: image.width, by: 1) {
                        let pixel = try SlipPixels.pixel(of: image, x: x, y: y)
                        guard abs(pixel.red - ink.red) < 0.03, abs(pixel.blue - ink.blue) < 0.03 else { break }
                        run += 1
                    }
                    longestRun = max(longestRun, run)
                }
                return longestRun
            }
            XCTAssertEqual(widths[0], widths[1], "\(size)")
            XCTAssertGreaterThan(widths[0], 270, "\(size): the longest bar takes the row's room up to the chevron")
        }
    }

    // MARK: - VoiceOver

    private func makeStore(_ service: FakeFederalSpendingService) throws -> FederalSpendingStore {
        let suite = "federal-spending-render-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return FederalSpendingStore(defaults: defaults, service: service)
    }

    private func hostedPage(_ service: FakeFederalSpendingService, scene: UIWindowScene? = nil) throws -> AccessibilityTreeText.Host {
        let store = try makeStore(service)
        return AccessibilityTreeText.Host(
            NavigationStack { FederalSpendingView(store: store) },
            size: scene?.screen.bounds.size ?? CGSize(width: 390, height: 2400),
            settle: 0.3,
            scene: scene
        )
    }

    func testTheFirstPageReadsInOrderEachRowOneSentence() throws {
        let host = try hostedPage(FakeFederalSpendingService(FederalSpendingTests.sample))
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.strings().contains(Copy.whoDecidesTitle) }), host.text())
        let labels = host.elements().map(\.label).filter { !$0.isEmpty }
        let start = try XCTUnwrap(labels.firstIndex(of: Copy.title), "\(labels)")
        XCTAssertEqual(Array(labels[start...]), [
            "Where federal money goes",
            "In fiscal 2026, the federal government spent $7.4 trillion. Here is where each dollar went.",
            "The government's year runs from October 1 to September 30.",
            "Social Security: About 23 cents of every dollar.",
            "Medicare: About 15 cents of every dollar.",
            "Interest on the debt: About 14 cents of every dollar.",
            "Medicaid and other health care: About 14 cents of every dollar.",
            "National defense: About 13 cents of every dollar.",
            "Income support and federal pensions: About 9 cents of every dollar.",
            "Veterans: About 6 cents of every dollar.",
            "Everything else: About 9 cents of every dollar.",
            "Business, mail and housing loans: This area took in more than it spent in fiscal 2026.",
            "Money that comes back: Subtracts about 2 cents from every dollar.",
            Copy.moneyThatComesBack,
            "Who decides",
            "About 27 cents is set in spending bills Congress passes each year.",
            "About 59 cents is set by laws that stay in place until Congress changes them, such as Social Security and Medicare.",
            "About 14 cents is interest on money the government borrowed.",
            "These three shares are for fiscal 2025.",
            "Numbers are rounded, so they may not add up exactly.",
            "Sources: U.S. Treasury, Monthly Treasury Statement, September 2026. Congressional Budget Office, fiscal 2025. Office of Management and Budget, fiscal 2025."
        ])
        for header in [Copy.title, Copy.whoDecidesTitle] {
            XCTAssertTrue(host.traits(of: header)?.contains(.header) ?? false, header)
        }
        let rows = (year.leadingAreas + year.areasBelowZero).map { Copy.areaIdentifier($0.id) } + [Copy.everythingElseIdentifier]
        for identifier in rows {
            XCTAssertTrue(host.traits(ofIdentifier: identifier)?.contains(.button) ?? false, "\(identifier) opens a page")
            XCTAssertGreaterThanOrEqual(host.frame(ofIdentifier: identifier)?.height ?? 0, 44, identifier)
        }
    }

    func testAnAreasPageReadsItsAmountWhoSetsItAndItsLaws() throws {
        let defense = try area("nationalDefense")
        let host = AccessibilityTreeText.Host(NavigationStack { FederalSpendingAreaView(area: defense, year: year) })
        defer { host.close() }
        XCTAssertTrue(host.run(until: { host.strings().contains(Copy.lawsNote) }), host.text())
        let labels = host.elements().map(\.label).filter { !$0.isEmpty }
        let start = try XCTUnwrap(labels.firstIndex(of: "National defense"), "\(labels)")
        XCTAssertEqual(Array(labels[start...]), [
            "National defense",
            "Fiscal 2026",
            "$950 billion. About 13 cents of every dollar.",
            "Treasury calls this area National Defense.",
            "Most of this money is set each year in spending bills.",
            "Based on fiscal 2025.",
            "Yearly spending laws that cover this area",
            "Commerce, Justice, Science; Energy and Water Development; and Interior and Environment Appropriations Act, 2026. Commerce, Justice, Science. Energy and Water Development.",
            "Consolidated Appropriations Act, 2026. Defense.",
            "One spending law can cover many areas. Some money is spent years after a law passes."
        ])
        XCTAssertTrue(host.traits(of: Copy.lawsTitle)?.contains(.header) ?? false)
        for guid in ["BILLS-119hr6938", "BILLS-119hr7148"] {
            let identifier = Copy.lawIdentifier(guid)
            XCTAssertTrue(host.traits(ofIdentifier: identifier)?.contains(.button) ?? false, "\(identifier) opens the bill")
            XCTAssertGreaterThanOrEqual(host.frame(ofIdentifier: identifier)?.height ?? 0, 44, identifier)
        }
    }

    /// Who sets an area's money comes last under its amount, with the year it is for, and only when the server gives both.
    func testAnAreasPageSaysWhoSetsItsMoneyOnlyWhenTheServerDoes() throws {
        func strings(_ id: String, in year: FederalSpending.Year) throws -> [String] {
            let area = try XCTUnwrap(year.areas.first { $0.id == id }, id)
            return AccessibilityTreeText.strings(of: FederalSpendingAreaContent(area: area, year: year))
        }
        for (id, sentence) in [
            ("nationalDefense", "Most of this money is set each year in spending bills."),
            ("medicare", "Most of this money is set by laws that stay in place."),
            ("energy", "Yearly bills and lasting laws both set this money.")
        ] {
            let page = try strings(id, in: year)
            let index = try XCTUnwrap(page.firstIndex(of: sentence), "\(page)")
            XCTAssertEqual(page.dropFirst(index + 1).first, "Based on fiscal 2025.", "\(page)")
            XCTAssertEqual(page.filter { $0.contains("this money") }, [sentence], "one sentence")

            let without = try strings(id, in: year.withoutAreasSetBy)
            XCTAssertFalse(without.contains { $0.contains("this money") || $0.contains("Based on") }, "\(without)")
        }
        for id in ["netInterest", "commerceAndHousing", FederalSpending.Area.moneyThatComesBackID] {
            let page = try strings(id, in: year)
            XCTAssertFalse(page.contains { $0.contains("this money") || $0.contains("Based on") }, "\(page)")
        }
    }

    /// An area that took in more than it spent has no share of the dollar to name; the money that comes back has one,
    /// which is subtracted. An area with no law listed says nothing about laws.
    func testAreasBelowZeroAndAreasWithNoLaw() throws {
        func text(_ id: String) throws -> String {
            let area = try self.area(id)
            return AccessibilityTreeText.text(of: FederalSpendingAreaContent(area: area, year: year))
        }
        let business = try text("commerceAndHousing")
        XCTAssertTrue(business.contains("minus $15 billion"), business)
        XCTAssertTrue(business.contains("This area took in more than it spent in fiscal 2026."), business)
        XCTAssertFalse(business.contains("of every dollar"), business)

        let back = try text(FederalSpending.Area.moneyThatComesBackID)
        XCTAssertTrue(back.contains("minus $150 billion. Subtracts about 2 cents from every dollar."), back)
        XCTAssertTrue(back.contains(Copy.moneyThatComesBack), back)
        XCTAssertTrue(back.contains("Treasury calls this area Undistributed Offsetting Receipts."), back)
        XCTAssertFalse(back.contains(Copy.lawsTitle), back)

        let interest = try text("netInterest")
        XCTAssertFalse(interest.contains("law"), interest)
    }

    // MARK: - Moving around

    /// The rows open their pages: an area, and Everything else with the ten smaller areas on the first page's scale.
    func testTheRowsOpenTheirPages() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (identifier, title, words) in [
            (Copy.areaIdentifier("socialSecurity"), "Social Security", "$1.7 trillion. About 23 cents of every dollar."),
            (Copy.everythingElseIdentifier, "Everything else", "Transportation: About 2 cents of every dollar.")
        ] {
            let service = FakeFederalSpendingService(FederalSpendingTests.sample)
            let host = try hostedPage(service, scene: scene)
            defer { host.close() }
            XCTAssertTrue(host.run(until: { host.identifiers().contains(identifier) }), host.text())
            XCTAssertTrue(host.activate(identifier: identifier), identifier)
            let navigation = try XCTUnwrap(host.navigationController)
            XCTAssertTrue(host.run(untilSettled: { navigation.viewControllers.count == 2 && host.text().contains(words) }), host.text())
            XCTAssertEqual(navigation.topViewController?.navigationItem.title, title)
        }
    }

    /// Each law's row opens the page of its own bill: a bill the Bills tab has not loaded, so the page asks the server
    /// for it by its guid. The server is out of reach here, so the page asks and shows no bill.
    func testEachLawOpensItsOwnBillPage() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let defense = try area("nationalDefense")
        XCTAssertEqual(defense.laws.count, 2)
        for law in defense.laws {
            let scope = "federal-spending-render-tests-\(UUID().uuidString)"
            addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
            let bills = FakeBillsService()
            bills.cachedManifest = []
            bills.processedBillResult = .failure(URLError(.notConnectedToInternet))
            let page = NavigationStack { FederalSpendingAreaView(area: defense, year: year) }
                .environmentObject(BillsStore(bills: [], cacheScope: scope, service: bills, preferencesService: FakePreferencesService()))
                .environmentObject(CongressMembersManifestStore(service: FakeCongressService()))
            let host = AccessibilityTreeText.Host(page, size: scene.screen.bounds.size, settle: 0.3, scene: scene)
            defer { host.close() }
            let identifier = Copy.lawIdentifier(law.billGuid)
            XCTAssertTrue(host.run(until: { host.identifiers().contains(identifier) }), host.text())
            XCTAssertTrue(host.activate(identifier: identifier), identifier)
            let navigation = try XCTUnwrap(host.navigationController)
            XCTAssertTrue(
                host.run(untilSettled: { navigation.viewControllers.count == 2 && !bills.processedBillRequests.isEmpty }),
                "\(identifier): \(host.text())"
            )
            XCTAssertEqual(bills.processedBillRequests.map { $0.guid }, [law.billGuid])
        }
    }

    /// COULDN'T LOAD "Couldn't load spending" with Try again, which reads the server again and shows the page.
    func testTryAgainLoadsThePage() throws {
        let service = FakeFederalSpendingService(FederalSpendingTests.sample)
        service.result = .failure(APIServiceError.invalidPayload("federal-spending"))
        let host = try hostedPage(service)
        defer { host.close() }
        let failed = "Couldn't load. Couldn't load spending. We couldn't load spending right now. Try again in a moment."
        XCTAssertTrue(host.run(until: { host.strings().contains(failed) }), host.text())
        XCTAssertFalse(host.strings().contains(Copy.whoDecidesTitle), host.text())

        service.result = .success(FederalSpendingTests.sample)
        XCTAssertTrue(host.activate(identifier: Copy.retryIdentifier))
        XCTAssertTrue(host.run(until: { host.strings().contains(Copy.whoDecidesTitle) }), host.text())
        XCTAssertFalse(host.strings().contains(failed), host.text())
        XCTAssertEqual(service.fetchCount, 2)
    }

    // MARK: - Drawing

    private func naturalWidth<Content: View>(of view: Content, size: DynamicTypeSize) throws -> CGFloat {
        let renderer = ImageRenderer(content: view.fixedSize().environment(\.dynamicTypeSize, size))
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

    private func attach(_ image: CGImage, name: String) {
        let attachment = XCTAttachment(image: UIImage(cgImage: image))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
