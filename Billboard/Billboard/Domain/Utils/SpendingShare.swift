import Foundation

/// An amount of federal spending and the year's total it is a share of, both in whole US cents as the server sends them.
/// All the arithmetic of "Where federal money goes" is here, on whole numbers, so nothing is lost before the one
/// rounding for the screen.
nonisolated struct SpendingShare: Equatable, Sendable {
    /// Below zero for money that comes back.
    let amountCents: Int
    let totalCents: Int

    /// How many cents of each dollar the amount is, to the nearest cent; below zero for money that comes back, which is
    /// subtracted. Nil for less than one cent, which rounding would call 0 or 1.
    var centsOfADollar: Int? {
        let amount = Int128(amountCents.magnitude)
        let total = Int128(totalCents)
        guard total > 0, amount * 100 >= total else { return nil }
        let cents = Int(clamping: (amount * 200 + total) / (total * 2))
        return amountCents < 0 ? -cents : cents
    }

    /// How much of the row's width the bar takes, on the scale where `longestCents` takes all of it. Nil for money that
    /// comes back and for nothing spent, which have no bar.
    func barFraction(longestCents: Int) -> Double? {
        guard amountCents > 0, longestCents > 0 else { return nil }
        return min(1, Double(amountCents) / Double(longestCents))
    }

    /// Whether `parts` add up to `total` exactly, and there is a total to have shares of.
    static func addsUp(_ parts: [Int], to total: Int) -> Bool {
        total > 0 && parts.reduce(Int128(0)) { $0 + Int128($1) } == Int128(total)
    }

    /// An amount in words: "$7.4 trillion", "$965.2 billion", "$21 billion", "−$155 billion". One decimal, left out when
    /// it is zero. The unit is chosen after rounding, so $999.95 billion is "$1 trillion". Under $50,000 rounds to
    /// nothing, so it is "$0", with no unit and no minus sign.
    static func money(_ cents: Int) -> String {
        let amount = Int128(cents.magnitude)
        guard amount >= 5_000_000 else { return "$0" }
        var words = ""
        for (name, unit) in [("million", Int128(100_000_000)), ("billion", 100_000_000_000), ("trillion", 100_000_000_000_000)] {
            let tenths = (amount * 10 + unit / 2) / unit
            words = tenths % 10 == 0 ? "\(tenths / 10) \(name)" : "\(tenths / 10).\(tenths % 10) \(name)"
            if tenths < 10_000 { break }
        }
        return "\(cents < 0 ? "\u{2212}" : "")$\(words)"
    }
}
