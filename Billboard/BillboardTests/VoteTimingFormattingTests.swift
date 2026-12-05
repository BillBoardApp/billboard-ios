import Foundation
import XCTest
@testable import Billboard

/// Closing the loop (UX-41 concept 2): the day the reader voted beside their vote on an Updates row, and, after a Yea or
/// a Nay, how long before a chamber's roll call they voted, from the server's `votedOn` and `voteTiming`
/// (`VoteTimingFormatting`); an Abstain shows its day and no timing (decided 2026-12-04). The app formats the server's
/// values and never counts days; both describe the server's `yourVote`, so they show only for that vote, saved. The
/// printed day is the server's Eastern calendar day as it is, whatever the device's time zone, across Eastern midnight,
/// a clock change and a new year.
@MainActor
final class VoteTimingFormattingTests: XCTestCase {
    private let us = Locale(identifier: "en_US")

    private static func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    /// Noon Eastern on November 25, 2026.
    private static let november = date("2026-11-25T17:00:00Z")

    private func row(
        guid: String = "BILLS-119hr77",
        status: BillStatus? = .passed,
        vote: VoteType? = .yea,
        votedOn: String? = "2026-10-03",
        timing: RecentAction.VoteTiming? = .init(chamber: "Senate", rollCallDate: "2026-10-27", daysBefore: 24),
        watched: Bool = false
    ) -> RecentAction {
        RecentAction(
            id: "r1",
            billGuid: guid,
            officialNumber: "H.R. 77",
            congress: 119,
            billType: "hr",
            title: "Rural Broadband Access Act",
            billStatus: status,
            vetoed: false,
            action: .init(date: "2026-10-27", text: "Passed the Senate", billGuid: guid, officialNumber: "H.R. 77"),
            yourVote: vote,
            votedOn: votedOn,
            voteTiming: timing,
            watched: watched
        )
    }

    // MARK: - The timing line

    /// One day and many, House and Senate, in the approved words, the same after a Yea and a Nay; the chamber in any
    /// case.
    func testTheTimingLineForOneDayAndManyInEachChamber() {
        for vote in [VoteType.yea, .nay] {
            func line(_ chamber: String, _ days: Int) -> String? {
                VoteTimingFormatting.timingLine(after: vote, chamber: chamber, daysBefore: days)
            }
            XCTAssertEqual(line("House", 1), "You voted 1 day before the House did.", "\(vote)")
            XCTAssertEqual(line("Senate", 1), "You voted 1 day before the Senate did.", "\(vote)")
            XCTAssertEqual(line("House", 24), "You voted 24 days before the House did.", "\(vote)")
            XCTAssertEqual(line("Senate", 24), "You voted 24 days before the Senate did.", "\(vote)")
            XCTAssertEqual(line(" senate ", 2), "You voted 2 days before the Senate did.", "\(vote)")
            XCTAssertEqual(line("HOUSE", 300), "You voted 300 days before the House did.", "\(vote)")
        }
    }

    /// The server sends a timing only from 1 day up; a value under that, or a chamber that is neither, prints nothing
    /// rather than a count the app worked out.
    func testNoTimingLineUnderOneDayOrForAnotherChamber() {
        XCTAssertNil(VoteTimingFormatting.timingLine(after: .yea, chamber: "House", daysBefore: 0))
        XCTAssertNil(VoteTimingFormatting.timingLine(after: .nay, chamber: "Senate", daysBefore: -3))
        XCTAssertNil(VoteTimingFormatting.timingLine(after: .yea, chamber: "Joint", daysBefore: 5))
        XCTAssertNil(VoteTimingFormatting.timingLine(after: .nay, chamber: "", daysBefore: 5))
    }

