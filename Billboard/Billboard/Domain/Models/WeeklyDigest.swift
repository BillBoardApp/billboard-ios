import Foundation

enum WeeklyDigestSchedule {
    nonisolated static let timeZoneIdentifier = "America/New_York"
    nonisolated static let timeZone = TimeZone(identifier: timeZoneIdentifier) ?? TimeZone(secondsFromGMT: -5 * 60 * 60)!
    nonisolated static let releaseHour = 10
    nonisolated static let releaseMinute = 0

    nonisolated static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

struct WeeklyDigest: Identifiable, Codable, Equatable {
    enum Source: String, Codable {
        case remote
        /// A brief app 1.2 built on the device. App 1.3 builds none and shows none; the case stays so a brief 1.2
        /// saved still decodes, and the server's brief for its week keeps its read state (`WeeklyDigestStore`).
        case localFallback = "local_fallback"
    }

    let id: String
    let title: String
    let summary: String
    let weekStart: Date
    let weekEnd: Date
    let publishedAt: Date
    let source: Source
    var isRead: Bool
    let stats: [WeeklyDigestStat]
    let sections: [WeeklyDigestSection]
    /// Your bills this week (UX-41 concept 4): the server's `yourBills`, the bills the reader voted on that moved in
    /// the week, newest action first. Nil when the server sent none, and in a brief saved before app 1.3, which still
    /// decodes. Its bills can also be in `sections`; `WeeklyBriefPage` shows each once, under Your bills.
    var yourBills: [WeeklyDigestItem]? = nil

    nonisolated var publishedLabel: String {
        WeeklyDigestDateFormatter.publishedDate(publishedAt)
    }
}

struct WeeklyDigestStat: Identifiable, Codable, Equatable {
    enum Accent: String, Codable {
        case attention
        case movement
        case representative
        case discovery
        case neutral
    }

    let id: String
    let label: String
    let value: String
    let accent: Accent
}

struct WeeklyDigestSection: Identifiable, Codable, Equatable {
    enum Kind: String, Codable {
        case needsAttention = "needs_attention"
        case movedThisWeek = "moved_this_week"
        case representatives = "representatives"
        case worthQuickLook = "worth_quick_look"
    }

    let kind: Kind
    let title: String
    let subtitle: String?
    let items: [WeeklyDigestItem]

    var id: Kind { kind }
}

struct WeeklyDigestItem: Identifiable, Codable, Equatable {
    enum Kind: String, Codable {
        case bill
        case member
    }

    enum BillState: String, Codable {
        case new
        case updated
        case passed
        case failed
        case finalized
    }

    enum Accent: String, Codable {
        case attention
        case movement
        case representative
        case discovery
        case neutral
    }

    let id: String
    let kind: Kind
    let title: String
    let eyebrow: String?
    let summary: String
    let detail: String?
    /// The server's reason line. `WeeklyBriefPage` words a Your bills item's from the reader's own vote, and another
    /// bill's from a vote cast since the brief came out.
    var reason: String?
    let accent: Accent
    let billState: BillState?
    /// True when the bill's veto stands (project decision 2026-11-19): its docket line is stamped VETOED, while
    /// `billState` keeps the status's value. Nil otherwise, and in a brief cached without the key.
    var vetoed: Bool? = nil
    let billGuid: String?
    let primaryMemberBioguideID: String?

    var billID: UUID? {
        guard let billGuid else { return nil }
        return UUID.deterministic(from: billGuid)
    }
}

extension WeeklyDigestItem.BillState {
    /// The bill status the item's stamp shows: Became law for `finalized`.
    nonisolated var billStatus: BillStatus {
        switch self {
        case .new: return .new
        case .updated: return .updated
        case .passed: return .passed
        case .failed: return .failed
        case .finalized: return .finalized
        }
    }
}

extension WeeklyDigestItem {
    /// The bill's number for the item's docket line ("H.R. 77"), from its GovInfo guid; nil for a
    /// member item or a guid that is not a bill's.
    nonisolated var billNumber: String? {
        guard kind == .bill else { return nil }
        return BillDisplayFormatting.officialBillNumber(billType: nil, billNumber: nil, guid: billGuid)
    }

    /// "119th" for a bill item of an earlier Congress than the one in office at `now`, from its guid (REL-46,
    /// `BillDisplayFormatting.olderCongressTag`); nil otherwise.
    nonisolated func olderCongressTag(at now: Date = CongressCalendar.now()) -> String? {
        guard kind == .bill else { return nil }
        return BillDisplayFormatting.olderCongressTag(
            congress: BillDisplayFormatting.congress(fromGuid: billGuid),
            currentCongress: CongressCalendar.currentCongress(at: now)
        )
    }

