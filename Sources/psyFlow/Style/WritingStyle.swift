import Foundation

/// How dictation should read in a given context (chat, email, documents), independent of what was
/// said. The deterministic rules here run on every dictation; the optional LLM tone pass lives in
/// `LlamaCppCleanup.styleClean`.
enum StylePreset: String, CaseIterable {
    case auto = "auto"           // inferred from the mode's activation apps and sites
    case casual = "casual"
    case teamChat = "team-chat"
    case email = "email"         // formatting comes from the mode's LLM prompt
    case prose = "prose"
    case verbatim = "verbatim"   // never rewords or recases; only trims a short line's final period

    var label: String {
        switch self {
        case .auto: return "Auto (by context)"
        case .casual: return "Casual — texting friends"
        case .teamChat: return "Team chat — Slack/Teams"
        case .email: return "Email"
        case .prose: return "Prose — documents & copy"
        case .verbatim: return "Verbatim — exactly as spoken"
        }
    }

    var caption: String {
        switch self {
        case .auto: return "Infers the register from where this profile activates."
        case .casual: return "Keeps it loose: drops the stiff trailing period on short messages."
        case .teamChat: return "Concise and friendly; no trailing period on one-liners."
        case .email: return "Structure comes from the profile's LLM prompt; text is left as written."
        case .prose: return "Polished sentences — ensures terminal punctuation."
        case .verbatim: return "Leaves wording and casing exactly as spoken; only trims a trailing period on short one-liners."
        }
    }
}

/// Deterministic punctuation and casing adjustments for a register. Never changes wording.
struct RegisterRules: Equatable {
    var dropTrailingPeriod = false        // on short single-sentence messages
    var ensureTerminalPunctuation = false
    var shortMessageWordLimit = 14        // word limit for dropTrailingPeriod
    var sentenceCase = false              // capital "I" and capital after each sentence end
}

enum StyleEngine {

    // MARK: - Preset resolution

    /// An explicit preset wins; `.auto` infers one from the mode's activation apps and sites, so
    /// modes without a style setting still get a sensible register.
    static func preset(for mode: Mode) -> StylePreset {
        if let p = StylePreset(rawValue: mode.style), p != .auto { return p }
        return inferred(apps: mode.activationApps, sites: mode.activationSites,
                        hasPrompt: !mode.prompt.isEmpty, autocapitalize: mode.autocapitalizeInsert)
    }

    /// Best guess from activation triggers; `.auto` when nothing matches.
    static func inferred(apps: [String], sites: [String], hasPrompt: Bool, autocapitalize: Bool) -> StylePreset {
        // A mode with an LLM prompt formats its own output, so it gets the no-op email register.
        if hasPrompt { return .email }
        let a = Set(apps.map { $0.lowercased() }), s = sites.map { $0.lowercased() }
        func anyApp(_ frags: [String]) -> Bool { a.contains { id in frags.contains { id.contains($0) } } }
        func anySite(_ frags: [String]) -> Bool { s.contains { site in frags.contains { site.contains($0) } } }

        if anyApp(["mobilesms", "whatsapp", "telegram", "signal"]) || anySite(["web.whatsapp", "messenger.com", "discord.com"]) {
            return .casual
        }
        if anyApp(["slackmacgap", "microsoft.teams"]) || anySite(["slack.com"]) { return .teamChat }
        if anyApp(["apple.mail", "superhuman"]) || anySite(["mail.google", "outlook."]) { return .email }
        if anyApp(["vscode", "dt.xcode", "zed", "230313mzl4w4u92"]) || anySite(["github.com"]) || !autocapitalize {
            return .verbatim
        }
        if anyApp(["microsoft.word", "iwork.pages"]) || anySite(["docs.google", "officeapps"]) { return .prose }
        return .auto
    }

    // MARK: - Rules

    /// Rules for a preset. The first letter is always capitalized in `apply`, so only trailing
    /// punctuation and sentence case vary here.
    static func rules(preset: StylePreset, card: StyleCard?) -> RegisterRules {
        var r = RegisterRules()
        switch preset {
        // The LLM tone pass used in chat registers can lowercase "i" and sentence starts.
        case .casual, .teamChat: r.dropTrailingPeriod = true; r.sentenceCase = true
        // The speech model ends even short fragments with a period. Use a tighter word limit than
        // chat because general and code dictation tends to run longer.
        case .auto, .verbatim:   r.dropTrailingPeriod = true; r.shortMessageWordLimit = 10
        case .prose:             r.ensureTerminalPunctuation = true
        case .email:             break
        }
        return r
    }

    // MARK: - Application

    /// Applies the rules to a finished transcript. Changes only punctuation and casing, and never
    /// recases `vocabulary` terms.
    static func apply(_ text: String, rules: RegisterRules, vocabulary: [String] = []) -> String {
        var out = text
        guard !out.isEmpty else { return out }

        if rules.dropTrailingPeriod { out = droppingTrailingPeriod(out, wordLimit: rules.shortMessageWordLimit) }
        // Single-line only, so sign-offs and lists don't get a period on their last line.
        if rules.ensureTerminalPunctuation, !out.contains("\n"), let last = out.last, last.isLetter || last.isNumber {
            out += "."
        }
        // Last, so no earlier step can leave the first word lowercase.
        out = capitalizingStart(out, vocabulary: vocabulary)
        if rules.sentenceCase {
            out = capitalizingPronounI(out)
            out = capitalizingCalendarNames(out)
            out = capitalizingSentenceStarts(out, vocabulary: vocabulary)
        }
        return out
    }

