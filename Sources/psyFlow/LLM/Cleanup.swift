import Foundation

protocol Cleanup {
    var isReady: Bool { get }
    /// Transforms a raw transcript for `mode`. `context` is optional selection or clipboard text and
    /// `hint` is the target app's format hint.
    func process(_ text: String, mode: Mode, context: String?, hint: String?) async -> String
}

/// Deterministic post-processing that always runs: replacements, vocabulary casing, fuzzy dictionary
/// correction, then hint-aware formatting. `LlamaCppCleanup` runs on top of this.
final class BasicCleanup: Cleanup {
    var isReady: Bool { true }

    func process(_ text: String, mode: Mode, context: String?, hint: String?) async -> String {
        var out = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if mode.smartCleanup {
            out = removeDisfluencies(out)
            out = SelfCorrection.applyCancellations(out)   // "…, scratch that" needs no LLM
            out = SpokenNumbers.convert(out)   // "twelve thousand five hundred" → "12,500"
            out = applySpokenSymbols(out)      // "he slash she" → "he/she", "9 dash 5" → "9-5"
        }
        if mode.literalPunctuation { out = applyLiteralPunctuation(out) }
        let replaced = applyReplacements(out, mode.replacements)
        if replaced != out { UsageCounters.shared.count(.correctionApplied) }
        out = replaced
        out = applyVocabulary(out, mode.vocabulary)
        // Snaps near-miss STT output to a dictionary term; see FuzzyVocabulary for the thresholds.
        out = FuzzyVocabulary.correct(out, vocabulary: mode.vocabulary)
        out = applyFormatting(out, mode: mode, hint: hint)
        return out
    }

