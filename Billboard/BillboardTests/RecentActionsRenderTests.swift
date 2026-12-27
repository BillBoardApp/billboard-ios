import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// Updates' Recent actions (UX-35) as drawn: `UpdatesBillRow` at the default size, in dark and at AX5 on a 375 pt
/// phone; its docket line (an older bill's Congress, the outcome stamps and the ended stamp, never NEW or UPDATED);
/// the action on the other member of a companion pair; the caption with the reader's vote, the day they voted and
/// Watching, and the line saying how long before the roll call they voted (UX-41 concept 2), in ink 2 for every vote;
/// one VoiceOver element with the full text; the section's loading, NOTHING YET and COULDN'T LOAD states in the real
/// `NotificationsView`; and Clear, Clear all and the seen rows run through it. Each image is attached for review. No
/// network, no credentials, no baselines.
@MainActor
final class RecentActionsRenderTests: XCTestCase {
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

    /// Noon Eastern on November 25, 2026: the rows' "today" in the 119th Congress.
    private static let november = ISO8601DateFormatter().date(from: "2026-11-25T17:00:00Z")!
    /// The 119th Congress ends at noon Eastern on January 3, 2027 (17:00 UTC).
    private static let beforeNoon = ISO8601DateFormatter().date(from: "2027-01-03T16:59:00Z")!
    private static let noon = ISO8601DateFormatter().date(from: "2027-01-03T17:00:00Z")!

    private static let longTitle = "Medicare Prescription Drug Price Negotiation Improvement and Transparency Act, with the Rural Pharmacy Access and Community Health Center Modernization Amendments of 2026"
    private static let longText = "Read twice and referred to the Committee on Finance, then reported with an amendment in the nature of a substitute, placed on the Senate Legislative Calendar under General Orders, and scheduled for consideration after the motion to proceed was agreed to by unanimous consent"

    private func row(
        _ id: String = "r1",
        guid: String = "BILLS-119hr77",
        number: String = "H.R. 77",
        type: String = "hr",
        congress: Int? = 119,
        title: String = "Rural Broadband Access Act",
        status: BillStatus? = .passed,
        vetoed: Bool = false,
        date: String = "2026-11-19",
        text: String = "Passed the House",
        actionGuid: String? = nil,
        actionNumber: String? = nil,
        vote: VoteType? = nil,
        votedOn: String? = nil,
        timing: RecentAction.VoteTiming? = nil
    ) -> RecentAction {
        RecentAction(
            id: id,
            billGuid: guid,
            officialNumber: number,
            congress: congress,
            billType: type,
            title: title,
            billStatus: status,
            vetoed: vetoed,
            action: .init(date: date, text: text, billGuid: actionGuid ?? guid, officialNumber: actionNumber ?? number),
            yourVote: vote,
            votedOn: votedOn,
            voteTiming: timing,
            watched: false
        )
    }

    private var otherMember: RecentAction {
        row(date: "2026-11-21", text: "Failed in the Senate", actionGuid: "BILLS-119s50", actionNumber: "S. 50")
    }

    // MARK: - The row

    /// Rows as they stack, at the default size, in dark and at AX5 on a 375 pt phone: the backend fixture's three rows
    /// (Passed with a vote and a watch, a New bill only watched, a vetoed joint resolution with an Abstain), the action
    /// on the other member, a long row and an ended bill.
    func testRowsRenderAtTheDefaultSizeInDarkAndAtAX5() throws {
        let fixture = try RecentActionsStoreTests.decodedFixture()
        let long = row("long", guid: "BILLS-119s88", number: "S. 88", type: "s", title: Self.longTitle, status: .new, text: Self.longText)
        let ended = row("ended", guid: "BILLS-119hr12", number: "H.R. 12", status: .updated, date: "2026-12-18", text: "Referred to the Subcommittee on Energy")
        for variant in Self.variants {
            let view = VStack(alignment: .leading, spacing: 0) {
                SectionHeader(NotificationsView.recentActionsTitle, trailing: .button(NotificationsView.clearAllTitle) {})
                UpdatesSectionHint(text: NotificationsView.recentActionsHint)
                    .padding(.top, BillboardStyle.Space.s)
                UpdatesBillRow(item: fixture[0], vote: .yea, isWatched: true, now: Self.november)
                UpdatesBillRow(item: fixture[1], vote: nil, isWatched: true, now: Self.november)
                UpdatesBillRow(item: fixture[2], vote: .abstain, isWatched: false, now: Self.november)
                UpdatesBillRow(item: otherMember, vote: .nay, isWatched: true, now: Self.november)
                UpdatesBillRow(item: long, vote: nil, isWatched: true, now: Self.november)
                UpdatesBillRow(item: ended, vote: .yea, isWatched: false, now: Self.noon)
            }
            let image = try render(listPage(view), variant: variant)
            attach(image, name: "recent-actions-rows-\(variant.name)")
            XCTAssertGreaterThan(image.height, 600, variant.name)
        }
    }

