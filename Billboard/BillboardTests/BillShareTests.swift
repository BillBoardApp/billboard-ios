import XCTest
@testable import Billboard

/// What Share sends from a bill page (a project decision of 2026-12-22): a message that names the bill by its number and
/// headline, or by its number alone when it has no headline, with the bill's public page. One full stop before "Read it
/// on Billboard." whatever the headline ends with, a very long title cut at a word, and for a pair of identical bills
/// the bill the link opens. It never says that the person voted. No network, no credentials.
@MainActor
final class BillShareTests: XCTestCase {
    private func bill(_ guid: String?, title: String, billType: String? = nil, billID: String? = nil, userVote: UserVote? = nil) -> Bill {
        Bill(
            id: UUID.deterministic(from: guid ?? title),
            title: title,
            category: "Other",
            soWhat: "",
            billStatus: .new,
            guid: guid,
            billType: billType,
            billID: billID,
            userVoted: userVote?.countsAsVote == true,
            userVote: userVote
        )
    }

    /// H.R. 900 and S. 456, one identical pair; H.R. 900 is the primary.
    private let pair = BillCompanionGroup(primaryGuid: "BILLS-119hr900", memberGuids: ["BILLS-119hr900", "BILLS-119s456"], relationship: "identical")

    // MARK: - The words

    func testTheMessageNamesTheBill() {
        XCTAssertEqual(
            BillShare.message(number: "H.R. 1285", headline: "Funds rural broadband lines"),
            "H.R. 1285: Funds rural broadband lines. Read it on Billboard."
        )
        for headline in [nil, "", "  \n "] as [String?] {
            XCTAssertEqual(BillShare.message(number: "H.R. 1285", headline: headline), "H.R. 1285. Read it on Billboard.")
        }
        // A bill whose number the app cannot read is named by its headline alone.
        XCTAssertEqual(BillShare.message(number: nil, headline: "Funds rural broadband lines"), "Funds rural broadband lines. Read it on Billboard.")
        XCTAssertEqual(BillShare.message(number: nil, headline: nil), "Read it on Billboard.")
    }

    /// One mark ends the headline: its own ".", "?", "!" or "…", also inside closing quotes, else a full stop. A comma
    /// or a colon left at the end gives way to it.
    func testAHeadlineIsEndedOnce() {
        for (headline, ended) in [
            ("Funds rural broadband lines.", "Funds rural broadband lines."),
            ("  Funds rural\n broadband  lines ", "Funds rural broadband lines."),
            ("Bans imports into the U.S.", "Bans imports into the U.S."),
            ("Is it fair?", "Is it fair?"),
            ("Act now!", "Act now!"),
            ("Funds rural broadband…", "Funds rural broadband…"),
            ("Names a post office \"Smith Building\"", "Names a post office \"Smith Building\"."),
            ("Creates the \u{201C}Is It Fair?\u{201D}", "Creates the \u{201C}Is It Fair?\u{201D}"),
            ("Funds broadband (and maps)", "Funds broadband (and maps)."),
            ("Funds rural broadband:", "Funds rural broadband."),
            ("Funds rural broadband, ", "Funds rural broadband.")
        ] {
            XCTAssertEqual(BillShare.message(number: "S. 88", headline: headline), "S. 88: \(ended) Read it on Billboard.")
        }
    }

    /// A headline of 200 characters goes whole. A longer title is cut after its last word that fits, with "…" and no
    /// full stop after it; one without a space is cut where the limit falls.
    func testAVeryLongTitleIsCutAtAWord() throws {
        let fits = String(repeating: "word ", count: 39) + "words"
        XCTAssertEqual(fits.count, BillShare.headlineLimit)
        XCTAssertEqual(BillShare.message(number: "H.R. 1", headline: fits), "H.R. 1: \(fits). Read it on Billboard.")

        let long = "To amend title XVIII of the Social Security Act, " + String(repeating: "and to provide for other purposes, ", count: 20)
        let message = BillShare.message(number: "H.R. 1", headline: long)
        let headline = try XCTUnwrap(message.wholeMatch(of: /H\.R\. 1: (.+…) Read it on Billboard\./)?.1, message)
        XCTAssertLessThanOrEqual(headline.count, BillShare.headlineLimit)
        XCTAssertGreaterThan(headline.count, BillShare.headlineLimit - 20, "cut near the limit")
        let kept = headline.dropLast()
        XCTAssertTrue(long.hasPrefix(kept), message)
        XCTAssertFalse(try XCTUnwrap(long.dropFirst(kept.count).first).isLetter, "cut between words: \(message)")

        let unbroken = BillShare.message(number: "H.R. 1", headline: String(repeating: "a", count: 500))
        XCTAssertEqual(unbroken, "H.R. 1: \(String(repeating: "a", count: BillShare.headlineLimit - 1))… Read it on Billboard.")
    }

