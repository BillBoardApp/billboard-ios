import Foundation

/// How to reach the office of a member of Congress (a project decision of 2026-12-22): their official website and the
/// phone number of their Washington office, as congress.gov lists them.
///
/// The server checks both before it sends them. They are checked again here, by the contract's own patterns, because a
/// tap opens them: anything but an https address on house.gov or senate.gov (or a host under one of them), or a US phone
/// number, counts as not listed.
nonisolated struct MemberContact: Hashable {
    let website: URL?
    /// "202-225-0001", as shown and as dialled.
    let phoneNumber: String?

    init(website: String? = nil, phoneNumber: String? = nil) {
        self.website = website.flatMap(Self.officialWebsite)
        self.phoneNumber = phoneNumber.flatMap(Self.usPhoneNumber)
    }

    /// Neither is listed.
    var isEmpty: Bool { website == nil && phoneNumber == nil }

    /// Opening it makes iOS ask before it dials.
    var phoneURL: URL? { phoneNumber.flatMap { URL(string: "tel:\($0)") } }

    /// The host is read from the text itself and must end at a slash, so a user name, a port, a backslash or a longer
    /// host ("https://house.gov.example.com/") never passes, however a browser would read it.
    private static func officialWebsite(_ address: String) -> URL? {
        matches(#"^https://([a-z0-9-]+[.])*(house|senate)[.]gov/"#, address) ? URL(string: address) : nil
    }

    private static func usPhoneNumber(_ number: String) -> String? {
        matches(#"^[2-9][0-9]{2}-[2-9][0-9]{2}-[0-9]{4}\z"#, number) ? number : nil
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}

extension CongressMemberManifestItem {
    var contact: MemberContact { MemberContact(website: officialWebsiteUrl, phoneNumber: officePhoneNumber) }
}

extension Collection<CongressMemberManifestItem> {
    /// The members list carries offices' websites and phone numbers. A list from a server that does not send them yet, or
    /// one cached before it did, has none for anyone, which says nothing about one member: the Contact section and the
    /// contact link then stay away rather than say that nothing is listed.
    var carriesContacts: Bool { contains { !$0.contact.isEmpty } }
}
