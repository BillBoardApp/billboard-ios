import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// Contact your representatives and the photo credit (both project decisions of 2026-12-22): the office's website and phone
/// number are checked again before anything opens them, a missing one has no link, a server that sends neither leaves every
/// page as it was, and the link in What happens next is the same after every vote.
@MainActor
final class MemberContactTests: XCTestCase {
    nonisolated private static let website = "https://hart.senate.gov/"
    nonisolated private static let number = "202-224-0001"

    // MARK: - Fixtures

    private static func member(
        _ id: String,
        _ name: String,
        chamber: String = "Senate",
        state: String = "TX",
        district: String? = nil,
        party: String = "R",
        website: String? = nil,
        phone: String? = nil
    ) throws -> CongressMemberManifestItem {
        var fields = ["bioguideId": id, "name": name, "chamber": chamber, "state": state, "party": party]
        fields["district"] = district
        fields["officialWebsiteUrl"] = website
        fields["officePhoneNumber"] = phone
        return try JSONDecoder().decode(CongressMemberManifestItem.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    /// In roster order: Texas's senators and TX-7's member (the reader's), then an Ohio senator. Riley Hart's office lists
    /// both, Avery Stone's only a phone number and Jordan Ellis's neither.
    private static func roster() throws -> [CongressMemberManifestItem] {
        [
            try member("E000001", "Jordan Ellis", chamber: "House of Representatives", district: "7"),
            try member("T000011", "Riley Hart", website: website, phone: number),
            try member("M000020", "Casey Moore", state: "OH", party: "D", website: "https://moore.senate.gov/", phone: "202-224-0003"),
            try member("T000010", "Avery Stone", party: "D", phone: "202-224-0002")
        ]
    }

    /// The same members from a server that does not send offices yet.
    private static func rosterWithoutOffices() throws -> [CongressMemberManifestItem] {
        try roster().map { try member($0.id, $0.name, chamber: $0.chamber ?? "", state: $0.state ?? "", district: $0.district, party: $0.party ?? "") }
    }

    private static func pageMember(
        contact: MemberContact = MemberContact(website: website, phoneNumber: number),
        imageUrl: URL? = nil,
        photoCredit: String? = nil
    ) -> CongressMember {
        CongressMember(
            id: UUID.deterministic(from: "T000011"), name: "Riley Hart", state: "TX", stateCode: "TX", chamber: "Senate",
            imageUrl: imageUrl, photoCredit: photoCredit, contact: contact,
            sponsoredLegislationCount: 14, cosponsoredLegislationCount: 41, party: .republican, termsServed: 2, serviceStartYear: 2021
        )
    }

    private static func summary(
        vote: VoteChoice = .yea,
        representatives: AfterVoteSummary.Representatives
    ) -> AfterVoteSummary {
        let guid = "BILLS-119hr1234"
        let bill = Bill(
            id: UUID.deterministic(from: guid),
            title: "Clean Energy Reporting Act",
            category: "Energy",
            soWhat: "",
            link: "https://www.govinfo.gov/app/details/\(guid)ih",
            actions: [Bill.BillAction(actionCode: nil, actionDate: "2026-10-09", text: "Introduced in House.", type: "IntroReferral", sourceSystem: nil, committees: nil)],
            billStatus: .new,
            guid: guid,
            userVoted: false,
            isProcessedDetailHydrated: true
        )
        return AfterVoteSummary(
            bill: bill, vote: vote, representatives: representatives, block: nil, isWatching: false, isVoteSaved: true,
            now: Date(timeIntervalSince1970: 1_797_354_000)
        )
    }

    private static func known(_ manifest: [CongressMemberManifestItem], state: String = "TX", district: String = "7") -> AfterVoteSummary.Representatives {
        .known(state: state, district: district, manifest: manifest)
    }

    // MARK: - What may be opened

    func testOnlyAnHttpsAddressOnHouseOrSenateGovIsAWebsite() {
        for address in [
            "https://hart.senate.gov/", "https://www.hart.senate.gov/public/contact?x=1#top", "https://ellis.house.gov/",
            "https://house.gov/members/ellis", "https://a.b.house.gov/"
        ] {
            XCTAssertEqual(MemberContact(website: address).website?.absoluteString, address)
        }
        for address in [
            "", "http://hart.senate.gov/", "hart.senate.gov", "//hart.senate.gov/", "https://example.com/", "https://house.gov.example.com/",
            "https://nothouse.gov/", "https://xsenate.gov/", "https://hart.senate.gov@example.com/", "https://user:pass" + "@hart.senate.gov/",
            "https://hart.senate.gov:8443/", "https://example.com/hart.senate.gov/", "https://example.com#.senate.gov/",
            "https://example.com?.senate.gov/", "https://example.com\\.senate.gov/", "https://example.com%2F.senate.gov/",
            "https://hart.senate.gov./", "https://hart.\u{017F}enate.gov/", "javascript:alert(1)//hart.senate.gov/",
            "tel:202-224-0001"
        ] {
            XCTAssertNil(MemberContact(website: address).website, address)
        }
    }

    func testOnlyAUSPhoneNumberInTheContractsFormIsOne() throws {
        let contact = MemberContact(phoneNumber: Self.number)
        XCTAssertEqual(contact.phoneNumber, Self.number)
        XCTAssertEqual(contact.phoneURL?.absoluteString, "tel:202-224-0001")
        for number in ["", "2022240001", "(202) 224-0001", "202-224-0001,,99", "202-224-0001 x5", "+1-202-224-0001", "202-224-0001\n", "911", "102-224-0001", "٢٠٢-٢٢٤-٠٠٠١"] {
            XCTAssertNil(MemberContact(phoneNumber: number).phoneURL, number)
        }
        XCTAssertTrue(MemberContact().isEmpty)
        XCTAssertFalse(contact.isEmpty)
    }

    // MARK: - From the server to the page

    /// The members list carries both fields, its disk cache keeps them, and a list or cache without them still loads.
    func testTheMembersListAndItsCacheKeepTheOffice() throws {
        let dto = try JSONDecoder().decode(UserAPIContractsV1.CongressMemberManifestItem.self, from: Data(#"""
        {"bioguideId": "T000011", "name": "Riley Hart", "chamber": "Senate", "state": "TX", "party": "R",
         "officialWebsiteUrl": "https://hart.senate.gov/", "officePhoneNumber": "202-224-0001"}
        """#.utf8))
        let item = CongressMemberManifestItem(dto: dto)
        XCTAssertEqual(item.contact, MemberContact(website: Self.website, phoneNumber: Self.number))
        XCTAssertEqual(try JSONDecoder().decode(CongressMemberManifestItem.self, from: JSONEncoder().encode(item)), item)

        XCTAssertTrue(try Self.roster().carriesContacts)
        XCTAssertFalse(try Self.rosterWithoutOffices().carriesContacts)
    }

    /// The member's own record gives the page its office and the photo's credit, by the contract and by the flexible
    /// decoder, and leaves them out when it has none.
    func testTheMembersRecordGivesThePageTheOfficeAndTheCredit() throws {
        let fields = #""officialWebsiteUrl": "https://hart.senate.gov/", "officePhoneNumber": "202-224-0001", "photoAttribution": "Image courtesy of the Member""#
        let manifest = try Self.member("T000011", "Riley Hart")
        // Without a name the contract's shape fails, and the flexible decoder reads it.
        for identity in [#""bioguideId": "T000011", "name": "Riley Hart""#, #""id": "T000011""#] {
            let full = try CongressService.decodeProcessedCongressMember(from: Data("{\(identity), \(fields)}".utf8)).toCongressMember(fallback: manifest)
            XCTAssertEqual(full.contact, MemberContact(website: Self.website, phoneNumber: Self.number), identity)
            XCTAssertEqual(full.photoCredit, "Image courtesy of the Member", identity)
            let bare = try CongressService.decodeProcessedCongressMember(from: Data("{\(identity)}".utf8)).toCongressMember(fallback: manifest)
            XCTAssertTrue(bare.contact.isEmpty, identity)
            XCTAssertNil(bare.photoCredit, identity)
        }
    }

    // MARK: - The member page

    private func page(_ member: CongressMember, listCarriesContacts: Bool = true) -> some View {
        CongressMemberPageContent(member: member, civicProfileMode: .unavailable, listCarriesContacts: listCarriesContacts)
            .background(BillboardColors.document)
            .environmentObject(CivicProfileStore(service: FakeCivicService()))
    }

    /// Contact holds Website and Call. VoiceOver says whose office each opens, and each opens exactly its own address.
    func testThePageOpensTheOfficesWebsiteAndPhoneLine() throws {
        let opened = OpenedURLs()
        let host = AccessibilityTreeText.Host(page(Self.pageMember()).environment(\.openURL, opened.action), size: CGSize(width: 390, height: 2400))
        defer { host.close() }
        let site = "Open Senator Riley Hart's website"
        let call = "Call Senator Riley Hart's office, 202-224-0001"
        let labels = host.elements().map(\.label)
        let start = try XCTUnwrap(labels.firstIndex(of: "Contact"), "\(labels)")
        XCTAssertEqual(Array(labels[start...].prefix(3)), ["Contact", site, call])
        XCTAssertEqual(host.traits(of: "Contact")?.contains(.header), true)
        for (label, word) in [(site, "Website"), (call, "Call")] {
            XCTAssertEqual(host.traits(of: label)?.contains(.link), true, label)
            XCTAssertEqual(host.inputLabels(of: label), [word], label)
            let frame = try XCTUnwrap(host.frame(of: label))
            XCTAssertGreaterThanOrEqual(frame.height, 44, label)
            XCTAssertGreaterThanOrEqual(frame.width, 44, label)
        }
        XCTAssertEqual(opened.urls, [], "nothing opens without a tap")
        XCTAssertTrue(host.activate(site))
        XCTAssertTrue(host.activate(call))
        XCTAssertEqual(opened.urls.map(\.absoluteString), [Self.website, "tel:202-224-0001"])
    }

    /// What is not listed has no link; with neither, one line says so, but only when the members list carries offices at
    /// all: from a server that does not send them the page has no Contact section.
    func testAMissingWebsiteOrNumberHasNoLink() {
        func strings(_ contact: MemberContact, listCarriesContacts: Bool = true) -> [String] {
            AccessibilityTreeText.strings(of: page(Self.pageMember(contact: contact), listCarriesContacts: listCarriesContacts), size: CGSize(width: 390, height: 2400))
        }
        let site = "Open Senator Riley Hart's website"
        let call = "Call Senator Riley Hart's office, 202-224-0001"
        let none = "No phone or website listed yet."

        let siteOnly = strings(MemberContact(website: Self.website))
        XCTAssertTrue(siteOnly.contains(site), "\(siteOnly)")
        XCTAssertFalse(siteOnly.contains { $0.hasPrefix("Call ") || $0 == none }, "\(siteOnly)")

        let phoneOnly = strings(MemberContact(website: "https://example.com/", phoneNumber: Self.number), listCarriesContacts: false)
        XCTAssertTrue(phoneOnly.contains(call), "\(phoneOnly)")
        XCTAssertFalse(phoneOnly.contains { $0.hasPrefix("Open ") || $0 == none }, "\(phoneOnly)")

        let neither = strings(MemberContact())
        XCTAssertTrue(neither.contains("Contact") && neither.contains(none), "\(neither)")
        XCTAssertFalse(neither.contains { $0.hasPrefix("Open ") || $0.hasPrefix("Call ") }, "\(neither)")

        let olderServer = strings(MemberContact(), listCarriesContacts: false)
        XCTAssertFalse(olderServer.contains("Contact") || olderServer.contains(none), "\(olderServer)")
    }

    // MARK: - The photo's credit

    /// A made-up photo in a file: `AsyncImage` reads it as it reads the real address, with no network.
    private static let photo: URL? = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("member-contact-photo.png")
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 150)).pngData { context in
            UIColor(red: 0.62, green: 0.44, blue: 0.30, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 150))
        }
        return (try? photo.write(to: url)).map { url }
    }()

    /// One line, only with both a photo and a credit, read after the page's header.
    func testTheCreditNeedsAPhotoAndACredit() throws {
        let credit = "Photo: Image courtesy of the Member"
        let words = "Image courtesy\n of  the Member "
        XCTAssertEqual(CongressMemberFrontMatter.photoCredit(for: Self.pageMember(imageUrl: Self.photo, photoCredit: words)), credit)
        XCTAssertNil(CongressMemberFrontMatter.photoCredit(for: Self.pageMember(photoCredit: words)), "no photo")
        XCTAssertNil(CongressMemberFrontMatter.photoCredit(for: Self.pageMember(imageUrl: Self.photo)), "no credit")
        XCTAssertNil(CongressMemberFrontMatter.photoCredit(for: Self.pageMember(imageUrl: Self.photo, photoCredit: " \n")), "a blank credit")

        let header = "Senator Riley Hart, Republican, Texas"
        let host = AccessibilityTreeText.Host(CongressMemberFrontMatter(member: Self.pageMember(imageUrl: Self.photo, photoCredit: words)))
        defer { host.close() }
        XCTAssertEqual(host.elements().map(\.label), [header, credit])
        XCTAssertEqual(host.traits(of: header)?.contains(.header), true)
        XCTAssertEqual(host.traits(of: credit)?.contains(.header), false)
        XCTAssertEqual(AccessibilityTreeText.strings(of: CongressMemberFrontMatter(member: Self.pageMember())), [header], "as before")
    }

    /// The longest credit the server sends, one with no space to break at and one with markup in it: shown as text, read
    /// whole, inside the page's gutters at the default size and at AX5, and never tall enough to push the name far down.
    func testALongOrOddCreditStaysOnThePage() throws {
        func creditHost(_ credit: String, _ size: DynamicTypeSize) -> AccessibilityTreeText.Host {
            let front = CongressMemberFrontMatter(member: Self.pageMember(imageUrl: Self.photo, photoCredit: credit))
            return AccessibilityTreeText.Host(front.environment(\.dynamicTypeSize, size), size: CGSize(width: 375, height: 6000))
        }
        let usual = creditHost("Image courtesy of the Member", .accessibility5)
        defer { usual.close() }
        let usualHeight = try XCTUnwrap(usual.frame(ofIdentifier: "member.photoCredit")).height
        let credits = [
            "sentence": String(repeating: "Image courtesy of the Office of the Member ", count: 5).prefix(200).description,
            "one-word": String(repeating: "courtesy", count: 25),
            "markup": "**Image** [courtesy](https://example.com) of <b>the Member</b> \u{202E}rebmeM"
        ]
        for (name, credit) in credits {
            for size in [DynamicTypeSize.large, .accessibility5] {
                let host = creditHost(credit, size)
                defer { host.close() }
                let label = try XCTUnwrap(host.label(ofIdentifier: "member.photoCredit"), name)
                XCTAssertEqual(label, "Photo: \(credit.trimmed)", "\(name) \(size)")
                let frame = try XCTUnwrap(host.frame(ofIdentifier: "member.photoCredit"))
                XCTAssertGreaterThanOrEqual(frame.minX, BillboardStyle.Space.xl - 0.5, "\(name) \(size)")
                XCTAssertLessThanOrEqual(frame.maxX, 375 - BillboardStyle.Space.xl + 0.5, "\(name) \(size)")
                XCTAssertLessThan(frame.height, usualHeight * 1.5, "\(name) \(size): four lines, where the usual credit takes three")
            }
        }
    }

    // MARK: - What happens next

    /// The same members in the same order after Yea, Nay and Abstain: the senators, then the House member. None while the
    /// person's members are not known, and none from a server that sends no offices.
    func testTheLinkIsTheSameAfterEveryVoteAndNeedsTheirMembers() throws {
        let roster = try Self.roster()
        for vote in VoteChoice.allCases {
            XCTAssertEqual(Self.summary(vote: vote, representatives: Self.known(roster)).contacts.map(\.id), ["T000011", "T000010", "E000001"], vote.rawValue)
        }
        XCTAssertEqual(Self.summary(representatives: .noAddress).contacts, [])
        XCTAssertEqual(Self.summary(representatives: .notLoaded).contacts, [])
        XCTAssertEqual(Self.summary(representatives: Self.known(roster, state: "")).contacts, [])
        XCTAssertEqual(Self.summary(representatives: Self.known(roster, state: "ME", district: "1")).contacts, [], "no member found")
        XCTAssertEqual(Self.summary(representatives: Self.known(try Self.rosterWithoutOffices())).contacts, [], "a server that sends no offices")
    }

    /// The link is the block's last element, reads as printed and names no bill. It opens a sheet with the note, then each
    /// member under their own heading with only what their office lists, and Done in its bar.
    func testTheLinkOpensASheetWithTheReadersOwnMembers() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let opened = OpenedURLs()
        let section = BillAfterVoteSection(summary: Self.summary(vote: .nay, representatives: Self.known(try Self.roster())))
            .environment(\.openURL, opened.action)
        let host = AccessibilityTreeText.Host(section, size: CGSize(width: 390, height: 844), settle: 0.3, scene: scene)
        defer { host.close() }
        XCTAssertEqual(host.strings().last, "Contact your representatives", host.text())
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(host.frame(ofIdentifier: BillAfterVoteSection.contactIdentifier)).height, 44)

        XCTAssertTrue(host.activate(identifier: BillAfterVoteSection.contactIdentifier))
        XCTAssertTrue(host.run(until: { host.window.rootViewController?.presentedViewController != nil }), "the sheet opens")
        let sheet = try XCTUnwrap(host.window.rootViewController?.presentedViewController)
        let expected = [
            "Billboard doesn't send anything for you. These open each office's own website or phone line, where you can say what you think in your own words.",
            "Senator Riley Hart, Republican, Texas", "Open Senator Riley Hart's website", "Call Senator Riley Hart's office, 202-224-0001",
            "Senator Avery Stone, Democrat, Texas", "Call Senator Avery Stone's office, 202-224-0002",
            "Representative Jordan Ellis, Republican, Texas's 7th district", "No phone or website listed yet."
        ]
        XCTAssertTrue(host.run(until: { host.strings(under: sheet.view).contains(expected[0]) }), host.strings(under: sheet.view).joined(separator: " | "))
        let shown = host.strings(under: sheet.view)
        XCTAssertEqual(shown.filter(expected.contains), expected, "\(shown)")
        XCTAssertTrue(shown.contains("Contact your representatives"), "the title: \(shown)")
        XCTAssertFalse(shown.contains { $0.contains("Clean Energy") || $0.contains("H.R.") || $0.contains("Nay") || $0.contains("Moore") }, "\(shown)")
        XCTAssertEqual(opened.urls, [])
        XCTAssertTrue(host.identifiers().contains(MemberContactCopy.sheetDoneIdentifier), "Done is in the bar")
        sheet.dismiss(animated: false)
        host.run(0.3)
    }

    // MARK: - Drawings

    /// The Contact section, the credit, the link and the sheet, light and dark, at the default size and AX5.
    func testTheContactScreensRender() throws {
        let roster = try Self.roster()
        let long = String(repeating: "Image courtesy of the Office of the Member ", count: 5).prefix(200).description
        let member = Self.pageMember(imageUrl: Self.photo, photoCredit: "Image courtesy of the Member")
        let drawings: [(String, AnyView)] = [
            ("member-page", AnyView(page(member))),
            ("member-page-none-listed", AnyView(page(Self.pageMember(contact: MemberContact())))),
            ("photo-credit-long", AnyView(CongressMemberFrontMatter(member: Self.pageMember(imageUrl: Self.photo, photoCredit: long)).background(BillboardColors.document))),
            ("what-happens-next", AnyView(BillAfterVoteSection(summary: Self.summary(representatives: Self.known(roster))).background(BillboardColors.document))),
            ("sheet", AnyView(ContactRepresentativesContent(members: CongressTabModel.representatives(state: "TX", district: "7", in: roster)).background(BillboardColors.background)))
        ]
        for (name, view) in drawings {
            for style in [UIUserInterfaceStyle.light, .dark] {
                for (sizeName, size) in [("default", DynamicTypeSize.large), ("AX5", .accessibility5)] {
                    let image = try HostedRender.image(view.environment(\.dynamicTypeSize, size), width: 375, height: nil, style: style, scale: 2, settle: 0.4)
                    XCTAssertEqual(image.width, 750, name)
                    let attachment = XCTAttachment(image: UIImage(cgImage: image))
                    attachment.name = "contact-\(name)-\(style == .dark ? "dark" : "light")-\(sizeName)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
        // The sheet with its bar and Done.
        for style in [UIUserInterfaceStyle.light, .dark] {
            let image = try HostedRender.image(ContactRepresentativesSheet(members: CongressTabModel.representatives(state: "TX", district: "7", in: roster)), width: 375, height: 667, style: style, scale: 2, settle: 0.4)
            let attachment = XCTAttachment(image: UIImage(cgImage: image))
            attachment.name = "contact-sheet-bar-\(style == .dark ? "dark" : "light")-default"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

/// What a view asked to open, instead of opening it.
@MainActor
private final class OpenedURLs {
    private(set) var urls: [URL] = []

    var action: OpenURLAction {
        OpenURLAction { [self] url in
            urls.append(url)
            return .handled
        }
    }
}
