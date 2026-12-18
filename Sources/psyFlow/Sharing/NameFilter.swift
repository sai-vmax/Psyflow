import Foundation

/// Display-name rules for the leaderboard. A mirror of community/worker/src/lib.mjs and
/// namefilter.mjs: same lists (NameFilterData.swift is generated from the same files), same
/// steps, tested against the same cases. The server has the final say.
enum NameFilter {
    enum Problem: String, Error, Equatable {
        case length, chars, dashes, letter, blocked

        var message: String {
            switch self {
            case .length: return "Use 3 to 24 characters."
            case .chars: return "Use only letters, digits and dashes."
            case .dashes: return "Dashes go between letters or digits, one at a time."
            case .letter: return "Include at least one letter."
            case .blocked: return "That name isn't allowed. Please choose another."
            }
        }
    }

    static let minLength = 3
    static let maxLength = 24

    /// Format rules only.
    static func checkFormat(_ raw: String) -> Result<String, Problem> {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.unicodeScalars.allSatisfy({ isASCIILetter($0) || isASCIIDigit($0) || $0 == "-" }) else {
            return .failure(.chars)
        }
        guard (minLength...maxLength).contains(name.unicodeScalars.count) else { return .failure(.length) }
        if name.hasPrefix("-") || name.hasSuffix("-") || name.contains("--") { return .failure(.dashes) }
        guard name.unicodeScalars.contains(where: isASCIILetter) else { return .failure(.letter) }
        return .success(name)
    }

    /// Format rules, then the offensive-name filter.
    static func validate(_ raw: String) -> Result<String, Problem> {
        switch checkFormat(raw) {
        case .failure(let p): return .failure(p)
        case .success(let name): return isOffensive(name) ? .failure(.blocked) : .success(name)
        }
    }