    /// Strips filler interjections (um, uh, er, hmm). Only whole non-words match, so it is safe to
    /// apply everywhere; self-corrections are left to the LLM stage.
    func removeDisfluencies(_ text: String) -> String {
        let fillers = ["um","umm","ummm","uh","uhh","uhhh","uhm","uhmm","er","err","erm","ah","ahh","hmm","hmmm"]
        let alt = fillers.joined(separator: "|")
        var out = text
        // A filler with its surrounding space and trailing comma becomes a single space.
        out = out.replacingOccurrences(of: "\\s*\\b(?:\(alt))\\b\\s*,?", with: " ",
                                       options: [.regularExpression, .caseInsensitive])
        // Collapse spaces, drop space before punctuation, merge doubled commas, strip leading commas.
        out = out.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        out = out.replacingOccurrences(of: "\\s+([,.;:!?])", with: "$1", options: .regularExpression)
        out = out.replacingOccurrences(of: ",(\\s*,)+", with: ",", options: .regularExpression)
        out = out.replacingOccurrences(of: "^[\\s,]+", with: "", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Converts spoken punctuation words to symbols: "hello comma world" becomes "hello, world".
    func applyLiteralPunctuation(_ text: String) -> String {
        let map: [(String, String)] = [
            ("new paragraph", "\n\n"), ("new line", "\n"), ("newline", "\n"),
            ("full stop", "."), ("period", "."), ("comma", ","),
            ("question mark", "?"), ("exclamation mark", "!"), ("exclamation point", "!"),
            ("semicolon", ";"), ("colon", ":"),
        ]
        var out = text
        for (word, sym) in map {
            let pattern = "\\s*\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b"
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                              withTemplate: NSRegularExpression.escapedTemplate(for: sym))
        }
        out = out.replacingOccurrences(of: " +", with: " ", options: .regularExpression)
        out = out.replacingOccurrences(of: " ([,.;:!?])", with: "$1", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Converts "slash", "backslash", "dash" and "hyphen" to symbols when they act as connectors, gluing
    /// them to their neighbors ("he slash she" becomes "he/she", "9 dash 5" becomes "9-5"). Real-word
    /// uses such as "Slash the budget" or "a dash of salt" are left alone.
    func applySpokenSymbols(_ text: String) -> String {
        // Per line, so a line break is a hard boundary for the "has a neighbor" checks.
        text.components(separatedBy: "\n").map(convertSymbolsInLine).joined(separator: "\n")
    }

    /// Left-neighbor words that mark "dash"/"hyphen" as their noun sense, not a separator.
    private let dashLeftIdioms: Set<String> = ["a", "an", "the", "mad"]

    private func convertSymbolsInLine(_ line: String) -> String {
        // Fold multi-word forms into single tokens first.
        var s = line
        s = s.replacingOccurrences(of: "\\bback\\s+slash\\b", with: "backslash",
                                   options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "\\bforward\\s+slash\\b", with: "slash",
                                   options: [.regularExpression, .caseInsensitive])

        let tokens = s.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !tokens.isEmpty else { return line }

        // U+2060 (word joiner) marks converted symbols so the spaces around them can be dropped later.
        let mark = "\u{2060}"
        var out: [String] = []
        for (i, tok) in tokens.enumerated() {
            let left  = i > 0 ? tokens[i - 1].lowercased() : nil
            let right = i + 1 < tokens.count ? tokens[i + 1].lowercased() : nil

            var symbol: String?
            switch tok.lowercased() {
            case "backslash":
                symbol = "\\"                                       // rarely a real word; always convert
            case "slash":
                if left != nil, right != nil { symbol = "/" }       // connector only, never sentence-initial
            case "dash", "hyphen":
                if let l = left, let r = right, !dashLeftIdioms.contains(l), r != "of" { symbol = "-" }
            default:
                break
            }
            out.append(symbol.map { mark + $0 + mark } ?? tok)
        }

        var joined = out.joined(separator: " ")
        joined = joined.replacingOccurrences(of: " \(mark)", with: mark)
        joined = joined.replacingOccurrences(of: "\(mark) ", with: mark)
        return joined.replacingOccurrences(of: mark, with: "")
    }

    /// Replaces whole-word, case-insensitive matches of each `from` ("cy" never touches "cycle").
    /// Edges are only anchored where the phrase itself starts or ends with a word character.
    func applyReplacements(_ text: String, _ replacements: [Replacement]) -> String {
        var out = text
        for r in replacements where !r.from.isEmpty {
            let escaped = NSRegularExpression.escapedPattern(for: r.from)
            let lead = r.from.first.map { $0.isLetter || $0.isNumber } == true ? #"(?<![\p{L}\p{N}_])"# : ""
            let trail = r.from.last.map { $0.isLetter || $0.isNumber } == true ? #"(?![\p{L}\p{N}_])"# : ""
            guard let re = try? NSRegularExpression(pattern: lead + escaped + trail, options: .caseInsensitive) else { continue }
            out = re.stringByReplacingMatches(in: out, range: NSRange(location: 0, length: (out as NSString).length),
                                              withTemplate: NSRegularExpression.escapedTemplate(for: r.to))
        }
        return out
    }

    /// Rewrites case-insensitive matches of each term to its canonical casing. Word boundaries are
    /// only anchored on word-character edges, so terms like "C++" or ".NET" still match.
    func applyVocabulary(_ text: String, _ vocabulary: [String]) -> String {
        guard !vocabulary.isEmpty else { return text }
        func isWordChar(_ c: Character?) -> Bool { guard let c else { return false }; return c.isLetter || c.isNumber || c == "_" }
        var out = text
        for term in vocabulary where term.count >= 2 {
            let escaped = NSRegularExpression.escapedPattern(for: term)
            let pattern = (isWordChar(term.first) ? "\\b" : "") + escaped + (isWordChar(term.last) ? "\\b" : "")
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(out.startIndex..., in: out)
            out = re.stringByReplacingMatches(in: out, options: [], range: range,
                                              withTemplate: NSRegularExpression.escapedTemplate(for: term))
        }
        return out
    }

    /// Code hints skip auto-capitalization. Otherwise `StyleEngine.capitalizingStart` is used so a
    /// lowercase-initial dictionary term such as "iPhone" keeps its casing at the start.
    private func applyFormatting(_ s: String, mode: Mode, hint: String?) -> String {
        let h = (hint ?? "").lowercased()
        let isCode = h.contains("code")
        var out = s
        if mode.autocapitalizeInsert && !isCode {
            out = StyleEngine.capitalizingStart(out, vocabulary: mode.vocabulary)
        }
        return out
    }
}
