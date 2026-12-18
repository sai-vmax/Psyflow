import Foundation
import SQLite3

/// Brings vocabulary, replacements and snippets over from other dictation apps.
///
/// Sources read in place (never written, locked or opened directly; databases are copied first):
///   Superwhisper  ~/Documents/superwhisper/settings/settings.json
///                 { "vocabulary": [String], "replacements": [{ "id", "original", "with" }] }
///   Wispr Flow    ~/Library/Application Support/Wispr Flow/flow.sqlite
///                 table Dictionary(phrase, replacement, isSnippet, isDeleted). No replacement is a
///                 vocabulary term, isSnippet = 1 is a snippet, anything else is a replacement.
///   VoiceInk      ~/Library/Application Support/com.prakashjoshipax.VoiceInk/dictionary.store
///                 SwiftData store: ZVOCABULARYWORD(ZWORD), ZWORDREPLACEMENT(ZORIGINALTEXT,
///                 ZREPLACEMENTTEXT, ZISENABLED). ZORIGINALTEXT holds comma-separated variants.
///   Handy         ~/Library/Application Support/com.pais.handy/settings_store.json
///                 { "settings": { "custom_words": [String], ... } }. Vocabulary only.
///
/// Files the user picks:
///   Superwhisper settings.json, Handy settings_store.json, VoiceInk dictionary export
///   ("format": "voiceink.dictionary"), VoiceInk settings backup (vocabularyWords / wordReplacements), and the Wispr Flow bulk
///   import files (dictionary CSV with "term" or "misspelling,correction" rows, snippets JSON
///   as [{ "name", "text" }]).
///
/// History is not imported. See `apply` for the merge rules.
enum DictationImporter {

    struct ImportPreview: Identifiable {
        var source: String
        var origin: URL
        var vocabulary: [String] = []
        var replacements: [Replacement] = []
        var snippets: [Snippet] = []

        var id: String { origin.path }
        var isEmpty: Bool { vocabulary.isEmpty && replacements.isEmpty && snippets.isEmpty }

        /// "42 terms, 5 replacements"
        var summary: String {
            var parts: [String] = []
            if !vocabulary.isEmpty { parts.append(Self.count(vocabulary.count, "term")) }
            if !replacements.isEmpty { parts.append(Self.count(replacements.count, "replacement")) }
            if !snippets.isEmpty { parts.append(Self.count(snippets.count, "snippet")) }
            return parts.isEmpty ? "nothing to import" : parts.joined(separator: ", ")
        }

        static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
    }

    struct ImportResult: Equatable {
        var addedTerms = 0
        var addedReplacements = 0
        var addedSnippets = 0
        var skipped = 0      // already present, or clashing with something the user has

        var added: Int { addedTerms + addedReplacements + addedSnippets }
    }

    enum ImportError: LocalizedError {
        case unreadable(String)
        case unrecognized

        var errorDescription: String? {
            switch self {
            case .unreadable(let why): return "Couldn't read the file: \(why)"
            case .unrecognized: return "This file isn't a dictionary export from a supported app."
            }
        }
    }

    // MARK: - Detection