    /// The rows that carry their own passage days, before any bill list loads: PASSED HOUSE, PASSED SENATE and, with
    /// both days, plain PASSED, on Updates rows and a member's Their bills rows.
    func testRowsWithTheirOwnPassageDaysDrawTheChamber() throws {
        let store = BillsStore(bills: [], service: FakeBillsService(), preferencesService: FakePreferencesService())
        var house = row(date: "2026-11-19", text: "Received in the Senate")
        house.passedHouseOn = "2026-11-19"
        var senate = row("senate", guid: "BILLS-119s88", number: "S. 88", type: "s", date: "2026-11-20", text: "Received in the House")
        senate.passedSenateOn = "2026-11-20"
        var both = row("both", guid: "BILLS-119hr12", number: "H.R. 12", date: "2026-11-21", text: "Presented to President")
        both.passedHouseOn = "2026-11-18"
        both.passedSenateOn = "2026-11-20"
        let rows = [house, senate, both]
        let chambers = rows.map {
            store.oneChamberPassage(forGUID: $0.billGuid, typeCode: $0.billType, passedHouseOn: $0.passedHouseOn, passedSenateOn: $0.passedSenateOn)
        }
        XCTAssertEqual(chambers, [.house, .senate, nil])
        let theirs = MemberRecordBill(
            guid: "BILLS-119hr12", congress: 119, typeCode: "hr", number: "H.R. 12",
            title: "Extends a school meals program", status: .passed, vetoed: false, passedHouseOn: "2026-11-18"
        )
        for variant in Self.variants + [Variant(scheme: .dark, size: .accessibility5, width: 375)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(zip(rows, chambers)), id: \.0.id) { item, chamber in
                    UpdatesBillRow(item: item, vote: .yea, passedChamber: chamber, now: Self.november)
                }
                CongressMemberRecordBillRow(bill: theirs, now: Self.november, passedChamber: .house)
                    .padding(.vertical, 10)
            }
            let image = try render(listPage(view), variant: variant)
            attach(image, name: "passage-days-rows-\(variant.name)")
            XCTAssertGreaterThan(image.height, 300, variant.name)
        }
    }

    /// The Updates tab hands a row's own passage days to the store, so a bill only the House passed says so while the
    /// store holds no bill at all.
    func testUpdatesNamesTheChamberFromTheRowsOwnDays() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        var item = row(date: "2026-11-19", text: "Received in the Senate")
        item.passedHouseOn = "2026-11-19"
        let (store, service) = try await recentActions(.loading)
        service.result = .success([item])
        await store.refresh()
        let size = CGSize(width: scene.screen.bounds.width, height: 1200)
        let host = AccessibilityTreeText.Host(updatesTab(store), size: size, settle: 0.5, scene: scene)
        defer { host.close() }
        let text = host.text()
        XCTAssertTrue(text.contains("Rural Broadband Access Act. House bill 77. Passed the House. Received in the Senate"), text)
    }

    /// No line limits at accessibility sizes (spec 2.5): at AX5 the row is at least as tall as its title and action
    /// set in full, while at the default size the 2-line title and 3-line action cut the same words short.
    func testTheRowWrapsInFullAtAX5() throws {
        let width = 375 - 2 * UpdatesLayout.gutter
        let long = row(guid: "BILLS-119s88", number: "S. 88", type: "s", title: Self.longTitle, text: Self.longText)
        for size in [DynamicTypeSize.large, .accessibility5] {
            let full = try height(of: Text(Self.longTitle).textRole(.name), width: width, size: size)
                + height(of: Text(Self.longText).textRole(.body), width: width, size: size)
            let rowHeight = try height(of: UpdatesBillRow(item: long, vote: .yea, now: Self.november), width: width, size: size)
            if size == .accessibility5 {
                XCTAssertGreaterThanOrEqual(rowHeight, full, "at AX5 the title and action wrap in full")
            } else {
                XCTAssertLessThan(rowHeight, full, "at the default size the line limits apply")
            }
        }
    }

    /// The docket line stamps an outcome (Passed, Failed, Became law, Vetoed) or a bill whose Congress ended (REL-46
    /// A1), never NEW or UPDATED, and prints an older bill's Congress.
    func testTheDocketLineStampsOutcomesAndTheEndedCongress() {
        func docket(_ item: RecentAction, at now: Date? = nil) -> String {
            UpdatesBillRow(item: item, now: now ?? Self.november).docketLine.accessibilityText
        }
        XCTAssertEqual(docket(row(status: .passed)), "House bill 77. Passed.")
        XCTAssertEqual(docket(row(status: .failed)), "House bill 77. Failed.")
        XCTAssertEqual(docket(row(status: .finalized)), "House bill 77. Became law.")
        XCTAssertEqual(docket(row(status: .passed, vetoed: true)), "House bill 77. Vetoed.")
        XCTAssertEqual(docket(row(status: .failed, vetoed: true)), "House bill 77. Vetoed.")
        XCTAssertEqual(docket(row(status: .new)), "House bill 77.", "no NEW stamp")
        XCTAssertEqual(docket(row(status: .updated)), "House bill 77.", "no UPDATED stamp")
        XCTAssertEqual(docket(row(status: nil)), "House bill 77.")

        // The 119th Congress ends at noon Eastern on January 3, 2027.
        let updated = row(guid: "BILLS-119hr12", number: "H.R. 12", status: .updated)
        XCTAssertEqual(docket(updated, at: Self.beforeNoon), "House bill 12.")
        XCTAssertEqual(docket(updated, at: Self.noon), "House bill 12, 119th Congress. Ended with the 119th Congress.")
        XCTAssertEqual(docket(row(status: .passed), at: Self.noon), "House bill 77, 119th Congress. Passed.", "an outcome stands over the ended stamp")
        XCTAssertEqual(docket(row(status: .passed), at: Self.beforeNoon), "House bill 77. Passed.")
        XCTAssertEqual(row(status: .updated).olderCongressTag(at: Self.noon), "119th")
        XCTAssertNil(row(status: .updated).olderCongressTag(at: Self.beforeNoon))
        XCTAssertEqual(updated.endedCongress(at: Self.noon), 119)
        XCTAssertNil(row(status: .passed, vetoed: true).endedCongress(at: Self.noon), "a veto is an outcome")
    }

    /// The approved other-member form, kept in one place: "S. 50: Failed in the Senate", read "Senate bill 50: Failed
    /// in the Senate".
    func testTheOtherMemberIsNamedBesideTheAction() {
        let named = UpdatesBillRow(item: otherMember, now: Self.november)
        XCTAssertEqual(named.actionText.printed, "S. 50: Failed in the Senate")
        XCTAssertEqual(named.accessibilityText, "Rural Broadband Access Act. House bill 77. Passed. Senate bill 50: Failed in the Senate, November 21.")
        XCTAssertEqual(UpdatesBillRow.otherMemberAction(number: "S. 50", text: "Failed in the Senate").spoken, "Senate bill 50: Failed in the Senate")

        let own = UpdatesBillRow(item: row(), now: Self.november)
        XCTAssertEqual(own.actionText.printed, "Passed the House", "the row's own bill is not named again")

        let host = AccessibilityTreeText.Host(VStack { named })
        defer { host.close() }
        XCTAssertTrue(host.text().contains("Senate bill 50: Failed in the Senate"), host.text())
    }

    /// VoiceOver reads the row as one element: the title, the docket line, what happened with its date, then the
    /// reader's vote with the day they voted, Watching, and how long before the roll call they voted (UX-41 concept 2).
    func testTheVoiceOverLabel() throws {
        let fixture = try RecentActionsStoreTests.decodedFixture()
        XCTAssertEqual(
            UpdatesBillRow(item: fixture[0], vote: .yea, isWatched: false, now: Self.november).accessibilityText,
            "Rural Broadband Access Act. House bill 77. Passed. Passed the House, November 19. You voted Yea on October 26. "
                + "You voted 24 days before the House did."
        )
        XCTAssertEqual(
            UpdatesBillRow(item: fixture[0], vote: .yea, isWatched: true, now: Self.november).accessibilityText,
            "Rural Broadband Access Act. House bill 77. Passed. Passed the House, November 19. You voted Yea on October 26. "
                + "Watching. You voted 24 days before the House did."
        )
        XCTAssertEqual(
            UpdatesBillRow(item: fixture[0], vote: .yea, isVoteUnsaved: true, isWatched: true, now: Self.november).accessibilityText,
            "Rural Broadband Access Act. House bill 77. Passed. Passed the House, November 19. You voted Yea. Watching.",
            "a vote not saved yet shows alone"
        )
        XCTAssertEqual(
            UpdatesBillRow(item: fixture[1], vote: nil, isWatched: true, now: Self.november).accessibilityText,
            "Adds Reporting Rules for Federal Grant Programs. Senate bill 570. Committee on Homeland Security and Governmental Affairs. Hearings held, November 12. Watching."
        )
        XCTAssertEqual(
            UpdatesBillRow(item: fixture[2], vote: .abstain, isWatched: false, now: Self.november).accessibilityText,
            "Ends a Federal Rule on Water Permits. House joint resolution 140. Vetoed. Vetoed by President, November 5. You abstained "
                + "on October 30."
        )

        let host = AccessibilityTreeText.Host(VStack { UpdatesBillRow(item: fixture[0], vote: .nay, isWatched: true, now: Self.november) })
        defer { host.close() }
        let elements = host.elements()
        XCTAssertEqual(elements.count, 1, "one element: \(elements.map(\.label))")
        XCTAssertEqual(elements.first?.label, "Rural Broadband Access Act. House bill 77. Passed. Passed the House, November 19. You voted Nay. Watching.")

        // A long title and action, cut short on screen at the default size (`testTheRowWrapsInFullAtAX5`), are read
        // in full.
        let long = row("long", guid: "BILLS-119s88", number: "S. 88", type: "s", title: Self.longTitle, status: .new, text: Self.longText)
        let spoken = AccessibilityTreeText.text(of: VStack {
            UpdatesBillRow(item: long, vote: .yea, now: Self.november)
        }.environment(\.dynamicTypeSize, .large))
        XCTAssertTrue(spoken.contains(Self.longTitle), spoken)
        XCTAssertTrue(spoken.contains(Self.longText), spoken)
    }

    /// The caption: the ballot stamp's words, "Watching", or both with a middle dot; nothing with neither. Without a
    /// day of the vote it reads as #29 made it; the space before the dot does not break, so a wrapped caption never
    /// starts a line with it.
    func testTheCaption() {
        XCTAssertEqual(UpdatesBillRow.caption(vote: .yea, isWatched: false)?.printed, "You voted Yea")
        XCTAssertEqual(UpdatesBillRow.caption(vote: .nay, isWatched: false)?.printed, "You voted Nay")
        XCTAssertEqual(UpdatesBillRow.caption(vote: .abstain, isWatched: false)?.printed, "You abstained")
        XCTAssertEqual(UpdatesBillRow.caption(vote: nil, isWatched: true)?.printed, "Watching")
        XCTAssertEqual(UpdatesBillRow.caption(vote: .yea, isWatched: true)?.printed, "You voted Yea\u{00A0}· Watching")
        XCTAssertEqual(UpdatesBillRow.caption(vote: .yea, isWatched: true)?.spoken, "You voted Yea. Watching.")
        XCTAssertNil(UpdatesBillRow.caption(vote: nil, isWatched: false))
    }

    // MARK: - Closing the loop (UX-41 concept 2)

    /// A row with a vote and the timing, with a vote and no timing, with an Abstain the server sent a timing for (its
    /// day, no timing: decided 2026-12-04), with a vote the server does not hold (no day, no timing), with a vote not
    /// saved yet, and watched only, as they stack at the default size, in dark and at AX5. The day and the timing are
    /// printed under the action in the caption's face; VoiceOver reads each row as one element, the timing last.
    func testTheVoteLoopRowsWithAndWithoutAVoteAndTiming() throws {
        let timing = RecentAction.VoteTiming(chamber: "House", rollCallDate: "2026-11-19", daysBefore: 24)
        let withTiming = row("t", vote: .yea, votedOn: "2026-10-26", timing: timing)
        let oneDay = row(
            "d", guid: "BILLS-119s88", number: "S. 88", type: "s", status: .failed, text: "Failed of passage in the Senate",
            vote: .nay, votedOn: "2026-11-18", timing: .init(chamber: "Senate", rollCallDate: "2026-11-19", daysBefore: 1)
        )
        let noTiming = row("n", guid: "BILLS-119hjres140", number: "H.J.Res. 140", type: "hjres", vote: .abstain, votedOn: "2025-12-30")
        let abstainTimed = row("a", guid: "BILLS-119hr90", number: "H.R. 90", type: "hr", vote: .abstain, votedOn: "2026-10-30", timing: timing)
        let watchedOnly = row("w", guid: "BILLS-119s570", number: "S. 570", type: "s", status: .new)
        let rows: [(RecentAction, VoteType?, Bool, Bool, String)] = [
            (withTiming, .yea, false, true, "You voted Yea on October 26. Watching. You voted 24 days before the House did."),
            (oneDay, .nay, false, false, "You voted Nay on November 18. You voted 1 day before the Senate did."),
            (noTiming, .abstain, false, false, "You abstained on December 30, 2025."),
            (abstainTimed, .abstain, false, false, "Passed the House, November 19. You abstained on October 30."),
            (withTiming, .nay, false, false, "Passed the House, November 19. You voted Nay."),
            (withTiming, .yea, true, false, "Passed the House, November 19. You voted Yea."),
            (watchedOnly, nil, false, true, "Passed the House, November 19. Watching.")
        ]
        for (item, vote, unsaved, watched, ending) in rows {
            let view = UpdatesBillRow(item: item, vote: vote, isVoteUnsaved: unsaved, isWatched: watched, now: Self.november)
            XCTAssertTrue(view.accessibilityText.hasSuffix(ending), "\(view.accessibilityText) ends: \(ending)")
            let host = AccessibilityTreeText.Host(VStack { view })
            let elements = host.elements()
            host.close()
            XCTAssertEqual(elements.count, 1, "one element: \(elements.map(\.label))")
            XCTAssertEqual(elements.first?.label, view.accessibilityText)
        }

        for variant in Self.variants {
            let view = VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, entry in
                    UpdatesBillRow(item: entry.0, vote: entry.1, isVoteUnsaved: entry.2, isWatched: entry.3, now: Self.november)
                }
            }
            let image = try render(listPage(view), variant: variant)
            attach(image, name: "recent-actions-vote-loop-\(variant.name)")
            XCTAssertGreaterThan(image.height, 500, variant.name)
        }

        // The day and the timing add lines under the action: a row with both is taller than the same row without.
        let width = 375 - 2 * UpdatesLayout.gutter
        for size in [DynamicTypeSize.large, .accessibility5] {
            let full = try height(of: UpdatesBillRow(item: withTiming, vote: .yea, now: Self.november), width: width, size: size)
            let alone = try height(of: UpdatesBillRow(item: withTiming, vote: .nay, now: Self.november), width: width, size: size)
            XCTAssertGreaterThan(full, alone, "the timing line at \(size)")
        }

        // The server's timing prints a line under a Yea's or a Nay's caption, and none under an Abstain's: the same
        // row with the timing is taller than without it after a Yea or a Nay, and as tall after an Abstain.
        for size in [DynamicTypeSize.large, .accessibility5] {
            for vote in [VoteType.yea, .nay, .abstain] {
                let timed = row("v", vote: vote, votedOn: "2026-10-26", timing: timing)
                let untimed = row("v", vote: vote, votedOn: "2026-10-26")
                let withLine = try height(of: UpdatesBillRow(item: timed, vote: vote, now: Self.november), width: width, size: size)
                let without = try height(of: UpdatesBillRow(item: untimed, vote: vote, now: Self.november), width: width, size: size)
                if vote == .abstain {
                    XCTAssertEqual(withLine, without, "no timing line after an Abstain at \(size)")
                    XCTAssertNil(UpdatesBillRow(item: timed, vote: vote, now: Self.november).timingLine)
                } else {
                    XCTAssertGreaterThan(withLine, without, "the timing line after a \(vote) at \(size)")
                }
            }
        }
    }

    /// The same look for every vote and every outcome: the caption and the timing line are ink 2, so no pixel of a row
    /// takes a vote colour, whether the reader voted Yea or Nay and whether the bill passed or failed.
    func testTheVoteLoopLinesTakeNoVoteColour() throws {
        let timing = RecentAction.VoteTiming(chamber: "House", rollCallDate: "2026-11-19", daysBefore: 24)
        for variant in Self.variants {
            let dark = variant.scheme == .dark
            let voteColours = [BillboardPalette.voteYea, BillboardPalette.voteNay].map { $0.resolved(dark: dark) }
            for vote in [VoteType.yea, .nay] {
                for status in [BillStatus.updated, .new] {
                    // No outcome stamp on the docket line, whose stamps carry their own colours.
                    let item = row(status: status, text: "Failed of passage in the House", vote: vote, votedOn: "2026-10-26", timing: timing)
                    let image = try render(listPage(UpdatesBillRow(item: item, vote: vote, isWatched: true, now: Self.november)), variant: variant)
                    let closest = try closestDistance(in: image, to: voteColours.map { ($0.red, $0.green, $0.blue) })
                    XCTAssertGreaterThan(closest, 0.12, "a vote colour in the \(vote) row (\(status), \(variant.name))")
                }
            }
        }
    }

    /// Through the real Updates tab: the row prints the server's day and timing for the vote it holds, and leaves them
    /// out once this device holds that vote unsaved (the write timed out), so the row says only "You voted Yea." The
    /// list is read again after the vote, so only its not being saved leaves them out.
    func testUpdatesLeavesTheDayAndTimingOutForAVoteNotSavedYet() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let size = CGSize(width: scene.screen.bounds.width, height: 1200)
        let store = try await recentActions(.rows).store
        let votes = FakeBillVotesService()
        let (billsStore, voteStore, billsScope) = await makeCompanionStore(bills: [], groups: [], votes: votes)

        // The tab's clock is the device's, so the day may carry its year: the checks leave it out.
        let savedText = updatesText(store, bills: (billsStore, voteStore), size: size, scene: scene)
        XCTAssertTrue(savedText.contains("You voted Yea on October 26"), savedText)
        XCTAssertTrue(savedText.contains("Watching. You voted 24 days before the House did."), savedText)

        votes.setFeedbackError = URLError(.timedOut)
        await voteStore.setVote(billId: "BILLS-119hr77", vote: .yea)
        XCTAssertEqual(voteStore.unsavedVote(for: "BILLS-119hr77"), .yea, "precondition: the same Yea, not saved yet")
        await store.refresh()
        let listRead = try XCTUnwrap(store.lastLoadedAt)
        let votedAt = try XCTUnwrap(voteStore.heldVoteDate(for: "BILLS-119hr77"))
        XCTAssertGreaterThan(listRead, votedAt, "precondition: the list was read after the vote")
        let unsavedText = updatesText(store, bills: (billsStore, voteStore), size: size, scene: scene)
        XCTAssertTrue(unsavedText.contains("You voted Yea. Watching."), unsavedText)
        XCTAssertFalse(unsavedText.contains("October 26"), unsavedText)
        XCTAssertFalse(unsavedText.contains("before the House did"), unsavedText)
        await settleBillsCache(scope: billsScope)
    }

    /// Through the real Updates tab: a vote saved on this device after the list was read leaves the day and the timing
    /// out, even when it is the list's vote again (Nay by mistake, then Yea, both stored): the server now holds a later
    /// day and may send no timing. Once the list is read again, the row prints what the server sends.
    func testUpdatesLeavesTheDayAndTimingOutForAVoteSavedAfterTheListWasRead() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let size = CGSize(width: scene.screen.bounds.width, height: 1200)
        let store = try await recentActions(.rows).store
        let (billsStore, voteStore, billsScope) = await makeCompanionStore(bills: [], groups: [], votes: FakeBillVotesService())

        await voteStore.setVote(billId: "BILLS-119hr77", vote: .nay)
        await voteStore.setVote(billId: "BILLS-119hr77", vote: .yea)
        XCTAssertEqual(billsStore.heldVote(forBillGUID: "BILLS-119hr77"), .yea, "precondition: the list's vote again")
        XCTAssertNil(voteStore.unsavedVote(for: "BILLS-119hr77"), "precondition: stored")
        XCTAssertNil(voteStore.voteWriteOut(onAnyOf: ["BILLS-119hr77"]), "precondition: no write out")
        let listRead = try XCTUnwrap(store.lastLoadedAt)
        let votedAt = try XCTUnwrap(voteStore.heldVoteDate(for: "BILLS-119hr77"))
        XCTAssertLessThan(listRead, votedAt, "precondition: the vote was saved after the list was read")
        let changedText = updatesText(store, bills: (billsStore, voteStore), size: size, scene: scene)
        XCTAssertTrue(changedText.contains("You voted Yea. Watching."), changedText)
        XCTAssertFalse(changedText.contains("October 26"), changedText)
        XCTAssertFalse(changedText.contains("before the House did"), changedText)

        await store.refresh()
        let readAgainText = updatesText(store, bills: (billsStore, voteStore), size: size, scene: scene)
        XCTAssertTrue(readAgainText.contains("You voted Yea on October 26"), readAgainText)
        XCTAssertTrue(readAgainText.contains("Watching. You voted 24 days before the House did."), readAgainText)
        await settleBillsCache(scope: billsScope)
    }

    /// Only the reader's own vote: no count, tally or percentage anywhere in a row (INT-11).
    func testARowShowsNoVoteCount() throws {
        let fixture = try RecentActionsStoreTests.decodedFixture()
        let text = AccessibilityTreeText.text(of: VStack {
            ForEach(fixture) { UpdatesBillRow(item: $0, vote: $0.yourVote, isWatched: $0.watched, now: Self.november) }
        })
        let voteCount = try NSRegularExpression(pattern: #"\b\d[\d,]*\s+(votes?|yeas?|nays?|abstain\w*)\b|\d+\s*%"#, options: [.caseInsensitive])
        XCTAssertNil(voteCount.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), text)
    }

    // MARK: - The section in Updates

    /// The real `NotificationsView`, not active (it loads nothing itself), with the store in each state: the hint
    /// always under the head, then the spinner, NOTHING YET "No recent actions", COULDN'T LOAD with Try again, or the
    /// rows with Clear all in the head. Drawn light and dark for review.
    func testTheSectionsLoadingEmptyAndErrorStates() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let size = CGSize(width: scene.screen.bounds.width, height: 1200)

        let loading = try await recentActions(.loading).store
        try check("loading", store: loading, size: size, scene: scene) { text, ids in
            XCTAssertTrue(ids.contains("updates.recentActions.loading"), "\(ids)")
            XCTAssertFalse(text.contains("No recent actions"), text)
            XCTAssertFalse(ids.contains("updates.recentActions.clearAll"))
        }

        let empty = try await recentActions(.empty).store
        try check("empty", store: empty, size: size, scene: scene) { text, ids in
            XCTAssertTrue(text.contains("Nothing yet. No recent actions."), text)
            let hint = try XCTUnwrap(text.range(of: NotificationsView.recentActionsHint))
            let notice = try XCTUnwrap(text.range(of: "No recent actions"))
            XCTAssertLessThan(hint.lowerBound, notice.lowerBound, "the notice is under the hint")
            XCTAssertFalse(ids.contains("updates.recentActions.clearAll"), "no Clear all over NOTHING YET")
        }

        let failed = try await recentActions(.failed)
        try check("failed", store: failed.store, size: size, scene: scene) { text, ids in
            XCTAssertTrue(text.contains("Couldn't load. We couldn't load recent actions right now. Try again in a moment."), text)
            XCTAssertTrue(ids.contains("updates.recentActions.retry"), "\(ids)")
        }
        let retryHost = AccessibilityTreeText.Host(updatesTab(failed.store), size: size, settle: 0.5, scene: scene)
        XCTAssertTrue(retryHost.activate("Try again", settle: 0.3))
        retryHost.close()
        // The button starts the read in a task, which runs once this test lets the main actor go.
        for _ in 0..<100 where failed.service.fetchCount < 2 {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(failed.service.fetchCount, 2, "Try again reads the list again")

        let offline = try await recentActions(.offline)
        try check("offline", store: offline.store, size: size, scene: scene) { text, _ in
            XCTAssertTrue(text.contains("Couldn't load. Can't reach Billboard right now. Check your connection and try again."), text)
        }

        let rows = try await recentActions(.rows).store
        try check("rows", store: rows, size: size, scene: scene) { text, ids in
            XCTAssertTrue(text.contains("Rural Broadband Access Act. House bill 77. Passed. Passed the House"), text)
            XCTAssertTrue(ids.contains("updates.recentActions.row"), "\(ids)")
            XCTAssertTrue(ids.contains("updates.recentActions.clearAll"), "\(ids)")
            XCTAssertTrue(text.contains(NotificationsView.recentActionsHint), "the hint shows over rows too")
        }
        let header = AccessibilityTreeText.Host(updatesTab(rows), size: size, settle: 0.5, scene: scene)
        XCTAssertEqual(header.traits(of: "Clear all recent actions")?.contains(.button), true, header.text())
        header.close()
    }

    // MARK: - Clear, Clear all and seen in Updates

    /// A row's swipe Clear (from VoiceOver's Actions rotor) and Clear all (a double tap on the header's button), run
    /// through the real Updates tab: each is one action with one Undo, Clear all takes only the rows shown, and neither
    /// writes a vote or a preference or ends a watch (UX-47). The bills store holds the fixture's two watched bills, and
    /// the profile and the bills store write preferences to one recording service, the vote store to a recording votes
    /// service.
    func testClearAndClearAllOnUpdatesWriteNoVoteAndNoPreferenceAndKeepEveryWatch() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let size = CGSize(width: scene.screen.bounds.width, height: 1200)
        let store = try await recentActions(.rows).store
        let rows = store.rows
        XCTAssertEqual(rows.count, 3, "the backend fixture's rows")

        let preferences = FakePreferencesService()
        let votes = FakeBillVotesService()
        var passed = companionTestBill("BILLS-119hr77", status: .passed)
        passed.userWatched = true
        var watchedOnly = companionTestBill("BILLS-119s570")
        watchedOnly.userWatched = true
        let (billsStore, voteStore, billsScope) = await makeCompanionStore(
            bills: [passed, watchedOnly],
            groups: [],
            votes: votes,
            preferences: preferences
        )

        // Updates' Clear registers with the app's undo center.
        let undo = UndoCenter.shared
        undo.commitPending()
        defer { undo.commitPending() }
        let host = AccessibilityTreeText.Host(
            updatesTab(store, bills: (billsStore, voteStore), preferences: preferences),
            size: size,
            settle: 0.5,
            scene: scene
        )
        defer { host.close() }

        // A row's Clear.
        XCTAssertEqual(host.actionNames(ofIdentifier: "updates.recentActions.row"), ["Clear"], host.text())
        XCTAssertTrue(host.performAction(named: "Clear", ofIdentifier: "updates.recentActions.row"))
        XCTAssertEqual(store.clearedRowIDs.count, 1, "one row cleared")
        let cleared = try XCTUnwrap(rows.first { $0.id == store.clearedRowIDs.first })
        XCTAssertEqual(undo.toast?.message, "Cleared \(cleared.officialNumber)")
        XCTAssertEqual(store.visibleRows, rows.filter { $0.id != cleared.id })
        undo.undo()
        XCTAssertEqual(store.visibleRows, rows, "Undo puts the row back")
        XCTAssertEqual(store.clearedRowIDs, [])

        // Cleared again, and its Undo window closes.
        XCTAssertTrue(host.performAction(named: "Clear", ofIdentifier: "updates.recentActions.row"))
        let earlier = try XCTUnwrap(store.clearedRowIDs.first)
        undo.commitPending()
        XCTAssertEqual(store.visibleRows.count, 2)
        host.run(0.2)

        // Clear all: the two rows still shown, as one action, which leaves the earlier Clear alone.
        XCTAssertTrue(host.activate(NotificationsView.clearAllAccessibilityLabel, settle: 0.3), host.text())
        XCTAssertEqual(store.visibleRows, [])
        XCTAssertEqual(undo.toast?.message, "Cleared 2 actions", "the rows shown, not every row of the list")
        XCTAssertEqual(undo.toast?.accessibilityMessage, "Cleared 2 actions. Undo available.")
        XCTAssertTrue(host.run(until: { host.text().contains("No recent actions") }), "NOTHING YET: \(host.text())")
        undo.undo()
        XCTAssertEqual(store.visibleRows, rows.filter { $0.id != earlier }, "Undo brings back the two")
        XCTAssertEqual(store.clearedRowIDs, [earlier])

        // Any write a Clear or an Undo started would have gone out by now.
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(preferences.putCalls.count, 0, "no preference written")
        XCTAssertEqual(preferences.deleteCalls.count, 0, "no watch ended")
        XCTAssertEqual(votes.setFeedbackCalls, [], "no vote written")
        XCTAssertTrue(billsStore.isWatched(billID: passed.id), "Clear keeps the watch (UX-47)")
        XCTAssertTrue(billsStore.isWatched(billID: watchedOnly.id), "Clear all keeps it too")
        XCTAssertEqual(voteStore.vote(for: "BILLS-119hr77"), .unknown, "no vote on the cleared bill")
        await settleBillsCache(scope: billsScope)
    }

    /// Updates as it shows (`isActive`): the rows on screen are remembered as seen (approved 2026-11-23), the list is read again only
    /// once it is 2 minutes old, and a list that arrives while Updates shows is seen too. While another tab shows,
    /// nothing is seen.
    func testShowingUpdatesMarksItsRowsSeenAndReadsAnOldListAgain() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let size = CGSize(width: scene.screen.bounds.width, height: 1200)
        let suite = "recent-actions-render-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let rows = try RecentActionsStoreTests.decodedFixture()
        let service = FakeRecentActionsService(rows: rows)
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        // An account whose seen rows were saved before, so this list is not its first (UX-35).
        RecentActionsStoreTests.saveSeenRows([], scope: suite, defaults: defaults)
        let store = RecentActionsStore(scope: suite, defaults: defaults, service: service, now: { clock })

        // Another tab shows: a list that arrives is not seen.
        let hidden = AccessibilityTreeText.Host(updatesTab(store, isActive: false), size: size, settle: 0.3, scene: scene)
        Task { await store.refresh() }
        XCTAssertTrue(hidden.run(until: { store.hasList }), "the launch read")
        hidden.run(0.3)
        XCTAssertEqual(store.unseenRowCount, 3, "not seen while another tab shows")
        hidden.close()

        // Updates shows a list under 2 minutes old: the rows on screen are seen, and nothing is read.
        clock += RecentActionsStore.updatesRefreshAge - 1
        let shown = AccessibilityTreeText.Host(updatesTab(store, isActive: true), size: size, settle: 0.3, scene: scene)
        XCTAssertTrue(shown.run(until: { store.unseenRowCount == 0 }), "the rows on screen are seen")
        shown.run(0.3)
        XCTAssertEqual(service.fetchCount, 1, "under 2 minutes old: not read again")
        shown.close()

        // Updates shows a list 2 minutes old: it is read again, and the newer row that arrives while it shows is seen.
        clock += 1
        let newer = RecentActionsStoreTests.row("BILLS-119hr77#2026-11-21#bbbb", actionText: "Received in the Senate")
        service.result = .success([newer] + rows.dropFirst())
        let again = AccessibilityTreeText.Host(updatesTab(store, isActive: true), size: size, settle: 0.3, scene: scene)
        defer { again.close() }
        XCTAssertTrue(again.run(until: { store.rows.first == newer }), "2 minutes old: read again")
        XCTAssertEqual(service.fetchCount, 2)
        XCTAssertTrue(again.run(until: { store.unseenRowCount == 0 }), "the list that arrived while Updates shows is seen")
        XCTAssertTrue(store.seenRowIDs.contains(newer.id))
    }

    // MARK: - Helpers

    private enum StoreState {
        case loading, empty, failed, offline, rows
    }

    /// A store for a fresh account on a fake service, left in `state`.
    private func recentActions(_ state: StoreState) async throws -> (store: RecentActionsStore, service: FakeRecentActionsService) {
        let suite = "recent-actions-render-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let service = FakeRecentActionsService(rows: [])
        let store = RecentActionsStore(scope: suite, defaults: defaults, service: service)
        switch state {
        case .loading:
            break
        case .empty:
            await store.refresh()
        case .failed:
            service.result = .failure(URLError(.badServerResponse))
            await store.refresh()
        case .offline:
            service.result = .failure(URLError(.notConnectedToInternet))
            await store.refresh()
        case .rows:
            service.result = .success(try RecentActionsStoreTests.decodedFixture())
            await store.refresh()
        }
        return (store, service)
    }

    /// The Updates tab around `store`, showing (`isActive`) or not (it then loads nothing itself). The bills store and
    /// the vote store connected to it are `bills`, and the profile's preferences service is `preferences`; empty ones
    /// when not given.
    private func updatesTab(
        _ store: RecentActionsStore,
        isActive: Bool = false,
        bills: (store: BillsStore, votes: BillVoteStore)? = nil,
        preferences: FakePreferencesService? = nil
    ) -> some View {
        let scope = "recent-actions-render-tab-\(UUID().uuidString)"
        let billsStore: BillsStore
        let voteStore: BillVoteStore
        if let bills {
            (billsStore, voteStore) = bills
        } else {
            billsStore = BillsStore(bills: [], cacheScope: scope, service: FakeBillsService(), preferencesService: FakePreferencesService())
            voteStore = BillVoteStore(cache: BillVoteCache(config: BillVoteCache.Config(persistenceKey: nil)), service: FakeBillVotesService())
            billsStore.connect(voteStore: voteStore)
            addTeardownBlock { withExtendedLifetime(voteStore) {} }
        }
        let defaults = UserDefaults(suiteName: scope) ?? .standard
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: scope) }
        return NavigationStack { NotificationsView(isActive: isActive) }
            .environmentObject(billsStore)
            .environmentObject(voteStore)
            .environmentObject(UserStore(preferencesService: preferences ?? FakePreferencesService(), congressService: FakeCongressService()))
            .environmentObject(CivicScoreStore(scope: scope, userDefaults: defaults, service: FakeCivicService()))
            .environmentObject(WeeklyDigestStore(scope: scope, defaults: defaults, digestService: EmptyWeeklyDigestService()))
            .environmentObject(store)
    }

    /// The accessibility text of the Updates tab around `store` and `bills`, hosted in a window and closed.
    private func updatesText(
        _ store: RecentActionsStore,
        bills: (store: BillsStore, votes: BillVoteStore),
        size: CGSize,
        scene: UIWindowScene
    ) -> String {
        let host = AccessibilityTreeText.Host(updatesTab(store, bills: bills), size: size, settle: 0.5, scene: scene)
        defer { host.close() }
        return host.text()
    }

    /// Hosts the tab in a window, draws it light and dark for review, and checks its accessibility text and ids.
    private func check(
        _ name: String,
        store: RecentActionsStore,
        size: CGSize,
        scene: UIWindowScene,
        _ assertions: (String, Set<String>) throws -> Void
    ) throws {
        let host = AccessibilityTreeText.Host(updatesTab(store), size: size, settle: 0.5, scene: scene)
        defer { host.close() }
        for style in [UIUserInterfaceStyle.light, .dark] {
            host.window.overrideUserInterfaceStyle = style
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            if let image = drawnWindow(host.window) {
                attach(image, name: "recent-actions-\(name)-\(style == .dark ? "dark" : "light")")
            }
        }
        host.window.overrideUserInterfaceStyle = .unspecified
        let text = host.text()
        XCTAssertTrue(text.contains(NotificationsView.recentActionsTitle), "\(name): \(text)")
        XCTAssertTrue(text.contains(NotificationsView.recentActionsHint), "\(name): the hint always shows: \(text)")
        try assertions(text, host.identifiers())
    }

    private func drawnWindow(_ window: UIWindow) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }.cgImage
    }

    /// The view on paper in the 16 pt list gutter.
    private func listPage<Content: View>(_ content: Content) -> some View {
        content
            .padding(.horizontal, UpdatesLayout.gutter)
            .padding(.vertical, 16)
            .background(BillboardColors.background)
    }

    /// The height a view takes at `width` and a Dynamic Type size, in points.
    private func height<Content: View>(of view: Content, width: CGFloat, size: DynamicTypeSize) throws -> CGFloat {
        let renderer = ImageRenderer(
            content: view
                .frame(width: width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.dynamicTypeSize, size)
        )
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        let image = try XCTUnwrap(renderer.cgImage, "render failed")
        return CGFloat(image.height)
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

    /// The least distance (the largest channel difference, 0 to 1) between any pixel of `image` in sRGB and any of
    /// `colours`.
    private func closestDistance(in image: CGImage, to colours: [(Double, Double, Double)]) throws -> Double {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        XCTAssertTrue(drawn, "bitmap context")
        var closest = 1.0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let pixel = (Double(bytes[index]) / 255, Double(bytes[index + 1]) / 255, Double(bytes[index + 2]) / 255)
            for colour in colours {
                let distance = max(abs(pixel.0 - colour.0), abs(pixel.1 - colour.1), abs(pixel.2 - colour.2))
                closest = min(closest, distance)
            }
        }
        return closest
    }
}
