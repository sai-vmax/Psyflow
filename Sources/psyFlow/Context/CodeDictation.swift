import Foundation

/// Code mode helpers for how people dictate to editors and AI coding tools:
/// - file names said aloud: "index dot ts" → "index.ts"
/// - a "tag" word for AI chat @-mentions: "tag index dot ts" → "@index.ts"
/// - identifiers already on screen: "get user by id" → "getUserById" when the editor shows it.
/// The on-screen text is read through Accessibility at key press, used for this dictation only,
/// and never stored or logged. Secure mode skips it.
enum CodeDictation {
    static let fileExtensions = [
        "ts", "tsx", "js", "jsx", "mjs", "cjs", "py", "swift", "md", "json", "yml", "yaml", "toml",
        "go", "rs", "rb", "java", "kt", "c", "cc", "cpp", "h", "hpp", "m", "mm", "cs", "php",
        "html", "css", "scss", "sh", "zsh", "sql", "vue", "svelte", "txt", "csv", "xml", "env", "lock",
    ]
    private static let ext = fileExtensions.joined(separator: "|")

    private static let spokenFile = try! NSRegularExpression(
        pattern: #"\b([A-Za-z][\w-]*)\s+dot\s+("# + ext + #")\b"#, options: .caseInsensitive)
    private static let taggedFile = try! NSRegularExpression(
        pattern: #"\b(?:tag|tagged)\s+@?([\w-]+\.(?:"# + ext + #"))\b"#, options: .caseInsensitive)
    private static let identifier = try! NSRegularExpression(
        pattern: #"\b(?:[a-z][a-z0-9]*(?:[A-Z][a-z0-9]*)+|[A-Z][a-z0-9]+(?:[A-Z][a-z0-9]*)+|[a-z][a-z0-9]*(?:_[a-z0-9]+)+)\b"#)

    /// Everything code mode does to a finished transcript.
    static func apply(_ text: String, identifiers: [String]) -> String {
        tagFiles(joinFileNames(applyIdentifiers(text, identifiers)))
    }

    static func joinFileNames(_ text: String) -> String {
        let r = NSRange(text.startIndex..., in: text)
        var out = text
        for m in spokenFile.matches(in: text, range: r).reversed() {
            guard let whole = Range(m.range, in: out), let name = Range(m.range(at: 1), in: text),
                  let e = Range(m.range(at: 2), in: text) else { continue }
            out.replaceSubrange(whole, with: "\(text[name]).\(text[e].lowercased())")
        }
        return out
    }

    static func tagFiles(_ text: String) -> String {
        taggedFile.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                            withTemplate: "@$1")
    }

    /// Distinct multi-word identifiers (camelCase, PascalCase, snake_case) in on-screen text,
    /// most frequent first.
    static func identifiers(in screenText: String, limit: Int = 400) -> [String] {
        guard !screenText.isEmpty else { return [] }
        var counts: [String: Int] = [:]
        for m in identifier.matches(in: screenText, range: NSRange(screenText.startIndex..., in: screenText)) {
            guard let r = Range(m.range, in: screenText) else { continue }
            let id = String(screenText[r])
            if spokenWords(id).count >= 2 { counts[id, default: 0] += 1 }
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit).map(\.key)
    }

    /// The words someone would say for an identifier: getUserByID → ["get", "user", "by", "id"].
    static func spokenWords(_ identifier: String) -> [String] {
        let spaced = identifier
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"(?<=[a-z0-9])(?=[A-Z])"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=[A-Z])(?=[A-Z][a-z])"#, with: " ", options: .regularExpression)
        return spaced.lowercased().split(separator: " ").map(String.init)
    }

    /// Replaces each identifier's spoken form with the identifier, longest phrases first.
    static func applyIdentifiers(_ text: String, _ identifiers: [String]) -> String {
        guard !identifiers.isEmpty, !text.isEmpty else { return text }
        var out = text
        let byLength = identifiers.sorted { spokenWords($0).count > spokenWords($1).count }
        for id in byLength {
            let words = spokenWords(id).map { NSRegularExpression.escapedPattern(for: $0) }
            let pattern = #"(?<![\w@.])"# + words.joined(separator: #"[\s-]+"#) + #"(?![\w])"#
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                              withTemplate: NSRegularExpression.escapedTemplate(for: id))
        }
        return out
    }
}