    /// The Congress a bill item's stamp says it ended with, or nil (REL-46, `EndedCongress.stampCongress`): from
    /// its guid's Congress and type and its status. An item carries no actions, so a New or Updated bill of an
    /// ended Congress is stamped, as its slip is before the bill is opened.
    nonisolated func endedCongress(at now: Date = CongressCalendar.now()) -> Int? {
        guard kind == .bill, let status = billState?.billStatus else { return nil }
        let record = EndedCongress.Record(
            congress: BillDisplayFormatting.congress(fromGuid: billGuid),
            typeCode: BillDisplayFormatting.billTypeCode(billType: nil, billNumber: nil, guid: billGuid),
            status: status,
            isVetoed: vetoed == true && status != .finalized,
            titles: title
        )
        return EndedCongress.stampCongress(for: record, at: now)
    }

    /// The eyebrow as the Weekly Brief detail shows it (Civic Record spec 4.52): the date alone ("Oct
    /// 14"), since the docket line's stamp already says the status. The server writes "Updated Oct 14" or "Became
    /// law Oct 14", a vetoed bill's with its status's word too, so a bill item's leading status word is dropped; any
    /// other eyebrow is kept as written. Nil for a member item (its eyebrow is a count, "2 relevant bills this
    /// week", which its summary already says) and when nothing is left.
    nonisolated var dateEyebrow: String? {
        guard kind == .bill, let eyebrow = eyebrow?.trimmingCharacters(in: .whitespacesAndNewlines), !eyebrow.isEmpty else {
            return nil
        }
        let statusWords = ["Became law", "Finalized", "Updated", "Passed", "Failed", "New"]
        for word in statusWords {
            guard eyebrow.range(of: word, options: [.anchored, .caseInsensitive]) != nil else { continue }
            let rest = eyebrow.dropFirst(word.count)
            guard rest.isEmpty || rest.first?.isWhitespace == true || rest.first == "·" else { continue }
            let date = rest.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "·")))
            return date.isEmpty ? nil : date
        }
        return eyebrow
    }

    /// What VoiceOver reads for `dateEyebrow` (Civic Record spec 1.7, 7.3): the date named for what it is,
    /// with its month in full, "Last updated October 14", while the page shows "OCT 14". The server dates
    /// the eyebrow from the bill's `storedAt`, the date a bill slip reads as "Last updated". An eyebrow
    /// that is not a month and a day is read as written.
    nonisolated var spokenDateEyebrow: String? {
        guard let date = dateEyebrow else { return nil }
        guard let spoken = WeeklyDigestDateFormatter.spokenMonthDay(date) else { return date }
        return "Last updated \(spoken)"
    }
}

enum WeeklyDigestDateFormatter {
    /// A short month and day as the brief's builders write them ("Oct 14"; also "Sept 3" and "Dec 30,
    /// 2025") with the month in full: "October 14", "September 3", "December 30, 2025". Nil when the text
    /// is not a month and a day.
    nonisolated static func spokenMonthDay(_ text: String) -> String? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let month = parts[0].trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        guard month.count >= 3,
              let fullMonth = formatter.monthSymbols.first(where: { $0.lowercased().hasPrefix(month) }) else { return nil }
        let rest = String(parts[1])
        guard let match = rest.wholeMatch(of: #/(\d{1,2})(, \d{4})?/#),
              let day = Int(match.1), (1...31).contains(day) else { return nil }
        return "\(fullMonth) \(rest)"
    }