    // MARK: - From a bill page

    func testABillsShareNamesItAndOpensIt() async throws {
        let (store, _, _) = await makeCompanionStore(bills: [], groups: [])
        let share = try XCTUnwrap(BillShare(bill: bill("BILLS-119hr1285ih", title: "Funds rural broadband lines"), group: nil, in: store))
        XCTAssertEqual(share.message, "H.R. 1285: Funds rural broadband lines. Read it on Billboard.")
        XCTAssertEqual(share.subject, "Funds rural broadband lines")
        XCTAssertEqual(share.url, BillShareURLBuilder.shareURL(forBillGuid: "BILLS-119hr1285ih"))
        XCTAssertEqual(AppDeepLink(url: share.url), .bill(guid: "BILLS-119hr1285ih"))

        let untitled = try XCTUnwrap(BillShare(bill: bill("BILLS-119sjres21is", title: ""), group: nil, in: store))
        XCTAssertEqual(untitled.message, "S.J.Res. 21. Read it on Billboard.")
        XCTAssertEqual(untitled.subject, "S.J.Res. 21", "an email about it has a subject")

        XCTAssertNil(BillShare(bill: bill(nil, title: "No guid"), group: nil, in: store), "nothing to link to")
    }

    /// Sharing says nothing about the person's vote: the same bill gives the same share with every vote and with none.
    func testTheShareNeverTellsTheVote() async throws {
        let (store, _, _) = await makeCompanionStore(bills: [], groups: [])
        let unvoted = try XCTUnwrap(BillShare(bill: bill("BILLS-119hr1285ih", title: "Funds rural broadband lines"), group: nil, in: store))
        for vote in [UserVote.yea, .nay, .abstain] {
            let voted = bill("BILLS-119hr1285ih", title: "Funds rural broadband lines", userVote: vote)
            XCTAssertEqual(BillShare(bill: voted, group: nil, in: store), unvoted, "\(vote)")
        }
    }

    /// A pair's link opens its primary, so the message and the subject name the primary from either bill's page. While
    /// the primary's own bill is not loaded, its number stands alone: never the other bill's headline.
    func testAPairIsNamedByTheBillTheLinkOpens() async throws {
        let house = bill("BILLS-119hr900ih", title: "Pays for wildfire crews")
        let senate = bill("BILLS-119s456is", title: "Funds wildfire response teams")
        let (both, _, _) = await makeCompanionStore(bills: [house, senate], groups: [pair])
        for page in [house, senate] {
            let share = try XCTUnwrap(BillShare(bill: page, group: pair, in: both))
            XCTAssertEqual(share.message, "H.R. 900: Pays for wildfire crews. Read it on Billboard.", page.title)
            XCTAssertEqual(share.subject, "Pays for wildfire crews", page.title)
            XCTAssertEqual(AppDeepLink(url: share.url), .bill(guid: "BILLS-119hr900"), page.title)
        }

        let (senateOnly, _, _) = await makeCompanionStore(bills: [senate], groups: [pair])
        let share = try XCTUnwrap(BillShare(bill: senate, group: pair, in: senateOnly))
        XCTAssertEqual(share.message, "H.R. 900. Read it on Billboard.")
        XCTAssertEqual(share.subject, "H.R. 900")
        XCTAssertEqual(AppDeepLink(url: share.url), .bill(guid: "BILLS-119hr900"))

        // The page can hold the primary itself before the store does.
        let fromLink = try XCTUnwrap(BillShare(bill: house, group: pair, in: senateOnly))
        XCTAssertEqual(fromLink.message, "H.R. 900: Pays for wildfire crews. Read it on Billboard.")
    }
}