    /// An Abstain row shows no timing line (UX-41, decided 2026-12-04): nothing after an Abstain, in either chamber and
    /// for any count, even when the server sends a timing for it. The row keeps the Abstain's day ("You abstained ·
    /// Oct 3", read "You abstained on October 3.") and neither prints nor reads a timing; a Yea or a Nay on the same
    /// row keeps its timing.
    func testNoTimingLineAfterAnAbstain() {
        for chamber in ["House", "Senate"] {
            for days in [1, 24, 300] {
                XCTAssertNil(VoteTimingFormatting.timingLine(after: .abstain, chamber: chamber, daysBefore: days), "\(chamber) \(days)")
            }
        }

        let timing = RecentAction.VoteTiming(chamber: "Senate", rollCallDate: "2026-10-04", daysBefore: 1)
        let abstained = UpdatesBillRow(item: row(vote: .abstain, timing: timing), vote: .abstain, now: Self.november)
        XCTAssertNil(abstained.timingLine)
        XCTAssertEqual(abstained.voteDay?.printed, "Oct 3", "the day still shows")
        XCTAssertTrue(abstained.accessibilityText.hasSuffix("Passed the Senate, October 27. You abstained on October 3."), abstained.accessibilityText)
        XCTAssertFalse(abstained.accessibilityText.contains("before the"), abstained.accessibilityText)

        let watched = UpdatesBillRow(item: row(vote: .abstain, timing: timing), vote: .abstain, isWatched: true, now: Self.november)
        XCTAssertNil(watched.timingLine)
        XCTAssertTrue(watched.accessibilityText.hasSuffix("You abstained on October 3. Watching."), watched.accessibilityText)

        for vote in [VoteType.yea, .nay] {
            let view = UpdatesBillRow(item: row(vote: vote, timing: timing), vote: vote, now: Self.november)
            XCTAssertEqual(view.timingLine, "You voted 1 day before the Senate did.", "\(vote)")
            XCTAssertTrue(view.accessibilityText.hasSuffix("on October 3. You voted 1 day before the Senate did."), view.accessibilityText)
        }
    }

    /// The row prints the server's timing as it is: the day count is the server's, never one the device counts from
    /// `votedOn` and `rollCallDate` (here they are 24 days apart, the server says 7).
    func testTheRowPrintsTheServersCountAsItIs() {
        let item = row(votedOn: "2026-10-03", timing: .init(chamber: "Senate", rollCallDate: "2026-10-27", daysBefore: 7))
        XCTAssertEqual(UpdatesBillRow(item: item, vote: .yea, now: Self.november).timingLine, "You voted 7 days before the Senate did.")
    }

    /// No timing on a row without one: the vote came the same day or later, or the bill had no roll call in the window.
    func testNoTimingWhenTheServerSendsNone() {
        let item = row(timing: nil)
        let view = UpdatesBillRow(item: item, vote: .yea, now: Self.november)
        XCTAssertNil(view.timingLine)
        XCTAssertEqual(view.voteDay?.printed, "Oct 3", "the day still shows")
        XCTAssertFalse(view.accessibilityText.contains("before the"), view.accessibilityText)
    }

    // MARK: - Only for the server's saved vote

