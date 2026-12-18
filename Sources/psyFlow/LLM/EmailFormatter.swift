import Foundation

/// Deterministic email layout applied after the email cleanup pass (and to its fallback text).
/// Enforces greeting, blank line, body paragraphs, blank line, closing even when the model only
/// partly follows the prompt, and fixes sentence capitalization. Pure function, no I/O.
enum EmailFormatter {

    /// `source` is the raw transcript, used to restore the dictated greeting word ("hey" stays "Hey").
    static func tidy(_ text: String, source: String? = nil) -> String {
        guard !text.isEmpty else { return text }
        var s = text.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: "[ \\t]+\n", with: "\n", options: .regularExpression)  // trailing spaces
        s = s.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)   // runs of blanks

        var lines = s.components(separatedBy: "\n")

        // "Hey John, just wanted to..." on one line: split into greeting line and body.
        if let first = lines.first,
           let m = first.range(of: #"^(hi|hey|hello|dear|good (morning|afternoon|evening))( [\w'’-]+){0,2},\s+"#,
                               options: [.regularExpression, .caseInsensitive]) {
            let greeting = first[..<m.upperBound].trimmingCharacters(in: .whitespaces)
            let rest = String(first[m.upperBound...])
            if !rest.isEmpty {
                lines.replaceSubrange(0...0, with: [greeting, "", rest])
            }
        }

        // Greeting gets a comma and one blank line after it. The model tends to rewrite "hey" as "Hi",
        // so the dictated greeting word is put back.
        if let first = lines.first, isGreeting(first) {
            var greeting = ensureTrailingComma(first)
            if let source,
               let dictated = source.range(of: #"^(hi|hey|hello|dear|good (morning|afternoon|evening))\b"#,
                                           options: [.regularExpression, .caseInsensitive])
                   .map({ String(source[$0]) }),
               let current = greeting.range(of: #"^(hi|hey|hello|dear|good (morning|afternoon|evening))\b"#,
                                            options: [.regularExpression, .caseInsensitive])
                   .map({ String(greeting[$0]) }),
               current.lowercased() != dictated.lowercased() {
                greeting = capitalizeSentences(dictated) + String(greeting.dropFirst(current.count))
            }
            lines[0] = greeting
            if lines.count > 1, !lines[1].isEmpty { lines.insert("", at: 1) }
        }

        // No closing at all: append a default one, unless the body already ends in an inline sign-off.
        let hasClosing = lines.contains { isClosing($0) }
        let lastLine = lines.last(where: { !$0.isEmpty }) ?? ""
        let endsWithInlineSignoff = lastLine.range(
            of: #"(thanks|thank you|cheers|best|regards|talk soon)[,.!]?$"#,
            options: [.regularExpression, .caseInsensitive]) != nil
        if !hasClosing, !endsWithInlineSignoff, lines.contains(where: { isGreeting($0) }) {
            lines.append(""); lines.append("Thanks,")
        }

        // Blank line before the closing; signature lines after it stay adjacent.
        if let ci = lines.lastIndex(where: { isClosing($0) }), ci > 0, !lines[ci - 1].isEmpty {
            lines[ci] = ensureTrailingComma(lines[ci])
            lines.insert("", at: ci)
        } else if let ci = lines.lastIndex(where: { isClosing($0) }) {
            lines[ci] = ensureTrailingComma(lines[ci])
        }

        // Single line breaks between prose lines become paragraph breaks. Lists, the closing/signature
        // pair and the greeting are left as they are.
        var out: [String] = []
        for (i, line) in lines.enumerated() {
            out.append(line)
            guard i + 1 < lines.count else { continue }
            let next = lines[i + 1]
            if !line.isEmpty, !next.isEmpty,
               !isListItem(line), !isListItem(next),
               !isClosing(line), !isGreeting(line) {
                out.append("")
            }
        }

        // A body line of 4+ sentences is split into paragraphs of at most 3.
        var split: [String] = []
        for line in out {
            if !line.isEmpty, !isGreeting(line), !isClosing(line), !isListItem(line) {
                split.append(contentsOf: paragraphize(line))
            } else {
                split.append(line)
            }
        }
        out = split

        // Body lines ending in a comma or no punctuation get a period. Greeting, list lines and
        // anything from the closing onward are left alone.
        let closingIdx = out.firstIndex(where: { isClosing($0) }) ?? out.count
        for i in out.indices where i < closingIdx {
            let line = out[i]
            guard !line.isEmpty, !isGreeting(line), !isListItem(line) else { continue }
            if line.hasSuffix(",") {
                out[i] = String(line.dropLast()) + "."
            } else if let last = line.last, last.isLetter || last.isNumber {
                out[i] = line + "."
            }
        }

        let fixed = out.map { $0.isEmpty ? $0 : capitalizeSentences(fixFirstPersonI($0)) }
        return fixed.joined(separator: "\n")
    }

    // MARK: - Line classification

    /// Greeting word plus at most two more words ("Hi John,", "Good morning Sarah"). Longer lines are
    /// sentences that happen to start with a greeting word.
    static func isGreeting(_ line: String) -> Bool {
        line.range(of: #"^(hi|hey|hello|dear|good (morning|afternoon|evening))( [\w'’-]+){0,2},?$"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A short sign-off line such as "Thanks," or "Best regards,".
    static func isClosing(_ line: String) -> Bool {
        line.range(of: #"^(many )?(thanks|thank you|best|best regards|kind regards|warm regards|regards|cheers|talk soon|sincerely|take care)[,.!]?$"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func isListItem(_ line: String) -> Bool {
        line.range(of: #"^\s*([-*•]|\d+[.)])\s"#, options: .regularExpression) != nil
    }

    /// Splits a paragraph into blank-line-separated chunks of at most `maxSentences`, avoiding a
    /// trailing single-sentence chunk.
    static func paragraphize(_ line: String, maxSentences: Int = 3) -> [String] {
        let sentences = splitSentences(line)
        guard sentences.count > maxSentences else { return [line] }
        var chunks: [String] = []
        var i = 0
        while i < sentences.count {
            var take = min(maxSentences, sentences.count - i)
            if sentences.count - (i + take) == 1, take == maxSentences { take -= 1 }   // avoid orphan
            chunks.append(sentences[i..<(i + take)].joined(separator: " "))
            i += take
            if i < sentences.count { chunks.append("") }
        }
        return chunks
    }

    /// Splits at `.!?` followed by spaces and an uppercase letter, digit or opening quote.
    static func splitSentences(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            current.append(chars[i])
            if ".!?".contains(chars[i]) {
                var j = i + 1
                while j < chars.count, chars[j] == " " { j += 1 }
                if j > i + 1, j < chars.count,
                   chars[j].isUppercase || chars[j].isNumber || "\"“'’".contains(chars[j]) {
                    out.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                    i = j - 1   // the loop's += 1 lands on the first non-space char
                }
            }
            i += 1
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { out.append(tail) }
        return out
    }

    private static func ensureTrailingComma(_ line: String) -> String {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasSuffix(",") { return t }
        if let last = t.last, ".!?".contains(last) { return String(t.dropLast()) + "," }
        return t + ","
    }

    // MARK: - Capitalization

    /// Capitalizes the first letter of the line and of each sentence in it.
    static func capitalizeSentences(_ line: String) -> String {
        var chars = Array(line)
        var capitalizeNext = true
        for i in 0..<chars.count {
            let c = chars[i]
            if capitalizeNext, c.isLetter {
                // Mixed-case words like "iPhone" keep their casing at a sentence start.
                var j = i + 1
                var wordHasUpper = false
                while j < chars.count, chars[j].isLetter || chars[j].isNumber {
                    if chars[j].isUppercase { wordHasUpper = true; break }
                    j += 1
                }
                if !wordHasUpper { chars[i] = Character(String(c).uppercased()) }
                capitalizeNext = false
            } else if ".!?".contains(c) {
                capitalizeNext = true
            } else if !c.isWhitespace, !"\"'()[]“”‘’".contains(c) {
                capitalizeNext = capitalizeNext && !c.isLetter && !c.isNumber
            }
        }
        return String(chars)
    }

    /// Capitalizes standalone "i" and its contractions ("i'm" becomes "I'm").
    static func fixFirstPersonI(_ line: String) -> String {
        var out = line
        for (from, to) in [("\\bi\\b", "I"), ("\\bi'm\\b", "I'm"), ("\\bi'll\\b", "I'll"),
                           ("\\bi've\\b", "I've"), ("\\bi'd\\b", "I'd"), ("\\bi’m\\b", "I’m"),
                           ("\\bi’ll\\b", "I’ll"), ("\\bi’ve\\b", "I’ve"), ("\\bi’d\\b", "I’d")] {
            out = out.replacingOccurrences(of: from, with: to, options: [.regularExpression])
        }
        return out
    }
}
