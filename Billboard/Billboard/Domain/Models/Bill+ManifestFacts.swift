import Foundation

// MARK: - What a bill's manifest row says of it (UX-29)

nonisolated extension Bill {
    /// A ceremonial resolution (one that designates a day or week, or recognizes, honors or congratulates someone), as
    /// its manifest row flags it (UX-29, approved 2026-11-23): its slip carries the Ceremonial tag, the Bills list puts
    /// it last, and the Bills badge never counts it. False while no row has said so.
    var isCeremonial: Bool {
        manifestFacts?.isCommemorative == true
    }

    /// Whether the bill was introduced inside `window` ending at `now` (`BillsManifestItem.Facts.isIntroduced`): only
    /// then does it carry the NEW stamp (UX-29, approved 2026-11-23).
    func isIntroduced(within window: BillboardHistoryWindow, now: Date) -> Bool {
        BillsManifestItem.Facts.isIntroduced(manifestFacts?.introducedDate, within: window, now: now)
    }
}

nonisolated extension BillsManifestItem.Facts {
    /// Whether the introduction day `introducedDate` (YYYY-MM-DD) is inside `window` ending at `now`: on or after the
    /// Eastern calendar day `window`'s days before `now`'s, so that whole day counts. With a 1-week window on
    /// 2026-10-28 a bill introduced on 2026-10-21 is inside and one introduced on 2026-10-20 is not. A later day than
    /// today counts too (a device clock behind the server's). An absent or malformed day is never inside: the server
    /// leaves the day out when it does not know it, so its absence never means the bill is new.
    static func isIntroduced(_ introducedDate: String?, within window: BillboardHistoryWindow, now: Date) -> Bool {
        guard let day = calendarDay(introducedDate) else { return false }
        return day >= EasternDay.key(daysBefore: window.rawValue, now)
    }

    /// `text` trimmed, when it is a calendar day written YYYY-MM-DD ("2026-10-21"); else nil.
    static func calendarDay(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ part in part.allSatisfy { $0.isASCII && $0.isNumber } }),
              let month = Int(parts[1]), (1...12).contains(month),
              let day = Int(parts[2]), (1...31).contains(day) else { return nil }
        return trimmed
    }
}

// MARK: - A docket line's stamp

/// What decides the stamp on a bill's docket line, worked out once for the slip (`BillSlipContent`), the bill page
/// (`BillFrontMatter.Content`) and the Bills badge (`BillsListBadge`), so the badge counts what the list stamps. It
/// is the bill's, or for a companion group the status lead's (`CompanionStatusLead`): the status, the veto, the ended
/// Congress, the lead's number when it is not the primary, and whether NEW may show. NEW shows only on a bill
/// introduced inside the history-window setting (UX-29, approved 2026-11-23); a group's is the lead's, whose status the
/// stamp shows. Among New members the lead is the one stored last, so in the rare group where an older New member was
/// stored after a companion introduced this week (a reprocess, say), the card shows no NEW rather than lend the
/// companion's day to a lead that "S. 456 NEW" would name.
nonisolated struct DocketStampInputs: Equatable, Sendable {
    var status: BillStatus
    var vetoed = false
    var endedCongress: Int?
    var companionLead: String?
    var showsNew = true

    init(status: BillStatus, vetoed: Bool = false, endedCongress: Int? = nil, companionLead: String? = nil, showsNew: Bool = true) {
        self.status = status
        self.vetoed = vetoed
        self.endedCongress = endedCongress
        self.companionLead = companionLead
        self.showsNew = showsNew
    }

    /// The stamp's inputs for `bill`, or for its group led by `lead`. `newWindow` is the history-window setting, never
    /// the window the Bills list was widened to for the session; `now` also decides whether the Congress has ended.
    init(bill: Bill, lead: CompanionStatusLead?, newWindow: BillboardHistoryWindow, now: Date) {
        let introducedDate = lead.map(\.introducedDate) ?? bill.manifestFacts?.introducedDate
        self.init(
            status: lead?.status ?? bill.billStatus,
            vetoed: lead?.vetoed ?? bill.isVetoed,
            endedCongress: lead.map(\.endedCongress) ?? bill.endedCongress(at: now),
            companionLead: lead.flatMap { $0.isPrimary ? nil : $0.billNumber },
            showsNew: BillsManifestItem.Facts.isIntroduced(introducedDate, within: newWindow, now: now)
        )
    }
}
