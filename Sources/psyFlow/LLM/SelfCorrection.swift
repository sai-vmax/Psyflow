import Foundation

/// Detects spoken self-corrections ("at 6, wait, no, at 9:30") so the LLM flow pass can run on just
/// those dictations. Everything else stays on the instant deterministic path.
enum SelfCorrection {
    private static let cue = try! NSRegularExpression(
        pattern: #"\b(wait|actually|i mean|scratch that|strike that|never mind|forget that|cancel that|make that|or rather|sorry|correction|let me rephrase)\b"#
            + #"|(?:^|[,.;!?]\s*)no[,.;!]"#,
        options: .caseInsensitive)

    private static let cancelCue = #"(?:scratch that|strike that|never ?mind|forget that|cancel that)"#
    private static let sentence = try! NSRegularExpression(
        pattern: #"\S.*?(?:[.!?]+(?=\s|$)|$)\s*"#, options: [.dotMatchesLineSeparators])

    /// Applies spoken cancellations without the LLM. A cue that is its own sentence drops the
    /// sentence before it ("Order pizza. Book the room. Scratch that." → "Order pizza."); a cue that
    /// ends a sentence after a comma drops that sentence ("Book the room, scratch that."). A cue
    /// followed by more words ("Never mind, let's go.") is left alone.
    static func applyCancellations(_ text: String) -> String {
        guard text.range(of: cancelCue, options: [.regularExpression, .caseInsensitive]) != nil else { return text }
        let ns = text as NSString
        var kept: [String] = []
        var changed = false
        for m in sentence.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let s = ns.substring(with: m.range)
            let core = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: ".!?,"))
            if core.range(of: "^" + cancelCue + "$", options: [.regularExpression, .caseInsensitive]) != nil {
                if !kept.isEmpty { kept.removeLast() }
                changed = true
                continue
            }
            if s.range(of: ",\\s*" + cancelCue + "[.!?]*\\s*$", options: [.regularExpression, .caseInsensitive]) != nil {
                changed = true
                continue
            }
            kept.append(s)
        }
        guard changed else { return text }
        return kept.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func hasCue(_ text: String) -> Bool {
        cue.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }
}
