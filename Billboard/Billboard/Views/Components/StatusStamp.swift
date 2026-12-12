import SwiftUI

/// A word inside a ruled rectangle, like a clerk's rubber stamp (Civic Record spec 3.2): NEW,
/// UPDATED, PASSED, PASSED HOUSE, FAILED, VETOED, BECAME LAW, ENDED WITH THE 119TH CONGRESS and the rest of the stamp
/// family. Never a dot, never a seal.
///
/// The word is in the `stamp` role (11 pt SF Mono semibold, +0.08 em, capitals) and its colour is
/// also the rule's. The fill is transparent, so the stamp shows the sheet beneath; nothing animates.
/// Became law and Sealed are double-ruled: a 1 pt outer rule, a 1.5 pt gap and a 1 pt inner rule.
/// Under Increase Contrast each colour is its token's stronger value (spec 2.1).
///
/// This is the only view that draws the status colours (`statusUpdated`, `statusPassed`): a status is
/// always a stamped word (spec 1.2; the UI rules check warns anywhere else).
struct StatusStamp: View {
    /// The colour of a notice stamp (the empty, error and caught-up states).
    enum Tone: Equatable {
        /// `ink`: ALL CAUGHT UP.
        case ink
        /// `ink3`: NOTHING YET, NOT FOUND.
        case dim
        /// `danger`: COULDN'T LOAD.
        case danger
    }

    enum Kind: Equatable {
        case new
        case updated
        case passed
        /// A Passed bill that has passed only this chamber (`Bill.passedOneChamberOnly`, UX-38): PASSED HOUSE or PASSED
        /// SENATE, read "Passed the House", in the Passed colour, single-ruled. PASSED alone would read as finished.
        case passedChamber(PassedChamber)
        case failed
        /// A vetoed bill that did not become law (project decision 2026-11-19): in the Failed colour, single-ruled.
        case vetoed
        case becameLaw
        /// A New or Updated bill whose Congress has ended (REL-46, `Bill.endedCongress(at:)`): "Ended with the 119th
        /// Congress", in `ink3`, single-ruled. It wraps rather than truncates at the largest text sizes.
        case ended(congress: Int)
        /// A companion group whose status comes from one member: "S. 456 PASSED", "H.R. 10 VETOED" when
        /// that member is vetoed, or "S. 456 PASSED SENATE" when it has passed only its own chamber (`passedChamber`,
        /// UX-38).
        case companionLead(number: String, status: BillStatus, vetoed: Bool = false, passedChamber: PassedChamber? = nil)
        case verified
        case notVerified
        case sealed
        case unread
        /// NOTHING YET, NOT FOUND, ALL CAUGHT UP, COULDN'T LOAD: the word in sentence case.
        case notice(String, Tone)

        /// The stamp for a bill status. Replaces R2's status dot, arrows and seals. A vetoed bill's stamp is
        /// VETOED, whatever its status, unless it became law (`Bill.isVetoed`): a law is never VETOED. A New or
        /// Updated bill whose Congress ended (`endedCongress`, REL-46) is ENDED WITH THE 119TH CONGRESS: Became law,
        /// Vetoed, Passed and Failed are outcomes and stand over it.
        nonisolated init(status: BillStatus, vetoed: Bool = false, endedCongress: Int? = nil) {
            if vetoed, status != .finalized {
                self = .vetoed
                return
            }
            if let endedCongress, status == .new || status == .updated {
                self = .ended(congress: endedCongress)
                return
            }
            switch status {
            case .new: self = .new
            case .updated: self = .updated
            case .passed: self = .passed
            case .failed: self = .failed
            case .finalized: self = .becameLaw
            }
        }

