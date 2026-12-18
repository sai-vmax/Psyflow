import Foundation

/// Fits a dictation to the text already before the cursor: a space after a word, and a lowercase
/// start and no closing period when the dictation continues a sentence ("Thanks," + "See you
/// soon." → "Thanks, see you soon").
enum CursorAdjust {
    /// A continuation this short is treated as a fragment and loses its final period.
    static let fragmentWordLimit = 6

    /// `before` is the text just before the cursor, or nil when it couldn't be read (no change).
    static func adjust(_ text: String, before: String?, vocabulary: [String]) -> String {
        guard let before, !before.isEmpty, let first = text.first else { return text }
        var out = text
        if continuesSentence(before) {
            out = lowercasingFirstWord(out, vocabulary: vocabulary)
            out = StyleEngine.droppingTrailingPeriod(out, wordLimit: fragmentWordLimit)
        }
        if needsSpace(after: before), !first.isWhitespace, !attachesLeft.contains(first) {
            out = " " + out
        }
        return out
    }

    // MARK: - Context

    private static let closers: Set<Character> = [".", ",", "!", "?", ";", ":", ")", "]", "}", "”", "’", "»", "…", "%"]
    private static let openers: Set<Character> = ["(", "[", "{", "“", "‘", "«", "¿", "¡"]
    private static let sentenceEnds: Set<Character> = [".", "!", "?", "…"]
    private static let attachesLeft: Set<Character> = [".", ",", "!", "?", ";", ":", ")", "]", "}", "”", "’", "…"]
    private static let bulletMarks: Set<Character> = ["-", "*", "•", ">", "#", "–", "—"]

    /// True when the last character is a word, number or closing punctuation, so the next word
    /// needs a space before it.
    static func needsSpace(after before: String) -> Bool {
        guard let last = before.last else { return false }
        if last.isLetter || last.isNumber || closers.contains(last) { return true }
        if last == "\"" || last == "'" {
            // A straight quote closes when it follows a word or punctuation, and opens otherwise.
            let prev = before.dropLast().last
            guard let prev, !prev.isWhitespace, !openers.contains(prev) else { return false }
            return true
        }
        return false
    }

    /// True when there is earlier text on this line and it doesn't end a sentence.
    static func continuesSentence(_ before: String) -> Bool {
        let line = before.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        let content = line.trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return false }   // empty field or a new line
        if content.allSatisfy({ bulletMarks.contains($0) || $0 == " " }) { return false }   // "- "
        if content.range(of: #"^\d+[.)]$"#, options: .regularExpression) != nil { return false }   // "2)"
        guard let last = content.last, !openers.contains(last) else { return false }
        if last == "\"" || last == "'", !needsSpace(after: content) { return false }   // opening quote
        // Look past closing quotes and brackets: `done.)` and `"done."` end a sentence.
        let core = content.reversed().drop { "\"'”’)]}»".contains($0) }
        guard let end = core.first else { return false }
        return !sentenceEnds.contains(end)
    }

    // MARK: - Casing

    /// Lowercases a capitalized first word when it is an ordinary lowercase word. Leaves "I" and
    /// its contractions, acronyms, names and dictionary terms alone.
    static func lowercasingFirstWord(_ text: String, vocabulary: [String]) -> String {
        guard let start = text.firstIndex(where: { $0.isLetter || $0.isNumber }), text[start].isLetter,
              text[start].isUppercase else { return text }
        let word = String(text[start...].prefix { $0.isLetter || $0 == "'" || $0 == "’" })
        guard word.dropFirst().allSatisfy({ !$0.isUppercase }) else { return text }   // NASA, McKinsey
        let lower = word.lowercased().replacingOccurrences(of: "’", with: "'")
        let stem = String(lower.prefix { $0 != "'" })
        if stem == "i" { return text }   // I, I'm, I'll, I'd, I've
        if vocabulary.contains(where: { term in
            let head = term.split(separator: " ").first.map(String.init) ?? term
            return head.caseInsensitiveCompare(word) == .orderedSame || term.caseInsensitiveCompare(word) == .orderedSame
        }) { return text }
        guard lower == stem ? CommonWords.isLowercase(lower)
                            : contractions.contains(lower) || CommonWords.isLowercase(stem) else { return text }
        var out = text
        out.replaceSubrange(start...start, with: String(text[start]).lowercased())
        return out
    }

    /// Contractions whose stem isn't a word on its own.
    private static let contractions: Set<String> = [
        "don't", "won't", "can't", "isn't", "aren't", "wasn't", "weren't", "didn't", "doesn't",
        "couldn't", "shouldn't", "wouldn't", "haven't", "hasn't", "hadn't", "ain't", "mustn't",
    ]
}

/// Words the system word list spells in lowercase, minus first names. Loaded on first use.
enum CommonWords {
    static func isLowercase(_ word: String) -> Bool {
        let w = word.lowercased()
        if table.connectives.contains(w) { return true }
        if known(w) { return true }
        // The word list has base forms only: "sounds", "wanted", "carries".
        for suffix in ["ing", "es", "ed", "ly", "s", "d"] where w.count >= suffix.count + 3 && w.hasSuffix(suffix) {
            let stem = String(w.dropLast(suffix.count))
            if known(stem) || known(stem + "e") { return true }
            if stem.count >= 3, stem.last == stem.dropLast().last, known(String(stem.dropLast())) { return true }
        }
        if w.hasSuffix("ies"), w.count >= 6, known(String(w.dropLast(3)) + "y") { return true }
        return false
    }

    /// A common first name ("Zoe", "Ty"), from the system's proper-names list.
    static func isProperName(_ word: String) -> Bool { table.names.contains(word.lowercased().hashValue) }

    /// Loads the lists ahead of time so the first insert doesn't pay for it.
    static func warmUp() { _ = table }

    private static func known(_ w: String) -> Bool {
        table.lowercase.contains(w.hashValue) && !table.names.contains(w.hashValue)
    }

    private struct Table {
        var lowercase: Set<Int> = []
        var names: Set<Int> = []
        var connectives: Set<String> = []
    }

    // Without the lists nothing counts as a common word, so nothing is lowercased.
    private static let table: Table = {
        func lines(_ name: String) -> [Substring] {
            guard let s = try? String(contentsOfFile: "/usr/share/dict/" + name, encoding: .utf8) else { return [] }
            return s.split(separator: "\n")
        }
        var t = Table()
        t.lowercase = Set(lines("web2").lazy.filter { $0.first?.isLowercase == true }.map { String($0).hashValue })
        t.names = Set(lines("propernames").map { $0.lowercased().hashValue })
        t.connectives = Set(lines("connectives").map { $0.lowercased() })
        return t
    }()
}
