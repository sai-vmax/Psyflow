import Foundation

/// "…, send it." at the end of a dictation: the phrase is removed and Return is pressed after the
/// text goes in. It must stand as its own sentence or clause, so "can you send it?" and "send it
/// to Bob" are ordinary text.
enum SendItCommand {
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?:^|([.!?,])\s*)send it[.!]?$"#, options: .caseInsensitive)

    /// The text without the command, or nil if the text doesn't end with it. Returns "" when the
    /// whole dictation was "send it".
    static func strip(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = t as NSString
        guard let m = pattern.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var head = ns.substring(to: m.range.location)
        // A sentence end before the phrase belongs to the previous sentence; a comma goes with it.
        let sep = m.range(at: 1)
        if sep.location != NSNotFound, ns.substring(with: sep) != "," {
            head += ns.substring(with: sep)
        }
        return head.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
