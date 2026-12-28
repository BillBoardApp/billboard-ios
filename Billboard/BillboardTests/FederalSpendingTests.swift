import Foundation
import XCTest
@testable import Billboard

/// "Where federal money goes": the arithmetic of a share, the answer of `GET /federal-spending` decoded from the
/// backend's own fixture and checked against its own total, the request, the words, and the copy kept on the device.
@MainActor
final class FederalSpendingTests: XCTestCase {
    // MARK: - Fixtures

    /// billboard-backend contracts/fixtures/entities/federal-spending.v1.valid.json, as it is.
    static let backendFixture = #"""
    {
      "fiscalYear": 2026,
      "totalCents": 700000000000000,
      "areas": [
        {
          "id": "socialSecurity",
          "name": "Social Security",
          "sourceName": "Social Security",
          "amountCents": 400000000000050,
          "laws": [{ "billGuid": "BILLS-119hr7148", "parts": ["Labor, Health and Human Services, and Education"] }],
          "setBy": "lastingLaws"
        },
        {
          "id": "nationalDefense",
          "name": "National defense",
          "sourceName": "National Defense",
          "amountCents": 250000000000000,
          "laws": [
            { "billGuid": "BILLS-119hr6938", "parts": ["Commerce, Justice, Science", "Energy and Water Development"] },
            { "billGuid": "BILLS-119hr7148", "parts": ["Defense"] }
          ],
          "setBy": "yearlyBills"
        },
        {
          "id": "netInterest",
          "name": "Interest on the debt",
          "sourceName": "Net Interest",
          "amountCents": 65000000000000,
          "laws": []
        },
        {
          "id": "offsettingReceipts",
          "name": "Money that comes back",
          "sourceName": "Undistributed Offsetting Receipts",
          "amountCents": -15000000000050,
          "laws": []
        }
      ],
      "laws": [
        {
          "billGuid": "BILLS-119hr6938",
          "title": "Commerce, Justice, Science; Energy and Water Development; and Interior and Environment Appropriations Act, 2026",
          "publicLaw": "119-74",
          "becameLawOn": "2026-01-23"
        },
        {
          "billGuid": "BILLS-119hr7148",
          "title": "Consolidated Appropriations Act, 2026",
          "publicLaw": "119-75",
          "becameLawOn": "2026-02-03"
        }
      ],
      "whoDecides": {
        "fiscalYear": 2025,
        "totalCents": 680000000000000,
        "yearlyBillsCents": 180000000000000,
        "lastingLawsCents": 405000000000000,
        "interestCents": 95000000000000,
        "source": {
          "publisher": "Congressional Budget Office",
          "title": "Historical Budget Data, February 2026",
          "url": "https://github.com/US-CBO/cbo-data",
          "readOn": "2026-12-23"
        }
      },
      "areasSetBy": {
        "fiscalYear": 2025,
        "source": {
          "publisher": "Office of Management and Budget",
          "title": "Historical Tables, Table 8.7",
          "url": "https://www.whitehouse.gov/omb/information-resources/budget/historical-tables/",
          "readOn": "2026-12-27"
        }
      },
      "source": {
        "publisher": "U.S. Treasury",
        "title": "Monthly Treasury Statement, September 2026",
        "url": "https://fiscaldata.treasury.gov/datasets/monthly-treasury-statement/",
        "readOn": "2026-12-23"
      }
    }
    """#

    private static let law = FederalSpending.Law(
        billGuid: "BILLS-119hr6938",
        title: "Commerce, Justice, Science; Energy and Water Development; and Interior and Environment Appropriations Act, 2026",
        parts: ["Commerce, Justice, Science", "Energy and Water Development"]
    )
    private static let largeLaw = FederalSpending.Law(
        billGuid: "BILLS-119hr7148",
        title: "Consolidated Appropriations Act, 2026",
        parts: ["Defense"]
    )
    /// The longest title of the year's four laws, with the longest name of a part.
    private static let longestLaw = FederalSpending.Law(
        billGuid: "BILLS-119hr5371",
        title: "Continuing Appropriations, Agriculture, Legislative Branch, Military Construction and Veterans Affairs, and Extensions Act, 2026",
        parts: ["Agriculture, Rural Development, and Food and Drug Administration"]
    )

    /// A whole year of nineteen areas, as many as Treasury has: seven large ones, ten smaller ones and two below zero.
    /// The amounts are made up, in billions of dollars.
    static let sampleYear: FederalSpending.Year = {
        let areas: [(id: String, name: String, sourceName: String, billions: Int)] = [
            ("socialSecurity", "Social Security", "Social Security", 1680),
            ("medicare", "Medicare", "Medicare", 1080),
            ("netInterest", "Interest on the debt", "Net Interest", 1050),
            ("health", "Medicaid and other health care", "Health", 1010),
            ("nationalDefense", "National defense", "National Defense", 950),
            ("incomeSecurity", "Income support and federal pensions", "Income Security", 690),
            ("veterans", "Veterans", "Veterans Benefits and Services", 415),
            ("transportation", "Transportation", "Transportation", 140),
            ("justice", "Law enforcement, courts and prisons", "Administration of Justice", 110),
            ("education", "Education, job training and social services", "Education, Training, Employment, and Social Services", 105),
            ("communityDevelopment", "Disaster help and community development", "Community and Regional Development", 65),
            ("naturalResources", "Land, water and the environment", "Natural Resources and Environment", 60),
            ("agriculture", "Farming", "Agriculture", 55),
            ("internationalAffairs", "Foreign affairs and aid", "International Affairs", 50),
            ("science", "Science and space", "General Science, Space, and Technology", 40),
            ("generalGovernment", "Running the government", "General Government", 30),
            ("energy", "Energy", "Energy", 20),
            ("commerceAndHousing", "Business, mail and housing loans", "Commerce and Housing Credit", -15),
            ("offsettingReceipts", "Money that comes back", "Undistributed Offsetting Receipts", -150)
        ]
        let laws: [String: [FederalSpending.Law]] = ["netInterest": [], "offsettingReceipts": [], "agriculture": [longestLaw]]
        let lastingLaws = ["socialSecurity", "medicare", "health", "incomeSecurity", "veterans"]
        let both = ["agriculture", "generalGovernment", "energy"]
        let notSaid = ["netInterest", "commerceAndHousing", "offsettingReceipts"]
        return FederalSpending.Year(
            fiscalYear: 2026,
            totalCents: areas.reduce(0) { $0 + $1.billions } * centsPerBillion,
            areas: areas.map { area in
                FederalSpending.Area(
                    id: area.id,
                    name: area.name,
                    sourceName: area.sourceName,
                    amountCents: area.billions * centsPerBillion,
                    laws: laws[area.id] ?? [law, largeLaw],
                    setBy: notSaid.contains(area.id) ? nil
                        : lastingLaws.contains(area.id) ? .lastingLaws
                        : both.contains(area.id) ? .both : .yearlyBills
                )
            },
            areasSetBy: .init(
                fiscalYear: 2025,
                source: .init(publisher: "Office of Management and Budget", title: "Historical Tables, Table 8.7")
            ),
            source: .init(publisher: "U.S. Treasury", title: "Monthly Treasury Statement, September 2026")
        )
    }()

    static let sample = FederalSpending(
        year: sampleYear,
        whoDecides: FederalSpending.WhoDecides(
            fiscalYear: 2025,
            totalCents: 7000 * centsPerBillion,
            yearlyBillsCents: 1890 * centsPerBillion,
            lastingLawsCents: 4130 * centsPerBillion,
            interestCents: 980 * centsPerBillion,
            source: .init(publisher: "Congressional Budget Office", title: "Historical Budget Data, February 2026")
        )
    )

    private static let centsPerBillion = 100_000_000_000

    /// The fixture with one piece of its text replaced.
    private func fixture(_ old: String, _ new: String) -> Data {
        XCTAssertTrue(Self.backendFixture.contains(old), old)
        return Data(Self.backendFixture.replacingOccurrences(of: old, with: new).utf8)
    }

    // MARK: - The arithmetic

    func testAShareIsRoundedToTheNearestCentOfADollar() {
        let cases: [(amount: Int, total: Int, cents: Int?)] = [
            (14_503, 100_000, 15),
            (14_499, 100_000, 14),
            (14_500, 100_000, 15),
            (22_540, 100_000, 23),
            (1_000, 100_000, 1),
            (1_499, 100_000, 1),
            // Under one cent is said as under one cent, though 0.999 would round to 1.
            (999, 100_000, nil),
            (1, 100_000, nil),
            (0, 100_000, nil),
            // Money that comes back has a share too, counted the same way. The words say it is subtracted.
            (-2_096, 100_000, 2),
            (-1_500, 100_000, 2),
            (-209, 100_000, nil),
            // An area can be more than the total when much comes back.
            (150_000, 100_000, 150)
        ]
        for (amount, total, cents) in cases {
            XCTAssertEqual(SpendingShare(amountCents: amount, totalCents: total).centsOfADollar, cents, "\(amount) of \(total)")
        }
        XCTAssertNil(SpendingShare(amountCents: 5, totalCents: 0).centsOfADollar, "no total, no share")
        XCTAssertEqual(SpendingShare(amountCents: .max, totalCents: .max).centsOfADollar, 100, "no overflow")
        XCTAssertEqual(SpendingShare(amountCents: .min, totalCents: .max).centsOfADollar, 100, "no overflow")
        XCTAssertEqual(SpendingShare(amountCents: .max, totalCents: 1).centsOfADollar, .max, "no overflow")
    }

    func testMoneyIsSaidInTrillionsOrBillions() {
        let million = 100_000_000
        let billion = Self.centsPerBillion
        let trillion = 1000 * billion
        let cases: [(cents: Int, words: String)] = [
            (739_579_998_331_323, "$7.4 trillion"),
            (166_709_726_519_446, "$1.7 trillion"),
            (96_516_035_682_148, "$965.2 billion"),
            (2_097_086_000_928, "$21 billion"),
            (7 * trillion, "$7 trillion"),
            (trillion, "$1 trillion"),
            // The unit is chosen after rounding: never "$1000 billion".
            (999_940 * million, "$999.9 billion"),
            (999_950 * million, "$1 trillion"),
            (1_050 * million, "$1.1 billion"),
            (400 * million, "$400 million"),
            (-15_501_877_852_626, "\u{2212}$155 billion"),
            // An amount that rounds to nothing has no unit and no minus sign.
            (0, "$0"),
            (4_999_999, "$0"),
            (-4_999_999, "$0"),
            (5_000_000, "$0.1 million"),
            (-5_000_000, "\u{2212}$0.1 million")
        ]
        for (cents, words) in cases {
            XCTAssertEqual(SpendingShare.money(cents), words, "\(cents)")
        }
    }

    func testPartsAddUpOnlyToTheirExactTotal() {
        XCTAssertTrue(SpendingShare.addsUp([5, 3, -1], to: 7))
        XCTAssertFalse(SpendingShare.addsUp([5, 3, -1], to: 8), "one cent off")
        XCTAssertFalse(SpendingShare.addsUp([], to: 0), "a total of nothing has no shares")
        XCTAssertFalse(SpendingShare.addsUp([1, -2], to: -1))
        XCTAssertFalse(SpendingShare.addsUp([.max, .max], to: 7), "no overflow")
    }

    func testBarsShareTheScaleOfTheLongest() {
        XCTAssertEqual(SpendingShare(amountCents: 20, totalCents: 100).barFraction(longestCents: 20), 1)
        XCTAssertEqual(SpendingShare(amountCents: 5, totalCents: 100).barFraction(longestCents: 20), 0.25)
        XCTAssertNil(SpendingShare(amountCents: 0, totalCents: 100).barFraction(longestCents: 20), "nothing spent, no bar")
        XCTAssertNil(SpendingShare(amountCents: -5, totalCents: 100).barFraction(longestCents: 20), "money that comes back has no bar")
    }

    // MARK: - The answer

    func testTheBackendFixtureDecodes() throws {
        let spending = try FederalSpendingService.decode(Data(Self.backendFixture.utf8))
        let year = try XCTUnwrap(spending.year)
        XCTAssertEqual(year.fiscalYear, 2026)
        XCTAssertEqual(year.totalCents, 700_000_000_000_000)
        XCTAssertEqual(year.areas.map(\.id), ["socialSecurity", "nationalDefense", "netInterest", "offsettingReceipts"], "the server's order")
        XCTAssertEqual(year.areas[1].name, "National defense")
        XCTAssertEqual(year.areas[1].sourceName, "National Defense")
        XCTAssertEqual(year.areas[1].laws, [
            Self.law,
            FederalSpending.Law(billGuid: "BILLS-119hr7148", title: "Consolidated Appropriations Act, 2026", parts: ["Defense"])
        ], "each law with its title and the parts that cover this area")
        XCTAssertEqual(year.areas[2].laws, [])
        XCTAssertEqual(year.areas[3].amountCents, -15_000_000_000_050)
        XCTAssertEqual(year.areas.map(\.setBy), [.lastingLaws, .yearlyBills, nil, nil])
        XCTAssertEqual(year.areasSetBy, .init(
            fiscalYear: 2025,
            source: .init(publisher: "Office of Management and Budget", title: "Historical Tables, Table 8.7")
        ))
        XCTAssertEqual(year.source, .init(publisher: "U.S. Treasury", title: "Monthly Treasury Statement, September 2026"))

        let whoDecides = try XCTUnwrap(spending.whoDecides)
        XCTAssertEqual(whoDecides.fiscalYear, 2025)
        XCTAssertEqual(whoDecides.yearlyBills.centsOfADollar, 26)
        XCTAssertEqual(whoDecides.lastingLaws.centsOfADollar, 60)
        XCTAssertEqual(whoDecides.interest.centsOfADollar, 14)
        XCTAssertEqual(whoDecides.source.publisher, "Congressional Budget Office")
    }

    /// Each block stands on its own total: one that does not add up is left out, and the other stays.
    func testABlockThatDoesNotAddUpIsLeftOut() throws {
        let areasOff = try FederalSpendingService.decode(fixture("\"amountCents\": 65000000000000", "\"amountCents\": 65000000000001"))
        XCTAssertNil(areasOff.year, "one cent off")
        XCTAssertNotNil(areasOff.whoDecides)

        let whoDecidesOff = try FederalSpendingService.decode(fixture("\"interestCents\": 95000000000000", "\"interestCents\": 95000000000001"))
        XCTAssertNotNil(whoDecidesOff.year)
        XCTAssertNil(whoDecidesOff.whoDecides, "one cent off")

        let belowZero = Data(Self.backendFixture
            .replacingOccurrences(of: "\"interestCents\": 95000000000000", with: "\"interestCents\": -5000000000000")
            .replacingOccurrences(of: "\"yearlyBillsCents\": 180000000000000", with: "\"yearlyBillsCents\": 280000000000000").utf8)
        XCTAssertNil(try FederalSpendingService.decode(belowZero).whoDecides, "a share of who decides is never below zero")

        let twice = try FederalSpendingService.decode(fixture("\"id\": \"netInterest\"", "\"id\": \"nationalDefense\""))
        XCTAssertNil(twice.year, "an area listed twice")
    }

    func testTheAnswerMayHaveNoWhoDecides() throws {
        let start = try XCTUnwrap(Self.backendFixture.range(of: "\"whoDecides\""))
        let end = try XCTUnwrap(Self.backendFixture.range(of: "\"areasSetBy\""))
        let spending = try FederalSpendingService.decode(Data((Self.backendFixture[..<start.lowerBound] + Self.backendFixture[end.lowerBound...]).utf8))
        XCTAssertNotNil(spending.year)
        XCTAssertNil(spending.whoDecides)
    }

    /// An older server says nothing about who sets an area's money, and a newer one may say something this version does
    /// not know. Neither costs the page its areas.
    func testAnAreaMayNotSayWhoSetsItsMoney() throws {
        let start = try XCTUnwrap(Self.backendFixture.range(of: "\"areasSetBy\""))
        let end = try XCTUnwrap(Self.backendFixture.range(of: "\"source\": {\n    \"publisher\": \"U.S. Treasury\""))
        let older = (Self.backendFixture[..<start.lowerBound] + Self.backendFixture[end.lowerBound...])
            .replacingOccurrences(of: ",\n      \"setBy\": \"lastingLaws\"", with: "")
            .replacingOccurrences(of: ",\n      \"setBy\": \"yearlyBills\"", with: "")
        XCTAssertFalse(older.lowercased().contains("setby"), older)
        let olderYear = try XCTUnwrap(FederalSpendingService.decode(Data(older.utf8)).year)
        XCTAssertEqual(olderYear.areas.map(\.setBy), [nil, nil, nil, nil])
        XCTAssertNil(olderYear.areasSetBy)

        let newerYear = try XCTUnwrap(FederalSpendingService.decode(fixture("\"setBy\": \"lastingLaws\"", "\"setBy\": \"aNewWay\"")).year)
        XCTAssertEqual(newerYear.areas.map(\.setBy), [nil, .yearlyBills, nil, nil])
    }

    /// A law the answer does not describe has no title to show, so its row is left out.
    func testALawWithoutItsTitleIsLeftOut() throws {
        let old = "\"billGuid\": \"BILLS-119hr7148\",\n      \"title\""
        let spending = try FederalSpendingService.decode(fixture(old, "\"billGuid\": \"BILLS-119hr1\",\n      \"title\""))
        XCTAssertEqual(spending.year?.areas.map { $0.laws.map(\.billGuid) }, [[], ["BILLS-119hr6938"], [], []])
    }

    func testAnAnswerWithNothingToShowThrows() {
        XCTAssertThrowsError(try FederalSpendingService.decode(Data()))
        XCTAssertThrowsError(try FederalSpendingService.decode(Data(#"{"areas":"none"}"#.utf8)))
        let neither = Data(Self.backendFixture
            .replacingOccurrences(of: "\"totalCents\": 700000000000000", with: "\"totalCents\": 700000000000001")
            .replacingOccurrences(of: "\"totalCents\": 680000000000000", with: "\"totalCents\": 680000000000001").utf8)
        XCTAssertThrowsError(try FederalSpendingService.decode(neither), "neither block adds up")
    }

    func testTheRequestIsASignedInGet() async throws {
        let transport = RecordingTransport()
        transport.responses = [Data(Self.backendFixture.utf8)]
        let spending = try await APIClient.$current.withValue(transport.client) {
            try await FederalSpendingService.fetchFederalSpending()
        }
        XCTAssertNotNil(spending.year)
        XCTAssertEqual(transport.requests, [
            APIClient.Request(
                method: .get,
                path: "federal-spending",
                queryParameters: nil,
                body: nil,
                label: "FederalSpendingService federal-spending",
                authMode: .requireSignedIn,
                traceTimeline: false
            )
        ])
    }

    // MARK: - The rows

    func testTheFirstSevenAreasLeadAndTheRestAreTogether() {
        let year = Self.sampleYear
        XCTAssertEqual(year.leadingAreas.map(\.id), [
            "socialSecurity", "medicare", "netInterest", "health", "nationalDefense", "incomeSecurity", "veterans"
        ])
        XCTAssertEqual(year.smallerAreas.map(\.id), [
            "transportation", "justice", "education", "communityDevelopment", "naturalResources", "agriculture",
            "internationalAffairs", "science", "generalGovernment", "energy"
        ])
        XCTAssertEqual(year.areasBelowZero.map(\.id), ["commerceAndHousing", "offsettingReceipts"])
        XCTAssertEqual(year.smallerAreasCents, 675 * Self.centsPerBillion)
        XCTAssertEqual(year.longestBarCents, 1680 * Self.centsPerBillion)
        let rows = year.leadingAreas.map(\.amountCents) + [year.smallerAreasCents] + year.areasBelowZero.map(\.amountCents)
        XCTAssertTrue(SpendingShare.addsUp(rows, to: year.totalCents), "the first page's rows add up to the total")
    }

    /// Everything else stands for more than one area, and is the scale's longest bar when it is the largest.
    func testAShortListHasNoEverythingElse() {
        func year(_ amounts: [Int]) -> FederalSpending.Year {
            FederalSpending.Year(
                fiscalYear: 2026,
                totalCents: amounts.reduce(0, +),
                areas: amounts.enumerated().map { .init(id: "\($0.offset)", name: "", sourceName: "", amountCents: $0.element, laws: [], setBy: nil) },
                areasSetBy: nil,
                source: .init(publisher: "", title: "")
            )
        }
        XCTAssertEqual(year(Array(repeating: 5, count: 8)).leadingAreas.count, 8)
        XCTAssertEqual(year(Array(repeating: 5, count: 8)).smallerAreas.count, 0)
        XCTAssertEqual(year(Array(repeating: 5, count: 9)).leadingAreas.count, 7)
        XCTAssertEqual(year(Array(repeating: 5, count: 9)).smallerAreas.count, 2)
        XCTAssertEqual(year(Array(repeating: 5, count: 9)).longestBarCents, 10)
    }

    // MARK: - The words

    func testTheWords() throws {
        typealias Copy = FederalSpendingCopy
        XCTAssertEqual(Copy.title, "Where federal money goes")
        XCTAssertEqual(Copy.rowSubtitle, "What each dollar is spent on")
        XCTAssertEqual(
            Copy.intro(Self.sampleYear),
            "In fiscal 2026, the federal government spent $7.4 trillion. Here is where each dollar went."
        )
        XCTAssertEqual(Copy.governmentYear, "The government's year runs from October 1 to September 30.")
        let share = SpendingShare(amountCents: 23, totalCents: 100)
        let small = SpendingShare(amountCents: 1, totalCents: 1000)
        let one = SpendingShare(amountCents: 1, totalCents: 100)
        XCTAssertEqual(Copy.ofEveryDollar(share), "About 23¢ of every dollar")
        XCTAssertEqual(Copy.ofEveryDollar(small), "Less than 1¢ of every dollar")
        XCTAssertEqual(Copy.ofEveryDollar(share, spoken: true), "About 23 cents of every dollar")
        XCTAssertEqual(Copy.ofEveryDollar(small, spoken: true), "Less than 1 cent of every dollar")
        XCTAssertEqual(Copy.ofEveryDollar(one, spoken: true), "About 1 cent of every dollar")
        // Money that comes back is subtracted, so its share is never worded as spent.
        let back = SpendingShare(amountCents: -2, totalCents: 100)
        let oneBack = SpendingShare(amountCents: -1, totalCents: 100)
        let smallBack = SpendingShare(amountCents: -1, totalCents: 1000)
        XCTAssertEqual(Copy.ofEveryDollar(back), "Subtracts about 2¢ from every dollar")
        XCTAssertEqual(Copy.ofEveryDollar(smallBack), "Subtracts less than 1¢ from every dollar")
        XCTAssertEqual(Copy.ofEveryDollar(back, spoken: true), "Subtracts about 2 cents from every dollar")
        XCTAssertEqual(Copy.ofEveryDollar(oneBack, spoken: true), "Subtracts about 1 cent from every dollar")
        XCTAssertEqual(Copy.ofEveryDollar(smallBack, spoken: true), "Subtracts less than 1 cent from every dollar")

        let whoDecides = try XCTUnwrap(Self.sample.whoDecides)
        XCTAssertEqual(Copy.whoDecidesTitle, "Who decides")
        XCTAssertEqual(Copy.whoDecides(whoDecides), [
            "About 27¢ is set in spending bills Congress passes each year.",
            "About 59¢ is set by laws that stay in place until Congress changes them, such as Social Security and Medicare.",
            "About 14¢ is interest on money the government borrowed."
        ])
        XCTAssertEqual(Copy.whoDecides(whoDecides, spoken: true).first, "About 27 cents is set in spending bills Congress passes each year.")
        XCTAssertEqual(Copy.whoDecidesYear(2025), "These three shares are for fiscal 2025.")

        let areas = Dictionary(uniqueKeysWithValues: Self.sampleYear.areas.map { ($0.id, $0) })
        XCTAssertNil(Copy.note(on: try XCTUnwrap(areas["energy"]), fiscalYear: 2026))
        XCTAssertEqual(
            Copy.note(on: try XCTUnwrap(areas["commerceAndHousing"]), fiscalYear: 2026),
            "This area took in more than it spent in fiscal 2026."
        )
        XCTAssertEqual(
            Copy.note(on: try XCTUnwrap(areas["offsettingReceipts"]), fiscalYear: 2026),
            "Some money comes back to the government, such as what agencies pay toward workers' retirement. It is subtracted from spending, so the areas add up to a little more than a dollar."
        )
        XCTAssertEqual(Copy.setBy(.yearlyBills), "Most of this money is set each year in spending bills.")
        XCTAssertEqual(Copy.setBy(.lastingLaws), "Most of this money is set by laws that stay in place.")
        XCTAssertEqual(Copy.setBy(.both), "Yearly bills and lasting laws both set this money.")
        XCTAssertEqual(Copy.setByYear(2025), "Based on fiscal 2025.")
        XCTAssertEqual(Copy.setByYear(2024), "Based on fiscal 2024.", "the server's year")
        XCTAssertEqual(Copy.sourceName(of: try XCTUnwrap(areas["nationalDefense"])), "Treasury calls this area National Defense.")
        XCTAssertNil(Copy.sourceName(of: try XCTUnwrap(areas["medicare"])), "the same name")

        XCTAssertEqual(
            Copy.sources(Self.sample),
            "Sources: U.S. Treasury, Monthly Treasury Statement, September 2026. Congressional Budget Office, fiscal 2025. Office of Management and Budget, fiscal 2025."
        )
        // Only the sources of what the pages show.
        XCTAssertEqual(
            Copy.sources(FederalSpending(year: Self.sampleYear, whoDecides: nil)),
            "Sources: U.S. Treasury, Monthly Treasury Statement, September 2026. Office of Management and Budget, fiscal 2025."
        )
        XCTAssertEqual(
            Copy.sources(FederalSpending(year: Self.sampleYear.withoutAreasSetBy, whoDecides: Self.sample.whoDecides)),
            "Sources: U.S. Treasury, Monthly Treasury Statement, September 2026. Congressional Budget Office, fiscal 2025."
        )
        XCTAssertEqual(
            Copy.sources(FederalSpending(year: nil, whoDecides: Self.sample.whoDecides)),
            "Sources: Congressional Budget Office, fiscal 2025.",
            "no areas, so nothing says who sets their money"
        )
        // The year and the publisher are the server's, each block's own.
        let otherSource = FederalSpending.AreasSetBy(fiscalYear: 2024, source: .init(publisher: "Another Office", title: ""))
        XCTAssertEqual(
            Copy.sources(FederalSpending(year: Self.sampleYear.with(areasSetBy: otherSource), whoDecides: Self.sample.whoDecides)),
            "Sources: U.S. Treasury, Monthly Treasury Statement, September 2026. Congressional Budget Office, fiscal 2025. Another Office, fiscal 2024."
        )
    }

    // MARK: - The store

    private func makeDefaults() throws -> UserDefaults {
        let suite = "federal-spending-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return defaults
    }

    func testTheLastAnswerIsKeptAndShowsOffline() async throws {
        let defaults = try makeDefaults()
        let store = FederalSpendingStore(defaults: defaults, service: FakeFederalSpendingService(Self.sample))
        XCTAssertEqual(store.state, .loading)
        await store.load()
        XCTAssertEqual(store.state, .loaded(Self.sample))

        let offline = FakeFederalSpendingService(Self.sample)
        offline.result = .failure(URLError(.notConnectedToInternet))
        let relaunched = FederalSpendingStore(defaults: defaults, service: offline)
        XCTAssertEqual(relaunched.state, .loaded(Self.sample), "before any request")
        await relaunched.load()
        XCTAssertEqual(offline.fetchCount, 1, "each new page asks for the server's answer")
        XCTAssertEqual(relaunched.state, .loaded(Self.sample), "a failed read keeps it")
    }

    /// An answer kept before the server said who sets each area's money still shows, without it.
    func testAnAnswerKeptByAnEarlierVersionStillLoads() throws {
        let kept = #"""
        {
          "year": {
            "fiscalYear": 2026,
            "totalCents": 5000000000000,
            "areas": [{ "id": "energy", "name": "Energy", "sourceName": "Energy", "amountCents": 5000000000000, "laws": [] }],
            "source": { "publisher": "U.S. Treasury", "title": "Monthly Treasury Statement, September 2026" }
          }
        }
        """#
        let defaults = try makeDefaults()
        defaults.set(Data(kept.utf8), forKey: "BillBoard.federalSpending.v1")
        let store = FederalSpendingStore(defaults: defaults, service: FakeFederalSpendingService(Self.sample))
        XCTAssertEqual(store.state, .loaded(FederalSpending(
            year: .init(
                fiscalYear: 2026,
                totalCents: 5_000_000_000_000,
                areas: [.init(id: "energy", name: "Energy", sourceName: "Energy", amountCents: 5_000_000_000_000, laws: [], setBy: nil)],
                areasSetBy: nil,
                source: .init(publisher: "U.S. Treasury", title: "Monthly Treasury Statement, September 2026")
            ),
            whoDecides: nil
        )))
    }

    func testANewAnswerReplacesTheKeptOne() async throws {
        let defaults = try makeDefaults()
        await FederalSpendingStore(defaults: defaults, service: FakeFederalSpendingService(Self.sample)).load()
        let newer = FederalSpending(year: Self.sampleYear, whoDecides: nil)
        let store = FederalSpendingStore(defaults: defaults, service: FakeFederalSpendingService(newer))
        await store.load()
        XCTAssertEqual(store.state, .loaded(newer))
        XCTAssertEqual(FederalSpendingStore(defaults: defaults, service: FakeFederalSpendingService(Self.sample)).state, .loaded(newer))
    }

    /// An answer whose areas do not add up is a failed read when the page has good ones: they stay, on the page and on
    /// the device. With none, its other block shows until an answer with areas comes.
    func testAnAnswerWithoutItsAreasNeverReplacesOneWithThem() async throws {
        let defaults = try makeDefaults()
        let withoutAreas = FederalSpending(year: nil, whoDecides: Self.sample.whoDecides)
        func open(_ answer: FederalSpending) async -> FederalSpendingStore {
            let store = FederalSpendingStore(defaults: defaults, service: FakeFederalSpendingService(answer))
            await store.load()
            return store
        }
        var store = await open(withoutAreas)
        XCTAssertEqual(store.state, .loaded(withoutAreas), "nothing better to show")
        store = await open(Self.sample)
        XCTAssertEqual(store.state, .loaded(Self.sample))
        store = await open(withoutAreas)
        XCTAssertEqual(store.state, .loaded(Self.sample), "on the page")
        let kept = FederalSpendingStore(defaults: defaults, service: FakeFederalSpendingService(Self.sample))
        XCTAssertEqual(kept.state, .loaded(Self.sample), "on the device")
    }

    /// An older server has no such route: the page says so, and Try again asks again.
    func testAFailedFirstReadSaysSoAndTryAgainReads() async throws {
        let service = FakeFederalSpendingService(Self.sample)
        service.result = .failure(APIServiceError.invalidPayload("federal-spending"))
        let store = FederalSpendingStore(defaults: try makeDefaults(), service: service)
        await store.load()
        XCTAssertEqual(store.state, .failed(message: "We couldn't load spending right now. Try again in a moment."))

        service.result = .failure(URLError(.notConnectedToInternet))
        await store.refresh()
        XCTAssertEqual(store.state, .failed(message: "Can't reach Billboard right now. Check your connection and try again."))

        let gate = CancellableGate()
        service.hold = gate
        service.result = .success(Self.sample)
        let retry = Task { await store.refresh() }
        while service.fetchCount < 3 { await Task.yield() }
        XCTAssertEqual(store.state, .loading, "while it is tried again")
        gate.open()
        await retry.value
        XCTAssertEqual(store.state, .loaded(Self.sample))
    }

    /// Coming back from an area's page reads nothing; pull to refresh always does; a read already out is joined.
    func testThePageReadsOnceAVisit() async throws {
        let service = FakeFederalSpendingService(Self.sample)
        let store = FederalSpendingStore(defaults: try makeDefaults(), service: service)
        await store.load()
        await store.load()
        XCTAssertEqual(service.fetchCount, 1)
        await store.refresh()
        XCTAssertEqual(service.fetchCount, 2)

        let gate = CancellableGate()
        service.hold = gate
        let first = Task { await store.refresh() }
        let second = Task { await store.refresh() }
        while service.fetchCount < 3 { await Task.yield() }
        for _ in 0..<20 { await Task.yield() }
        gate.open()
        await first.value
        await second.value
        XCTAssertEqual(service.fetchCount, 3)
    }

    /// Leaving the page while it loads is not a failure: the read goes on, and its answer is there on the way back.
    func testLeavingThePageMidReadKeepsTheAnswer() async throws {
        let service = FakeFederalSpendingService(Self.sample)
        let gate = CancellableGate()
        service.hold = gate
        let store = FederalSpendingStore(defaults: try makeDefaults(), service: service)
        let visit = Task { await store.load() }
        while service.fetchCount == 0 { await Task.yield() }
        visit.cancel()
        let back = Task { await store.load() }
        gate.open()
        await visit.value
        await back.value
        XCTAssertEqual(service.fetchCount, 1)
        XCTAssertEqual(store.state, .loaded(Self.sample))
    }

    func testSignOutRemovesTheKeptAnswer() async throws {
        for userId in ["spending-test-account", nil] {
            let defaults = try makeDefaults()
            let store = FederalSpendingStore(defaults: defaults, service: FakeFederalSpendingService(Self.sample))
            await store.load()

            UserLocalDataPurge.purge(userId: userId, defaults: defaults)
            let later = FakeFederalSpendingService(Self.sample)
            XCTAssertEqual(FederalSpendingStore(defaults: defaults, service: later).state, .loading, "\(userId ?? "no account")")

            // A store made before the sign-out writes nothing after it.
            await store.refresh()
            XCTAssertEqual(FederalSpendingStore(defaults: defaults, service: later).state, .loading, "\(userId ?? "no account")")
        }
    }
}

extension FederalSpending.Year {
    /// The same year from a server that does not send where the areas' `setBy` comes from.
    var withoutAreasSetBy: Self { with(areasSetBy: nil) }

    func with(areasSetBy: FederalSpending.AreasSetBy?) -> Self {
        .init(fiscalYear: fiscalYear, totalCents: totalCents, areas: areas, areasSetBy: areasSetBy, source: source)
    }
}

/// A `FederalSpendingServicing` with a set answer, which can be held back.
@MainActor
final class FakeFederalSpendingService: FederalSpendingServicing {
    var result: Result<FederalSpending, Error>
    var hold: CancellableGate?
    private(set) var fetchCount = 0

    init(_ spending: FederalSpending) {
        result = .success(spending)
    }

    func fetchFederalSpending() async throws -> FederalSpending {
        fetchCount += 1
        if let hold { try await hold.wait() }
        return try result.get()
    }
}
