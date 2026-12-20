import Foundation

/// Converts spoken numbers to numerals, then normalizes money and clock times.
/// Examples: "twelve thousand five hundred" → "12,500", "forty five percent" → "45%",
/// "at eight thirty" → "at 8:30", "45 dollars and 50 cents" → "$45.50", "8 p.m." → "8 PM".
///
/// Version numbers: "one point oh point eight" and the speech model's "1.0 point eight" → "1.0.8",
/// "version three" → "version 3", "v 1.0.2" → "v1.0.2", "V three" → "V3".
///
/// Conservative where a reading is ambiguous. Lone words one to nine stay words ("one of us")
/// unless a time marker follows. Hour+minute pairs convert only after at/by/around or before
/// AM/PM/o'clock. A number phrase never crosses punctuation ("eight. Point five" is not "8.5").
enum SpokenNumbers {
    private static let units: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13,
        "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70,
        "eighty": 80, "ninety": 90,
    ]
    private static let scales: [String: Int] = [
        "hundred": 100, "thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000,
        "trillion": 1_000_000_000_000,
    ]
    private static let timeMarkers: Set<String> = ["am", "pm", "a.m", "p.m", "o'clock", "oclock"]
    private static let timeAnchors: Set<String> = ["at", "by", "around", "until", "till"]

    static func convert(_ text: String) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var out: [String] = []
        var i = 0
        while i < words.count {
            if let (phrase, consumed) = parseNumeralPoint(words, from: i)
                ?? parseDigitRun(words, from: i)
                ?? parseOrdinal(words, from: i)
                ?? parseTime(words, from: i)
                ?? parseYear(words, from: i)
                ?? parseNumber(words, from: i) {
                out.append(phrase)
                i += consumed
            } else {
                out.append(words[i])
                i += 1
            }
        }
        return joinVersionPrefix(canonicalTimes(convertCurrency(out.joined(separator: " "))))
    }

    // MARK: - Version numbers

    private static let versionCues: Set<String> = ["version", "v"]
    /// After "oh" these make it an exclamation, not a zero: "two point oh my god".
    private static let ohExclamations: Set<String> = [
        "my", "no", "yeah", "yes", "well", "god", "gosh", "boy", "wait", "man", "okay", "ok",
        "right", "really", "wow", "dear", "sorry", "nice", "shit", "damn", "so", "i", "hey", "and",
    ]
    private static let numeral = try! NSRegularExpression(pattern: #"^\d+(?:\.\d+)*$"#)
    /// "v 1.0.2" → "v1.0.2", "Parakeet V 3" → "Parakeet V3".
    private static let spacedVersionPrefix = try! NSRegularExpression(pattern: #"(?<![\w.])([vV])\s+(?=\d+(?:\.\d+)*\b(?![,\d]))"#)

    static func joinVersionPrefix(_ text: String) -> String {
        rewriting(spacedVersionPrefix, in: text) { g in g[0] }
    }

    /// Digit words after "point", read one by one: "one four" → "14". "oh" counts as zero
    /// unless an exclamation follows it. Returns the digits, the next index and whether the
    /// run ended at punctuation.
    private static func digitWords(_ words: [String], from start: Int) -> (String, Int, Bool)? {
        var digits = ""
        var j = start
        while j < words.count {
            let w = word(words, j)
            if let d = units[w], d <= 9 {
                digits += String(d)
            } else if w == "oh", trailing(words, j).isEmpty && j + 1 < words.count
                        ? !ohExclamations.contains(word(words, j + 1)) : true {
                digits += "0"
            } else {
                break
            }
            j += 1
            if !trailing(words, j - 1).isEmpty { return (digits, j, true) }
        }
        return digits.isEmpty ? nil : (digits, j, false)
    }

    /// A two-digit version part: "fifteen", "twenty one".
    private static func twoDigitPart(_ words: [String], from start: Int) -> (String, Int, Bool)? {
        guard start < words.count else { return nil }
        let w = word(words, start)
        if let u = units[w], u >= 10 { return (String(u), start + 1, !trailing(words, start).isEmpty) }
        guard let t = tens[w] else { return nil }
        if trailing(words, start).isEmpty, start + 1 < words.count, let u = units[word(words, start + 1)], (1...9).contains(u) {
            return (String(t + u), start + 2, !trailing(words, start + 1).isEmpty)
        }
        return (String(t), start + 1, !trailing(words, start).isEmpty)
    }

    /// One part after "point": a figure ("8"), digit words ("eight", "oh five"), or, when the
    /// number is a version, two-digit words ("fifteen").
    private static func pointPart(_ words: [String], from start: Int, version: Bool) -> (String, Int, Bool)? {
        guard start < words.count else { return nil }
        let raw = words[start].trimmingCharacters(in: CharacterSet(charactersIn: ",.!?;:"))
        if raw.allSatisfy(\.isNumber), !raw.isEmpty, raw.count <= 3 {
            return (raw, start + 1, !trailing(words, start).isEmpty)
        }
        if let d = digitWords(words, from: start) { return d }
        return version ? twoDigitPart(words, from: start) : nil
    }

    /// Parts joined by "point" from `start` (which must be "point"). Two-digit word parts count
    /// only for versions: after "version"/"v", in a number already holding a dot, or when
    /// another point follows ("ten point fifteen point seven").
    private static func pointParts(_ words: [String], from start: Int, version cue: Bool) -> ([String], Int, Bool) {
        var parts: [String] = []
        var k = start
        while k < words.count, word(words, k) == "point", trailing(words, k).isEmpty {
            var part = pointPart(words, from: k + 1, version: cue || !parts.isEmpty)
            if part == nil, let p = twoDigitPart(words, from: k + 1), !p.2, p.1 < words.count,
               word(words, p.1) == "point", trailing(words, p.1).isEmpty,
               pointPart(words, from: p.1 + 1, version: true) != nil {
                part = p
            }
            guard let (digits, next, punct) = part else { break }
            parts.append(digits)
            k = next
            if punct { return (parts, k, true) }
        }
        return (parts, k, false)
    }

    /// A figure the speech model wrote, followed by spoken parts: "1.0 point eight" → "1.0.8",
    /// "4 point 5" → "4.5".
    private static func parseNumeralPoint(_ words: [String], from start: Int) -> (String, Int)? {
        let first = words[start]
        guard start + 1 < words.count,
              numeral.firstMatch(in: first, range: NSRange(location: 0, length: (first as NSString).length)) != nil
        else { return nil }
        let cue = first.contains(".") || (start > 0 && versionCues.contains(word(words, start - 1)))
        let (parts, next, _) = pointParts(words, from: start + 1, version: cue)
        guard !parts.isEmpty else { return nil }
        return (([first] + parts).joined(separator: ".") + trailing(words, next - 1), next - start)
    }

    // MARK: - Currency

    private static let moneyWords: Set<String> = ["dollar", "dollars", "cent", "cents"]

    /// Optional qualifier before "dollars": "US dollars", "U.S. dollars".
    private static let usQualifier = #"(?:(?:US|U\.S\.|American)\s+)?"#
    private static let dollarsAndCents = try! NSRegularExpression(
        pattern: #"\b(\d[\d,]*(?:\.\d{1,2})?)\s+"# + usQualifier
            + #"dollars?\s+(?:and\s+)?(\d{1,2})\s+cents?\b"#, options: .caseInsensitive)
    private static let dollarsAmount = try! NSRegularExpression(
        pattern: #"\b(\d[\d,]*(?:\.\d{1,2})?)\s+"# + usQualifier + #"(?:dollars?|bucks|USD)\b"#,
        options: .caseInsensitive)
    /// "15 million dollars" / "1.2 billion US dollars" → "$15 million" / "$1.2 billion".
    private static let scaledDollars = try! NSRegularExpression(
        pattern: #"(?<![$\d])\b(\d[\d,]*(?:\.\d+)?)\s+(million|billion|trillion)\s+"# + usQualifier
            + #"(?:dollars?|bucks|USD)\b"#, options: .caseInsensitive)
    /// "US$35" / "U.S.$35" / "USD 35" → "$35", forms the speech model sometimes emits.
    private static let usDollarPrefix = try! NSRegularExpression(
        pattern: #"\b(?:US|U\.S\.|USD)\s?\$\s?(?=\d)|\bUSD\s+(?=\d)"#, options: .caseInsensitive)

    /// Rewrites numeric dollar amounts as "$N" or "$N.CC". Expects numerals, so it runs after the
    /// word parsers. A bare "N cents" is left alone.
    static func convertCurrency(_ text: String) -> String {
        var t = text
        t = rewriting(usDollarPrefix, in: t) { _ in "$" }
        t = rewriting(scaledDollars, in: t) { g in "$" + g[0] + " " + g[1].lowercased() }
        // Spoken cents are a count, so "5 cents" pads to ".05".
        t = rewriting(dollarsAndCents, in: t) { g in
            "$" + g[0] + "." + (g[1].count == 1 ? "0" + g[1] : g[1])
        }
        // A written fraction is a decimal, so "45.5" pads to ".50"; "45.0" drops the tail.
        t = rewriting(dollarsAmount, in: t) { parts in
            let pieces = parts[0].split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
            let cents = pieces.count > 1 ? String(pieces[1]) : ""
            let dollars = String(pieces[0])
            return cents.isEmpty || cents == "0"
                ? "$" + dollars
                : "$" + dollars + "." + (cents.count == 1 ? cents + "0" : cents)
        }
        return t
    }

    /// Replaces each match with `build(captureGroups)`.
    private static func rewriting(_ re: NSRegularExpression, in text: String,
                                  _ build: ([String]) -> String) -> String {
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var out = ""
        var prev = 0
        func group(_ match: NSTextCheckingResult, _ idx: Int) -> String {
            let r = match.range(at: idx)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
        for m in matches {
            out += ns.substring(with: NSRange(location: prev, length: m.range.location - prev))
            var groups: [String] = []
            for g in 1..<m.numberOfRanges { groups.append(group(m, g)) }
            out += build(groups)
            prev = m.range.location + m.range.length
        }
        return out + ns.substring(from: prev)
    }

    // MARK: - Word helpers

    /// The word at `idx`, lowercased, without trailing punctuation.
    private static func word(_ words: [String], _ idx: Int) -> String {
        words[idx].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.!?;:"))
    }

    /// Punctuation stuck to the end of the word at `idx` ("" when none).
    private static func trailing(_ words: [String], _ idx: Int) -> String {
        if let r = words[idx].range(of: #"[,.!?;:]+$"#, options: .regularExpression) {
            return String(words[idx][r])
        }
        return ""
    }

    // MARK: - Digit runs

    /// Three or more single-digit words in a row are read as an identifier and concatenated:
    /// "nine one one" → "911". The general parser would sum them.
    private static func parseDigitRun(_ words: [String], from start: Int) -> (String, Int)? {
        var digits = ""
        var i = start
        while i < words.count, let u = units[word(words, i)], u <= 9 {
            digits += String(u)
            let punct = !trailing(words, i).isEmpty
            i += 1
            if punct { break }
        }
        guard digits.count >= 3 else { return nil }
        return (digits + trailing(words, start + digits.count - 1), digits.count)
    }

    // MARK: - Ordinals

    private static let unitOrdinals: [String: Int] = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7,
        "eighth": 8, "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13,
        "fourteenth": 14, "fifteenth": 15, "sixteenth": 16, "seventeenth": 17, "eighteenth": 18,
        "nineteenth": 19,
    ]
    private static let tensOrdinals: [String: Int] = [
        "twentieth": 20, "thirtieth": 30, "fortieth": 40, "fiftieth": 50, "sixtieth": 60,
        "seventieth": 70, "eightieth": 80, "ninetieth": 90,
    ]
    private static let months: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august",
        "september", "october", "november", "december",
    ]

    /// Ordinals 10th and up always become figures ("twenty first" → "21st"). First to ninth stay
    /// words ("first of all") except in dates: "June first" → "June 1st", "the first of June".
    /// Fractions ("a tenth of a second") are left as spoken.
    private static func parseOrdinal(_ words: [String], from start: Int) -> (String, Int)? {
        var value = 0
        var consumed = 1
        var lastIdx = start
        let w = word(words, start)
        let parts = w.split(separator: "-").map(String.init)
        if parts.count == 2, let t = tens[parts[0]], let u = unitOrdinals[parts[1]], u <= 9 {
            value = t + u                                            // "twenty-first"
        } else if let t = tens[w], trailing(words, start).isEmpty, start + 1 < words.count,
                  let u = unitOrdinals[word(words, start + 1)], u <= 9 {
            value = t + u; consumed = 2; lastIdx = start + 1         // "twenty first"
        } else if let u = unitOrdinals[w] {
            value = u
        } else if let t = tensOrdinals[w] {
            value = t
        } else {
            return nil
        }
        let prev = start > 0 ? word(words, start - 1) : ""
        if ["a", "an", "one"].contains(prev) || isNumberWord(prev) { return nil }   // fraction
        if value <= 9 {
            let afterMonth = months.contains(prev)
            let ofMonth = trailing(words, lastIdx).isEmpty && lastIdx + 2 < words.count
                && word(words, lastIdx + 1) == "of" && months.contains(word(words, lastIdx + 2))
            guard afterMonth || ofMonth else { return nil }
        }
        let suffix: String
        switch (value % 100, value % 10) {
        case (11...13, _): suffix = "th"
        case (_, 1): suffix = "st"
        case (_, 2): suffix = "nd"
        case (_, 3): suffix = "rd"
        default: suffix = "th"
        }
        return ("\(value)\(suffix)" + trailing(words, lastIdx), consumed)
    }

    // MARK: - Spoken times

    /// Hour 1-12 plus optional minutes. Converts before AM/PM/o'clock, or for hour+minutes after
    /// at/by/around/until/till. An unanchored hour+minutes pair is returned unchanged so the
    /// general parser can't read "eight thirty" as 38.
    private static func parseTime(_ words: [String], from start: Int) -> (String, Int)? {
        guard let h = units[word(words, start)], (1...12).contains(h) else { return nil }
        var consumed = 1
        var minutes = -1
        if trailing(words, start).isEmpty, start + 1 < words.count {
            let w2 = word(words, start + 1)
            if let t = tens[w2], (20...50).contains(t) {
                minutes = t; consumed = 2
                if trailing(words, start + 1).isEmpty, start + 2 < words.count,
                   let u = units[word(words, start + 2)], (1...9).contains(u) {
                    minutes += u; consumed = 3
                }
            } else if let u = units[w2], (10...19).contains(u) {
                minutes = u; consumed = 2
            }
        }
        let last = start + consumed - 1
        let markerNext = trailing(words, last).isEmpty && last + 1 < words.count
            && timeMarkers.contains(word(words, last + 1))
        let anchored = start > 0 && timeAnchors.contains(word(words, start - 1))
        if markerNext || (anchored && minutes >= 0) {
            let formatted = minutes >= 0 ? "\(h):" + String(format: "%02d", minutes) : String(h)
            return (formatted + trailing(words, last), consumed)
        }
        if minutes >= 0 {
            // "room eight thirty": too ambiguous, keep as spoken.
            return (words[start...last].joined(separator: " "), consumed)
        }
        return nil
    }

    // MARK: - Numeric times

    /// Hour, optional .MM or :MM, then am/pm in any spelling.
    private static let meridiemTime = try! NSRegularExpression(
        pattern: #"\b(1[0-2]|0?[1-9])(?:[.:]([0-5]\d))?\s?([ap])\.?\s?m\b(\.)?"#, options: .caseInsensitive)
    /// "at 8.30" → "at 8:30", unless an amount or percent word follows.
    private static let anchoredDotTime = try! NSRegularExpression(
        pattern: #"\b(at|by|around|until|till|from|before|after)\s+(1[0-2]|[1-9])\.([0-5]\d)\b(?!\.?\d)"#
            + #"(?!\s*(?:%|percent|dollars?|cents?|bucks|million|billion|trillion|thousand)\b)"#,
        options: .caseInsensitive)

    private static let digitPercent = try! NSRegularExpression(
        pattern: #"\b(\d[\d,]*(?:\.\d+)?)\s+percent\b"#, options: .caseInsensitive)

    /// Normalizes numeric times to "H[:MM] AM|PM" and "N percent" to "N%".
    static func canonicalTimes(_ text: String) -> String {
        var t = text
        // The dot in "p.m." is kept only when it also ends the sentence.
        let ns = t as NSString
        var out = ""
        var prev = 0
        for m in meridiemTime.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
            func g(_ i: Int) -> String {
                let r = m.range(at: i); return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            out += ns.substring(with: NSRange(location: prev, length: m.range.location - prev))
            var time = g(1)
            if !g(2).isEmpty { time += ":" + g(2) }
            time += " " + g(3).uppercased() + "M"
            if !g(4).isEmpty {
                let end = m.range.location + m.range.length
                let rest = ns.substring(from: end)
                if rest.isEmpty || rest.range(of: #"^\s*(\n|[A-Z"“])"#, options: .regularExpression) != nil {
                    time += "."
                }
            }
            out += time
            prev = m.range.location + m.range.length
        }
        t = out + ns.substring(from: prev)
        t = rewriting(anchoredDotTime, in: t) { g in g[0] + " " + g[1] + ":" + g[2] }
        t = rewriting(digitPercent, in: t) { g in g[0] + "%" }
        return t
    }

    // MARK: - Years

    private static let yearAnchors: Set<String> = [
        "in", "since", "by", "from", "until", "till", "of", "circa", "year",
        "january", "february", "march", "april", "may", "june", "july", "august",
        "september", "october", "november", "december",
    ]

    /// "nineteen"/"twenty" plus a group of 10 or more is a year only after an anchor such as
    /// "in", "since" or a month: "in twenty twenty five" → "in 2025". Unanchored, the shape is
    /// kept as spoken, since both the year and the additive reading would be wrong.
    private static func parseYear(_ words: [String], from start: Int) -> (String, Int)? {
        let centuries: [String: Int] = ["nineteen": 19, "twenty": 20]
        guard let c = centuries[word(words, start)], trailing(words, start).isEmpty,
              start + 1 < words.count else { return nil }
        var rest = -1
        var consumed = 2
        let w2 = word(words, start + 1)
        if let t = tens[w2] {
            rest = t
            if trailing(words, start + 1).isEmpty, start + 2 < words.count,
               let u = units[word(words, start + 2)], (1...9).contains(u) {
                rest += u; consumed = 3
            }
        } else if let u = units[w2], (10...19).contains(u) {
            rest = u
        }
        guard rest >= 10 else { return nil }   // "twenty five" is 25, not a year
        let last = start + consumed - 1
        if start > 0, yearAnchors.contains(word(words, start - 1)) {
            return ("\(c * 100 + rest)" + trailing(words, last), consumed)
        }
        // "nineteen fifty dollars" is $19.50. Emit "19.50" and let the currency pass add the "$".
        if last < words.count - 1, moneyWords.contains(word(words, last + 1)) {
            return ("\(c)." + String(format: "%02d", rest), consumed)
        }
        return (words[start...last].joined(separator: " "), consumed)
    }

    // MARK: - General number phrases

    /// Parses a number phrase at `start`; returns (formatted, wordsConsumed).
    private static func parseNumber(_ words: [String], from start: Int) -> (String, Int)? {
        var i = start
        var total = 0, current = 0
        var sawAny = false
        var wordCount = 0
        var endedAtPunct = false

        enum Kind { case none, unit, tens, scale }
        var lastKind = Kind.none
        var bigScales = 0           // count of million/billion/trillion in the phrase
        var lastBigScale = ""

        while i < words.count {
            let w = word(words, i)
            if let u = units[w] {
                if current > 0 && u >= 10 { break }         // "five ten" isn't a number phrase
                current += u; sawAny = true; lastKind = .unit
            } else if let t = tens[w] {
                // Tens may follow a scale ("three thousand ninety") but not a unit or tens word:
                // "eight thirty" and "twenty twenty" are times or years, not sums.
                if lastKind == .unit || lastKind == .tens { break }
                current += t; sawAny = true; lastKind = .tens
            } else if let s = scales[w], sawAny {
                if s == 100 { current = max(current, 1) * 100 }
                else { total += max(current, 1) * s; current = 0 }
                if s >= 1_000_000 { bigScales += 1; lastBigScale = w }
                lastKind = .scale
            } else if w == "and", lastKind == .scale, i + 1 < words.count, isNumberWord(word(words, i + 1)) {
                // "one hundred and five": "and" joins only after a scale word, so "between twenty
                // and thirty" stays two numbers.
            } else {
                break
            }
            wordCount += 1
            i += 1
            if !trailing(words, i - 1).isEmpty { endedAtPunct = true; break }
        }
        guard sawAny else { return nil }
        total += current

        // "point five six" → ".56", read digit by digit; more points make a version, "2.3.1".
        // Stops at any punctuation.
        var decimals = ""
        let versionCue = start > 0 && versionCues.contains(word(words, start - 1))
        if !endedAtPunct, i < words.count {
            let (parts, next, punct) = pointParts(words, from: i, version: versionCue)
            if !parts.isEmpty {
                decimals = parts.map { "." + $0 }.joined()
                wordCount += next - i
                i = next
                endedAtPunct = punct
            }
        }

        // A lone small number word stays a word unless a money word follows ("five dollars")
        // or it's a version ("version three").
        if wordCount == 1, total < 10, decimals.isEmpty, !versionCue {
            let next = i < words.count ? word(words, i) : ""
            if !moneyWords.contains(next) { return nil }
        }

        let punct = trailing(words, start + wordCount - 1)
        var formatted = grouped(total) + decimals
        // Round millions and up keep the scale word ("15 million"), matching the speech model's
        // output. Mixed amounts stay grouped: "two million five hundred thousand" → "2,500,000".
        if bigScales == 1, lastKind == .scale, decimals.isEmpty, let s = scales[lastBigScale],
           total % s == 0, total / s < 1_000 {
            formatted = grouped(total / s) + " " + lastBigScale
        }

        if !endedAtPunct, i < words.count, word(words, i) == "percent" {
            formatted += "%" + trailing(words, i)
            wordCount += 1
        } else {
            formatted += punct
        }
        return (formatted, wordCount)
    }

    private static func isNumberWord(_ w: String) -> Bool {
        units[w] != nil || tens[w] != nil || scales[w] != nil
    }

    private static func grouped(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }
}
