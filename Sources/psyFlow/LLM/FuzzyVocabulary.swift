import Foundation

/// Snaps near-miss transcriptions to dictionary terms: "data hive" → "DataHive", "psy flow" →
/// "psyflow". Deterministic, so it also works in modes that never use the LLM.
///
/// A false correction is worse than a missed one:
/// - Terms are compared in a canonical form (lowercase letters and digits), so spacing, hyphens
///   and case don't count as edits.
/// - Only brand-like terms get edit-distance matching: several words, internal capitals, digits,
///   or a capitalized name of 6+ letters. Plain lowercase words match exactly, and terms under 5
///   characters are skipped.
/// - The edit budget is 2 for terms of 10+ characters, otherwise 1.
/// - Phonetic fallback: a brand-like term of 6+ characters also matches a window with the same
///   phonetic key, but only if every token in that window is a non-dictionary word, so real
///   speech is never rewritten into a brand.
enum FuzzyVocabulary {

    /// Edit budget for the phonetic fallback. Loose on purpose: the phonetic key, length and
    /// non-word checks do the real filtering, and silent letters push sound-alikes far apart
    /// ("sciflo" is 4 edits from "psyflow").
    static let phoneticBudget = 4

    /// Returns `text` with near-miss occurrences of vocabulary terms replaced.
    static func correct(_ text: String, vocabulary: [String]) -> String {
        correctShortNames(correctLong(text, vocabulary: vocabulary), vocabulary: vocabulary)
    }

    private static func correctLong(_ text: String, vocabulary: [String]) -> String {
        let terms = vocabulary.compactMap(Term.init).sorted { $0.canon.count > $1.canon.count }
        guard !terms.isEmpty, !text.isEmpty else { return text }

        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return text }

        var claimed = Set<Int>()                       // token indices already matched
        var edits: [(range: Range<String.Index>, replacement: String)] = []

        for term in terms {
            let maxN = term.wordCount + 1
            var i = 0
            while i < tokens.count {
                var matchedN = 0
                for n in stride(from: min(maxN, tokens.count - i), through: 1, by: -1) {   // prefer longest window
                    guard !term.exactOnly || n >= 2 else { continue }   // plain words: only re-joins split tokens
                    let window = tokens[i..<(i + n)]
                    guard !window.indices.contains(where: { claimed.contains($0) }) else { continue }
                    let cand = window.map { normalize(String($0.text)) }.joined()
                    let cap = term.phonKey != nil ? max(term.budget, Self.phoneticBudget) : term.budget
                    guard abs(cand.count - term.canon.count) <= cap else { continue }

                    // "data hived" must not snap to "Data Hive": a token that is an inflection of
                    // the aligned term word is grammar, not a mishearing.
                    if term.wordsCanon.count == n,
                       zip(window, term.wordsCanon).contains(where: { tok, tw in
                           let c = normalize(String(tok.text))
                           return c != tw && ["d", "ed", "s", "es", "ing"].contains(where: { c == tw + $0 })
                       }) { continue }

                    let d = distance(cand, term.canon, limit: cap)
                    var matches = d <= term.budget
                    // Phonetic fallback. Every token must be a non-word of 3+ characters, so one
                    // stray non-word can't pull a neighboring real word into a match, and fillers
                    // and contraction fragments ("uh", "ll") never qualify. The length check keeps
                    // short acronyms from matching a longer term.
                    if !matches, d <= cap, let key = term.phonKey, phoneticKey(cand) == key,
                       abs(cand.count - term.canon.count) <= 1,
                       window.allSatisfy({ tok in
                           let c = normalize(String(tok.text))
                           return c.count >= 3 && !isRealWord(c)
                       }) {
                        matches = true
                    }
                    guard matches else { continue }

                    let range = window.first!.range.lowerBound..<window.last!.range.upperBound
                    if String(text[range]) != term.original {
                        edits.append((range, term.original))
                    }
                    window.indices.forEach { claimed.insert($0) }
                    matchedN = n
                    break
                }
                i += max(1, matchedN)
            }
        }

