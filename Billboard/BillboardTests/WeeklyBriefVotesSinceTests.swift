import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// The Weekly Brief says how the reader voted since it came out (UX-28, a project decision of 2026-12-22).
///
/// Your bills this week has said the reader's vote since app 1.3. In every other section a bill voted on after the
/// brief came out (`publishedAt`) says "You voted Yea", "You voted Nay" or "You abstained" in place of the reason it is
/// listed, where it stands. A vote from before the brief, or one this phone cannot date, leaves the server's reason,
/// and so does a member item. The line follows the vote on this phone: cast, changed, refused (it goes back) and not
/// saved yet (it stays, as everywhere else), and it is never another account's. No network, no credentials.
@MainActor
final class WeeklyBriefVotesSinceTests: XCTestCase {
    // MARK: - Fixtures

    /// Two days ago, so a vote cast in a test is since the brief.
    private let publishedAt = Date().addingTimeInterval(-2 * 24 * 60 * 60)
    private var before: Date { publishedAt.addingTimeInterval(-60) }
    private var after: Date { publishedAt.addingTimeInterval(60) }

    private let watched = "BILLS-119hr77ih"
    private let moved = "BILLS-119s512es"
    private let quickLook = "BILLS-119s88is"

    /// H.R. 900 and S. 456, one identical pair; H.R. 900 is the primary.
    private let pair = BillCompanionGroup(primaryGuid: "BILLS-119hr900", memberGuids: ["BILLS-119hr900", "BILLS-119s456"], relationship: "identical")

    private func item(_ guid: String, title: String, reason: String?, kind: WeeklyDigestItem.Kind = .bill) -> WeeklyDigestItem {
        WeeklyDigestItem(
            id: "\(kind.rawValue)|\(guid)",
            kind: kind,
            title: title,
            eyebrow: kind == .bill ? "Updated Oct 14" : "1 bill this week",
            summary: kind == .bill ? "Reported by the committee." : "Sponsored S. 512, which moved this week.",
            detail: nil,
            reason: reason,
            accent: .movement,
            billState: kind == .bill ? .updated : nil,
            billGuid: guid,
            primaryMemberBioguideID: kind == .member ? "D000001" : nil
        )
    }

    private func brief(_ sections: [WeeklyDigestSection], yourBills: [WeeklyDigestItem]? = nil) -> WeeklyDigest {
        WeeklyDigest(
            id: "weekly-brief-votes-since",
            title: "Your Week in Congress",
            summary: "Here is your week in Congress.",
            weekStart: publishedAt.addingTimeInterval(-7 * 24 * 60 * 60),
            weekEnd: publishedAt.addingTimeInterval(-24 * 60 * 60),
            publishedAt: publishedAt,
            source: .remote,
            isRead: false,
            stats: [],
            sections: sections,
            yourBills: yourBills
        )
    }

    /// Every section the server sends: a watched bill, one that moved, a followed member whose bill moved, and one worth
    /// a look.
    private var digest: WeeklyDigest {
        brief([
            WeeklyDigestSection(kind: .needsAttention, title: "Needs Your Attention", subtitle: nil, items: [
                item(watched, title: "Rural Broadband Access Act of 2026", reason: "You're watching this")
            ]),
            WeeklyDigestSection(kind: .movedThisWeek, title: "What Moved This Week", subtitle: nil, items: [
                item(moved, title: "Affordable Child Care Access Act", reason: "Matches your topic: Child Care")
            ]),
            WeeklyDigestSection(kind: .representatives, title: "Members You Follow", subtitle: nil, items: [
                item(moved, title: "Rep. Jane Doe", reason: "Member you follow", kind: .member)
            ]),
            WeeklyDigestSection(kind: .worthQuickLook, title: "Worth A Quick Look", subtitle: nil, items: [
                item(quickLook, title: "Emergency Communications Modernization Act", reason: "Matches your topic: Emergency Response")
            ])
        ])
    }

    private let serverReasons = ["You're watching this", "Matches your topic: Child Care", "Member you follow", "Matches your topic: Emergency Response"]

    private func reasons(_ page: WeeklyBriefPage) -> [String?] {
        page.sections.flatMap(\.items).map(\.reason)
    }

