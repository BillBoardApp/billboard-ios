import Foundation

/// Who has held which seat in Congress, and when, as the members list's answer carries it (`seatHistory`, a project
/// decision of 2026-12-22). Bioguide IDs and days only, no names.
///
/// It goes with the members of the same answer and lists only the seats they cannot tell: a House seat it leaves out has
/// been held since `from` by the member listed for it, and a state with no Senate seat here by its two senators. A seat
/// was empty on a day only inside one of its `empty` stretches; a day no holder covers is otherwise unknown.
/// `YourSeatsOnRollCall` applies these rules.
///
/// Days are written "2026-07-14", so text order is date order. First and last days are included.
struct CongressSeatHistory: Codable, Equatable {
    struct Seat: Codable, Equatable {
        let state: String
        /// Two digits for a House seat ("00" for an at-large seat, DC and the territories); nil for one of a state's two
        /// Senate seats.
        let district: String?
        /// Everyone who has held the seat since `from`, oldest first.
        let holders: [Holder]
        let empty: [EmptyStretch]
    }

    struct Holder: Codable, Equatable {
        let bioguideId: String
        let from: String
        /// Their last day in the seat; nil while they held it on `asOf`.
        let through: String?
    }

    struct EmptyStretch: Codable, Equatable {
        let from: String
        let through: String
    }

    /// States whose House districts were redrawn, and the first day of the new map.
    struct HouseMapChange: Codable, Equatable {
        let from: String
        let states: [String]
    }

    /// The first day covered. Any earlier day is unknown.
    let from: String
    /// The day the server's source was read.
    let asOf: String
    let house: [Seat]
    let senate: [Seat]
    let houseMapChanges: [HouseMapChange]
}

extension CongressSeatHistory {
    init(dto: UserAPIContractsV1.CongressSeatHistory) {
        from = dto.from
        asOf = dto.asOf
        house = dto.house.map { Seat(state: $0.state, district: $0.district, holders: $0.holders, empty: $0.empty) }
        senate = dto.senate.map { Seat(state: $0.state, district: nil, holders: $0.holders, empty: $0.empty) }
        houseMapChanges = dto.houseMapChanges.map { HouseMapChange(from: $0.from, states: $0.states) }
    }
}

private extension CongressSeatHistory.Seat {
    init(
        state: String,
        district: String?,
        holders: [UserAPIContractsV1.CongressSeatHolder],
        empty: [UserAPIContractsV1.CongressSeatEmptyStretch]
    ) {
        self.state = state
        self.district = district
        self.holders = holders.map { .init(bioguideId: $0.bioguideId, from: $0.from, through: $0.through) }
        self.empty = empty.map { .init(from: $0.from, through: $0.through) }
    }
}