    nonisolated static func publishedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = WeeklyDigestSchedule.timeZone
        formatter.dateFormat = "EEEE, MMMM d 'at' h:mm a"
        return "Published \(formatter.string(from: date)) ET"
    }

    /// The day the next Weekly Brief comes out, for the brief whose week ends on `weekEnd`: its release Sunday (the
    /// first Sunday after the week's last day) plus 7 days, both New York days. Days are added on the New York
    /// calendar, so a clock change between the two Sundays moves nothing.
    nonisolated static func nextReleaseDay(afterWeekEnding weekEnd: Date) -> Date {
        let calendar = WeeklyDigestSchedule.calendar
        let lastDay = calendar.startOfDay(for: weekEnd)
        let releaseDay = calendar.nextDate(after: lastDay, matching: DateComponents(weekday: 1), matchingPolicy: .nextTime)
            ?? calendar.date(byAdding: .day, value: 1, to: lastDay)
            ?? lastDay
        return calendar.date(byAdding: .day, value: 7, to: releaseDay) ?? releaseDay
    }

    /// The line at the foot of every Weekly Brief (UX-41 concept 4), the date computed from the brief's week (never
    /// written in): "That's this week's Weekly Brief. The next one comes out Sunday, November 29."
    nonisolated static func endLine(weekEnd: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = WeeklyDigestSchedule.timeZone
        formatter.dateFormat = "EEEE, MMMM d"
        let next = formatter.string(from: nextReleaseDay(afterWeekEnding: weekEnd))
        return "That's this week's Weekly Brief. The next one comes out \(next)."
    }

    /// The week as the Weekly Brief front page's docket line gives it, without the year: "Oct 11–17",
    /// "Sep 27–Oct 3", "Dec 27–Jan 2".
    nonisolated static func shortRangeString(start: Date, end: Date) -> String {
        range(start: start, end: end, month: .short, includesYear: false, separator: enDash)
    }

    /// The week with the months in full, the Weekly Brief detail's title: "October 11–17, 2026",
    /// "September 27–October 3, 2026", "December 27, 2026–January 2, 2027". Without the year for the
    /// read row in Updates: "October 11–17".
    nonisolated static func longRangeString(start: Date, end: Date, includesYear: Bool = true) -> String {
        range(start: start, end: end, month: .long, includesYear: includesYear, separator: enDash)
    }

    /// What VoiceOver reads for the week: "October 11 to 17, 2026".
    nonisolated static func spokenRangeString(start: Date, end: Date, includesYear: Bool = true) -> String {
        range(start: start, end: end, month: .long, includesYear: includesYear, separator: " to ")
    }

    nonisolated private static let enDash = "\u{2013}"

    nonisolated private enum MonthWidth {
        case short
        case long

        var format: String {
            switch self {
            case .short: return "MMM"
            case .long: return "MMMM"
            }
        }
    }

    /// One month: "Oct 11–17, 2026". Two months: "Sep 27–Oct 3, 2026". Two years, each date with its
    /// year: "Dec 27, 2026–Jan 2, 2027" (without years, "Dec 27–Jan 2").
    nonisolated private static func range(
        start: Date,
        end: Date,
        month width: MonthWidth,
        includesYear: Bool,
        separator: String
    ) -> String {
        let calendar = WeeklyDigestSchedule.calendar
        let startParts = calendar.dateComponents([.year, .month, .day], from: start)
        let endParts = calendar.dateComponents([.year, .month, .day], from: end)
        let monthFormatter = DateFormatter()
        monthFormatter.locale = Locale(identifier: "en_US_POSIX")
        monthFormatter.timeZone = WeeklyDigestSchedule.timeZone
        monthFormatter.dateFormat = width.format

        let startMonth = monthFormatter.string(from: start)
        let endMonth = monthFormatter.string(from: end)
        let startDay = startParts.day ?? 0
        let endDay = endParts.day ?? 0
        let startYear = startParts.year ?? 0
        let endYear = endParts.year ?? 0

        guard startYear == endYear || !includesYear else {
            return "\(startMonth) \(startDay), \(startYear)\(separator)\(endMonth) \(endDay), \(endYear)"
        }
        let days: String
        if startYear == endYear, startParts.month == endParts.month {
            days = startDay == endDay ? "\(startMonth) \(startDay)" : "\(startMonth) \(startDay)\(separator)\(endDay)"
        } else {
            days = "\(startMonth) \(startDay)\(separator)\(endMonth) \(endDay)"
        }
        return includesYear ? "\(days), \(startYear)" : days
    }
}

enum WeeklyDigestContractError: LocalizedError, Equatable {
    case invalidDate(field: String, value: String)
    case invalidItemKind(String)

    var errorDescription: String? {
        switch self {
        case let .invalidDate(field, value):
            return "Invalid weekly digest date for \(field): \(value)"
        case let .invalidItemKind(value):
            return "Invalid weekly digest item kind: \(value)"
        }
    }
}

