import XCTest
@testable import Billboard

/// The names a roll call's rows show (`RollCallMemberNames`): the members manifest's, first name first, or the roll
/// call's own name tidied (`RollCallName`) for a member the manifest does not have. Members who share a name stay
/// tellable apart, and a form that is not known is shown as the roll call has it.
@MainActor
final class RollCallMemberNamesTests: XCTestCase {
    // MARK: - Fixtures

    private static func member(_ id: String, _ name: String) -> Bill.OfficialVoteMember {
        Bill.OfficialVoteMember(bioguideId: id, displayName: name, party: nil, state: nil, district: nil, votePosition: "Yea")
    }

    /// The members manifest by upper-cased bioguide ID, as How Congress voted builds it.
    private static func manifest(_ names: [String: String]) throws -> [String: CongressMemberManifestItem] {
        let rows = names.map { ["bioguideId": $0.key, "name": $0.value] }
        let items = try JSONDecoder().decode([CongressMemberManifestItem].self, from: JSONEncoder().encode(rows))
        return Dictionary(uniqueKeysWithValues: items.map { ($0.id.uppercased(), $0) })
    }

    /// The names shown for `members`, in their order, on a roll call of `date`.
    private func shown(
        _ members: [Bill.OfficialVoteMember],
        date: String? = "2026-10-13",
        manifest: [String: CongressMemberManifestItem] = [:]
    ) -> [String] {
        let names = RollCallMemberNames(members, date: date, manifest: manifest)
        return members.map(names.name(of:))
    }

    // MARK: - From the members manifest

    func testAMemberInTheManifestHasTheManifestsName() throws {
        let manifest = try Self.manifest([
            "K000384": "Tim Kaine",
            "W000831": "James R. Walkinshaw",
            "B000490": "Sanford D. Bishop, Jr.",
            "C001103": "Earl L. \"Buddy\" Carter"
        ])
        let kaine = Self.member("K000384", "Kaine (D-VA)")
        XCTAssertEqual(shown([kaine], manifest: manifest), ["Tim Kaine"], "the Senate's form")
        XCTAssertEqual(
            shown([
                Self.member("W000831", "Walkinshaw, James"),
                Self.member("B000490", "Bishop, Sanford"),
                Self.member("C001103", "Carter, Earl")
            ], manifest: manifest),
            ["James R. Walkinshaw", "Sanford D. Bishop, Jr.", "Earl L. \"Buddy\" Carter"],
            "the House's form"
        )
        let lowerCased = Self.member("k000384", "Kaine (D-VA)")
        XCTAssertEqual(shown([lowerCased], manifest: manifest), ["Tim Kaine"], "the ID in any case")
    }

    /// Darline Graham took Lindsey Graham's seat on July 14, 2026. The server gives her ID to "Graham (R-SC)" on some
    /// roll calls from before that day, which are his votes: those keep the roll call's name, true of either.
    func testASuccessorsNameIsNotGivenToTheirPredecessorsVotes() throws {
        let graham = Self.member("G000608", "Graham (R-SC)")
        let scott = Self.member("S001184", "Scott (R-SC)")
        let manifest = try Self.manifest(["G000608": "Darline Graham", "S001184": "Tim Scott"])
        let before = ["2025-10-08T11:29:00.000Z", "2026-05-13T17:35:00.000Z", "2026-07-13", "2026-07-13T23:59:00.000Z"]
        for date in before {
            XCTAssertEqual(shown([graham, scott], date: date, manifest: manifest), ["Graham", "Tim Scott"], date)
        }
        for date in [nil, "", "July 30, 2026"] {
            XCTAssertEqual(
                shown([graham, scott], date: date, manifest: manifest),
                ["Graham", "Tim Scott"],
                "no day to tell by: \(date ?? "nil")"
            )
        }
        for date in ["2026-07-14", "2026-07-14T14:30:00.000Z", "2026-07-30T11:30:00.000Z", "2026-10-13"] {
            XCTAssertEqual(shown([graham, scott], date: date, manifest: manifest), ["Darline Graham", "Tim Scott"], date)
        }

        let lowerCased = Self.member("g000608", "Graham (R-SC)")
        XCTAssertEqual(shown([lowerCased], date: "2025-10-08", manifest: manifest), ["Graham"], "the ID in any case")
        let other = Self.member("X000001", "Graham (D-FL)")
        XCTAssertEqual(
            shown([graham, other], date: "2025-10-08", manifest: manifest),
            ["Graham (R-SC)", "Graham (D-FL)"],
            "a shared last name still keeps the party and state"
        )
    }

    // MARK: - Not in the manifest