    /// The day and the timing describe the server's `yourVote`: a different vote on this device, one not saved yet, or
    /// one still being sent shows alone, with no day and no timing.
    func testNoDayAndNoTimingWhenTheShownVoteIsNotTheServersSavedVote() {
        XCTAssertTrue(VoteTimingFormatting.describesServerVote(shown: .yea, serverVote: .yea, shownIsUnsaved: false))
        XCTAssertFalse(VoteTimingFormatting.describesServerVote(shown: .nay, serverVote: .yea, shownIsUnsaved: false), "another vote")
        XCTAssertFalse(VoteTimingFormatting.describesServerVote(shown: .yea, serverVote: .yea, shownIsUnsaved: true), "not saved yet")
        XCTAssertFalse(VoteTimingFormatting.describesServerVote(shown: .yea, serverVote: nil, shownIsUnsaved: false), "the server holds none")
        XCTAssertFalse(VoteTimingFormatting.describesServerVote(shown: nil, serverVote: .yea, shownIsUnsaved: false), "no vote shown")
        XCTAssertFalse(VoteTimingFormatting.describesServerVote(shown: .abstain, serverVote: .yea, shownIsUnsaved: false))

        let item = row()
        let saved = UpdatesBillRow(item: item, vote: .yea, now: Self.november)
        XCTAssertEqual(saved.voteDay?.printed, "Oct 3")
        XCTAssertEqual(saved.timingLine, "You voted 24 days before the Senate did.")

        let changed = UpdatesBillRow(item: item, vote: .nay, now: Self.november)
        XCTAssertNil(changed.voteDay)
        XCTAssertNil(changed.timingLine)
        XCTAssertTrue(changed.accessibilityText.hasSuffix("You voted Nay."), changed.accessibilityText)

        let unsaved = UpdatesBillRow(item: item, vote: .yea, isVoteUnsaved: true, now: Self.november)
        XCTAssertNil(unsaved.voteDay)
        XCTAssertNil(unsaved.timingLine)
        XCTAssertTrue(unsaved.accessibilityText.hasSuffix("You voted Yea."), unsaved.accessibilityText)

        let watchedOnly = UpdatesBillRow(item: row(vote: nil, votedOn: nil, timing: nil), vote: nil, isWatched: true, now: Self.november)
        XCTAssertNil(watchedOnly.voteDay)
        XCTAssertNil(watchedOnly.timingLine)
        XCTAssertTrue(watchedOnly.accessibilityText.hasSuffix("Watching."), watchedOnly.accessibilityText)
    }

    /// This device's own vote state decides "not saved yet" (`BillsStore.heldVoteIsUnsaved`): a vote the server
    /// confirmed is saved; one whose write timed out is not, on a bill alone and on either member of a companion pair.
    func testAVoteNotSavedYetOnTheDeviceIsUnsaved() async throws {
        let votes = FakeBillVotesService()
        let (billsStore, voteStore, scope) = await makeCompanionStore(bills: [], groups: [], votes: votes)
        XCTAssertFalse(billsStore.heldVoteIsUnsaved(forBillGUID: "BILLS-119hr77"), "no vote")

        await voteStore.setVote(billId: "BILLS-119hr77", vote: .yea)
        XCTAssertFalse(billsStore.heldVoteIsUnsaved(forBillGUID: "BILLS-119hr77"), "the server stored it")

        votes.setFeedbackError = URLError(.timedOut)
        await voteStore.setVote(billId: "BILLS-119hr88", vote: .yea)
        XCTAssertEqual(voteStore.unsavedVote(for: "BILLS-119hr88"), .yea, "precondition: not saved yet")
        XCTAssertTrue(billsStore.heldVoteIsUnsaved(forBillGUID: "BILLS-119hr88"))
        XCTAssertTrue(billsStore.heldVoteIsUnsaved(forBillGUID: " BILLS-119hr88ih "), "a text-version guid of the bill")
        XCTAssertFalse(billsStore.heldVoteIsUnsaved(forBillGUID: "BILLS-119hr77"), "another bill's vote is still saved")
        await settleBillsCache(scope: scope)

        // A companion pair: the vote went to the House member; the row shows the Senate member.
        let house = "BILLS-119hr900"
        let senate = "BILLS-119s456"
        let group = BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")
        let pairVotes = FakeBillVotesService()
        pairVotes.setFeedbackError = URLError(.timedOut)
        let (pairStore, pairVoteStore, pairScope) = await makeCompanionStore(
            bills: [companionTestBill(house), companionTestBill(senate, status: .passed)],
            groups: [group],
            votes: pairVotes
        )
        XCTAssertFalse(pairStore.heldVoteIsUnsaved(forBillGUID: senate))
        await pairVoteStore.setVote(billId: house, vote: .nay)
        XCTAssertEqual(pairStore.heldVote(forBillGUID: senate), .nay, "precondition: the pair's vote")
        XCTAssertTrue(pairStore.heldVoteIsUnsaved(forBillGUID: senate), "found by companion group")
        XCTAssertTrue(pairStore.heldVoteIsUnsaved(forBillGUID: house))
        await settleBillsCache(scope: pairScope)
    }