        /// A docket line's stamp: the status's (`init(status:vetoed:endedCongress:)`), or a companion group's lead
        /// naming its member ("S. 456 PASSED"). A group whose lead has no outcome and whose Congress ended is plainly
        /// ENDED WITH THE 119TH CONGRESS: its members share the Congress, and none has an outcome. A Passed bill, or
        /// lead, that has passed only one chamber (`passedChamber`, `Bill.passedOneChamberOnly`) says which: PASSED
        /// HOUSE, or "S. 456 PASSED SENATE" (UX-38, approved 2026-11-23). VETOED stands over it, as over PASSED.
        ///
        /// Nil, no stamp at all, when the stamp would say New (plainly or as the lead's "S. 456 NEW") and `showsNew` is
        /// false: a New bill carries NEW only when it was introduced inside the history-window setting (UX-29,
        /// approved 2026-11-23). VETOED and ENDED stand over it, as they stand over New.
        nonisolated static func docket(
            status: BillStatus,
            vetoed: Bool = false,
            endedCongress: Int? = nil,
            companionLead: String? = nil,
            passedChamber: PassedChamber? = nil,
            showsNew: Bool = true
        ) -> Kind? {
            let plain = Kind(status: status, vetoed: vetoed, endedCongress: endedCongress)
            if case .ended = plain { return plain }
            if !showsNew, case .new = plain { return nil }
            if let companionLead {
                return .companionLead(number: companionLead, status: status, vetoed: vetoed, passedChamber: passedChamber)
            }
            return plain.passage(passedChamber)
        }

        /// The stamp for `inputs` (`docket(status:vetoed:endedCongress:companionLead:passedChamber:showsNew:)`).
        nonisolated static func docket(_ inputs: DocketStampInputs) -> Kind? {
            docket(
                status: inputs.status,
                vetoed: inputs.vetoed,
                endedCongress: inputs.endedCongress,
                companionLead: inputs.companionLead,
                passedChamber: inputs.passedChamber,
                showsNew: inputs.showsNew
            )
        }

        /// PASSED HOUSE or PASSED SENATE in place of PASSED when `chamber` is the one chamber that passed the bill;
        /// every other stamp as it is.
        nonisolated private func passage(_ chamber: PassedChamber?) -> Kind {
            guard case .passed = self, let chamber else { return self }
            return .passedChamber(chamber)
        }

        /// What a companion lead's stamp says after the member's number: the member's status stamp, VETOED, or PASSED
        /// SENATE for a member that has passed only its own chamber.
        nonisolated private static func leadOutcome(status: BillStatus, vetoed: Bool, passedChamber: PassedChamber?) -> Kind {
            Kind(status: status, vetoed: vetoed).passage(passedChamber)
        }

        /// The Bills badge counts the card that carries this stamp (UX-29, approved 2026-11-23): NEW, UPDATED, PASSED
        /// or PASSED HOUSE / PASSED SENATE (passed a chamber, UX-38), or a companion lead that reads one of them ("S. 456
        /// UPDATED", "S. 456 PASSED SENATE"). PASSED HOUSE stands on a bill that has passed only the House, which the
        /// list shows (UX-38); plain PASSED and "S. 456 PASSED" stand on the card of an open member of a group whose
        /// lead passed both chambers: PASSED when the lead is the group's primary, which the stamp does not name. Never
        /// VETOED, FAILED, BECAME LAW or an ended Congress.
        nonisolated var countsOnBillsBadge: Bool {
            switch self {
            case .new, .updated, .passed, .passedChamber:
                return true
            case let .companionLead(_, status, vetoed, _):
                return !vetoed && (status == .new || status == .updated || status == .passed)
            default:
                return false
            }
        }

        static let nothingYet = Kind.notice("Nothing yet", .dim)
        static let notFound = Kind.notice("Not found", .dim)
        static let allCaughtUp = Kind.notice("All caught up", .ink)
        static let couldNotLoad = Kind.notice("Couldn't load", .danger)

