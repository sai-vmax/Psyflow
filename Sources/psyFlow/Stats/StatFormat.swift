import Foundation

/// The one place stats are formatted, so Home, Activity, the leaderboard and the menu agree.
enum StatFormat {
    /// Word and other counts with grouping: 360032 → "360,032".
    static func count(_ n: Int) -> String { n.formatted() }

    /// Time saved, scaling with size and showing the two largest non-zero units:
    /// "45 min", "3 h 12 min", "2 d 4 h", "3 wk 2 d", "5 mo 1 wk", "1 yr 2 mo".
    static func duration(minutes: Double) -> String {
        let total = max(0, Int(minutes.rounded()))
        let units: [(size: Int, name: String)] = [
            (525_600, "yr"), (43_200, "mo"), (10_080, "wk"), (1_440, "d"), (60, "h"), (1, "min"),
        ]
        guard total >= 60 else { return "\(total) min" }
        guard let i = units.firstIndex(where: { total >= $0.size }) else { return "\(total) min" }
        let big = units[i]
        let first = total / big.size
        let rest = total % big.size
        var out = "\(first.formatted()) \(big.name)"
        if i + 1 < units.count {
            let next = units[i + 1]
            let second = rest / next.size
            if second > 0 { out += " \(second) \(next.name)" }
        }
        return out
    }

    /// US dollars: "$13.96", "$1,284.00".
    static func money(_ usd: Double) -> String { usd.formatted(.currency(code: "USD")) }

    /// Words per minute, rounded.
    static func wpm(_ value: Double) -> String { "\(Int(value.rounded()))" }
}
