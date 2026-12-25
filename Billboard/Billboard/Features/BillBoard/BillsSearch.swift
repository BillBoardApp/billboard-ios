import Combine
import Foundation

/// What Search finds (UX-39, feature review N9): every bill in the full manifest, by its number in the usual
/// spellings ("H.R. 1", "hr1", "HR-1", "House bill 1"), or by words in its headline, official title, topic (as
/// the app shows and people follow it), topic group, life areas, summary and breakdown. Case, accents and
/// word order don't matter: a bill matches when every word of the search is in it. No vote data is searched
/// or ranked (INT-11): matches keep the manifest's order.
enum BillsSearch {
    /// A search as typed, folded once.
    struct Query: Equatable {
        /// As typed, trimmed: what the no-results notice repeats.
        let text: String
        /// `text` folded: what a number search looks for in a bill's text.
        let foldedText: String
        /// The folded words, each of which a match must contain.
        let words: [String]
        /// The bill number the search reads as ("hr1"), or nil.
        let numberKey: String?

        /// Nil for an empty or blank search.
        init?(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            text = trimmed
            foldedText = BillsSearch.fold(trimmed)
            words = foldedText.split(whereSeparator: \.isWhitespace).map(String.init)
            numberKey = BillDisplayFormatting.billNumberQueryKey(trimmed)
        }

        /// The number as Congress writes it ("H.R. 1"), when the search reads as one.
        var officialNumber: String? {
            guard let numberKey else { return nil }
            let typeCode = String(numberKey.prefix { $0.isLetter })
            return BillDisplayFormatting.officialBillNumber(
                billType: typeCode,
                billNumber: String(numberKey.dropFirst(typeCode.count)),
                guid: nil
            )
        }
    }

