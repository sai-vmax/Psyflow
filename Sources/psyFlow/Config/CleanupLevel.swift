import Foundation

/// App-wide cleanup setting. Replaces the old smart-cleanup and AI-cleanup switches.
enum CleanupLevel: String, CaseIterable, Identifiable {
    case none       // raw, as spoken
    case light      // instant rules only
    case standard   // instant rules; AI cleanup only when a self-correction is spoken
    case heavy      // AI cleanup flow pass on every dictation

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return "None"
        case .light: return "Light"
        case .standard: return "Standard"
        case .heavy: return "Heavy"
        }
    }

    var caption: String {
        switch self {
        case .none: return "Raw text, exactly as spoken. No filler removal or formatting."
        case .light: return "Removes fillers and fixes punctuation instantly. Never runs AI cleanup."
        case .standard: return "Instant cleanup, plus AI cleanup when you correct yourself (“wait, no…”)."
        case .heavy: return "Runs AI cleanup on every dictation. Smoothest text, about a second slower."
        }
    }

    var smartCleanup: Bool { self != .none }

    /// Whether AI cleanup flow pass runs on a plain dictation.
    func runsFlowPass(cueSpoken: Bool) -> Bool {
        switch self {
        case .none, .light: return false
        case .standard: return cueSpoken
        case .heavy: return true
        }
    }

    /// Level for an install that only has the old booleans (nil = never set).
    static func migrated(smartCleanup: Bool?, aiCleanup: Bool?) -> CleanupLevel {
        if smartCleanup == false { return .none }
        if aiCleanup == true { return .heavy }
        return .standard
    }
}
