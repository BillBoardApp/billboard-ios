import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// UX-39f (approved 2026-11-23): the life-area tag's glyph is the neutral `square.grid.2x2` (`house` also read as
/// the House of Representatives), and a bill card shows one tag where a followed life area names the followed
/// topic, or is a whole word of it: the topic's tag, which VoiceOver reads as "Topic and life area: <name>".
@MainActor
final class InterestTagsTests: XCTestCase {
    // MARK: - The glyphs

    func testTheLifeAreaGlyphIsNeutral() {
        XCTAssertEqual(IndexTag.Kind.lifeArea("Housing").systemImage, "square.grid.2x2")
        XCTAssertEqual(IndexTag.Kind.topic("Housing").systemImage, "tag")
        XCTAssertEqual(IndexTag.Kind.topicAndLifeArea("Housing").systemImage, "tag", "the kept tag is the topic's")
        let kinds: [IndexTag.Kind] = [
            .inTheNews, .memberYouFollow, .topic("Energy"), .lifeArea("Taxes"), .topicAndLifeArea("Taxes"), .identicalBills, .ceremonial
        ]
        XCTAssertEqual(kinds.compactMap(\.systemImage), ["newspaper", "person", "tag", "square.grid.2x2", "tag", "doc.on.doc", "scroll"])
        XCTAssertFalse(kinds.compactMap(\.systemImage).contains("house"), "no glyph that reads as the House")
        for symbol in Set(kinds.compactMap(\.systemImage)) {
            XCTAssertNotNil(UIImage(systemName: symbol), symbol)
        }
    }

    // MARK: - One tag for a shared name

    /// The topic and the life area "Transportation", both followed: one tag, not two side by side.
    func testATopicAndALifeAreaOfTheSameNameAreOneTag() {
        let transportation = SubscriptionsConfig.subTransportation
        XCTAssertEqual(transportation, SubscriptionsConfig.lifeTransportation, "a topic and a life area share this name")
        let bill = Self.bill(topic: transportation, lifeAreas: [transportation, SubscriptionsConfig.lifeTaxes])
        let reader = Self.reader(topics: [transportation], lifeAreas: [transportation, SubscriptionsConfig.lifeTaxes])
        XCTAssertEqual(
            BillSlipContent.interestTags(for: bill, profile: reader),
            [.topicAndLifeArea(transportation), .lifeArea(SubscriptionsConfig.lifeTaxes)],
            "the other followed life area keeps its own tag"
        )
    }

    /// Case and diacritics are folded: a life area spelled with other capitals or accents is still the topic's name.
    func testTheSameNameFoldsCaseAndDiacritics() {
        XCTAssertTrue(BillSlipContent.lifeArea("transportation", isWithinTopic: "Transportation"))
        XCTAssertTrue(BillSlipContent.lifeArea("ÉNERGIE", isWithinTopic: "énergie"))
        XCTAssertTrue(BillSlipContent.lifeArea("Resume", isWithinTopic: "Résumé"))
        XCTAssertTrue(BillSlipContent.lifeArea("Health-Care", isWithinTopic: "Health care"), "punctuation is not a word")
        XCTAssertTrue(BillSlipContent.lifeArea("\u{FF34}\u{FF21}\u{FF38}\u{FF25}\u{FF33}", isWithinTopic: "Taxes"), "full-width letters fold to their usual width")

        let bill = Self.bill(topic: "Transportation", lifeAreas: ["TRANSPORTATION"])
        let reader = Self.reader(topics: ["Transportation"], lifeAreas: ["TRANSPORTATION"])
        XCTAssertEqual(BillSlipContent.interestTags(for: bill, profile: reader), [.topicAndLifeArea("Transportation")])
    }