    func testAMemberNotInTheManifestHasTheRollCallsNameTidied() throws {
        let senate = [
            Self.member("K000384", "Kaine (D-VA)"),
            Self.member("C001113", "Cortez Masto (D-NV)"),
            Self.member("K000383", "King (I-ME)")
        ]
        XCTAssertEqual(shown(senate), ["Kaine", "Cortez Masto", "King"])
        let house = [Self.member("W000831", "Walkinshaw, James"), Self.member("W000797", "Wasserman Schultz, Debbie")]
        XCTAssertEqual(shown(house), ["James Walkinshaw", "Debbie Wasserman Schultz"])

        // One of them in the manifest, and one with a blank name there.
        let manifest = try Self.manifest(["K000384": "Tim Kaine", "K000383": " "])
        XCTAssertEqual(shown(senate, manifest: manifest), ["Tim Kaine", "Cortez Masto", "King"])
    }

    func testSuffixesNicknamesAndInitials() {
        let cases: [(rollCall: String, shown: String)] = [
            ("Carter, Earl L. \"Buddy\"", "Earl L. \"Buddy\" Carter"),
            ("Bishop, Sanford D., Jr.", "Sanford D. Bishop, Jr."),
            ("Bishop, Sanford D. Jr.", "Sanford D. Bishop, Jr."),
            ("Bishop, Jr., Sanford D.", "Sanford D. Bishop, Jr."),
            ("Bishop Jr., Sanford D.", "Sanford D. Bishop Jr."),
            ("Kennedy, Joseph P., III", "Joseph P. Kennedy III"),
            ("Steube, W.", "W. Steube"),
            ("De La Cruz, Monica", "Monica De La Cruz"),
            ("  Walkinshaw ,  James ", "James Walkinshaw"),
            ("Walkinshaw, James (D-VA)", "James Walkinshaw"),
            ("Smith (NJ)", "Smith"),
            // First name first already.
            ("Sanford D. Bishop, Jr.", "Sanford D. Bishop, Jr."),
            ("Tim Kaine (D-VA)", "Tim Kaine"),
            ("Jordan Ellis", "Jordan Ellis")
        ]
        for (rollCall, expected) in cases {
            XCTAssertEqual(shown([Self.member("X000001", rollCall)]), [expected], rollCall)
        }
    }

    func testAFormThatIsNotKnownIsShownAsItIs() {
        let forms = [
            "Smith, John, M.D.", "Smith, John, Jr., III", "Smith, John, M.D. (R-TX)", "Smith,", ", John",
            "Smith (Retired)", "Smith (R-ZZ)", "Smith (r-tx)", "Smith, John (R-TX-07)", "(D-VA)", "X000001", ""
        ]
        for form in forms {
            XCTAssertEqual(shown([Self.member("X000001", form)]), [form], form)
        }
    }

    // MARK: - Shared names

    /// Two senators named Scott, whom the Senate's roll call tells apart only by party and state.
    func testSenatorsWithTheSameLastNameKeepTheirPartyAndState() throws {
        let florida = Self.member("S001217", "Scott (R-FL)")
        let southCarolina = Self.member("S001184", "Scott (R-SC)")
        let kaine = Self.member("K000384", "Kaine (D-VA)")
        XCTAssertEqual(shown([florida, southCarolina, kaine]), ["Scott (R-FL)", "Scott (R-SC)", "Kaine"])

        // One still in the manifest: the other is not left as a bare "Scott" beside him.
        let one = try Self.manifest(["S001184": "Tim Scott"])
        XCTAssertEqual(shown([florida, southCarolina, kaine], manifest: one), ["Scott (R-FL)", "Tim Scott", "Kaine"])
        let both = try Self.manifest(["S001184": "Tim Scott", "S001217": "Rick Scott"])
        XCTAssertEqual(shown([florida, southCarolina], manifest: both), ["Rick Scott", "Tim Scott"])

        XCTAssertEqual(shown([florida, kaine]), ["Scott", "Kaine"], "nobody shares it on this roll call")
        XCTAssertEqual(shown([florida, florida]), ["Scott", "Scott"], "the same member listed twice is not another")
        XCTAssertEqual(
            shown([Self.member("L000570", "Lujan (D-NM)"), Self.member("X000001", "Luján, Alex")]),
            ["Lujan (D-NM)", "Alex Luján"],
            "accents aside"
        )
    }

    /// House members with the same last name have their first names; brackets stay only on a whole name two share.
    func testHouseMembersWithTheSameLastNameHaveTheirFirstNames() {
        XCTAssertEqual(
            shown([Self.member("S000510", "Smith, Adam"), Self.member("S001195", "Smith, Jason")]),
            ["Adam Smith", "Jason Smith"]
        )
        XCTAssertEqual(
            shown([
                Self.member("R000575", "Rogers, Mike (R-AL)"),
                Self.member("R000572", "Rogers, Mike (R-MI)"),
                Self.member("R000395", "Rogers, Hal (R-KY)")
            ]),
            ["Mike Rogers (R-AL)", "Mike Rogers (R-MI)", "Hal Rogers"]
        )
        XCTAssertEqual(
            shown([Self.member("S000522", "Smith (NJ)"), Self.member("S000510", "Smith, Adam")]),
            ["Smith (NJ)", "Adam Smith"]
        )
    }
}
