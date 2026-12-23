import Foundation

/// What Share sends from a bill page: the bill's public page, and a message that says which bill it is (a project
/// decision of 2026-12-22): "H.R. 1285: Funds rural broadband lines. Read it on Billboard."
///
/// It never says how the person voted, or that they did.
nonisolated struct BillShare: Equatable, Sendable {
    let url: URL
    /// An email's subject: the headline, or the number when the bill has none.
    let subject: String
    let message: String

    /// A companion group is shared by its primary's guid (APPF-23), so the primary is the bill named, whichever member
    /// the page shows. Until the primary's own bill is loaded only its number is known, and the message says that alone:
    /// the page's headline belongs to another number.
    ///
    /// Nil when the bill has no guid or the app no share site, and the page then has no Share button.
    @MainActor
    init?(bill: Bill, group: BillCompanionGroup?, in store: BillsStore) {
        guard let guid = group?.primaryGuid ?? bill.guid?.trimmedNonEmpty,
              let url = BillShareURLBuilder.shareURL(forBillGuid: guid) else { return nil }
        let linked: Bill?
        if let group, store.companionGroupIndex.memberGuid(for: bill) != group.primaryGuid {
            linked = store.loadedBills(ofMember: group.primaryGuid).first
        } else {
            linked = bill
        }
        let number = linked?.officialBillNumber
            ?? BillDisplayFormatting.officialBillNumber(billType: nil, billNumber: nil, guid: guid)
        self.url = url
        subject = linked?.title.trimmedNonEmpty ?? number ?? ""
        message = Self.message(number: number, headline: linked?.title)
    }

    /// The most characters of a headline the message carries. A headline written for Billboard has at most 100; a bill
    /// not summarized yet can carry Congress's own title, which runs to hundreds. At 200, the message still fits in one
    /// 280-character post with its link, which counts as 23 there.
    static let headlineLimit = 200

    /// "H.R. 1285: {headline}. Read it on Billboard.", or "H.R. 1285. Read it on Billboard." without a headline.
    static func message(number: String?, headline: String?) -> String {
        let bill = [number?.trimmedNonEmpty, headline.flatMap(shortened)].compactMap { $0 }.joined(separator: ": ")
        guard !bill.isEmpty else { return invitation }
        // A headline can end its own sentence, also inside closing quotes ("... Is It Fair?"): no second mark then.
        let end = bill.last { !"\"'”’".contains($0) }
        let endsASentence = end.map { ".?!…".contains($0) } ?? false
        return "\(bill)\(endsASentence ? "" : ".") \(invitation)"
    }

    private static let invitation = "Read it on Billboard."

    /// The headline on one line, cut at a word with "…" past `headlineLimit`, and without a mark at its end that a full
    /// stop would double ("Broadband:."). Nil for none.
    private static func shortened(_ headline: String) -> String? {
        let words = headline.split(whereSeparator: \.isWhitespace)
        let line = words.joined(separator: " ")
        guard line.count > headlineLimit else { return withoutOpenEnd(line) }
        var kept = ""
        for word in words {
            let longer = kept.isEmpty ? String(word) : "\(kept) \(word)"
            // One character is the "…".
            guard longer.count < headlineLimit else { break }
            kept = longer
        }
        // A title without a space in reach is cut where the limit falls.
        return withoutOpenEnd(kept.isEmpty ? String(line.prefix(headlineLimit - 1)) : kept).map { "\($0)…" }
    }

    private static func withoutOpenEnd(_ text: String) -> String? {
        var text = Substring(text)
        while let last = text.last, ",;:–—- ".contains(last) { text = text.dropLast() }
        return String(text).trimmedNonEmpty
    }
}