    /// A life area that is a whole word of the topic ("Taxes" in "Taxes and Spending"), or a run of whole words
    /// of it ("Student Loans" in "Student Loans and Grants"), joins the topic's tag.
    func testALifeAreaThatIsAWholeWordOfTheTopicJoinsItsTag() {
        XCTAssertTrue(BillSlipContent.lifeArea("Taxes", isWithinTopic: "Taxes and Spending"))
        XCTAssertTrue(BillSlipContent.lifeArea("Spending", isWithinTopic: "Taxes and Spending"))
        XCTAssertTrue(BillSlipContent.lifeArea("Student Loans", isWithinTopic: "Student Loans and Grants"))
        XCTAssertFalse(BillSlipContent.lifeArea("Loans Student", isWithinTopic: "Student Loans and Grants"), "the words in order")

        let topic = "Taxes and Spending"
        let lifeAreas = [SubscriptionsConfig.lifeTaxes, SubscriptionsConfig.lifeMedicalCosts]
        let bill = Self.bill(topic: topic, lifeAreas: lifeAreas, inTheNews: true)
        let reader = Self.reader(topics: [topic], lifeAreas: lifeAreas)
        XCTAssertEqual(
            BillSlipContent.interestTags(for: bill, profile: reader),
            [.inTheNews, .topicAndLifeArea(topic), .lifeArea(SubscriptionsConfig.lifeMedicalCosts)]
        )
    }

    /// Part of a word is not a word: the life area "House" and the topic "Housing" stay two tags, and so do "Tax"
    /// in "Taxes and Spending" and "Health" or "Care" in "Healthcare", where the life area's letters are in the
    /// topic's name but not as a word of it. Nor is sharing one word of two ("Social Media" and "Social Welfare"),
    /// nor a topic that is only part of the life area's name ("Energy" and "Home Energy": the life area says more
    /// than the topic, so it keeps its tag).
    func testPartOfAWordOrOfTheLifeAreaIsNotAMatch() {
        XCTAssertFalse(BillSlipContent.lifeArea("House", isWithinTopic: "Housing"))
        XCTAssertFalse(BillSlipContent.lifeArea("Housing", isWithinTopic: "House"))
        XCTAssertFalse(BillSlipContent.lifeArea("Tax", isWithinTopic: "Taxes and Spending"), "the start of a word")
        XCTAssertFalse(BillSlipContent.lifeArea("Health", isWithinTopic: "Healthcare"), "the start of a word")
        XCTAssertFalse(BillSlipContent.lifeArea("Care", isWithinTopic: "Healthcare"), "the end of a word")
        XCTAssertFalse(BillSlipContent.lifeArea("ending", isWithinTopic: "Taxes and Spending"), "the end of a word")
        XCTAssertFalse(BillSlipContent.lifeArea("Health Insurance", isWithinTopic: "Healthcare"))
        XCTAssertFalse(BillSlipContent.lifeArea("Social Media", isWithinTopic: "Social Welfare"))
        XCTAssertFalse(BillSlipContent.lifeArea("Home Energy", isWithinTopic: "Energy"))
        XCTAssertFalse(BillSlipContent.lifeArea("", isWithinTopic: "Energy"))
        XCTAssertFalse(BillSlipContent.lifeArea("Energy", isWithinTopic: ""))

        let cases: [(topic: String, lifeArea: String)] = [
            ("Housing", "House"),
            (SubscriptionsConfig.subHealthcare, "Health"),
            ("Taxes and Spending", "Tax"),
            (SubscriptionsConfig.subHealthcare, SubscriptionsConfig.lifeHealthInsurance),
            (SubscriptionsConfig.subSocialWelfare, SubscriptionsConfig.lifeSocialMedia),
            (SubscriptionsConfig.subEnergy, SubscriptionsConfig.lifeHomeEnergy)
        ]
        for (topic, lifeArea) in cases {
            let bill = Self.bill(topic: topic, lifeAreas: [lifeArea])
            let reader = Self.reader(topics: [topic], lifeAreas: [lifeArea])
            XCTAssertEqual(BillSlipContent.interestTags(for: bill, profile: reader), [.topic(topic), .lifeArea(lifeArea)], "\(topic) and \(lifeArea)")
        }
    }

