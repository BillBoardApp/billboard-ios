import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// Who held the reader's seats on the day of a roll call (a project decision of 2026-12-22): `YourSeatsOnRollCall`'s rules
/// on their own, then How Congress voted with them. A missing holder is never an empty seat, and without a seat history
/// the section is as it was.
@MainActor
final class YourSeatsOnRollCallTests: XCTestCase {
    /// December 15, 2026, in the 119th Congress; and January 10, 2027, after the new House maps begin.
    nonisolated private static let december = Date(timeIntervalSince1970: 1_797_354_000)
    nonisolated private static let january = Date(timeIntervalSince1970: 1_799_600_400)
    private static let mapStates = ["AL", "CA", "FL", "LA", "NC", "OH", "TN", "TX", "UT"]

    // MARK: - Fixtures

    private typealias Seat = CongressSeatHistory.Seat

    private static func member(_ id: String, _ name: String, chamber: String = "House", state: String = "VA", district: String? = "11") throws -> CongressMemberManifestItem {
        var fields = ["bioguideId": id, "name": name, "chamber": chamber, "state": state, "party": "D"]
        fields["district"] = chamber == "House" ? district : nil
        return try JSONDecoder().decode(CongressMemberManifestItem.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    /// Virginia's members now: the reader's House member (VA-11) and two senators, Texas's TX-7, and DC's delegate.
    private static func roster() throws -> [CongressMemberManifestItem] {
        [
            try member("N000001", "Jordan Ellis"),
            try member("S000001", "Riley Hart", chamber: "Senate"),
            try member("S000002", "Avery Stone", chamber: "Senate"),
            try member("X000007", "Casey Moore", state: "TX", district: "07"),
            try member("N000003", "Sky Cedar", state: "DC", district: nil)
        ]
    }

    private static func holder(_ id: String, _ from: String = "2025-01-03", _ through: String? = nil) -> CongressSeatHistory.Holder {
        CongressSeatHistory.Holder(bioguideId: id, from: from, through: through)
    }

    private static func empty(_ from: String, _ through: String) -> CongressSeatHistory.EmptyStretch {
        CongressSeatHistory.EmptyStretch(from: from, through: through)
    }

    /// VA-11: Sam Roe left on May 21, 2026, and Jordan Ellis won the special election and took the seat on September 9.
    private static let specialElection = Seat(
        state: "VA", district: "11",
        holders: [holder("P000001", "2025-01-03", "2026-05-21"), holder("N000001", "2026-09-09")],
        empty: [empty("2026-05-22", "2026-09-08")]
    )

    /// Virginia's Senate seats: Riley Hart's all along; the other passed from Pat Lee to Avery Stone on July 14, 2026.
    private static let senateSeats = [
        Seat(state: "VA", district: nil, holders: [holder("S000001")], empty: []),
        Seat(state: "VA", district: nil, holders: [holder("P000002", "2025-01-03", "2026-07-14"), holder("S000002", "2026-07-14")], empty: [])
    ]

    private static func history(asOf: String = "2026-12-10", house: [Seat] = [], senate: [Seat] = []) -> CongressSeatHistory {
        CongressSeatHistory(
            from: "2025-01-03", asOf: asOf, house: house, senate: senate,
            houseMapChanges: [.init(from: "2027-01-03", states: mapStates)]
        )
    }

    /// A roll call of `ids` and one other person: only one with nobody on it says nothing. `yea` is its count when the list
    /// of members stops short of it.
    private static func rollCall(_ ids: [String], on date: String?, yea: Int? = nil) -> Bill.OfficialChamberVote {
        Bill.OfficialChamberVote(
            yea: yea ?? ids.count + 1, nay: 0, present: 0, notVoting: 0, totalCounted: yea ?? ids.count + 1, actionCode: nil, actionDate: date,
            resultText: "Passed", memberDataAvailable: true,
            members: (ids + ["Z000009"]).map {
                Bill.OfficialVoteMember(bioguideId: $0, displayName: "Name, \($0)", party: "D", state: nil, district: nil, votePosition: "Yea")
            }
        )
    }

    /// The rules' answer for one roll call, with the reader's own members tagged as How Congress voted tags them.
    private func seats(
        _ ids: [String],
        in chamber: CongressChamber = .house,
        on date: String?,
        state: String = "VA",
        district: String = "11",
        manifest: [CongressMemberManifestItem]? = nil,
        history: CongressSeatHistory?,
        now: Date = YourSeatsOnRollCallTests.december,
        yea: Int? = nil
    ) throws -> YourSeatsOnRollCall {
        let manifest = try manifest ?? Self.roster()
        let vote = Self.rollCall(ids, on: date, yea: yea)
        let yours = YourMembersOnRollCalls(state: state, district: district, manifest: manifest, billCongress: 119, now: now)
        return YourSeatsOnRollCall(
            chamber: chamber, vote: vote, current: yours.roles(of: vote.members, in: chamber),
            state: state, district: district, manifest: manifest, history: history, now: now
        )
    }

    private func check(
        _ seats: YourSeatsOnRollCall,
        _ roles: [String: YourMemberRole] = [:],
        _ lines: [YourSeatsOnRollCall.Line] = [],
        _ message: String = "",
        line: UInt = #line
    ) {
        XCTAssertEqual(seats.roles, roles, message, line: line)
        XCTAssertEqual(seats.lines, lines, message, line: line)
    }

    // MARK: - The House seat

    /// The five steps on a seat that changed hands in a special election: who held it on each day, and never a name or an
    /// empty seat the history does not give.
    func testASpecialElectionsSeat() throws {
        let history = Self.history(house: [Self.specialElection])
        check(try seats(["P000001"], on: "2026-03-01", history: history), ["P000001": .heldHouseSeat], [], "the holder then")
        check(try seats(["p000001"], on: "2026-05-21", history: history), ["P000001": .heldHouseSeat], [], "their last day, the ID in any case")
        check(try seats([], on: "2026-03-01", history: history), [:], [.houseHolderNotOnRollCall], "held, but not on the roll call")
        check(try seats([], on: "2026-05-22", history: history), [:], [.houseSeatEmpty], "the first empty day")
        check(try seats([], on: "2026-09-08", history: history), [:], [.houseSeatEmpty], "the last empty day")
        check(try seats(["N000001"], on: "2026-10-01", history: history), [:], [], "your member now, tagged as before")
        check(try seats([], on: "2026-10-01", history: history), [:], [.houseHolderNotOnRollCall], "your member now held it")
    }

    /// The day a seat changed hands belongs to both: the one on the roll call is the one who voted.
    func testTheDayASeatChangedHandsGoesToWhoeverIsOnTheRollCall() throws {
        let sameDay = Seat(
            state: "VA", district: "11",
            holders: [Self.holder("P000001", "2025-01-03", "2026-06-10"), Self.holder("N000001", "2026-06-10")], empty: []
        )
        let history = Self.history(house: [sameDay], senate: Self.senateSeats)
        check(try seats(["P000001"], on: "2026-06-10", history: history), ["P000001": .heldHouseSeat])
        check(try seats(["N000001"], on: "2026-06-10", history: history))
        check(try seats([], on: "2026-06-10", history: history), [:], [.houseHolderNotOnRollCall])
        check(try seats(["S000001", "P000002"], in: .senate, on: "2026-07-14", history: history), ["P000002": .heldSenateSeat])
        check(try seats(["S000001", "S000002"], in: .senate, on: "2026-07-14", history: history))
    }

    /// A seat the history leaves out has been its listed member's since the history begins. The Speaker is usually left off
    /// a roll call: the line says no more than that.
    func testASeatTheHistoryLeavesOutIsItsListedMembers() throws {
        check(try seats([], on: "2025-06-01", history: Self.history()), [:], [.houseHolderNotOnRollCall])
        check(try seats(["N000001"], on: "2025-06-01", history: Self.history()))
        check(try seats([], on: "2025-06-01", manifest: [Self.roster()[1]], history: Self.history()), [:], [], "nobody listed for it")
    }

    /// The server reads a roll call's members in pages. A list with fewer people than voted has stopped short, so the
    /// person who held the seat may well have voted: nothing says they aren't on it. A person who is on it is tagged.
    func testAMemberListThatStopsShortSaysNothingOfWhoIsMissing() throws {
        let history = Self.history(house: [Self.specialElection])
        check(try seats([], on: "2026-03-01", history: history, yea: 218), [:], [], "one name for 218 votes")
        check(try seats(["P000001"], on: "2026-03-01", history: history, yea: 218), ["P000001": .heldHouseSeat])
        check(try seats([], on: "2026-07-01", history: history, yea: 218), [:], [.houseSeatEmpty], "the days alone say so")
    }

    /// Before the history begins, nothing is known of any seat, listed or left out.
    func testAVoteBeforeTheHistoryBeginsSaysNothing() throws {
        for history in [Self.history(house: [Self.specialElection], senate: Self.senateSeats), Self.history()] {
            check(try seats(["P000001"], on: "2025-01-02", history: history))
            check(try seats(["P000002"], in: .senate, on: "2025-01-02", history: history))
        }
    }

    /// A seat still empty the day the history was read is empty to that day; what came after is not known.
    func testASeatStillEmptyWhenTheHistoryWasRead() throws {
        let vacant = Seat(
            state: "VA", district: "11",
            holders: [Self.holder("P000001", "2025-01-03", "2026-11-30")], empty: [Self.empty("2026-12-01", "2026-12-10")]
        )
        let manifest = Array(try Self.roster().dropFirst())
        let history = Self.history(house: [vacant])
        check(try seats([], on: "2026-12-10", manifest: manifest, history: history), [:], [.houseSeatEmpty])
        check(try seats([], on: "2026-12-11", manifest: manifest, history: history), [:], [], "after the day it was read")
        // A newcomer the history does not name yet may have come any day since.
        check(try seats([], on: "2026-12-11", history: history), [:], [])
    }

    /// A gap between two holders that the history does not call empty is not known, so nothing says it was.
    func testAGapThatIsNotGivenAsEmptyIsNotKnown() throws {
        let gap = Seat(state: "VA", district: "11", holders: Self.specialElection.holders, empty: [])
        check(try seats([], on: "2026-07-01", history: Self.history(house: [gap])))
    }

    /// After the day the history was read, the members list can be older than the vote. The member it names may have left
    /// by then, so that the seat was empty or its next holder voted: nothing says who isn't on the roll call, for a seat
    /// the history lists or one it leaves out.
    func testAfterTheDayTheHistoryWasReadNobodyIsSaidToBeMissing() throws {
        for history in [Self.history(house: [Self.specialElection]), Self.history()] {
            check(try seats([], on: "2026-12-10", history: history), [:], [.houseHolderNotOnRollCall], "the day it was read")
            check(try seats([], on: "2026-12-11", history: history), [:], [], "the member listed may have left")
            check(try seats(["P000008"], on: "2026-12-11", history: history), [:], [], "the next holder voted, and isn't listed yet")
            check(try seats(["N000001"], on: "2026-12-11", history: history), [:], [], "your member, tagged as before")
        }
    }

    /// The history alone says who held a House seat up to the day it was read, also when they are a senator now.
    func testAHolderWhoIsASenatorNow() throws {
        let history = Self.history(house: [Self.specialElection], senate: Self.senateSeats)
        let moved = [try Self.member("N000001", "Jordan Ellis", chamber: "Senate"), try Self.member("S000001", "Riley Hart", chamber: "Senate")]
        check(try seats([], on: "2026-12-14", manifest: moved, history: history), [:], [], "a senator now")
        check(try seats([], on: "2026-12-10", manifest: moved, history: history), [:], [.houseHolderNotOnRollCall], "the day it was read")
        // On a House vote of their time in the House seat, a senator of today held it then.
        check(try seats(["N000001"], on: "2026-10-01", manifest: moved, history: history), ["N000001": .heldHouseSeat])
    }

    /// An at-large seat and a delegate's are district 00 in the history, however the profile writes them.
    func testAnAtLargeSeat() throws {
        for (state, districts) in [("AK", ["At-Large", "0", "00", "98"]), ("DC", ["At-Large", "98"])] {
            let seat = Seat(
                state: state, district: "00",
                holders: [Self.holder("P000003", "2025-01-03", "2026-02-01"), Self.holder("N000003", "2026-04-01")],
                empty: [Self.empty("2026-02-02", "2026-03-31")]
            )
            let manifest = [try Self.member("N000003", "Sky Cedar", state: state, district: nil)]
            for district in districts {
                let history = Self.history(house: [Self.specialElection, seat])
                check(try seats(["P000003"], on: "2026-01-15", state: state, district: district, manifest: manifest, history: history), ["P000003": .heldHouseSeat], [], "\(state) \(district)")
                check(try seats([], on: "2026-03-01", state: state, district: district, manifest: manifest, history: history), [:], [.houseSeatEmpty], "\(state) \(district)")
            }
        }
    }

    /// DC's and the territories' delegates never vote when the House passes a bill, so that is what the page says of one who
    /// is not on a roll call, from a list that stops short too. An empty seat, and a day nobody knows of, stay as they are,
    /// and an at-large state's member votes as any other.
    func testADelegatesSeatSaysTheyCannotVote() throws {
        for state in ["DC", "PR", "GU", "VI", "AS", "MP"] {
            let manifest = [try Self.member("N000003", "Sky Cedar", state: state, district: nil)]
            func seats(_ ids: [String] = [], on date: String, history: CongressSeatHistory?, yea: Int? = nil) throws -> YourSeatsOnRollCall {
                try self.seats(ids, on: date, state: state, district: "At-Large", manifest: manifest, history: history, yea: yea)
            }
            check(try seats(on: "2025-06-01", history: Self.history()), [:], [.houseDelegateCannotVote], state)
            check(try seats(on: "2025-06-01", history: Self.history(), yea: 218), [:], [.houseDelegateCannotVote], state)
            check(try seats(on: "2025-01-02", history: Self.history()), [:], [], "\(state), before the history begins")
            check(try seats(on: "2025-06-01", history: nil), [:], [], "\(state), no history")
            let changed = Self.history(house: [Seat(
                state: state, district: "00",
                holders: [Self.holder("P000003", "2025-01-03", "2026-02-01"), Self.holder("N000003", "2026-04-01")],
                empty: [Self.empty("2026-02-02", "2026-03-31")]
            )])
            check(try seats(on: "2026-01-15", history: changed), [:], [.houseDelegateCannotVote], state)
            check(try seats(on: "2026-03-01", history: changed), [:], [.houseSeatEmpty], state)
            // After the day the history was read, while a delegate is listed: the line is true of whoever holds the seat.
            for history in [Self.history(), changed] {
                check(try seats(on: "2026-12-11", history: history), [:], [.houseDelegateCannotVote], state)
                check(try self.seats([], on: "2026-12-11", state: state, district: "At-Large", manifest: [], history: history), [:], [], "\(state), nobody listed")
            }
            // Were one on it, the row would say how they voted.
            check(try seats(["P000003"], on: "2026-01-15", history: changed), ["P000003": .heldHouseSeat], [], state)
        }
        let alaska = [try Self.member("N000003", "Sky Cedar", state: "AK", district: nil)]
        check(try seats([], on: "2025-06-01", state: "AK", district: "At-Large", manifest: alaska, history: Self.history()), [:], [.houseHolderNotOnRollCall])
    }

    // MARK: - New House maps

    /// From January 3, 2027, a House vote from before it cannot be tied to a district in a state with a new map: nobody is
    /// named, whoever was on it. Until that day, and in every other state, the seat is told as always.
    func testAHouseVoteFromBeforeANewMapNamesNoHolder() throws {
        let names = ["AL": "Alabama", "CA": "California", "FL": "Florida", "LA": "Louisiana", "NC": "North Carolina", "OH": "Ohio", "TN": "Tennessee", "TX": "Texas", "UT": "Utah"]
        for state in Self.mapStates {
            let seat = Seat(
                state: state, district: "03",
                holders: [Self.holder("P000004", "2025-01-03", "2027-01-03"), Self.holder("N000004", "2027-01-03")], empty: []
            )
            let manifest = [try Self.member("N000004", "Morgan Fry", state: state, district: "03")]
            let history = Self.history(asOf: "2027-01-09", house: [seat])
            let line = YourSeatsOnRollCall.Line.houseMapChanged(stateName: try XCTUnwrap(names[state]), since: "2027-01-03")
            for ids in [["P000004"], []] {
                check(try seats(ids, on: "2026-12-10", state: state, district: "3", manifest: manifest, history: history, now: Self.january), [:], [line], state)
            }
            // The old map's last day too, so P000004 may be on the roll call for another district of the new one. From the
            // next day on, only the new map counts.
            for ids in [["P000004"], ["N000004"], []] {
                check(try seats(ids, on: "2027-01-03", state: state, district: "3", manifest: manifest, history: history, now: Self.january), [:], [], "\(state): the new map's first day")
            }
            check(try seats([], on: "2027-01-04", state: state, district: "3", manifest: manifest, history: history, now: Self.january), [:], [.houseHolderNotOnRollCall], "\(state): the new map's second day")
            check(try seats(["P000004"], on: "2026-12-10", state: state, district: "3", manifest: manifest, history: history), ["P000004": .heldHouseSeat], [], "\(state): the old map is still today's")
        }
        // The reader's own member on it is tagged as before, and there is nothing to add.
        let texas = [try Self.member("X000007", "Casey Moore", state: "TX", district: "07")]
        check(try seats(["X000007"], on: "2026-10-01", state: "TX", district: "7", manifest: texas, history: Self.history(), now: Self.january))
        // Virginia's map did not change, and a Senate seat has no map.
        let retired = Seat(state: "VA", district: "11", holders: [Self.holder("P000001", "2025-01-03", "2027-01-03"), Self.holder("N000001", "2027-01-03")], empty: [])
        check(try seats(["P000001"], on: "2027-01-03", history: Self.history(asOf: "2027-01-09", house: [retired]), now: Self.january), ["P000001": .heldHouseSeat])
        check(try seats(["P000001"], on: "2026-03-01", history: Self.history(house: [Self.specialElection]), now: Self.january), ["P000001": .heldHouseSeat])
        let texasSenate = Seat(state: "TX", district: nil, holders: [Self.holder("P000005", "2025-01-03", "2027-01-03")], empty: [])
        check(try seats(["P000005"], in: .senate, on: "2026-10-01", state: "TX", district: "7", manifest: texas, history: Self.history(senate: [texasSenate]), now: Self.january), ["P000005": .heldSenateSeat])
        // With no district, there is no House seat to speak of.
        check(try seats([], on: "2026-10-01", state: "TX", district: "", manifest: texas, history: Self.history(), now: Self.january))
    }

    // MARK: - The two Senate seats

    /// Each Senate seat is told on its own: a senator of today keeps their own tag, and only a person who held the other seat
    /// that day is added.
    func testTwoSenatorsOfOneState() throws {
        let history = Self.history(senate: Self.senateSeats)
        check(try seats(["S000001", "P000002"], in: .senate, on: "2026-03-01", history: history), ["P000002": .heldSenateSeat])
        check(try seats(["S000001", "S000002"], in: .senate, on: "2026-10-01", history: history))
        // Another state's senators, and a state whose two senators have not changed.
        check(try seats(["P000002"], in: .senate, on: "2026-03-01", state: "TX", district: "7", history: history))

        // Both seats changed hands.
        let both = [
            Seat(state: "VA", district: nil, holders: [Self.holder("P000006", "2025-01-03", "2026-07-01"), Self.holder("S000001", "2026-07-02")], empty: []),
            Self.senateSeats[1]
        ]
        check(
            try seats(["P000006", "P000002"], in: .senate, on: "2026-03-01", history: Self.history(senate: both)),
            ["P000006": .heldSenateSeat, "P000002": .heldSenateSeat]
        )
    }

    /// One line for an empty Senate seat, beside the senator who held the other. A senator who held a seat and is not on the
    /// roll call gets no line: there are no words for it, and it is not an empty seat.
    func testAnEmptySenateSeat() throws {
        let vacated = Seat(
            state: "VA", district: nil,
            holders: [Self.holder("P000002", "2025-01-03", "2026-06-30"), Self.holder("S000002", "2026-07-14")],
            empty: [Self.empty("2026-07-01", "2026-07-13")]
        )
        let history = Self.history(senate: [Self.senateSeats[0], vacated])
        check(try seats(["S000001"], in: .senate, on: "2026-07-05", history: history), [:], [.senateSeatEmpty(stateName: "Virginia")])
        check(try seats(["S000001"], in: .senate, on: "2026-06-30", history: history), [:], [], "held, and not on it")
        // A vote stored under the later senator's ID already stands for the seat.
        check(try seats(["S000001", "S000002"], in: .senate, on: "2026-07-05", history: history))
        check(try seats(["S000001", "S000002"], in: .senate, on: "2026-03-01", history: history))
        let bothEmpty = Self.history(senate: [vacated, vacated])
        XCTAssertEqual(try seats([], in: .senate, on: "2026-07-05", history: bothEmpty).lines, [.senateSeatEmpty(stateName: "Virginia")], "said once")
    }

    // MARK: - What is not known

    /// No history, no members on the roll call, no day, or no state: nothing new.
    func testNothingIsSaidWithoutTheFacts() throws {
        check(try seats([], on: "2026-07-01", history: nil), [:], [], "a server that sends no history")
        let history = Self.history(house: [Self.specialElection])
        for date in [nil, "", "July 1, 2026"] {
            check(try seats([], on: date, history: history), [:], [], date ?? "no date")
        }
        check(try seats([], on: "2026-07-01", state: "", history: history))
        for vote in [nil, Bill.OfficialChamberVote(
            yea: 218, nay: 210, present: 0, notVoting: 7, totalCounted: 435, actionCode: nil, actionDate: "2026-07-01",
            resultText: nil, memberDataAvailable: false, members: []
        )] {
            check(YourSeatsOnRollCall(
                chamber: .house, vote: vote, current: [:], state: "VA", district: "11",
                manifest: try Self.roster(), history: history, now: Self.december
            ), [:], [], "no member list")
        }
    }

    /// The day is the roll call's own: the Senate's comes with its clock time, which moves it to no other day.
    func testTheRollCallsOwnDayIsRead() throws {
        let history = Self.history(senate: Self.senateSeats)
        for date in ["2026-07-14", "2026-07-14T00:15:00.000Z", "2026-07-14T23:50:00.000Z"] {
            check(try seats(["P000002"], in: .senate, on: date, history: history), ["P000002": .heldSenateSeat], [], date)
        }
        check(try seats(["P000002"], in: .senate, on: "2026-07-15T00:15:00.000Z", history: history), [:], [], "the next day")
    }

    // MARK: - The words

    func testTheWords() {
        XCTAssertEqual(YourMemberRole.heldHouseSeat.tagTitle, "Held your seat then")
        XCTAssertEqual(YourMemberRole.heldSenateSeat.tagTitle, "Held your seat then")
        XCTAssertEqual(YourMemberRole.heldHouseSeat.spoken, "held your House seat then")
        XCTAssertEqual(YourMemberRole.heldSenateSeat.spoken, "held one of your Senate seats then")
        XCTAssertEqual(YourSeatsOnRollCall.Line.houseSeatEmpty.text, "No one held your House seat on the day of this vote.")
        XCTAssertEqual(YourSeatsOnRollCall.Line.senateSeatEmpty(stateName: "Virginia").text, "One of Virginia's Senate seats was empty on the day of this vote.")
        XCTAssertEqual(YourSeatsOnRollCall.Line.houseHolderNotOnRollCall.text, "The person who held your House seat isn't on this roll call.")
        XCTAssertEqual(YourSeatsOnRollCall.Line.houseDelegateCannotVote.text, "Your member of the House can't vote when the House passes a bill.")
        XCTAssertEqual(
            YourSeatsOnRollCall.Line.houseMapChanged(stateName: "Texas", since: "2027-01-03").text,
            "House maps in Texas changed in January 2027, so we can't show who held your seat."
        )
    }

    // MARK: - How Congress voted

    /// A bill with both chambers' roll calls of `date`: in the House Sam Roe (VA-11) unless left off, and Jane Doe, with
    /// everyone else who voted when `wholeHouse`; in the Senate Riley Hart, Pat Lee and Ohio's Casey Moore.
    private static func bill(
        date: String = "2026-03-01",
        houseHolder: Bool = true,
        wholeHouse: Bool = false,
        senate: [String] = ["M000020", "P000002", "S000001"]
    ) -> Bill {
        func member(_ id: String, _ name: String, _ party: String, _ state: String, _ district: String?, _ position: String) -> Bill.OfficialVoteMember {
            Bill.OfficialVoteMember(bioguideId: id, displayName: name, party: party, state: state, district: district, votePosition: position)
        }
        func vote(_ members: [Bill.OfficialVoteMember], yea: Int, nay: Int) -> Bill.OfficialChamberVote {
            Bill.OfficialChamberVote(
                yea: yea, nay: nay, present: 0, notVoting: 0, totalCounted: yea + nay, actionCode: nil, actionDate: date,
                resultText: "Passed", memberDataAvailable: true, members: members
            )
        }
        let surnames = ["Alder", "Birch", "Cedar", "Elm", "Fir", "Hazel", "Juniper", "Linden"]
        let house = [
            member("D000002", "Doe, Jane", "D", "CA", "12", "Yea"),
            member("P000001", "Roe, Sam", "D", "VA", "11", "Nay")
        ].filter { houseHolder || $0.bioguideId != "P000001" } + (0..<(wholeHouse ? 427 : 0)).map { index in
            let number = String(format: "%03d", index)
            let surname = index < surnames.count ? surnames[index] : "Young \(number)"
            return member("W000\(number)", "\(surname), Kit", index.isMultiple(of: 2) ? "R" : "D", "OH", "3", index < 217 ? "Yea" : "Nay")
        }
        let senators = [
            member("M000020", "Moore (D-OH)", "D", "OH", nil, "Yea"),
            member("P000002", "Lee (R-VA)", "R", "VA", nil, "Nay"),
            member("S000001", "Hart (D-VA)", "D", "VA", nil, "Yea")
        ].filter { senate.contains($0.bioguideId) }
        return Bill(
            id: UUID.deterministic(from: "BILLS-119hr1234"),
            title: "Clean Energy Reporting Act",
            category: "Energy",
            soWhat: "",
            link: "https://www.govinfo.gov/app/details/BILLS-119hr1234ih",
            actions: [],
            billStatus: .passed,
            guid: "BILLS-119hr1234",
            userVoted: false,
            officialVotes: Bill.OfficialVotesBreakdown(
                house: vote(house, yea: 218, nay: 210), senate: vote(senators, yea: 61, nay: 38),
                lastSyncedAt: nil, source: nil, completeness: nil
            ),
            isProcessedDetailHydrated: true
        )
    }

    private static let bothHistories = history(house: [specialElection], senate: senateSeats)

    /// How Congress voted for a reader in VA-11, or in `state` and `district`.
    private func section(
        _ bill: Bill,
        history: CongressSeatHistory?,
        state: String = "VA",
        district: String = "11",
        now: Date = YourSeatsOnRollCallTests.december
    ) throws -> some View {
        let service = FakeCongressService()
        service.cachedManifest = try Self.roster()
        service.seatHistory = history
        return BillOfficialVotesSection(bill: bill, userStateCode: state, userDistrictValue: district, yourVote: .yea, now: now)
            .background(BillboardColors.document)
            .environmentObject(CongressMembersManifestStore(service: service))
    }

    private func strings(_ view: some View) -> [String] {
        AccessibilityTreeText.strings(of: view, size: CGSize(width: 375, height: 2400))
    }

    /// The people who held the reader's seats then come first in their chamber, beside the senator who still does, and
    /// VoiceOver says which seat before the position. Without a history nothing is added.
    func testThePeopleWhoHeldYourSeatsComeFirst() throws {
        let roe = "Representative Sam Roe, Democrat, Virginia's 11th district, held your House seat then, Nay"
        let doe = "Representative Jane Doe, Democrat, California's 12th district, Yea"
        let hart = "Senator Riley Hart, Democrat, Virginia, your senator, Yea"
        let lee = "Senator Lee, Republican, Virginia, held one of your Senate seats then, Nay"
        let moore = "Senator Moore, Democrat, Ohio, Yea"
        let expected = [roe, doe, hart, lee, moore]
        let shown = strings(try section(Self.bill(), history: Self.bothHistories))
        XCTAssertEqual(shown.filter(expected.contains), expected, "\(shown)")

        let without = strings(try section(Self.bill(), history: nil))
        XCTAssertFalse(without.contains { $0.contains("then") }, "\(without)")
        XCTAssertEqual(
            without.filter { $0.hasPrefix("Representative ") || $0.hasPrefix("Senator ") },
            [doe, "Representative Sam Roe, Democrat, Virginia's 11th district, Nay", hart, moore, "Senator Lee, Republican, Virginia, Nay"]
        )
    }

    /// A line stands at the head of the chamber's list, after the reader's own vote, and reads as printed.
    func testALineStandsAtTheHeadOfTheMembers() throws {
        let vote = "Your vote on Billboard: Yea"
        let doe = "Representative Jane Doe, Democrat, California's 12th district, Yea"
        let hart = "Senator Riley Hart, Democrat, Virginia, your senator, Yea"
        let empty = strings(try section(Self.bill(date: "2026-07-01", houseHolder: false), history: Self.bothHistories))
        let houseLine = "No one held your House seat on the day of this vote."
        let start = try XCTUnwrap(empty.firstIndex(of: vote), "\(empty)")
        XCTAssertEqual(Array(empty[start...].prefix(3)), [vote, houseLine, doe])

        let vacated = Seat(
            state: "VA", district: nil, holders: [Self.holder("P000002", "2025-01-03", "2026-06-30")],
            empty: [Self.empty("2026-07-01", "2026-12-10")]
        )
        let senate = strings(try section(
            Self.bill(date: "2026-07-01", houseHolder: false, wholeHouse: true, senate: ["M000020", "S000001"]),
            history: Self.history(senate: [Self.senateSeats[0], vacated])
        ))
        XCTAssertEqual(
            Array(senate.drop { $0 != "One of Virginia's Senate seats was empty on the day of this vote." }.prefix(2)),
            ["One of Virginia's Senate seats was empty on the day of this vote.", hart],
            "\(senate)"
        )
        XCTAssertTrue(senate.contains("The person who held your House seat isn't on this roll call."), "\(senate)")
        XCTAssertFalse(strings(try section(Self.bill(date: "2026-07-01", houseHolder: false), history: nil)).contains(houseLine))
    }

    /// Light and dark, at the default size and AX5: the tags, and each line.
    func testTheSectionRenders() throws {
        let vacated = Seat(
            state: "VA", district: nil, holders: [Self.holder("P000002", "2025-01-03", "2026-06-30")],
            empty: [Self.empty("2026-07-01", "2026-12-10")]
        )
        let cases: [(String, AnyView)] = [
            ("held-your-seat", AnyView(try section(Self.bill(), history: Self.bothHistories))),
            ("seats-empty", AnyView(try section(
                Self.bill(date: "2026-07-01", houseHolder: false, senate: ["M000020", "S000001"]),
                history: Self.history(house: [Self.specialElection], senate: [Self.senateSeats[0], vacated])
            ))),
            ("not-on-roll-call", AnyView(try section(Self.bill(houseHolder: false, wholeHouse: true), history: Self.bothHistories))),
            ("new-house-map", AnyView(try section(Self.bill(), history: Self.history(), state: "TX", district: "7", now: Self.january))),
            ("delegate", AnyView(try section(Self.bill(), history: Self.history(), state: "DC", district: "At-Large"))),
            ("no-history", AnyView(try section(Self.bill(), history: nil)))
        ]
        for (name, view) in cases {
            for style in [UIUserInterfaceStyle.light, .dark] {
                for (sizeName, size) in [("default", DynamicTypeSize.large), ("AX5", .accessibility5)] {
                    // A window taller than about 2,700 points draws blank, so at AX5 the page ends there.
                    let page = view.environment(\.dynamicTypeSize, size)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(height: size == .accessibility5 ? 2700 : nil, alignment: .top)
                        .background(BillboardColors.document)
                    let image = try HostedRender.image(page, width: 375, height: nil, style: style, scale: 2)
                    XCTAssertEqual(image.width, 750, name)
                    let attachment = XCTAttachment(image: UIImage(cgImage: image))
                    attachment.name = "seat-\(name)-\(style == .dark ? "dark" : "light")-\(sizeName)"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
    }
}