    /// Uniqueness key: case and dashes don't count. Look-alikes do: "N1ght" and "Night" differ.
    static func key(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "-", with: "")
    }

    private static func isASCIILetter(_ s: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(s) || ("A"..."Z").contains(s)
    }

    private static func isASCIIDigit(_ s: Unicode.Scalar) -> Bool { ("0"..."9").contains(s) }

    // MARK: Filter

    private static let upper: [Unicode.Scalar: String] = [
        "А": "A", "В": "B", "Е": "E", "К": "K", "М": "M", "Н": "H", "О": "O", "Р": "P", "С": "C", "Т": "T",
        "Х": "X", "У": "Y", "Ѕ": "S", "І": "I", "Ј": "J", "Ԁ": "D", "Ӏ": "I",
        "Α": "A", "Β": "B", "Ε": "E", "Ζ": "Z", "Η": "H", "Ι": "I", "Κ": "K", "Μ": "M", "Ν": "N", "Ο": "O",
        "Ρ": "P", "Τ": "T", "Υ": "Y", "Χ": "X",
    ]
    private static let lower: [Unicode.Scalar: String] = [
        "а": "a", "в": "b", "е": "e", "к": "k", "м": "m", "н": "h", "о": "o", "р": "p", "с": "c", "т": "t",
        "у": "y", "х": "x", "ѕ": "s", "і": "i", "ј": "j", "һ": "h", "ԁ": "d", "ӏ": "l", "ԛ": "q", "ԝ": "w",
        "ү": "y", "ɡ": "g", "ɑ": "a",
        "α": "a", "β": "b", "γ": "y", "ε": "e", "η": "n", "ι": "i", "κ": "k", "ν": "v", "ο": "o", "ρ": "p",
        "τ": "t", "υ": "u", "χ": "x", "ω": "w",
        "ı": "i", "ł": "l", "ø": "o", "đ": "d", "ß": "ss", "æ": "ae", "œ": "oe",
    ]
    private static let leetMap: [Unicode.Scalar: String] = [
        "0": "o", "3": "e", "4": "a", "5": "s", "7": "t", "8": "b", "@": "a", "$": "s", "!": "i",
    ]

    private typealias Runs = [(Unicode.Scalar, Int)]

    private static let substringTerms = NameFilterData.substring.map(runs)
    private static let substringDigitTerms = NameFilterData.substringDigits.map(runs)
    private static let wordTerms = NameFilterData.word.map(runs)
    private static let wordDigitTerms = NameFilterData.wordDigits.map(runs)
    private static let wholeTerms = NameFilterData.whole.map(runs)
    // Exempt from the word check. Only `allow` is also cut out before the substring check.
    private static let allow = Set(NameFilterData.allow + NameFilterData.allowWords)
    private static let allowCut = NameFilterData.allow.sorted { $0.count > $1.count }

    private static func mapScalars(_ s: String, _ table: [Unicode.Scalar: String]) -> String {
        var out = ""
        for u in s.unicodeScalars { if let m = table[u] { out += m } else { out.unicodeScalars.append(u) } }
        return out
    }

    private static func stripMarks(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.decomposedStringWithCompatibilityMapping.unicodeScalars {
            switch u.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: continue
            default: out.append(u)
            }
        }
        return String(out)
    }

    private static func fold(_ s: String) -> String { mapScalars(s.lowercased(), lower) }

    private static func leet(_ s: String, one: String) -> String {
        var out = ""
        for u in s.unicodeScalars {
            if u == "1" { out += one } else if let m = leetMap[u] { out += m } else { out.unicodeScalars.append(u) }
        }
        return out
    }

    private static func lettersOnly(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { ("a"..."z").contains($0) }))
    }

    private static func alnumOnly(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { ("a"..."z").contains($0) || ("0"..."9").contains($0) }))
    }

    private static func category(_ u: Unicode.Scalar) -> Unicode.GeneralCategory { u.properties.generalCategory }
    private static func isUpper(_ u: Unicode.Scalar) -> Bool { category(u) == .uppercaseLetter }
    private static func isLower(_ u: Unicode.Scalar) -> Bool { category(u) == .lowercaseLetter }
    private static func isDigit(_ u: Unicode.Scalar) -> Bool { category(u) == .decimalNumber }
    private static func isWordChar(_ u: Unicode.Scalar) -> Bool {
        switch category(u) {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return u == "@" || u == "$" || u == "!"
        }
    }

    /// Splits on separators and camelCase: "xXBigOwl-1" -> ["x", "X", "Big", "Owl", "1"].
    static func splitWords(_ s: String) -> [String] {
        let chars = Array(s.unicodeScalars)
        var words: [String] = []
        var cur = String.UnicodeScalarView()
        for i in chars.indices {
            let c = chars[i]
            guard isWordChar(c) else {
                if !cur.isEmpty { words.append(String(cur)) }
                cur = String.UnicodeScalarView()
                continue
            }
            if let prev = cur.last, isUpper(c) {
                let next = i + 1 < chars.count ? chars[i + 1] : nil
                if isLower(prev) || isDigit(prev) || (isUpper(prev) && next.map(isLower) == true) {
                    words.append(String(cur))
                    cur = String.UnicodeScalarView()
                }
            }
            cur.append(c)
        }
        if !cur.isEmpty { words.append(String(cur)) }
        return words
    }

    /// Splits on separators only, ignoring case: "aDMiN-Sam" -> ["aDMiN", "Sam"].
    static func splitParts(_ s: String) -> [String] {
        var parts: [String] = []
        var cur = String.UnicodeScalarView()
        for c in s.unicodeScalars {
            if isWordChar(c) {
                cur.append(c)
            } else if !cur.isEmpty {
                parts.append(String(cur))
                cur = String.UnicodeScalarView()
            }
        }
        if !cur.isEmpty { parts.append(String(cur)) }
        return parts
    }

    private static func runs(_ s: String) -> Runs {
        var out: Runs = []
        for u in s.unicodeScalars {
            if let last = out.last, last.0 == u { out[out.count - 1].1 += 1 } else { out.append((u, 1)) }
        }
        return out
    }

    private static func sameRuns(_ a: Runs, _ b: Runs, at: Int) -> Bool {
        for k in b.indices where a[at + k].0 != b[k].0 || a[at + k].1 < b[k].1 { return false }
        return true
    }

    private static func matchesWhole(_ text: String, _ term: Runs) -> Bool {
        let r = runs(text)
        return r.count == term.count && sameRuns(r, term, at: 0)
    }

    private static func contains(_ text: String, _ term: Runs) -> Bool {
        let r = runs(text)
        guard r.count >= term.count else { return false }
        for i in 0...(r.count - term.count) where sameRuns(r, term, at: i) { return true }
        return false
    }

    private static func cutAllowed(_ s: String) -> [String] {
        var out = s
        for w in allowCut { out = out.components(separatedBy: w).joined(separator: "|") }
        return out.split(separator: "|").map(String.init)
    }

    private static let common: Set<String> = Set(NameFilterData.common.split(separator: " ").map(String.init))
    private static let fusedAllow: Set<String> = Set(NameFilterData.fusedAllow)

    /// "" or one or two common words of 3+ letters each.
    private static func isCommonWords(_ s: String) -> Bool {
        if s.isEmpty || common.contains(s) { return true }
        let chars = Array(s)
        guard chars.count >= 6 else { return false }
        for i in 3...(chars.count - 3) where common.contains(String(chars[..<i])) && common.contains(String(chars[i...])) {
            return true
        }
        return false
    }

    /// A fused-check slur with only common words around it: "bigXXX", "XXXboy". Not "raccoon".
    private static func fusedHit(_ joined: String) -> Bool {
        if fusedAllow.contains(joined) { return false }
        for t in NameFilterData.fused {
            var from = joined.startIndex
            while let r = joined.range(of: t, range: from..<joined.endIndex) {
                let before = String(joined[..<r.lowerBound])
                let after = String(joined[r.upperBound...])
                if !(before.isEmpty && after.isEmpty) && isCommonWords(before) && isCommonWords(after) { return true }
                from = joined.index(after: r.lowerBound)
            }
        }
        return false
    }

    private static func windows(_ words: [String]) -> [String] {
        var out: [String] = []
        for i in words.indices {
            for n in 1...3 where i + n <= words.count { out.append(words[i..<(i + n)].joined()) }
        }
        return out
    }

    /// True if the name contains anything on the lists. Never says which term matched.
    static func isOffensive(_ raw: String) -> Bool {
        let base = mapScalars(stripMarks(raw), upper)
        let words = splitWords(base)
        let parts = splitParts(base)  // so scrambled capitals can't break a word apart
        let folded = fold(base)
        let digits = alnumOnly(folded)

        for one in ["i", "l"] {
            let joined = lettersOnly(leet(folded, one: one))
            if joined.isEmpty && digits.isEmpty { continue }

            let pieces = cutAllowed(joined)
            for t in substringTerms where pieces.contains(where: { contains($0, t) }) { return true }

            let ws = words.map { lettersOnly(leet(fold($0), one: one)) }.filter { !$0.isEmpty }
            let ps = parts.map { lettersOnly(leet(fold($0), one: one)) }.filter { !$0.isEmpty }
            var candidates = (windows(ws) + windows(ps)).filter { !allow.contains($0) }
            if !allow.contains(joined) { candidates.append(joined) }
            for t in wordTerms where candidates.contains(where: { matchesWhole($0, t) }) { return true }
            for t in wholeTerms where matchesWhole(joined, t) { return true }
            if fusedHit(joined) { return true }

            if digits.contains("88") && NameFilterData.context88.contains(where: { joined.contains($0) }) { return true }
        }

        let digitPieces = cutAllowed(digits)
        for t in substringDigitTerms where digitPieces.contains(where: { contains($0, t) }) { return true }
        let digitWords = words.map { alnumOnly(fold($0)) }.filter { !$0.isEmpty }
        let digitParts = parts.map { alnumOnly(fold($0)) }.filter { !$0.isEmpty }
        let digitCandidates = windows(digitWords) + windows(digitParts) + [digits]
        for t in wordDigitTerms where digitCandidates.contains(where: { matchesWhole($0, t) }) { return true }

        return false
    }
}