    /// A vote whose write is still out is unsaved too, before the server answers (`BillVoteStore.voteWriteOut`): while
    /// it is out it is not yet marked not saved, so the write is the only reason. Found on the member it went to and on
    /// the other member of its companion pair; saved once the server stores it.
    func testAVoteWhoseWriteIsStillOutIsUnsaved() async throws {
        let house = "BILLS-119hr900"
        let senate = "BILLS-119s456"
        let group = BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")
        let votes = FakeBillVotesService()
        let gate = Gate()
        votes.holdSetFeedback = gate
        let started = expectation(description: "the write started")
        votes.onSetFeedback = { _ in started.fulfill() }
        let (store, voteStore, scope) = await makeCompanionStore(
            bills: [companionTestBill(house), companionTestBill(senate, status: .passed)],
            groups: [group],
            votes: votes
        )

        let write = Task { await voteStore.setVote(billId: house, vote: .yea) }
        await fulfillment(of: [started], timeout: 5)
        XCTAssertNotNil(voteStore.voteWriteOut(onAnyOf: [house]), "precondition: the write is out")
        XCTAssertNil(voteStore.unsavedVote(for: house), "precondition: not marked not saved while it is out")
        XCTAssertEqual(store.heldVote(forBillGUID: senate), .yea, "precondition: the pair's vote")
        XCTAssertTrue(store.heldVoteIsUnsaved(forBillGUID: house), "the member it went to")
        XCTAssertTrue(store.heldVoteIsUnsaved(forBillGUID: senate), "the pair's other member")

        gate.open()
        _ = await write.value
        XCTAssertNil(voteStore.voteWriteOut(onAnyOf: [house]))
        XCTAssertFalse(store.heldVoteIsUnsaved(forBillGUID: house), "the server stored it")
        XCTAssertFalse(store.heldVoteIsUnsaved(forBillGUID: senate))
        await settleBillsCache(scope: scope)
    }

    /// A vote this device saved after the list was read is unsaved for that list (`listLoadedAt`): the server now holds
    /// a later day for it and may send no timing, so the list's day and timing no longer describe it, even when it is the
    /// list's vote again (changed and changed back). A vote saved before the list was read is the list's. The two
    /// times are compared; no days are counted.
    func testAVoteSavedAfterTheListWasReadIsUnsavedForThatList() async throws {
        let votes = FakeBillVotesService()
        let (billsStore, voteStore, scope) = await makeCompanionStore(bills: [], groups: [], votes: votes)
        let listRead = Date().addingTimeInterval(-1)
        await voteStore.setVote(billId: "BILLS-119hr77", vote: .nay)
        await voteStore.setVote(billId: "BILLS-119hr77", vote: .yea)
        XCTAssertNil(voteStore.unsavedVote(for: "BILLS-119hr77"), "precondition: the server stored both")
        XCTAssertNil(voteStore.voteWriteOut(onAnyOf: ["BILLS-119hr77"]), "precondition: no write out")
        XCTAssertFalse(billsStore.heldVoteIsUnsaved(forBillGUID: "BILLS-119hr77"), "saved, with no list to compare")
        XCTAssertTrue(billsStore.heldVoteIsUnsaved(forBillGUID: "BILLS-119hr77", listLoadedAt: listRead), "saved after the list")
        XCTAssertTrue(billsStore.heldVoteIsUnsaved(forBillGUID: "BILLS-119hr77ih", listLoadedAt: listRead), "a text-version guid")
        let listReadAgain = Date().addingTimeInterval(1)
        XCTAssertFalse(billsStore.heldVoteIsUnsaved(forBillGUID: "BILLS-119hr77", listLoadedAt: listReadAgain), "saved before the list")
        XCTAssertFalse(billsStore.heldVoteIsUnsaved(forBillGUID: "BILLS-119hr88", listLoadedAt: listRead), "no vote on another bill")
        await settleBillsCache(scope: scope)

        // A companion pair: the vote went to the House member; the row shows the Senate member.
        let house = "BILLS-119hr900"
        let senate = "BILLS-119s456"
        let group = BillCompanionGroup(primaryGuid: house, memberGuids: [house, senate], relationship: "identical")
        let (pairStore, pairVoteStore, pairScope) = await makeCompanionStore(
            bills: [companionTestBill(house), companionTestBill(senate, status: .passed)],
            groups: [group],
            votes: FakeBillVotesService()
        )
        let pairListRead = Date().addingTimeInterval(-1)
        await pairVoteStore.setVote(billId: house, vote: .nay)
        XCTAssertTrue(pairStore.heldVoteIsUnsaved(forBillGUID: senate, listLoadedAt: pairListRead), "found by companion group")
        XCTAssertTrue(pairStore.heldVoteIsUnsaved(forBillGUID: house, listLoadedAt: pairListRead))
        XCTAssertFalse(pairStore.heldVoteIsUnsaved(forBillGUID: senate, listLoadedAt: Date().addingTimeInterval(1)))
        await settleBillsCache(scope: pairScope)
    }