extension WeeklyDigest {
    init(dto: UserAPIContractsV1.WeeklyDigest) throws {
        guard let weekStart = FlexibleISO8601.parse(dto.weekStart) else {
            throw WeeklyDigestContractError.invalidDate(field: "weekStart", value: dto.weekStart)
        }
        guard let weekEnd = FlexibleISO8601.parse(dto.weekEnd) else {
            throw WeeklyDigestContractError.invalidDate(field: "weekEnd", value: dto.weekEnd)
        }
        guard let publishedAt = FlexibleISO8601.parse(dto.publishedAt) else {
            throw WeeklyDigestContractError.invalidDate(field: "publishedAt", value: dto.publishedAt)
        }

        self.init(
            id: dto.id,
            title: dto.title,
            summary: dto.summary,
            weekStart: weekStart,
            weekEnd: weekEnd,
            publishedAt: publishedAt,
            source: .remote,
            isRead: dto.isRead,
            stats: dto.stats.map(WeeklyDigestStat.init(dto:)),
            // A section of a kind this app does not know is left out, and the rest of the brief still shows (UX-41
            // concept 4, approved 2026-11-23): app 1.2 failed the whole brief on one. Anything else that does not map, in a
            // section this app knows or in Your bills, still fails the brief.
            sections: try dto.sections.compactMap { try WeeklyDigestSection(dto: $0) },
            yourBills: try dto.yourBills?.map(WeeklyDigestItem.init(dto:))
        )
    }
}

extension WeeklyDigestStat {
    nonisolated init(dto: UserAPIContractsV1.WeeklyDigestStat) {
        self.init(
            id: dto.id,
            label: dto.label,
            value: dto.value,
            accent: Accent(rawValue: dto.accent) ?? .neutral
        )
    }
}

extension WeeklyDigestSection {
    /// Nil for a section of a kind this app does not know (a later server's), so the brief leaves it out; throws when
    /// an item of a known section does not map.
    nonisolated init?(dto: UserAPIContractsV1.WeeklyDigestSection) throws {
        guard let kind = Kind(rawValue: dto.kind) else { return nil }

        self.init(
            kind: kind,
            title: dto.title,
            subtitle: dto.subtitle,
            items: try dto.items.map(WeeklyDigestItem.init(dto:))
        )
    }
}

extension WeeklyDigestItem {
    nonisolated init(dto: UserAPIContractsV1.WeeklyDigestItem) throws {
        guard let kind = Kind(rawValue: dto.kind) else {
            throw WeeklyDigestContractError.invalidItemKind(dto.kind)
        }

        self.init(
            id: dto.id,
            kind: kind,
            title: dto.title,
            eyebrow: dto.eyebrow,
            summary: dto.summary,
            detail: dto.detail,
            reason: dto.reason,
            accent: Accent(rawValue: dto.accent) ?? .neutral,
            billState: dto.billState.flatMap(BillState.init(rawValue:)),
            vetoed: dto.vetoed == true ? true : nil,
            billGuid: dto.billGuid,
            primaryMemberBioguideID: dto.primaryMemberBioguideId?.uppercased()
        )
    }
}

// MARK: - The page app 1.3 sets out (UX-41 concept 4, UX-28 C)

/// A Weekly Brief as app 1.3 sets it out: "Your bills this week" first, then the server's sections, each bill once.
///
/// The server keeps a Your bills bill in its section too, so apps 1.1 and 1.2 still show it (a project decision of
/// 2026-11-25). Here it shows once, under Your bills: a section's bill item is left out when its companion group
/// (`CompanionGroupIndex.groupKey(forGUID:)`, the manifest's companionGroups) is a Your bills item's, so a pair matches
/// when the two lists name its two bills, not by billGuid alone. A section left with no item is not shown. Member items
/// stay where they are. Your bills is not filtered by the bill-type setting or the ceremonial rule (a project decision
/// of 2026-11-26): every item the server lists shows, and an empty list shows no section (never "Nothing happened").
///
/// A Your bills item's reason line is the reader's own vote, found by companion group ("You voted Yea", "You voted
/// Nay", "You abstained"), else the server's ("You voted on this") when this device does not know the vote.
///
/// In the other sections a bill item says the reader's vote the same way once it was cast after the brief came out
/// (`publishedAt`), in place of the reason the bill is listed, so the brief shows what is left to look at (UX-28, a
/// project decision of 2026-12-22). The item keeps its place. A vote from before the brief, or one this device cannot
/// date, leaves the server's line. So does a member item: it lists the member, and can stand for more bills than the
/// one it names. Nothing is sent: the vote and its time are this device's own.
struct WeeklyBriefPage: Equatable {
    /// A section's place on the page: where a contents row goes and which title VoiceOver moves to.
    enum SectionID: Hashable {
        case yourBills
        case section(WeeklyDigestSection.Kind)
    }