    /// The brief as the page sets it out from the two stores, as `WeeklyDigestDetailView` does.
    private func reasons(_ digest: WeeklyDigest, _ store: BillsStore) -> [String?] {
        reasons(WeeklyBriefPage(
            digest: digest,
            companions: store.companionGroupIndex,
            heldVote: store.heldVote(forBillGUID:),
            heldVoteDate: store.heldVoteDate(forBillGUID:)
        ))
    }

    // MARK: - The rule

    /// In every section a bill voted on since the brief came out says the vote in the approved words, in its place; the
    /// member item keeps its reason although the bill it names has a vote; and the front page's titles do not change.
    func testABillVotedOnSinceTheBriefSaysTheVoteInEverySection() {
        let votes: [String: VoteType] = [watched: .yea, moved: .nay, quickLook: .abstain]
        let page = WeeklyBriefPage(digest: digest, heldVote: { votes[$0] }, heldVoteDate: { _ in self.after })
        XCTAssertEqual(reasons(page), ["You voted Yea", "You voted Nay", "Member you follow", "You abstained"])

        let unvoted = WeeklyBriefPage(digest: digest)
        XCTAssertEqual(reasons(unvoted), serverReasons)
        XCTAssertEqual(page.sections.map(\.id), unvoted.sections.map(\.id), "no section moves")
        XCTAssertEqual(page.sections.flatMap(\.items).map(\.id), unvoted.sections.flatMap(\.items).map(\.id), "no item moves")
        XCTAssertEqual(page.frontPageTitles, unvoted.frontPageTitles)
    }

    /// A vote from before the brief, one at the moment it came out and one without a time leave the server's reason,
    /// which was written with those votes known. Your bills keeps its own rule: the vote, whenever it was cast.
    func testAnEarlierOrUndatedVoteKeepsTheReason() {
        for (name, votedAt) in [("before", before), ("at the release", publishedAt), ("undated", nil)] as [(String, Date?)] {
            let page = WeeklyBriefPage(digest: digest, heldVote: { _ in .yea }, heldVoteDate: { _ in votedAt })
            XCTAssertEqual(reasons(page), serverReasons, name)
        }
        let yours = brief(digest.sections, yourBills: [item("BILLS-119hr204ih", title: "Clean Water Infrastructure Act", reason: "You voted on this")])
        let page = WeeklyBriefPage(digest: yours, heldVote: { _ in .yea }, heldVoteDate: { _ in self.before })
        XCTAssertEqual(reasons(page), ["You voted Yea"] + serverReasons)
    }

    // MARK: - The stores' vote and its time

    /// The time is the one of the vote shown. A pair's vote, held on the House bill, words the item that names the
    /// Senate bill, once it was cast since the brief; and a vote known only from a loaded bill is dated by the bill.
    func testTheVotesTimeIsFoundAsTheVoteIs() async {
        let votes = FakeBillVotesService()
        var loaded = companionTestBill("BILLS-119hr991ih", userVote: .nay)
        loaded.lastVotedAt = after
        let (store, voteStore, _) = await makeCompanionStore(bills: [loaded], groups: [pair], votes: votes)
        votes.batchResult = .success([
            "BILLS-119hr900": .voted(BillVotesService.RemoteVote(vote: .yea, votedAt: before)),
            "BILLS-119hr77": .voted(BillVotesService.RemoteVote(vote: .abstain, votedAt: after))
        ])
        await voteStore.fetchVotes(for: ["BILLS-119hr900", "BILLS-119hr77"])

        XCTAssertEqual(store.heldVoteDate(forBillGUID: "BILLS-119s456is"), before, "the pair's vote")
        XCTAssertEqual(store.heldVoteDate(forBillGUID: "BILLS-119hr77ih"), after, "a text version finds the plain guid's row")
        XCTAssertEqual(store.heldVoteDate(forBillGUID: "BILLS-119hr991"), after, "a loaded bill's own vote")
        XCTAssertNil(store.heldVoteDate(forBillGUID: "BILLS-119hr204ih"), "no vote")

        let digest = brief([
            WeeklyDigestSection(kind: .needsAttention, title: "Needs Your Attention", subtitle: nil, items: [
                item("BILLS-119s456is", title: "Wildfire Resilience Act", reason: "You voted on this before"),
                item("BILLS-119hr77ih", title: "Rural Broadband Access Act of 2026", reason: "You're watching this"),
                item("BILLS-119hr991", title: "Community Health Workforce Act", reason: "You're watching this")
            ])
        ])
        XCTAssertEqual(reasons(digest, store), ["You voted on this before", "You abstained", "You voted Nay"])

        // The pair's vote changed since the brief.
        await voteStore.setVote(billId: "BILLS-119hr900", vote: .nay)
        XCTAssertEqual(reasons(digest, store).first, "You voted Nay")
    }