    // MARK: - The caption and the spoken forms

    /// The approved captions, and how VoiceOver reads each: the vote with its day, Abstain in the ballot stamp's
    /// words, Watching after the day (approved 2026-11-26), and the forms without a day as Updates printed them before.
    func testTheCaptionsAndTheirSpokenForms() throws {
        let day = VoteTimingFormatting.Line(printed: "Oct 3", spoken: "October 3")
        func caption(_ vote: VoteType?, _ day: VoteTimingFormatting.Line?, watched: Bool = false) -> VoteTimingFormatting.Line? {
            VoteTimingFormatting.caption(vote: vote, day: day, isWatched: watched, watchingWord: UpdatesBillRow.watchingWord)
        }
        XCTAssertEqual(caption(.yea, day), .init(printed: "You voted Yea\u{00A0}· Oct\u{00A0}3", spoken: "You voted Yea on October 3."))
        XCTAssertEqual(caption(.nay, day), .init(printed: "You voted Nay\u{00A0}· Oct\u{00A0}3", spoken: "You voted Nay on October 3."))
        XCTAssertEqual(caption(.abstain, day), .init(printed: "You abstained\u{00A0}· Oct\u{00A0}3", spoken: "You abstained on October 3."))
        XCTAssertEqual(
            caption(.yea, day, watched: true),
            .init(printed: "You voted Yea\u{00A0}· Oct\u{00A0}3\u{00A0}· Watching", spoken: "You voted Yea on October 3. Watching.")
        )
        XCTAssertEqual(caption(.yea, nil), .init(printed: "You voted Yea", spoken: "You voted Yea."))
        XCTAssertEqual(
            caption(.yea, nil, watched: true),
            .init(printed: "You voted Yea\u{00A0}· Watching", spoken: "You voted Yea. Watching.")
        )
        XCTAssertEqual(caption(nil, day, watched: true), .init(printed: "Watching", spoken: "Watching."), "a day without a vote prints nothing")
        XCTAssertNil(caption(nil, nil))

        XCTAssertEqual(
            UpdatesBillRow.caption(vote: .yea, isWatched: true, voteDay: day)?.printed,
            "You voted Yea\u{00A0}· Oct\u{00A0}3\u{00A0}· Watching"
        )
        XCTAssertEqual(UpdatesBillRow.caption(vote: .yea, isWatched: true)?.printed, "You voted Yea\u{00A0}· Watching", "#29's words")

        // The printed day and the dot before each part keep their spaces from breaking, so a wrapped caption keeps
        // "Oct 26" and "Dec 30, 2025" whole and never starts a line with the dot; VoiceOver reads plain words.
        let year = VoteTimingFormatting.Line(printed: "Dec 30, 2025", spoken: "December 30, 2025")
        let printed = try XCTUnwrap(caption(.abstain, year, watched: true))
        XCTAssertEqual(printed.printed, "You abstained\u{00A0}· Dec\u{00A0}30,\u{00A0}2025\u{00A0}· Watching")
        XCTAssertEqual(printed.printed.replacingOccurrences(of: "\u{00A0}", with: " "), "You abstained · Dec 30, 2025 · Watching")
        XCTAssertEqual(printed.spoken, "You abstained on December 30, 2025. Watching.")
        XCTAssertFalse(printed.spoken.contains("\u{00A0}"), printed.spoken)
    }