    struct Section: Identifiable, Equatable {
        let id: SectionID
        /// The title on the page and in the contents, in sentence case.
        let title: String
        let items: [WeeklyDigestItem]
    }

    static let yourBillsTitle = "Your bills this week"

    /// The most bill titles the front page names.
    static let frontPageTitleLimit = 3

    /// The sections with items, in page order: Your bills, then the server's.
    let sections: [Section]

    /// Up to three bill titles for the front page (UX-28 C), in page order: Your bills first, then the sections' bill
    /// items, member items skipped, a bill (a companion pair) named once. Empty when the brief has no bill item.
    let frontPageTitles: [String]

    /// - Parameters:
    ///   - companions: The companion groups (`BillsStore.companionGroupIndex`); empty matches by plain guid alone.
    ///   - heldVote: The vote the reader holds on a bill guid, Abstain included, or nil when this device does not
    ///     know it (`BillsStore.heldVote(forBillGUID:)`).
    ///   - heldVoteDate: When that vote was cast, or nil when this device does not know
    ///     (`BillsStore.heldVoteDate(forBillGUID:)`).
    init(
        digest: WeeklyDigest,
        companions: CompanionGroupIndex = .empty,
        heldVote: (String) -> VoteType? = { _ in nil },
        heldVoteDate: (String) -> Date? = { _ in nil }
    ) {
        func voteSinceTheBrief(_ guid: String) -> VoteType? {
            guard let votedAt = heldVoteDate(guid), votedAt > digest.publishedAt else { return nil }
            return heldVote(guid)
        }

        var yourKeys = Set<String>()
        var yourBills: [WeeklyDigestItem] = []
        for item in digest.yourBills ?? [] {
            if let key = Self.billKey(of: item, companions: companions) {
                guard yourKeys.insert(key).inserted else { continue }
            }
            var worded = item
            worded.reason = Self.reason(for: item, heldVote: heldVote)
            yourBills.append(worded)
        }

        var sections: [Section] = []
        if !yourBills.isEmpty {
            sections.append(Section(id: .yourBills, title: Self.yourBillsTitle, items: yourBills))
        }
        for section in digest.sections {
            let items = section.items.filter { item in
                guard let key = Self.billKey(of: item, companions: companions) else { return true }
                return !yourKeys.contains(key)
            }.map { item in
                guard item.kind == .bill else { return item }
                var worded = item
                worded.reason = Self.reason(for: item, heldVote: voteSinceTheBrief)
                return worded
            }
            guard !items.isEmpty else { continue }
            sections.append(Section(id: .section(section.kind), title: section.displayTitle, items: items))
        }
        self.sections = sections

        var namedKeys = Set<String>()
        var titles: [String] = []
        for item in sections.flatMap(\.items) where item.kind == .bill && titles.count < Self.frontPageTitleLimit {
            guard let title = item.title.trimmedNonEmpty else { continue }
            if let key = Self.billKey(of: item, companions: companions) {
                guard namedKeys.insert(key).inserted else { continue }
            }
            titles.append(title)
        }
        self.frontPageTitles = titles
    }

    /// What VoiceOver reads for the front page's titles: "Includes {title 1}.", "Includes {title 1} and {title 2}.",
    /// "Includes {title 1}, {title 2}, and {title 3}." (the full stop added by `SpokenSentences`). Nil without titles.
    static func spokenTitles(_ titles: [String]) -> String? {
        switch titles.count {
        case 0:
            return nil
        case 1:
            return "Includes \(titles[0])"
        case 2:
            return "Includes \(titles[0]) and \(titles[1])"
        default:
            return "Includes \(titles.dropLast().joined(separator: ", ")), and \(titles[titles.count - 1])"
        }
    }

    /// An item's reason line: the reader's vote in the ballot stamp's words, else the server's line.
    static func reason(for item: WeeklyDigestItem, heldVote: (String) -> VoteType?) -> String? {
        if let guid = item.billGuid?.trimmedNonEmpty, let vote = heldVote(guid) {
            return VoteChoice(vote).confirmationMessage
        }
        return item.reason
    }

    /// The bill a bill item names, as one key per companion group: the group's primary guid, else the item's own plain
    /// guid. Nil for a member item and an item without a guid.
    static func billKey(of item: WeeklyDigestItem, companions: CompanionGroupIndex) -> String? {
        guard item.kind == .bill, let guid = item.billGuid?.trimmedNonEmpty else { return nil }
        let key = companions.groupKey(forGUID: guid)
        return CompanionGroupIndex.plainGuid(key) ?? key
    }
}