    /// Cast, changed and refused: a refused vote puts back the line from before it, the server's reason or the vote it
    /// replaced. A vote whose save has no answer yet stays, as on the bill's page and in Updates.
    func testTheLineFollowsAVoteThatIsCastChangedOrNotSaved() async {
        let votes = FakeBillVotesService()
        let bill = companionTestBill(watched)
        let (store, voteStore, scope) = await makeCompanionStore(bills: [bill], groups: [], votes: votes)
        XCTAssertEqual(reasons(digest, store), serverReasons)

        votes.setFeedbackError = backendError("VOTE_DAILY_LIMIT")
        let refused = await store.submitVote(billID: bill.id, vote: .yea, watch: nil)?.value
        XCTAssertEqual(refused, .rolledBack(restored: .unknown), "precondition")
        XCTAssertEqual(reasons(digest, store).first, "You're watching this", "refused: the reason is back")

        votes.setFeedbackError = nil
        _ = await store.submitVote(billID: bill.id, vote: .yea, watch: nil)?.value
        XCTAssertEqual(reasons(digest, store).first, "You voted Yea")

        votes.setFeedbackError = backendError("VOTE_DAILY_LIMIT")
        _ = await store.submitVote(billID: bill.id, vote: .nay, watch: nil)?.value
        XCTAssertEqual(reasons(digest, store).first, "You voted Yea", "a refused change: the vote before it")

        votes.setFeedbackError = nil
        _ = await store.submitVote(billID: bill.id, vote: .abstain, watch: nil)?.value
        XCTAssertEqual(reasons(digest, store).first, "You abstained", "changed")

        votes.setFeedbackError = URLError(.notConnectedToInternet)
        let unsaved = await store.submitVote(billID: bill.id, vote: .nay, watch: nil)?.value
        XCTAssertEqual(unsaved, .unconfirmed, "precondition")
        XCTAssertNotNil(voteStore.unsavedVote(for: watched), "precondition")
        XCTAssertEqual(reasons(digest, store).first, "You voted Nay", "not saved yet: the vote stays")
        await settleBillsCache(scope: scope)
    }

    /// A vote from before the brief that is changed since says the change; when the server refuses it, the earlier vote
    /// comes back with its own time, so the line is the server's reason again.
    func testARefusedChangeToAnEarlierVoteBringsTheReasonBack() async {
        let votes = FakeBillVotesService()
        let bill = companionTestBill(watched)
        let (store, voteStore, scope) = await makeCompanionStore(bills: [bill], groups: [], votes: votes)
        votes.batchResult = .success([watched: .voted(BillVotesService.RemoteVote(vote: .yea, votedAt: before))])
        await voteStore.fetchVotes(for: [watched])
        XCTAssertEqual(store.heldVote(forBillGUID: watched), .yea, "precondition")
        XCTAssertEqual(reasons(digest, store), serverReasons, "voted before the brief")

        let gate = Gate()
        votes.holdSetFeedback = gate
        votes.setFeedbackError = backendError("VOTE_DAILY_LIMIT")
        let write = store.submitVote(billID: bill.id, vote: .nay, watch: nil)
        for _ in 0..<500 where votes.setFeedbackCalls.isEmpty { await Task.yield() }
        XCTAssertEqual(reasons(digest, store).first, "You voted Nay", "before the server answers")
        gate.open()
        let result = await write?.value
        XCTAssertEqual(result, .rolledBack(restored: .voted(.yea)), "precondition")
        XCTAssertEqual(reasons(digest, store), serverReasons, "refused")
        await settleBillsCache(scope: scope)
    }

