import Foundation

/// A spoken `trigger` phrase that is replaced with `replacement` text. When `openURL` is set and the
/// trigger is the whole dictation, the link is opened instead of typed.
struct Snippet: Codable, Equatable {
    var trigger: String
    var replacement: String
    var openURL: Bool

    init(trigger: String, replacement: String, openURL: Bool = false) {
        self.trigger = trigger; self.replacement = replacement; self.openURL = openURL
    }

    // Lenient decode, since settings.json can be edited by hand.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trigger = (try? c.decode(String.self, forKey: .trigger)) ?? ""
        replacement = (try? c.decode(String.self, forKey: .replacement)) ?? ""
        openURL = (try? c.decode(Bool.self, forKey: .openURL)) ?? false
    }
}

/// Snippet matching and expansion. Triggers match case-insensitively, ignoring punctuation, hyphens
/// and extra spaces ("Sign off." and "sign-off" both match "sign off"). There is no fuzzy matching
/// on purpose: a misfired snippet is worse than a missed one.
enum SnippetMatcher {

    /// The snippet whose trigger is the entire dictation. These expand verbatim and skip the LLM
    /// and style stages.
    static func wholeMatch(_ text: String, snippets: [Snippet]) -> Snippet? {
        let canon = canonical(text)
        guard !canon.isEmpty else { return nil }
        // A hand-edited entry with an empty replacement must not swallow dictations equal to its trigger.
        return snippets.first {
            !$0.trigger.isEmpty && canonical($0.trigger) == canon
                && (!$0.replacement.isEmpty || urlToOpen($0) != nil)
        }
    }

    /// Inline expansion only fires when the utterance has at most this many non-trigger tokens. In
    /// longer dictations the trigger words are most likely ordinary speech.
    static let inlineMaxExtraTokens = 5

    /// Replaces trigger phrases inside the text. The longest trigger wins and spans never overlap.
    /// A terminal mark right after a trigger at the very end of the text is dropped, since STT adds
    /// it. Pass `maxExtraTokens: nil` to disable the length gate.
    static func expandInline(_ text: String, snippets: [Snippet],
                             maxExtraTokens: Int? = inlineMaxExtraTokens) -> String {
        let usable = snippets.filter { !$0.trigger.isEmpty && !$0.replacement.isEmpty }
            .sorted { canonical($0.trigger).count > canonical($1.trigger).count }
        guard !usable.isEmpty, !text.isEmpty else { return text }

        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return text }

        var claimed = Set<Int>()
        var edits: [(range: Range<String.Index>, replacement: String)] = []

        for snip in usable {
            let words = canonicalWords(snip.trigger)
            guard !words.isEmpty else { continue }
            let n = words.count
            var i = 0
            while i + n <= tokens.count {
                let window = tokens[i..<(i + n)]
                guard !window.indices.contains(where: { claimed.contains($0) }),
                      window.map({ $0.canon }) == words else { i += 1; continue }

                var upper = window.last!.range.upperBound
                // Consume the STT terminal mark when the trigger ends the dictation.
                if upper < text.endIndex, ".!?".contains(text[upper]),
                   text.index(after: upper) == text.endIndex {
                    upper = text.index(after: upper)
                }
                edits.append((window.first!.range.lowerBound..<upper, snip.replacement))
                window.indices.forEach { claimed.insert($0) }
                i += n
            }
        }

        guard !edits.isEmpty else { return text }
        if let cap = maxExtraTokens, tokens.count - claimed.count > cap { return text }
        var out = text
        for e in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            out.replaceSubrange(e.range, with: e.replacement)
        }
        return out
    }

    /// The http(s) URL to open for an `openURL` snippet, adding `https://` when no scheme is given.
    static func urlToOpen(_ snippet: Snippet) -> URL? {
        guard snippet.openURL else { return nil }
        let raw = snippet.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        let withScheme = raw.contains("://") ? raw : "https://" + raw
        guard let url = URL(string: withScheme), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return url
    }

    // MARK: - Canonical forms

    static func canonical(_ s: String) -> String { canonicalWords(s).joined(separator: " ") }

    static func canonicalWords(_ s: String) -> [String] {
        tokenize(s).map { $0.canon }
    }

    private struct Token { let canon: String; let range: Range<String.Index> }

    /// Lowercased runs of letters and digits; everything else separates.
    private static func tokenize(_ text: String) -> [Token] {
        var out: [Token] = []
        var i = text.startIndex
        while i < text.endIndex {
            if text[i].isLetter || text[i].isNumber {
                var j = text.index(after: i)
                while j < text.endIndex, text[j].isLetter || text[j].isNumber { j = text.index(after: j) }
                out.append(Token(canon: text[i..<j].lowercased(), range: i..<j))
                i = j
            } else {
                i = text.index(after: i)
            }
        }
        return out
    }
}
