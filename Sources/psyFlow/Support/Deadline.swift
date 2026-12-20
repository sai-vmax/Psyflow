import Foundation

/// Runs `operation`, giving up after `seconds`. The slower side is cancelled, which also cancels an
/// in-flight URLSession request, so llama-server stops generating for a reply nobody will use.
func withDeadline<T>(seconds: Double, _ operation: @escaping () async -> T?) async -> (value: T?, timedOut: Bool) {
    await withTaskGroup(of: (T?, Bool).self) { group in
        group.addTask { (await operation(), false) }
        group.addTask {
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            return (nil, true)
        }
        let first = await group.next() ?? (nil, true)
        group.cancelAll()
        return first
    }
}

/// How long each AI pass may take before the instant text is used instead. Generation time grows
/// with length, so budgets grow with the word count, up to a cap. The tone pass only adjusts
/// casing and punctuation, so it gets the tightest budget; the self-correction pass removes
/// "wait, no" phrases the instant text still has, so it gets more room.
enum LLMBudget {
    static func tone(words: Int) -> Double { min(2.5, 0.8 + 0.035 * Double(words)) }
    static func selfCorrection(words: Int) -> Double { min(5.0, 2.0 + 0.05 * Double(words)) }
    static func prompt(words: Int) -> Double { min(8.0, 4.0 + 0.06 * Double(words)) }
}