    /// Two accounts on one phone: the second finds the first one's votes saved on the phone under the first account
    /// only, so its brief keeps the server's reasons.
    func testAnotherAccountOnThePhoneSeesNoVote() async throws {
        let suite = "weekly-brief-votes-since-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }

        func account(_ name: String) async -> (store: BillsStore, votes: BillVoteStore) {
            let scope = "\(suite)-\(name)"
            addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
            let votes = BillVoteStore(cache: BillVoteCache(scope: scope, defaults: defaults), service: FakeBillVotesService())
            let store = BillsStore(cacheScope: scope, service: FakeBillsService(), preferencesService: FakePreferencesService())
            store.connect(voteStore: votes)
            await store.restoreCachedStateIfNeeded()
            return (store, votes)
        }

        let first = await account("first")
        await first.votes.setVote(billId: watched, vote: .yea)
        XCTAssertEqual(reasons(digest, first.store).first, "You voted Yea")

        let second = await account("second")
        XCTAssertEqual(reasons(digest, second.store), serverReasons, "another account")

        let firstAgain = await account("first")
        XCTAssertEqual(reasons(digest, firstAgain.store).first, "You voted Yea", "the first account's own, after a relaunch")
        withExtendedLifetime((first, second, firstAgain)) {}
    }

    // MARK: - The page

    /// The open brief follows the vote store, which alone knows an Abstain: the line VoiceOver reads changes when a vote
    /// is cast and when it is changed, without the brief being opened again.
    func testTheOpenBriefFollowsAVote() async throws {
        let (store, voteStore, scope) = await makeCompanionStore(bills: [], groups: [])
        let digestStore = WeeklyDigestStore(scope: scope, digestService: FakeWeeklyDigestService())
        let host = AccessibilityTreeText.Host(
            NavigationStack { WeeklyDigestDetailView(digest: digest) }
                .environmentObject(digestStore)
                .environmentObject(CongressMembersManifestStore(service: FakeCongressService()))
                .environmentObject(UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService()))
                .environmentObject(store)
                .environmentObject(voteStore),
            size: CGSize(width: 390, height: 3000),
            settle: 0.3
        )
        defer { host.close() }
        let item = "Rural Broadband Access Act of 2026. House bill 77. Updated. Last updated October 14. Reported by the committee."
        XCTAssertTrue(host.text().contains("\(item) You're watching this."), host.text())

        await voteStore.setVote(billId: watched, vote: .abstain)
        XCTAssertTrue(host.run(until: { host.text().contains("\(item) You abstained.") }, timeout: 3), host.text())
        XCTAssertFalse(host.text().contains("You're watching this"), "the vote stands in place of the reason")

        await voteStore.setVote(billId: watched, vote: .yea)
        XCTAssertTrue(host.run(until: { host.text().contains("\(item) You voted Yea.") }, timeout: 3), host.text())
        XCTAssertTrue(host.text().contains("Matches your topic: Child Care."), "the other bills keep theirs")
    }

    /// The page with votes since the brief, light and dark at the default size and at AX5 on a 375 pt phone, for review.
    func testTheVotesRender() throws {
        let votes: [String: VoteType] = [watched: .yea, moved: .nay, quickLook: .abstain]
        for (name, scheme, size, width) in [
            ("light-default", ColorScheme.light, DynamicTypeSize.large, CGFloat(390)),
            ("dark-default", .dark, .large, 390),
            ("light-AX5", .light, .accessibility5, 375)
        ] {
            let renderer = ImageRenderer(
                content: WeeklyBriefDocument(digest: digest, heldVote: { votes[$0] }, heldVoteDate: { _ in self.after })
                    .environmentObject(UserStore(preferencesService: FakePreferencesService(), congressService: FakeCongressService()))
                    .background(BillboardColors.document)
                    .frame(width: width)
                    .environment(\.colorScheme, scheme)
                    .environment(\.dynamicTypeSize, size)
            )
            renderer.scale = 1
            renderer.proposedSize = ProposedViewSize(width: width, height: nil)
            let image = try XCTUnwrap(renderer.cgImage, name)
            let attachment = XCTAttachment(image: UIImage(cgImage: image))
            attachment.name = "weekly-brief-votes-since-\(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertGreaterThan(image.height, 600, name)
        }
    }
}