        /// The word in sentence case: what the stamp shows (in capitals) and what VoiceOver reads.
        var word: String {
            switch self {
            case .new: return "New"
            case .updated: return "Updated"
            case .passed: return "Passed"
            case let .passedChamber(chamber): return chamber == .house ? "Passed House" : "Passed Senate"
            case .failed: return "Failed"
            case .vetoed: return BillStatus.vetoedLabel
            case .becameLaw: return "Became law"
            case let .ended(congress): return EndedCongress.stampWord(congress: congress)
            case let .companionLead(number, status, vetoed, passedChamber):
                return "\(number) \(Kind.leadOutcome(status: status, vetoed: vetoed, passedChamber: passedChamber).word)"
            case .verified: return "Verified"
            case .notVerified: return "Not verified"
            case .sealed: return "Sealed"
            case .unread: return "Unread"
            case let .notice(word, _): return word
            }
        }

        /// What VoiceOver reads: the word, "Passed the House" for PASSED HOUSE, with a companion lead's bill number
        /// spoken ("Senate bill 456 passed", "House bill 10 vetoed", "Senate bill 456 passed the Senate").
        var spokenWord: String {
            switch self {
            case let .passedChamber(chamber):
                return chamber == .house ? "Passed the House" : "Passed the Senate"
            case let .companionLead(number, status, vetoed, passedChamber):
                let outcome = Kind.leadOutcome(status: status, vetoed: vetoed, passedChamber: passedChamber).spokenWord
                return "\(SpokenForm.billNumber(number)) \(outcome.prefix(1).lowercased())\(outcome.dropFirst())"
            default:
                return word
            }
        }

        /// Became law and Sealed carry the double rule.
        var isDoubleRuled: Bool {
            switch self {
            case .becameLaw, .sealed: return true
            case let .companionLead(_, status, vetoed, passedChamber):
                return Kind.leadOutcome(status: status, vetoed: vetoed, passedChamber: passedChamber).isDoubleRuled
            default: return false
            }
        }

        /// The colour of the word and the rule.
        var color: Color {
            switch self {
            case .new, .verified, .sealed, .unread: return BillboardColors.primaryText
            case .notVerified, .ended: return BillboardColors.dimText
            case .updated: return BillboardColors.statusUpdated
            case .passed, .passedChamber, .becameLaw: return BillboardColors.statusPassed
            case .failed, .vetoed: return BillboardColors.statusFailed
            case let .companionLead(_, status, vetoed, passedChamber):
                return Kind.leadOutcome(status: status, vetoed: vetoed, passedChamber: passedChamber).color
            case let .notice(_, tone):
                switch tone {
                case .ink: return BillboardColors.primaryText
                case .dim: return BillboardColors.dimText
                case .danger: return BillboardColors.danger
                }
            }
        }

        /// The palette token behind `color`, for the render tests.
        var paletteToken: BillboardColorToken {
            switch self {
            case .new, .verified, .sealed, .unread: return BillboardPalette.primaryText
            case .notVerified, .ended: return BillboardPalette.dimText
            case .updated: return BillboardPalette.statusUpdated
            case .passed, .passedChamber, .becameLaw: return BillboardPalette.statusPassed
            case .failed, .vetoed: return BillboardPalette.statusFailed
            case let .companionLead(_, status, vetoed, passedChamber):
                return Kind.leadOutcome(status: status, vetoed: vetoed, passedChamber: passedChamber).paletteToken
            case let .notice(_, tone):
                switch tone {
                case .ink: return BillboardPalette.primaryText
                case .dim: return BillboardPalette.dimText
                case .danger: return BillboardPalette.danger
                }
            }
        }
    }

    /// The single rule's width.
    static let ruleWidth: CGFloat = 1.25
    /// The double rule: outer rule, gap, inner rule.
    static let doubleRuleWidth: CGFloat = 1
    static let doubleRuleGap: CGFloat = 1.5

    /// How big the stamp is.
    enum Size: Equatable {
        /// 11 pt, the `stamp` role: every stamp but one.
        case regular
        /// 12.5 pt with more room inside: the SEALED stamp over the sealed tally sheet (spec 3.8.2).
        case seal