    /// The row's VoiceOver label ends with the approved reading: "You voted Yea on October 3. You voted 24 days before
    /// the House did." (and the same for a Nay); watched, "Watching." comes between them, in the order the lines are
    /// printed. An Abstain reads "You abstained on October 3." (approved 2026-12-04) and no timing (decided 2026-12-04).
    func testTheRowsSpokenForm() {
        let house = row(timing: .init(chamber: "House", rollCallDate: "2026-10-27", daysBefore: 24))
        XCTAssertTrue(
            UpdatesBillRow(item: house, vote: .yea, now: Self.november).accessibilityText
                .hasSuffix("Passed the Senate, October 27. You voted Yea on October 3. You voted 24 days before the House did."),
            UpdatesBillRow(item: house, vote: .yea, now: Self.november).accessibilityText
        )
        XCTAssertTrue(
            UpdatesBillRow(item: house, vote: .yea, isWatched: true, now: Self.november).accessibilityText
                .hasSuffix("You voted Yea on October 3. Watching. You voted 24 days before the House did.")
        )
        let nay = row(vote: .nay, timing: .init(chamber: "House", rollCallDate: "2026-10-27", daysBefore: 24))
        XCTAssertTrue(
            UpdatesBillRow(item: nay, vote: .nay, now: Self.november).accessibilityText
                .hasSuffix("Passed the Senate, October 27. You voted Nay on October 3. You voted 24 days before the House did.")
        )
        let abstained = row(vote: .abstain, timing: .init(chamber: "Senate", rollCallDate: "2026-10-04", daysBefore: 1))
        let spoken = UpdatesBillRow(item: abstained, vote: .abstain, now: Self.november).accessibilityText
        XCTAssertTrue(spoken.hasSuffix("Passed the Senate, October 27. You abstained on October 3."), spoken)
    }

    // MARK: - The printed day

    /// The day in the reader's region, from the server's YYYY-MM-DD only; anything else prints no day.
    func testTheVoteDayInTheReadersRegion() {
        XCTAssertEqual(VoteTimingFormatting.voteDay("2026-10-03", now: Self.november, locale: us), .init(printed: "Oct 3", spoken: "October 3"))
        XCTAssertEqual(VoteTimingFormatting.voteDay(" 2026-10-03 ", now: Self.november, locale: us)?.printed, "Oct 3")
        XCTAssertEqual(VoteTimingFormatting.voteDay("2026-10-03", now: Self.november, locale: Locale(identifier: "en_GB"))?.printed, "3 Oct")
        for bad in [nil, "", "Oct 3", "2026-10-3", "2026-13-01", "2026-02-30", "2026-10-03T12:00:00Z", "20261003xx", "２０２６-10-03"] {
            XCTAssertNil(VoteTimingFormatting.voteDay(bad, now: Self.november, locale: us), "\(bad ?? "nil")")
        }
    }