    /// Every supported app with data on this Mac, empty ones included. `home` is overridable for tests.
    /// `includeDocuments` controls the Superwhisper check: its settings live in ~/Documents, and the
    /// first read there makes macOS ask for Documents access, so callers only include it on request.
    static func detect(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                       includeDocuments: Bool = true) -> [ImportPreview] {
        let support = home.appendingPathComponent("Library/Application Support")
        var candidates: [(URL, (URL) throws -> ImportPreview)] = []
        if includeDocuments {
            candidates.append((home.appendingPathComponent("Documents/superwhisper/settings/settings.json"),
                               superwhisperSettings))
        }
        candidates += [
            (support.appendingPathComponent("Wispr Flow/flow.sqlite"), wisprFlowDatabase),
            (support.appendingPathComponent("com.prakashjoshipax.VoiceInk/dictionary.store"), voiceInkStore),
            (support.appendingPathComponent("com.pais.handy/settings_store.json"), handySettings),
        ] as [(URL, (URL) throws -> ImportPreview)]
        var found: [ImportPreview] = []
        for (url, parse) in candidates where FileManager.default.fileExists(atPath: url.path) {
            do { found.append(try parse(url)) } catch {
                Log.warn("import: couldn't read \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return found
    }

    /// Parses a file the user picked, working out the format from its contents.
    static func preview(fileAt url: URL) throws -> ImportPreview {
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw ImportError.unreadable(error.localizedDescription) }

        if url.pathExtension.lowercased() == "csv" {
            guard let text = String(data: data, encoding: .utf8) else { throw ImportError.unrecognized }
            return dictionaryCSV(text, origin: url)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw ImportError.unrecognized }

        if let list = json as? [[String: Any]], list.contains(where: { $0["name"] is String && $0["text"] is String }) {
            var p = ImportPreview(source: "Wispr Flow", origin: url)
            p.snippets = list.compactMap { item in
                guard let name = item["name"] as? String, let text = item["text"] as? String else { return nil }
                return Snippet(trigger: name, replacement: text)
            }
            return cleaned(p)
        }
        guard let root = json as? [String: Any] else { throw ImportError.unrecognized }
        if let settings = root["settings"] as? [String: Any], settings["custom_words"] != nil {
            return handy(settings, origin: url)
        }
        if root["format"] as? String == "voiceink.dictionary" { return voiceInkExport(root, origin: url) }
        if root["vocabularyWords"] != nil || root["wordReplacements"] != nil { return voiceInkBackup(root, origin: url) }
        if root["vocabulary"] != nil || root["replacements"] != nil { return superwhisper(root, origin: url) }
        throw ImportError.unrecognized
    }

    // MARK: - Superwhisper

    static func superwhisperSettings(_ url: URL) throws -> ImportPreview {
        let data = try Data(contentsOf: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ImportError.unrecognized
        }
        return superwhisper(root, origin: url)
    }

    private static func superwhisper(_ root: [String: Any], origin: URL) -> ImportPreview {
        var p = ImportPreview(source: "Superwhisper", origin: origin)
        p.vocabulary = root["vocabulary"] as? [String] ?? []
        p.replacements = (root["replacements"] as? [[String: Any]] ?? []).compactMap { item in
            guard let from = item["original"] as? String else { return nil }
            return Replacement(from: from, to: item["with"] as? String ?? "")
        }
        return cleaned(p)
    }

    // MARK: - Handy

    static func handySettings(_ url: URL) throws -> ImportPreview {
        let data = try Data(contentsOf: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let settings = root["settings"] as? [String: Any] else { throw ImportError.unrecognized }
        return handy(settings, origin: url)
    }

    /// Handy has custom words only. Its custom filler words have no counterpart here.
    private static func handy(_ settings: [String: Any], origin: URL) -> ImportPreview {
        var p = ImportPreview(source: "Handy", origin: origin)
        p.vocabulary = settings["custom_words"] as? [String] ?? []
        return cleaned(p)
    }

    // MARK: - Wispr Flow

    static func wisprFlowDatabase(_ url: URL) throws -> ImportPreview {
        let db = try SQLiteCopy(of: url)
        let cols = db.columns(of: "Dictionary")
        guard cols.contains("phrase"), cols.contains("replacement") else { throw ImportError.unrecognized }

        // Older databases predate snippets and soft deletes.
        let snippetCol = cols.contains("isSnippet") ? "isSnippet" : "0"
        let deletedFilter = cols.contains("isDeleted") ? "WHERE isDeleted = 0" : ""
        let order = cols.contains("createdAt") ? "ORDER BY createdAt" : ""

        var p = ImportPreview(source: "Wispr Flow", origin: url)
        for row in try db.rows("SELECT phrase, replacement, \(snippetCol) FROM Dictionary \(deletedFilter) \(order)") {
            guard let phrase = row[0] else { continue }
            if row[2] == "1" {
                p.snippets.append(Snippet(trigger: phrase, replacement: row[1] ?? ""))
            } else if let to = row[1], !to.isEmpty {
                p.replacements.append(Replacement(from: phrase, to: to))
            } else {
                p.vocabulary.append(phrase)
            }
        }
        return cleaned(p)
    }

    /// Wispr Flow's bulk-import CSV: one field is a term, two are misspelling and correction. No header.
    static func dictionaryCSV(_ text: String, origin: URL) -> ImportPreview {
        var p = ImportPreview(source: "Wispr Flow", origin: origin)
        for fields in parseCSV(text) {
            if fields.count == 1 {
                p.vocabulary.append(fields[0])
            } else if fields.count > 1 {
                p.replacements.append(Replacement(from: fields[0], to: fields[1]))
            }
        }
        return cleaned(p)
    }

    /// RFC 4180-ish: quoted fields may hold commas, newlines and doubled quotes. Blank lines are dropped.
    static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))[...]

        func endRow() {
            row.append(field); field = ""
            if !(row.count == 1 && row[0].trimmingCharacters(in: .whitespaces).isEmpty) { rows.append(row) }
            row = []
        }
        while let c = chars.popFirst() {
            if quoted {
                if c == "\"" {
                    if chars.first == "\"" { field.append("\""); chars.removeFirst() } else { quoted = false }
                } else {
                    field.append(c)
                }
            } else {
                switch c {
                case "\"": quoted = true
                case ",": row.append(field); field = ""
                case "\n", "\r": endRow()
                default: field.append(c)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    // MARK: - VoiceInk

    static func voiceInkStore(_ url: URL) throws -> ImportPreview {
        let db = try SQLiteCopy(of: url)
        var p = ImportPreview(source: "VoiceInk", origin: url)

        let vocabCols = db.columns(of: "ZVOCABULARYWORD")
        if vocabCols.contains("ZWORD") {
            let order = vocabCols.contains("ZDATEADDED") ? "ORDER BY ZDATEADDED" : ""
            p.vocabulary = try db.rows("SELECT ZWORD FROM ZVOCABULARYWORD \(order)").compactMap { $0[0] }
        }

        let repCols = db.columns(of: "ZWORDREPLACEMENT")
        if repCols.contains("ZORIGINALTEXT"), repCols.contains("ZREPLACEMENTTEXT") {
            // Rules switched off in older versions stay off.
            let enabled = repCols.contains("ZISENABLED") ? "WHERE ZISENABLED IS NOT 0" : ""
            let order = repCols.contains("ZDATEADDED") ? "ORDER BY ZDATEADDED" : ""
            for row in try db.rows("SELECT ZORIGINALTEXT, ZREPLACEMENTTEXT FROM ZWORDREPLACEMENT \(enabled) \(order)") {
                guard let sources = row[0], let to = row[1] else { continue }
                p.replacements += voiceInkVariants(sources).map { Replacement(from: $0, to: to) }
            }
        }
        guard !vocabCols.isEmpty || !repCols.isEmpty else { throw ImportError.unrecognized }
        return cleaned(p)
    }

    private static func voiceInkExport(_ root: [String: Any], origin: URL) -> ImportPreview {
        var p = ImportPreview(source: "VoiceInk", origin: origin)
        p.vocabulary = (root["vocabulary"] as? [[String: Any]] ?? []).compactMap { $0["term"] as? String }
        for entry in root["replacements"] as? [[String: Any]] ?? [] {
            guard let to = entry["replacement"] as? String else { continue }
            p.replacements += (entry["sources"] as? [String] ?? []).map { Replacement(from: $0, to: to) }
        }
        return cleaned(p)
    }

    private static func voiceInkBackup(_ root: [String: Any], origin: URL) -> ImportPreview {
        var p = ImportPreview(source: "VoiceInk", origin: origin)
        p.vocabulary = (root["vocabularyWords"] as? [[String: Any]] ?? []).compactMap { $0["word"] as? String }
        let reps = root["wordReplacements"] as? [String: String] ?? [:]
        for (sources, to) in reps.sorted(by: { $0.key < $1.key }) {
            p.replacements += voiceInkVariants(sources).map { Replacement(from: $0, to: to) }
        }
        return cleaned(p)
    }

    /// VoiceInk keeps several spellings for one rule in a single comma-separated field.
    private static func voiceInkVariants(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    // MARK: - Cleanup

    /// Trims, drops empty entries and de-dupes within one source (first one wins).
    static func cleaned(_ p: ImportPreview) -> ImportPreview {
        var out = p
        out.vocabulary = GlobalSettings.normalizeTerms(p.vocabulary)

        var seenFrom = Set<String>()
        out.replacements = p.replacements.compactMap { r in
            let from = r.from.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !from.isEmpty, from != r.to, seenFrom.insert(from.lowercased()).inserted else { return nil }
            return Replacement(from: from, to: r.to)
        }

        var seenTrigger = Set<String>()
        out.snippets = p.snippets.compactMap { s in
            let trigger = s.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = s.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            let canon = SnippetMatcher.canonical(trigger)
            guard !canon.isEmpty, !text.isEmpty, seenTrigger.insert(canon).inserted else { return nil }
            return Snippet(trigger: trigger, replacement: text)
        }
        return out
    }

    // MARK: - Merge

    /// The entries of `preview` the user doesn't already have. Terms and replacement sources compare
    /// case-insensitively, snippet triggers by their canonical phrase. On any clash the existing
    /// entry wins and the imported one is counted as skipped.
    static func newEntries(in preview: ImportPreview, vocabulary: [String], replacements: [Replacement],
                           snippets: [Snippet]) -> (preview: ImportPreview, skipped: Int) {
        var out = preview
        let terms = Set(vocabulary.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        let froms = Set(replacements.map { $0.from.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let triggers = Set(snippets.map { SnippetMatcher.canonical($0.trigger) })

        out.vocabulary = preview.vocabulary.filter { !terms.contains($0.lowercased()) }
        out.replacements = preview.replacements.filter { !froms.contains($0.from.lowercased()) }
        out.snippets = preview.snippets.filter { !triggers.contains(SnippetMatcher.canonical($0.trigger)) }

        let skipped = (preview.vocabulary.count - out.vocabulary.count)
            + (preview.replacements.count - out.replacements.count)
            + (preview.snippets.count - out.snippets.count)
        return (out, skipped)
    }

    /// Adds what's new to `settings`, after everything already there. Existing entries are never
    /// removed, reordered or edited, and a list with nothing new isn't rewritten at all.
    @discardableResult
    static func apply(_ preview: ImportPreview, to settings: GlobalSettings) -> ImportResult {
        let vocab = settings.vocabulary, reps = settings.replacements, snips = settings.snippets
        let (new, skipped) = newEntries(in: cleaned(preview), vocabulary: vocab, replacements: reps, snippets: snips)

        settings.merge(vocabulary: new.vocabulary, replacements: new.replacements, snippets: new.snippets)
        UsageCounters.shared.imported(preview)

        let result = ImportResult(addedTerms: new.vocabulary.count, addedReplacements: new.replacements.count,
                                  addedSnippets: new.snippets.count, skipped: skipped)
        Log.info("imported from \(preview.source): \(result.addedTerms) term(s), "
                 + "\(result.addedReplacements) replacement(s), \(result.addedSnippets) snippet(s), "
                 + "\(result.skipped) skipped")
        return result
    }
}

// MARK: - SQLite

/// A private copy of another app's database. The original is only ever read by the file copy, so
/// a running app never sees a lock. The copy is opened read-write so SQLite can replay a WAL or
/// hot journal into it; only SELECTs are run. The copy is deleted on deinit.
private final class SQLiteCopy {
    private var db: OpaquePointer?
    private let dir: URL

    init(of source: URL) throws {
        let fm = FileManager.default
        dir = fm.temporaryDirectory.appendingPathComponent("psyflow-import-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(source.lastPathComponent)
        do {
            try fm.copyItem(at: source, to: dest)
            for suffix in ["-wal", "-journal"] {
                let side = URL(fileURLWithPath: source.path + suffix)
                if fm.fileExists(atPath: side.path) {
                    try fm.copyItem(at: side, to: URL(fileURLWithPath: dest.path + suffix))
                }
            }
        } catch {
            try? fm.removeItem(at: dir)
            throw DictationImporter.ImportError.unreadable(error.localizedDescription)
        }
        guard sqlite3_open_v2(dest.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(db); db = nil
            try? fm.removeItem(at: dir)
            throw DictationImporter.ImportError.unreadable(msg)
        }
    }

    deinit {
        sqlite3_close(db)
        try? FileManager.default.removeItem(at: dir)
    }

    /// Column names of `table`, or empty when the table doesn't exist.
    func columns(of table: String) -> Set<String> {
        let rows = (try? self.rows("PRAGMA table_info(\"\(table)\")")) ?? []
        return Set(rows.compactMap { $0.count > 1 ? $0[1] : nil })
    }

    /// Every row of `sql`, each column as text (nil for NULL).
    func rows(_ sql: String) throws -> [[String?]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw DictationImporter.ImportError.unreadable(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        var out: [[String?]] = []
        let n = sqlite3_column_count(stmt)
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append((0..<n).map { i in
                guard sqlite3_column_type(stmt, i) != SQLITE_NULL, let text = sqlite3_column_text(stmt, i) else { return nil }
                return String(cString: text)
            })
        }
        return out
    }
}