    /// The life area in the topic's tag is not one of the card's two life-area tags: with the topic and three life
    /// areas followed, "Transportation" joins the topic's tag and the other two keep theirs. Before, the card showed
    /// the topic, "Transportation" as a life area and "Taxes", and cut "Utility Bills": the same three tags.
    func testTheMergedLifeAreaLeavesRoomForTwoOthers() {
        let transportation = SubscriptionsConfig.subTransportation
        let lifeAreas = [transportation, SubscriptionsConfig.lifeTaxes, SubscriptionsConfig.lifeUtilityBills]
        let bill = Self.bill(topic: transportation, lifeAreas: lifeAreas)
        XCTAssertEqual(
            BillSlipContent.interestTags(for: bill, profile: Self.reader(topics: [transportation], lifeAreas: lifeAreas)),
            [.topicAndLifeArea(transportation), .lifeArea(SubscriptionsConfig.lifeTaxes), .lifeArea(SubscriptionsConfig.lifeUtilityBills)]
        )
        let fourth = lifeAreas + [SubscriptionsConfig.lifeMedicalCosts]
        XCTAssertEqual(
            BillSlipContent.interestTags(for: Self.bill(topic: transportation, lifeAreas: fourth), profile: Self.reader(topics: [transportation], lifeAreas: fourth)),
            [.topicAndLifeArea(transportation), .lifeArea(SubscriptionsConfig.lifeTaxes), .lifeArea(SubscriptionsConfig.lifeUtilityBills)],
            "still at most two life-area tags"
        )
        XCTAssertEqual(
            BillSlipContent.interestTags(for: bill, profile: Self.reader(topics: [], lifeAreas: lifeAreas)),
            [.lifeArea(transportation), .lifeArea(SubscriptionsConfig.lifeTaxes)],
            "with the topic not followed, the first two life areas, as before"
        )
    }

    /// Only a followed topic takes a life area in: an unfollowed topic has no tag, and the life area keeps its own.
    func testAnUnfollowedTopicLeavesTheLifeAreaItsTag() {
        let transportation = SubscriptionsConfig.subTransportation
        let bill = Self.bill(topic: transportation, lifeAreas: [transportation])
        XCTAssertEqual(
            BillSlipContent.interestTags(for: bill, profile: Self.reader(topics: [], lifeAreas: [transportation])),
            [.lifeArea(transportation)]
        )
        XCTAssertEqual(
            BillSlipContent.interestTags(for: bill, profile: Self.reader(topics: [transportation], lifeAreas: [])),
            [.topic(transportation)],
            "a life area the reader does not follow has no tag to join"
        )
    }

    // MARK: - What VoiceOver hears

