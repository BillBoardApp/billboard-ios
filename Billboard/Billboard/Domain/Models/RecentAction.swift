import Foundation

/// One row of Updates' Recent actions (UX-35): a bill the reader voted on (Yea, Nay or Abstain) or watches, with its
/// latest action in Congress in the server's window (30 days), as `GET /recent-actions` builds it. A companion group is
/// one row. The row holds the reader's own vote and nothing from other users (INT-11).
///
/// Kept on the device as the last list (`RecentActionsStore`), so it shows offline.
struct RecentAction: Codable, Equatable, Identifiable, Sendable {
    /// The latest action, from either member of a companion group.
    struct Action: Codable, Equatable, Sendable {
        /// The action's day as Congress dates it: "2026-11-19".
        let date: String
        /// What happened, in a push's words: "Passed the House".
        let text: String
        /// The plain guid of the bill the action is on: for a companion group it can be the member the row does not
        /// show.
        let billGuid: String
        /// That bill's number: "S. 50".
        let officialNumber: String
    }

    /// How long before a chamber's roll call the reader voted (UX-41 concept 2). Carried for the vote-timing line,
    /// which describes the server's `yourVote` only.
    struct VoteTiming: Codable, Equatable, Sendable {
        /// "House" or "Senate".
        let chamber: String
        let rollCallDate: String
        let daysBefore: Int
    }

    /// The server's opaque row id: the bill's key, the action's day and its wording. A newer action gives a new id,
    /// which brings back a row cleared on the device. Never parsed.
    let id: String
    /// The plain guid of the bill the row shows: for a companion group, the member whose status the Bills card shows.
    let billGuid: String
    /// "H.R. 77".
    let officialNumber: String
    /// 119; nil when the server's value is not a number.
    let congress: Int?
    /// "hr", "s", "hjres", "sjres", "hconres", "sconres", "hres" or "sres".
    let billType: String
    let title: String
    /// Nil when the server sent none, or one the app does not know.
    let billStatus: BillStatus?
    /// The bill's veto stands (`Bill.isVetoed`); never with Became law.
    let vetoed: Bool
    let action: Action
    /// The reader's vote as the server stores it; nil when they only watch the bill.
    let yourVote: VoteType?
    /// The Eastern calendar day that vote was last saved.
    let votedOn: String?
    let voteTiming: VoteTiming?
    /// Whether the server holds a watch on the bill (either member of a group). It can lag a vote, so the app's own
    /// watch state comes first (`isWatched(localWatch:localWatchIsKnown:)`).
    let watched: Bool
    /// The days the bill the row shows passed the House and the Senate ("2026-11-19"), when the server sends them
    /// (`BillsStore.oneChamberPassage(forGUID:typeCode:passedHouseOn:passedSenateOn:)`). Nil from an older server and
    /// in a list an older app kept.
    var passedHouseOn: String? = nil
    var passedSenateOn: String? = nil
}

extension RecentAction {
    /// The row for one item of `GET /recent-actions`, or nil when it has no id or no bill guid.
    init?(dto: UserAPIContractsV1.RecentActionItem) {
        guard let id = dto.id.trimmedNonEmpty, let billGuid = dto.billGuid.trimmedNonEmpty else { return nil }
        let status = dto.billStatus.flatMap { BillStatus(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        self.init(
            id: id,
            billGuid: billGuid,
            officialNumber: dto.officialNumber.trimmedNonEmpty ?? billGuid,
            congress: Int(dto.congress.trimmingCharacters(in: .whitespacesAndNewlines)),
            billType: dto.billType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            title: dto.title.trimmedNonEmpty ?? dto.officialNumber,
            billStatus: status,
            vetoed: dto.vetoed == true && status != .finalized,
            action: Action(
                date: dto.action.date.trimmingCharacters(in: .whitespacesAndNewlines),
                text: dto.action.text.trimmingCharacters(in: .whitespacesAndNewlines),
                billGuid: dto.action.billGuid.trimmingCharacters(in: .whitespacesAndNewlines),
                officialNumber: dto.action.officialNumber.trimmingCharacters(in: .whitespacesAndNewlines)
            ),
            yourVote: dto.yourVote.flatMap(VoteType.init(apiValue:)),
            votedOn: dto.votedOn?.trimmedNonEmpty,
            voteTiming: dto.voteTiming.map {
                VoteTiming(chamber: $0.chamber, rollCallDate: $0.rollCallDate, daysBefore: $0.daysBefore)
            },
            watched: dto.watched,
            passedHouseOn: dto.passedHouseOn?.trimmedNonEmpty,
            passedSenateOn: dto.passedSenateOn?.trimmedNonEmpty
        )
    }

    /// The action is on the companion the row does not show: "S. 50: Failed in the Senate" on the row for H.R. 77.
    var isOnOtherMember: Bool {
        let actionGuid = action.billGuid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !actionGuid.isEmpty else { return false }
        return actionGuid.caseInsensitiveCompare(billGuid) != .orderedSame
    }

    /// The vote the row shows: this device's (`localVote`: `BillsStore.heldVote(forBillGUID:)`, by companion group, a
    /// vote not saved yet included), else the server's.
    func shownVote(localVote: VoteType?) -> VoteType? {
        localVote ?? yourVote
    }

    /// Whether the row says Watching. The app's own watch state comes first: the server's `watched` can be false
    /// right after a vote on a watched bill, until the watch is saved again. A watch the app holds always shows; the
    /// server's shows only while the app's state is not known (`localWatchIsKnown`: no account's follows loaded yet).
    func isWatched(localWatch: Bool, localWatchIsKnown: Bool) -> Bool {
        localWatch || (!localWatchIsKnown && watched)
    }

    /// "119th" for a bill of an earlier Congress than the one in office at `now` (REL-46,
    /// `BillDisplayFormatting.olderCongressTag`); nil otherwise.
    func olderCongressTag(at now: Date = CongressCalendar.now()) -> String? {
        BillDisplayFormatting.olderCongressTag(congress: congress, currentCongress: CongressCalendar.currentCongress(at: now))
    }

    /// The Congress the row's stamp says the bill ended with, or nil (REL-46, `EndedCongress.stampCongress`), as for a
    /// Weekly Brief item: the row carries no actions, so a New or Updated bill of an ended Congress is stamped.
    func endedCongress(at now: Date = CongressCalendar.now()) -> Int? {
        guard let billStatus else { return nil }
        let record = EndedCongress.Record(
            congress: congress,
            typeCode: billType.trimmedNonEmpty,
            status: billStatus,
            isVetoed: vetoed,
            titles: title
        )
        return EndedCongress.stampCongress(for: record, at: now)
    }
}