        /// The word's size as a multiple of the `stamp` role's.
        var scale: CGFloat {
            switch self {
            case .regular: return 1
            case .seal: return 12.5 / TextRole.stamp.size
            }
        }
    }

    let kind: Kind
    var size: Size = .regular

    init(_ kind: Kind, size: Size = .regular) {
        self.kind = kind
        self.size = size
    }

    init(status: BillStatus, vetoed: Bool = false, endedCongress: Int? = nil) {
        self.kind = Kind(status: status, vetoed: vetoed, endedCongress: endedCongress)
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// A single-ruled stamp's least height at the default text size; it scales with the text. A docket line whose New
    /// bill has no stamp keeps this height, so the slip's title starts where a stamped slip's does.
    nonisolated static let singleRuledMinHeight: CGFloat = 20

    @ScaledMetric(relativeTo: .caption2) private var singleMinHeight: CGFloat = StatusStamp.singleRuledMinHeight
    @ScaledMetric(relativeTo: .caption2) private var doubleMinHeight: CGFloat = 22
    @ScaledMetric(relativeTo: .caption2) private var sealMinHeight: CGFloat = 28

    private var minHeight: CGFloat {
        if size == .seal {
            // 28 pt around the 12.5 pt word (spec 3.8.2). At the accessibility sizes the box fits the word
            // (frame 26): a scaled 28 pt would stand far taller than it (75 pt around 25 pt capitals at AX3).
            return dynamicTypeSize.isAccessibilitySize ? 0 : sealMinHeight
        }
        return kind.isDoubleRuled ? doubleMinHeight : singleMinHeight
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BillboardStyle.Radius.mark, style: .continuous)
        let double = kind.isDoubleRuled
        // The double rule takes 3.5 pt of the edge, so the word moves in by the extra 2.25 pt to keep
        // the same clearance from the innermost rule as a single-ruled stamp. The seal has more room.
        let horizontalPadding: CGFloat = size == .seal ? 10 : (double ? 8.25 : 6)

        Text(kind.word)
            .textRole(.stamp, scale: size.scale)
            .foregroundStyle(kind.color)
            .multilineTextAlignment(.center)
            // Never truncated (spec 2.5): a long companion lead wraps at the largest text sizes.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, 2)
            .frame(minHeight: minHeight)
            // The box grows with the word when it wraps (project decision of 2026-10-29). A `minHeight` frame
            // alone takes the smaller of the word's height and the height a stack offers, so in a notice with an
            // action COULDN'T LOAD wrapped to two lines at AX5 in a one-line box, its words over the rules. Asked
            // for its own height the box is the minimum or the word, whichever is taller: a one-line word is
            // shorter than the minimum, so at the default sizes nothing moves.
            .fixedSize(horizontal: false, vertical: true)
            .overlay {
                if double {
                    ZStack {
                        shape.strokeBorder(kind.color, lineWidth: Self.doubleRuleWidth)
                        shape
                            .inset(by: Self.doubleRuleWidth + Self.doubleRuleGap)
                            .strokeBorder(kind.color, lineWidth: Self.doubleRuleWidth)
                    }
                } else {
                    shape.strokeBorder(kind.color, lineWidth: Self.ruleWidth)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(kind.spokenWord)
    }
}

#Preview("Stamps") {
    let kinds: [StatusStamp.Kind] = [
        .new, .updated, .passed, .passedChamber(.house), .passedChamber(.senate), .failed, .vetoed, .becameLaw, .verified,
        .notVerified, .sealed, .unread, .allCaughtUp, .nothingYet, .couldNotLoad, .companionLead(number: "S. 456", status: .passed),
        .companionLead(number: "S. 456", status: .passed, passedChamber: .senate),
        .companionLead(number: "H.R. 10", status: .failed, vetoed: true), .ended(congress: 119)
    ]
    FlowLayout(spacing: 12) {
        ForEach(Array(kinds.enumerated()), id: \.offset) { _, kind in
            StatusStamp(kind)
        }
    }
    .padding()
    .background(BillboardColors.cardBackground)
}