    /// Lower case without accents, so "Medicare" finds "medicare" and "Peña" finds "pena".
    nonisolated static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
    }

    /// Everything a bill is found by, folded, one field per line: the headline, the official title, the topic
    /// shown on the bill, the topic group, the life areas, the summary and the breakdown. The manifest carries
    /// the headline, topic and life areas of every bill; the rest is there once a bill has been opened.
    nonisolated static func searchableText(of bill: Bill) -> String {
        var fields = [bill.title, bill.officialTitle ?? "", bill.subCategory ?? "", bill.category]
        fields += bill.lifeAreas
        fields += [bill.summary, bill.billBreakdown?.searchableText ?? ""]
        return fold(fields.filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    /// Whether a search reads the same in two copies of a bill, so neither its folded text nor whether it matches can
    /// differ: every field `searchableText` and the number, companion and Congress checks read. A vote or a watch changes
    /// none of them. False when only one of the copies is there.
    static func readsTheSame(_ a: Bill?, _ b: Bill?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return isTheSameMeasure(a, b)
            && a.title == b.title && a.officialTitle == b.officialTitle
            && a.subCategory == b.subCategory && a.category == b.category && a.lifeAreas == b.lifeAreas
            && a.summary == b.summary && a.billBreakdown == b.billBreakdown
    }

    /// Whether two copies have the same guid, Congress, type and number.
    static func isTheSameMeasure(_ a: Bill, _ b: Bill) -> Bool {
        a.guid == b.guid && a.congress == b.congress && a.billType == b.billType && a.billID == b.billID
    }

    /// Whether `bill` (whose folded text is `text`) matches: its number, or a companion's (APPF-23), when the
    /// search reads as a bill number; else every word of the search in its text. A number search also matches
    /// text that names it as typed and whole ("H.R. 1" quoted in a headline), but not text that only holds the
    /// characters ("H.R. 1234", or "states 180" for "S 1").
    static func matches(_ bill: Bill, text: String, query: Query, companions: CompanionGroupIndex) -> Bool {
        if let numberKey = query.numberKey {
            return hasNumber(bill, numberKey: numberKey, companions: companions)
                || containsWhole(query.foldedText, in: text)
        }
        return query.words.allSatisfy { text.contains($0) }
    }

    /// Whether the bill's number, or a companion's (APPF-23), is `numberKey`.
    static func hasNumber(_ bill: Bill, numberKey: String, companions: CompanionGroupIndex) -> Bool {
        if bill.billNumberSearchKey == numberKey { return true }
        guard let group = companions.group(for: bill) else { return false }
        return group.memberGuids.contains {
            BillDisplayFormatting.billNumberSearchKey(billType: nil, billNumber: nil, guid: $0) == numberKey
        }
    }

    /// Whether `needle` is in `text` with no letter or digit right before or after it.
    static func containsWhole(_ needle: String, in text: String) -> Bool {
        guard !needle.isEmpty else { return false }
        var searchStart = text.startIndex
        while searchStart < text.endIndex, let found = text.range(of: needle, range: searchStart..<text.endIndex) {
            let before = found.lowerBound > text.startIndex ? text[text.index(before: found.lowerBound)] : nil
            let after = found.upperBound < text.endIndex ? text[found.upperBound] : nil
            if !isWordCharacter(before), !isWordCharacter(after) { return true }
            searchStart = text.index(after: found.lowerBound)
        }
        return false
    }

    private static func isWordCharacter(_ character: Character?) -> Bool {
        guard let character else { return false }
        return character.isLetter || character.isNumber
    }

    /// The matching bills, one entry per companion group: a group matches when either member does, and shows on
    /// the primary's bill when it is loaded. `textOf` gives a bill's `searchableText` (cached by the caller).
    /// Matches keep the given order, except that a number search lists the bills with that number (and their
    /// companions) before bills that only name it, and that within each part the bills of the Congress in office
    /// (`currentCongress`) come before an earlier Congress's (REL-46): "H.R. 1" finds the 120th's H.R. 1 first.
    static func results(
        in bills: [Bill],
        query: Query,
        companions: CompanionGroupIndex,
        currentCongress: Int = CongressCalendar.currentCongress(),
        textOf: (Bill) -> String = { searchableText(of: $0) }
    ) -> [Bill] {
        let matches = bills.filter { matches($0, text: textOf($0), query: query, companions: companions) }
        let grouped = withCompanions(matches, in: bills, companions: companions)
        func currentFirst(_ bills: [Bill]) -> [Bill] {
            bills.filter { !$0.isFromEarlierCongress(than: currentCongress) } + bills.filter { $0.isFromEarlierCongress(than: currentCongress) }
        }
        guard let numberKey = query.numberKey else { return currentFirst(grouped) }
        let numbered = grouped.filter { hasNumber($0, numberKey: numberKey, companions: companions) }
        let numberedIDs = Set(numbered.map(\.id))
        return currentFirst(numbered) + currentFirst(grouped.filter { !numberedIDs.contains($0.id) })
    }

    /// `matches` one entry per companion group, on the primary's bill when `bills` has it.
    private static func withCompanions(_ matches: [Bill], in bills: [Bill], companions: CompanionGroupIndex) -> [Bill] {
        guard !companions.isEmpty else { return matches }

        let matchedGroups = Set(matches.compactMap { companions.group(for: $0)?.primaryGuid })
        guard !matchedGroups.isEmpty else { return matches }
        let matchedIDs = Set(matches.map(\.id))
        let withPartners = bills.filter { bill in
            if let group = companions.group(for: bill) { return matchedGroups.contains(group.primaryGuid) }
            return matchedIDs.contains(bill.id)
        }
        return companions.collapsed(withPartners)
    }

    // MARK: - Every bill

    /// Whether Search has every bill to look through (the full manifest) yet.
    enum Coverage: Equatable {
        /// Every bill is loaded: a search that finds nothing found nothing.
        case everyBill
        /// The full manifest is loading; results so far come from the bills already on the phone.
        case loading
        /// The full manifest didn't load: results come from the bills already on the phone, and the error
        /// notice says why, with Try again.
        case failed(message: String)
    }

    /// The loading line while every bill loads.
    static let loadingText = "Loading every bill to search…"
    /// The error notice's title when every bill didn't load (the message is the load's own).
    static let loadFailedTitle = "Couldn't load every bill"

    /// The no-results notice's title: `No results for "medicare dental"`.
    static func noResultsTitle(for query: Query) -> String {
        "No results for \"\(query.text)\""
    }

    /// The no-results notice's message: what was searched, and in which bills.
    static func noResultsMessage(for query: Query, coverage: Coverage) -> String {
        let scope = coverage == .everyBill ? "every bill" : "the bills loaded so far"
        if let number = query.officialNumber {
            return "We looked for \(number) in \(scope). A bill shows up here once its text is published."
        }
        return "We looked in the number, title, topic and life areas of \(scope)."
    }
}

/// The bills Search looks through and their folded `searchableText`, so typing searches the full manifest without folding
/// every bill again on each keystroke; and the Passed list among them. They are gone through once per manifest. A vote, a
/// watch or a bill opened changes only bills the store holds, so after one only those are read again, and only a bill
/// whose words changed is folded and matched again.
@MainActor
final class BillsSearchIndex {
    private var version: BillsStore.SearchVersion?
    private var searchable: BillsStore.SearchableBills?
    /// What a search goes through, by position in `searchable`. A loaded bill is here as it was when a search last read
    /// something else in it (`BillsSearch.readsTheSame`), so not always with the person's vote: results are made from
    /// `searchable`.
    private var bills: [Bill] = []
    private var texts: [String] = []
    private var positions: [UUID: Int] = [:]
    /// Where the last search's results are, for as long as no changed bill can add, drop or move one.
    private var matches: (query: BillsSearch.Query, congress: Int, companions: CompanionGroupIndex, positions: [Int])?
    private var cachedResults: (version: BillsStore.SearchVersion, query: BillsSearch.Query, congress: Int, bills: [Bill])?
    private var cachedPassed: (version: BillsStore.SearchVersion, profile: UserProfile, companions: CompanionGroupIndex, bills: [Bill])?
    /// The passed rows `profile` may follow, for one version of the manifest.
    private var cachedRows: (manifest: Int, profile: UserProfile, rows: [BillsStore.PassedBill])?

    /// The matches for `query` among `searchable` (`BillsStore.searchableBillsByPosition()`): what `BillsSearch.results`
    /// gives for `BillsStore.searchableBills()`. The last ones are kept while `version` stays the same, and `searchable`
    /// is asked for when it changed.
    func results(
        for query: BillsSearch.Query,
        version: BillsStore.SearchVersion,
        companions: CompanionGroupIndex,
        currentCongress: Int = CongressCalendar.currentCongress(),
        searchable: () -> BillsStore.SearchableBills
    ) -> [Bill] {
        if let cachedResults, cachedResults.version == version, cachedResults.query == query, cachedResults.congress == currentCongress {
            return cachedResults.bills
        }
        let current: BillsStore.SearchableBills
        if let kept = self.searchable, self.version == version {
            current = kept
        } else {
            current = searchable()
            follow(current, version: version)
        }
        let matched = matchedPositions(for: query, companions: companions, currentCongress: currentCongress)
        let results = matched.map(current.bill(at:))
        cachedResults = (version, query, currentCongress, results)
        return results
    }

    /// Takes `new` in place of the bills the index has. With the same rows only the loaded bills are compared, the ones
    /// before and the ones now.
    private func follow(_ new: BillsStore.SearchableBills, version: BillsStore.SearchVersion) {
        let old = searchable
        let hasTheSameRows = self.version?.manifest == version.manifest
        self.version = version
        searchable = new
        guard let old, hasTheSameRows, old.withoutRow.map(\.id) == new.withoutRow.map(\.id) else {
            bills = (0..<new.count).map(new.bill(at:))
            texts = bills.map(BillsSearch.searchableText(of:))
            positions = Dictionary(zip(bills.map(\.id), bills.indices), uniquingKeysWith: { first, _ in first })
            matches = nil
            return
        }
        let loaded = Set(old.copies.keys).union(new.copies.keys).union(new.rows.count..<new.count)
        for position in loaded where !BillsSearch.readsTheSame(old.copy(at: position), new.copy(at: position)) {
            let bill = new.bill(at: position)
            let text = BillsSearch.searchableText(of: bill)
            // The results stay where they are when the bill is still the same measure and is, or is not, among them as
            // before: their order and their companion groups read nothing else of it.
            if let kept = matches,
               !BillsSearch.isTheSameMeasure(bill, bills[position])
                || BillsSearch.matches(bill, text: text, query: kept.query, companions: kept.companions)
                != BillsSearch.matches(bills[position], text: texts[position], query: kept.query, companions: kept.companions) {
                matches = nil
            }
            bills[position] = bill
            texts[position] = text
        }
    }

    /// Where the results for `query` are, in their order: the last search's when it was the same one.
    private func matchedPositions(for query: BillsSearch.Query, companions: CompanionGroupIndex, currentCongress: Int) -> [Int] {
        if let matches, matches.query == query, matches.congress == currentCongress, matches.companions == companions {
            return matches.positions
        }
        let found = BillsSearch.results(in: bills, query: query, companions: companions, currentCongress: currentCongress) { bill in
            positions[bill.id].map { texts[$0] } ?? BillsSearch.searchableText(of: bill)
        }
        let foundPositions = found.compactMap { positions[$0.id] }
        matches = (query, currentCongress, companions, foundPositions)
        return foundPositions
    }

    /// The Passed list: `BillBoardDerivedCollections.passedSubscribed` of `BillsStore.searchableBills()`, made without
    /// going through them. Search's lists ask for it on every redraw, so on every letter typed until the results take
    /// their place, and after every vote on a page over them. It is made again only when the bills, the profile or the
    /// companion groups change, and then from the `loaded` bills (`loadedPassedBills(followedBy:)`) and the
    /// rows it already found: `rows` (`passedManifestRows()`) is asked only for another manifest or other follows.
    func passed(
        for profile: UserProfile,
        version: BillsStore.SearchVersion,
        companions: CompanionGroupIndex,
        rows: () -> [BillsStore.PassedBill],
        loaded: () -> BillsStore.LoadedPassedBills
    ) -> [Bill] {
        if let cachedPassed, cachedPassed.version == version, cachedPassed.profile == profile, cachedPassed.companions == companions {
            return cachedPassed.bills
        }
        let loaded = loaded()
        var listed = followedRows(of: profile, manifest: version.manifest, rows: rows)
        listed.removeAll { row in
            // A priority runs out with time, so it is asked again.
            loaded.loadedPositions.contains(row.position)
                || (row.bill.isPriority && !row.bill.matchesPriorityAwareSubscription(profile))
        }
        listed += loaded.bills
        let passed = BillBoardDerivedCollections.passedList(of: listed, companions: companions)
        cachedPassed = (version, profile, companions, passed)
        return passed
    }

    /// The passed rows `profile` may follow (`BillsStore.mayBeFollowed`), in the list's order. The bills it watches don't
    /// decide that, so they don't count as a change of the profile: Watch changes them with the store's bills.
    private func followedRows(of profile: UserProfile, manifest: Int, rows: () -> [BillsStore.PassedBill]) -> [BillsStore.PassedBill] {
        let profile = profile.updating(watchedBillGUIDs: [])
        if let cachedRows, cachedRows.manifest == manifest, cachedRows.profile == profile {
            return cachedRows.rows
        }
        let followed = rows().filter { BillsStore.mayBeFollowed($0.bill, by: profile) }.sorted(by: BillsStore.PassedBill.isListedBefore)
        cachedRows = (manifest, profile, followed)
        return followed
    }
}

extension BillsStore {
    /// Loads every bill for Search (UX-39), the full manifest as topic pages load it, and keeps the Bills tab's
    /// window. A load already running makes `load` return at once, so this waits for that one and asks again.
    /// - Returns: `.everyBill`, or `.failed` with the load's message. Search shows that in its own notice, so the
    ///   store's "Pull to refresh" banner is cleared: it would otherwise show on the next bill page opened.
    func loadEveryBillForSearch(historyWindow: BillboardHistoryWindow?) async -> BillsSearch.Coverage {
        for _ in 0..<3 {
            await ensureFullManifestLoaded(historyWindow: historyWindow)
            if hasFullManifestCoverage { return .everyBill }
            if Task.isCancelled { break }
            guard isLoading else { break }
            for await loading in $isLoading.values where !loading { break }
        }
        if hasFullManifestCoverage { return .everyBill }
        if errorMessage == Self.loadFailedBanner { errorMessage = nil }
        return .failed(message: loadErrorMessage ?? "We couldn't load every bill right now. Try again in a moment.")
    }
}