        guard !edits.isEmpty else { return text }
        var out = text
        for e in edits.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            out.replaceSubrange(e.range, with: e.replacement)
        }
        return out
    }

    // MARK: - Term classification

    struct Term {
        let original: String
        let canon: String
        let wordCount: Int
        let wordsCanon: [String]   // canonical form of each word, for the inflection check
        let budget: Int         // max edit distance
        let exactOnly: Bool     // plain lowercase words: only exact multi-token re-joins
        let phonKey: String?    // set for brand-like terms of 6+ chars; enables the phonetic fallback

        init?(_ term: String) {
            let t = term.trimmingCharacters(in: .whitespaces)
            let canon = FuzzyVocabulary.normalize(t)
            guard canon.count >= 5 else { return nil }   // short terms (C++, .NET) are left to exact matching
            let wordParts = t.split { $0 == " " || $0 == "-" }
            let words = wordParts.count
            let hasDigit = canon.contains { $0.isNumber }
            let internalUpper = t.dropFirst().contains { $0.isUppercase }
            let capitalizedName = (t.first?.isUppercase == true) && words == 1 && canon.count >= 6
            // A single lowercase word that isn't English ("psyflow") is a coined name, so it is
            // treated like a capitalized one. Without the word list this is always false.
            let lowercaseBrand = (t.first?.isLowercase == true) && words == 1 && canon.count >= 6
                && !FuzzyVocabulary.isRealWord(canon)
            let brandLike = words >= 2 || internalUpper || hasDigit || capitalizedName || lowercaseBrand

            self.original = t
            self.canon = canon
            self.wordCount = words
            self.wordsCanon = wordParts.map { FuzzyVocabulary.normalize(String($0)) }
            self.budget = brandLike ? (canon.count >= 10 ? 2 : 1) : 0
            self.exactOnly = !brandLike
            self.phonKey = (brandLike && canon.count >= 6) ? FuzzyVocabulary.phoneticKey(canon) : nil
        }
    }

    // MARK: - Primitives

    static func normalize(_ s: String) -> String {
        String(s.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// Consonant-skeleton key for a canonical string, so sound-alike spellings share a key:
    /// "telephone"/"telefon" → "tlfn", "psyflow"/"sciflo" → "sfl". Leading ps → s, ph → f, soft c → s,
    /// other c and q → k, z → s, y → i; then vowels, h and w are dropped after the first letter and
    /// repeated letters collapse.
    static func phoneticKey(_ canon: String) -> String {
        var s = canon
        if s.hasPrefix("ps") { s.removeFirst() }
        let chars = Array(s.replacingOccurrences(of: "ph", with: "f"))
        var mapped = ""
        for (i, ch) in chars.enumerated() {
            switch ch {
            case "c":
                let next = i + 1 < chars.count ? chars[i + 1] : " "
                mapped.append("eiy".contains(next) ? "s" : "k")
            case "q": mapped.append("k")
            case "z": mapped.append("s")
            case "y": mapped.append("i")
            default: mapped.append(ch)
            }
        }
        var out = ""
        for (i, ch) in mapped.enumerated() {
            if i > 0, "aeiouhw".contains(ch) { continue }
            if ch == out.last { continue }
            out.append(ch)
        }
        return out
    }

    /// True when `canon` is in the system word list. Stored as hashes: a collision can only turn
    /// a non-word into a word, which blocks a correction rather than inventing one. With no word
    /// list, everything counts as a word and the phonetic fallback is off.
    ///
    /// The list has base forms only ("clouds" and "colluded" are missing), so common suffixes are
    /// stripped before a token is treated as a non-word.
    static func isRealWord(_ canon: String) -> Bool {
        if realWordHashes.isEmpty { return true }
        if realWordHashes.contains(canon.hashValue) { return true }
        for suffix in ["ing", "es", "ed", "ly", "s", "d"] where canon.count >= suffix.count + 3 {
            guard canon.hasSuffix(suffix) else { continue }
            let stem = String(canon.dropLast(suffix.count))
            if realWordHashes.contains(stem.hashValue) { return true }                  // clouds → cloud
            if realWordHashes.contains((stem + "e").hashValue) { return true }          // colluded → collude
            if stem.count >= 3, stem.last == stem.dropLast().last,
               realWordHashes.contains(String(stem.dropLast()).hashValue) { return true }  // running → run
        }
        if canon.hasSuffix("ies"), canon.count >= 6,
           realWordHashes.contains((String(canon.dropLast(3)) + "y").hashValue) { return true }  // carries → carry
        return false
    }

    private static let realWordHashes: Set<Int> = {
        guard let s = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8) else {
            return []
        }
        return Set(s.split(separator: "\n").map { $0.lowercased().hashValue })
    }()

    private struct Token { let text: Substring; let range: Range<String.Index> }

    /// Runs of letters and digits. Apostrophes split tokens, so "data hive's" yields
    /// ["data", "hive", "s"] and a match on "data hive" keeps the "'s".
    private static func tokenize(_ text: String) -> [Token] {
        var out: [Token] = []
        var i = text.startIndex
        while i < text.endIndex {
            if text[i].isLetter || text[i].isNumber {
                var j = text.index(after: i)
                while j < text.endIndex, text[j].isLetter || text[j].isNumber { j = text.index(after: j) }
                out.append(Token(text: text[i..<j], range: i..<j))
                i = j
            } else {
                i = text.index(after: i)
            }
        }
        return out
    }

    /// Levenshtein distance; returns `limit + 1` as soon as the result must exceed `limit`.
    static func distance(_ a: String, _ b: String, limit: Int) -> Int {
        if a == b { return 0 }
        let x = Array(a.utf8), y = Array(b.utf8)
        if abs(x.count - y.count) > limit { return limit + 1 }
        var prev = Array(0...y.count)
        var cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            var rowMin = cur[0]
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                cur[j] = Swift.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
                rowMin = Swift.min(rowMin, cur[j])
            }
            if rowMin > limit { return limit + 1 }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }

    // MARK: short names

    private static let wordToken = try! NSRegularExpression(pattern: #"\b[A-Za-z]{2,5}\b"#)

    /// Short names ("Kai", "Jo", "Ana") are too short for the general matcher, where "key" or "sky"
    /// would turn into a name. Here a token is replaced only when it sounds the same (equal phonetic
    /// key), is within two edits, and is neither an English word nor a common first name:
    /// "Cai" → "Kai", while "key", "sky" and "Kay" stay.
    static func correctShortNames(_ text: String, vocabulary: [String]) -> String {
        let names = vocabulary.filter { t in
            (2...4).contains(t.count) && t.allSatisfy(\.isLetter)
                && t.first?.isUppercase == true && t.dropFirst().contains(where: \.isLowercase)
        }
        guard !names.isEmpty else { return text }
        let ns = text as NSString
        let out = NSMutableString(string: text)
        for m in wordToken.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let token = ns.substring(with: m.range)
            let t = token.lowercased()
            guard !isRealWord(t), !CommonWords.isProperName(t) else { continue }
            let key = phoneticKey(t)
            guard !key.isEmpty else { continue }
            if let name = names.first(where: { n in
                let c = n.lowercased()
                return c != t && abs(c.count - t.count) <= 1 && phoneticKey(c) == key && distance(t, c, limit: 2) <= 2
            }) {
                out.replaceCharacters(in: m.range, with: name)
            }
        }
        return out as String
    }
}