    /// A vote day in another year than the current Eastern year prints its year, printed and spoken.
    func testAVoteDayInAnotherYearPrintsTheYear() {
        let february = Self.date("2027-02-01T17:00:00Z")
        XCTAssertEqual(
            VoteTimingFormatting.voteDay("2026-10-03", now: february, locale: us),
            .init(printed: "Oct 3, 2026", spoken: "October 3, 2026")
        )
        XCTAssertEqual(VoteTimingFormatting.voteDay("2027-01-15", now: february, locale: us)?.printed, "Jan 15")
        XCTAssertEqual(VoteTimingFormatting.voteDay("2025-12-30", now: Self.november, locale: us)?.printed, "Dec 30, 2025")

        let item = row(votedOn: "2025-12-30")
        XCTAssertTrue(
            UpdatesBillRow(item: item, vote: .yea, now: Self.november).accessibilityText.contains("You voted Yea on December 30, 2025."),
            UpdatesBillRow(item: item, vote: .yea, now: Self.november).accessibilityText
        )
    }

    /// The year turns at Eastern midnight, not UTC's or the device's: at 11:59 PM Eastern on December 31 (already
    /// January 1 in UTC) a December 31 vote is this year's; from midnight Eastern it prints its year. The same with the
    /// device in Tokyo (already 2027 at 11:59 PM Eastern) and in Honolulu (still 2026 at midnight Eastern).
    func testTheYearTurnsAtEasternMidnight() throws {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        let lastMinute = Self.date("2027-01-01T04:59:00Z")
        let midnight = Self.date("2027-01-01T05:00:00Z")
        for zone in ["America/New_York", "Asia/Tokyo", "Pacific/Honolulu"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
            XCTAssertEqual(VoteTimingFormatting.voteDay("2026-12-31", now: lastMinute, locale: us)?.printed, "Dec 31", zone)
            XCTAssertEqual(VoteTimingFormatting.voteDay("2026-12-31", now: midnight, locale: us)?.printed, "Dec 31, 2026", zone)
            XCTAssertEqual(VoteTimingFormatting.voteDay("2027-01-01", now: lastMinute, locale: us)?.printed, "Jan 1, 2027", zone)
            XCTAssertEqual(VoteTimingFormatting.voteDay("2027-01-01", now: midnight, locale: us)?.printed, "Jan 1", zone)
        }
    }

    /// The printed day is the server's calendar day as it is: no device time zone moves it, at either side of Eastern
    /// midnight, and not in a week with a clock change (the US clocks went back on November 1 and forward on March 8,
    /// 2026).
    func testTheDayDoesNotMoveWithTheDeviceTimeZoneOrAClockChange() throws {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        let zones = ["America/New_York", "Pacific/Honolulu", "America/Los_Angeles", "Europe/London", "Asia/Tokyo", "Pacific/Kiritimati"]
        let days: [(String, String)] = [
            ("2026-10-31", "Oct 31"), ("2026-11-01", "Nov 1"), ("2026-11-02", "Nov 2"), ("2026-11-07", "Nov 7"),
            ("2026-03-07", "Mar 7"), ("2026-03-08", "Mar 8"), ("2026-03-09", "Mar 9")
        ]
        let nows = [
            Self.date("2026-11-02T04:59:00Z"), // 11:59 PM EST on November 1, the night the clocks went back
            Self.date("2026-11-02T05:00:00Z"), // midnight EST, November 2
            Self.date("2026-03-09T03:59:00Z"), // 11:59 PM EDT on March 8, the night after the clocks went forward
            Self.date("2026-03-09T04:00:00Z") // midnight EDT, March 9
        ]
        for zone in zones {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: zone))
            for now in nows {
                for (raw, printed) in days {
                    XCTAssertEqual(VoteTimingFormatting.voteDay(raw, now: now, locale: us)?.printed, printed, "\(raw) in \(zone) at \(now)")
                }
            }
            let item = row(votedOn: "2026-11-01")
            XCTAssertEqual(UpdatesBillRow(item: item, vote: .yea, now: nows[0]).voteDay?.spoken, "November 1", zone)
        }
    }
}