    private static let pronounI = try! NSRegularExpression(
        pattern: #"(?<![\w'’./-])i(?=(?:['’](?:m|ll|d|ve))?(?![\w'’-])(?!\.\w))"#)
    private static let sentenceStart = try! NSRegularExpression(
        pattern: #"[.!?]["'”’)\]]?\s+["“'‘(]?(\p{Ll}[\p{L}'’]*)"#)
    private static let dottedAbbrev = try! NSRegularExpression(pattern: #"\p{L}\.\p{L}"#)
    private static let abbreviations: Set<String> = [
        "e.g.", "i.e.", "vs.", "etc.", "approx.", "mr.", "mrs.", "ms.", "dr.", "st.", "jr.", "sr.", "no.",
    ]

    private static let calendarName = try! NSRegularExpression(
        pattern: #"\b(monday|tuesday|wednesday|thursday|friday|saturday|sunday|january|february|april|june|july|september|october|november|december)\b"#)

    /// Weekdays and unambiguous month names are proper nouns. "may", "march" and "august" are left
    /// alone because they are also ordinary words.
    static func capitalizingCalendarNames(_ text: String) -> String {
        let ns = text as NSString
        let out = NSMutableString(string: text)
        for m in calendarName.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            out.replaceCharacters(in: NSRange(location: m.range.location, length: 1),
                                  with: ns.substring(with: NSRange(location: m.range.location, length: 1)).uppercased())
        }
        return out as String
    }

    /// Capitalizes the pronoun "i" and its contractions (i'm, i'll, i'd, i've). Leaves "i.e.",
    /// "iPhone" and "i" inside a word alone.
    static func capitalizingPronounI(_ text: String) -> String {
        let ns = text as NSString
        let ms = pronounI.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !ms.isEmpty else { return text }
        let out = NSMutableString(string: text)
        for m in ms.reversed() { out.replaceCharacters(in: m.range, with: "I") }
        return out as String
    }

    /// Capitalizes the first word after ". ", "? " or "! ". Skips abbreviations ("e.g. this"),
    /// initials ("J. smith") and dictionary terms that start lowercase ("iPhone").
    static func capitalizingSentenceStarts(_ text: String, vocabulary: [String]) -> String {
        let ns = text as NSString
        let ms = sentenceStart.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !ms.isEmpty else { return text }
        let out = NSMutableString(string: text)
        for m in ms.reversed() {
            // The token that owns the punctuation: "e.g.", "p.m.", "J.", "well?".
            var b = m.range.location
            while b > 0, !ns.substring(with: NSRange(location: b - 1, length: 1)).allSatisfy(\.isWhitespace) { b -= 1 }
            let core = ns.substring(with: NSRange(location: b, length: m.range.location - b))
            let tok = (core + ".").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "\"'“‘("))
            if ns.substring(with: NSRange(location: m.range.location, length: 1)) == "." {
                if abbreviations.contains(tok) { continue }
                if dottedAbbrev.firstMatch(in: core, range: NSRange(location: 0, length: (core as NSString).length)) != nil { continue }   // p.m. / U.S.
                if core.count == 1, core.first?.isUppercase == true { continue }   // initial "J."
            }
            let wordRange = m.range(at: 1)
            let w = ns.substring(with: wordRange)
            if vocabulary.contains(where: { $0.first?.isLowercase == true
                                            && $0.caseInsensitiveCompare(w) == .orderedSame }) { continue }
            out.replaceCharacters(in: NSRange(location: wordRange.location, length: 1),
                                  with: String(w.prefix(1)).uppercased())
        }
        return out as String
    }

    /// Drops the final "." from a short single-line, single-sentence message ("Sounds good." →
    /// "Sounds good"). Leaves "?", "!", ellipses and longer text alone.
    static func droppingTrailingPeriod(_ text: String, wordLimit: Int) -> String {
        guard text.hasSuffix("."), !text.hasSuffix("..") else { return text }
        guard !text.contains("\n") else { return text }
        let words = text.split { $0 == " " }.count
        guard words <= wordLimit else { return text }
        let body = String(text.dropLast())
        guard !body.isEmpty else { return text }
        // Multi-sentence: dropping only the last period would look inconsistent.
        if body.range(of: #"[.!?]["')\]]?\s"#, options: .regularExpression) != nil { return text }
        // The period belongs to an abbreviation or initial ("5 p.m.", "to J.").
        if let lastTok = body.split(separator: " ").last {
            if lastTok.contains(".") { return text }                            // p.m. / e.g. / 3.50
            if lastTok.count == 1, lastTok.first?.isUppercase == true { return text }   // initial: "J."
        }
        return body
    }

    /// Capitalizes the first letter of a dictation, except for a dictionary term that starts
    /// lowercase ("iPhone", "macOS"), which keeps its registered casing.
    static func capitalizingStart(_ text: String, vocabulary: [String]) -> String {
        // A numeric lead ("42 apples") has no letter to capitalize.
        guard let idx = text.firstIndex(where: { $0.isLetter || $0.isNumber }) else { return text }
        guard text[idx].isLetter, text[idx].isLowercase else { return text }
        let firstWord = String(text[idx...].prefix { $0.isLetter || $0 == "'" || $0 == "’" })
        if vocabulary.contains(where: { $0.first?.isLowercase == true
                                        && $0.caseInsensitiveCompare(firstWord) == .orderedSame }) {
            return text
        }
        var out = text
        out.replaceSubrange(idx...idx, with: String(text[idx]).uppercased())
        return out
    }
}
