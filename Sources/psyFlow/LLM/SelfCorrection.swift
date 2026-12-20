import Foundation

/// Detects spoken self-corrections ("at 6, wait, no, at 9:30") so the LLM flow pass can run on just
/// those dictations. Everything else stays on the instant deterministic path.
enum SelfCorrection {
    private static let cue = try! NSRegularExpression(
        pattern: #"\b(wait|actually|i mean|scratch that|strike that|never mind|forget that|cancel that|make that|or rather|sorry|correction|let me rephrase)\b"#
            + #"|(?:^|[,.;!?]\s*)no[,.;!]"#,
        options: .caseInsensitive)

    static func hasCue(_ text: String) -> Bool {
        cue.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }
}