    func testTheKeptTagSaysItIsBoth() {
        XCTAssertEqual(IndexTag.Kind.topicAndLifeArea("Transportation").accessibilityLabel, "Topic and life area: Transportation")
        XCTAssertEqual(IndexTag.Kind.topicAndLifeArea("Transportation").title, "Transportation")
        XCTAssertEqual(
            AccessibilityTreeText.strings(of: VStack {
                IndexTag(.topic("Housing"))
                IndexTag(.lifeArea("Housing"))
                IndexTag(.topicAndLifeArea("Transportation"))
            }),
            ["Topic: Housing", "Life area: Housing", "Topic and life area: Transportation"],
            "the glyph is not read"
        )

        let transportation = SubscriptionsConfig.subTransportation
        let slip = BillSlipContent(
            bill: Self.bill(topic: transportation, lifeAreas: [transportation]),
            profile: Self.reader(topics: [transportation], lifeAreas: [transportation]),
            now: Self.now
        )
        let spoken = slip.accessibilityLabel(now: Self.now, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "America/New_York")!)
        XCTAssertTrue(spoken.contains("Topic and life area: Transportation."), spoken)
        XCTAssertFalse(spoken.contains("Topic: Transportation"), spoken)
        XCTAssertFalse(spoken.contains("Life area: Transportation"), spoken)
    }

    // MARK: - Accessibility sizes

    /// The neutral glyph keeps the AX5 rule of spec 7.2: a long word stays whole in a phone-wide column (343 pt), the
    /// glyph above it where the two do not fit on a line, and a word wider than the column ("Telecommunications" at
    /// AX5) wraps and never shrinks. The life areas' longest words, and the topics' that a merged tag can carry.
    func testLongTagWordsStillStayWholeWithTheNewGlyph() throws {
        let words = ["Transportation", "Development", "Ownership", "Insurance", "Infrastructure", "Healthcare"]
        for size in [DynamicTypeSize.accessibility3, .accessibility5] {
            for word in words {
                for kind in [IndexTag.Kind.lifeArea(word), .topicAndLifeArea(word)] {
                    XCTAssertEqual(try lines(of: IndexTag(kind), size: size, width: 343), 1, "\(kind.accessibilityLabel) at \(size)")
                }
            }
        }
        for kind in [IndexTag.Kind.lifeArea("Telecommunications"), .topicAndLifeArea("Telecommunications")] {
            XCTAssertEqual(try lines(of: IndexTag(kind), size: .accessibility3, width: 343), 1, "\(kind.accessibilityLabel) at AX3")
            XCTAssertEqual(try lines(of: IndexTag(kind), size: .accessibility5, width: 343), 2, "\(kind.accessibilityLabel) at AX5 wraps, never shrinks")
        }
    }

    // MARK: - Helpers

    /// A fixed day in the 119th Congress, so the slip's spoken sentence does not change with the date.
    private static let now = ISO8601DateFormatter().date(from: "2026-06-15T16:00:00Z")!

    private static func bill(topic: String?, lifeAreas: [String], inTheNews: Bool = false) -> Bill {
        Bill(
            id: UUID.deterministic(from: "BILLS-119hr4321"),
            title: "Safer Roads Act",
            category: SubscriptionsConfig.categoryScienceTechnologyAndInfrastructure,
            subCategory: topic,
            soWhat: "",
            lifeAreas: lifeAreas,
            billStatus: .new,
            guid: "BILLS-119hr4321",
            congress: "119",
            billType: "hr",
            billID: "4321",
            userVoted: false,
            isPriority: inTheNews
        )
    }

    private static func reader(topics: [String], lifeAreas: [String]) -> UserProfile {
        UserProfile(
            id: "reader", email: "", district: "", state: "", avatarName: nil,
            subscribedSubCategories: topics, subscribedLifeAreas: lifeAreas,
            subscribedMemberIDs: [], watchedBillGUIDs: [], selectedBillContentTypes: []
        )
    }

    /// How many lines the one text in `view` is finally set in at `size`, `width` wide, read through a
    /// `TextRenderer` while the view is drawn (the last drawing is the one in the image).
    private func lines(of view: some View, size: DynamicTypeSize, width: CGFloat) throws -> Int? {
        let recorder = TextLineRecorder()
        let renderer = ImageRenderer(
            content: view
                .textRenderer(TextLineRecorder.Renderer(recorder: recorder))
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.dynamicTypeSize, size)
        )
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        _ = try XCTUnwrap(renderer.cgImage, "render failed at \(size)")
        return recorder.lines.last
    }

    private final class TextLineRecorder: @unchecked Sendable {
        var lines: [Int] = []

        struct Renderer: TextRenderer {
            let recorder: TextLineRecorder

            func draw(layout: Text.Layout, in context: inout GraphicsContext) {
                recorder.lines.append(layout.count)
                for line in layout {
                    context.draw(line)
                }
            }
        }
    }
}
