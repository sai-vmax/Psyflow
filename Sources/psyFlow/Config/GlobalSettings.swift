import Foundation

/// App-wide dictionary: vocabulary, replacements and snippets applied to every dictation on top of
/// the active mode's own. Persisted to `~/Library/Application Support/psyFlow/settings.json`.
///
/// Read from the dictation task and written from the Settings UI, so all access goes through a lock.
final class GlobalSettings {
    private let lock = NSLock()
    private var _vocabulary: [String]
    private var _replacements: [Replacement]
    private var _snippets: [Snippet]
    private let fileURL: URL
    private let defaults: UserDefaults

    /// Terms written to a new settings file on first run.
    static let seedVocabulary: [String] = []

    static var defaultURL: URL { ModeStore.supportDir.appendingPathComponent("settings.json") }

    init(fileURL: URL = GlobalSettings.defaultURL, defaults: UserDefaults = .standard) {
        self.fileURL = fileURL
        self.defaults = defaults
        if let stored = Self.load(from: fileURL) {
            _vocabulary = stored.vocabulary
            _replacements = stored.replacements
            _snippets = stored.snippets
        } else {
            // No settings file yet: seed and persist it.
            _vocabulary = Self.normalizeTerms(Self.seedVocabulary)
            _replacements = []
            _snippets = []
            Self.write(vocabulary: _vocabulary, replacements: _replacements, snippets: _snippets, to: fileURL)
            Log.info("seeded global dictionary: \(_vocabulary.joined(separator: ", "))")
        }
    }

    var vocabulary: [String] { lock.lock(); defer { lock.unlock() }; return _vocabulary }
    var replacements: [Replacement] { lock.lock(); defer { lock.unlock() }; return _replacements }
    var snippets: [Snippet] { lock.lock(); defer { lock.unlock() }; return _snippets }

    // MARK: - Preferences (UserDefaults)

    private static let levelKey = "cleanupLevel"
    // Before the level existed, two booleans. Still read to derive the level for existing installs.
    private static let legacySmartKey = "smartCleanupEnabled"
    private static let legacyAIKey = "aiCleanupEnabled"
    private static let sendItKey = "sendItCommandEnabled"

    /// How much the text is cleaned up. A mode with smartCleanup off (Transcript) still gets raw
    /// text whatever the level.
    var cleanupLevel: CleanupLevel { Self.cleanupLevel(in: defaults) }
    func setCleanupLevel(_ level: CleanupLevel) { Self.setCleanupLevel(level, in: defaults) }

    static func setCleanupLevel(_ level: CleanupLevel, in defaults: UserDefaults = .standard) {
        defaults.set(level.rawValue, forKey: levelKey)
        Log.info("cleanup level → \(level.rawValue)")
    }

    static func cleanupLevel(in defaults: UserDefaults = .standard) -> CleanupLevel {
        if let raw = defaults.string(forKey: levelKey), let level = CleanupLevel(rawValue: raw) { return level }
        return CleanupLevel.migrated(smartCleanup: defaults.object(forKey: legacySmartKey) as? Bool,
                                     aiCleanup: defaults.object(forKey: legacyAIKey) as? Bool)
    }

    /// Filler removal and the instant rules. Off only at the None level.
    var smartCleanup: Bool { cleanupLevel.smartCleanup }
    /// LLM flow pass on every dictation (Heavy).
    var aiCleanup: Bool { cleanupLevel == .heavy }

    func setSmartCleanup(_ on: Bool) {
        let cur = cleanupLevel
        if !on { setCleanupLevel(.none) } else if cur == .none { setCleanupLevel(.standard) }
    }
    func setAICleanup(_ on: Bool) {
        let cur = cleanupLevel
        if on { setCleanupLevel(.heavy) } else if cur == .heavy { setCleanupLevel(.standard) }
    }

    /// Press Enter after every dictation: never, only in chat apps, or always. Off by default.
    enum AutoEnter: String, CaseIterable { case off, chat, always }
    private static let autoEnterKey = "autoEnter"
    var autoEnter: AutoEnter { Self.autoEnter(in: defaults) }
    func setAutoEnter(_ v: AutoEnter) { defaults.set(v.rawValue, forKey: Self.autoEnterKey) }
    static func autoEnter(in defaults: UserDefaults = .standard) -> AutoEnter {
        defaults.string(forKey: autoEnterKey).flatMap(AutoEnter.init(rawValue:)) ?? .off
    }

    /// Whether to press Enter after inserting: a spoken "send it", or the auto-enter setting.
    static func shouldPressEnter(sendIt: Bool, autoEnter: AutoEnter, chatApp: Bool) -> Bool {
        sendIt || autoEnter == .always || (autoEnter == .chat && chatApp)
    }

    /// Saying "send it" at the end of a dictation presses Enter after inserting. On by default.
    var sendItCommand: Bool { Self.sendItCommand(in: defaults) }
    func setSendItCommand(_ on: Bool) { Self.setSendItCommand(on, in: defaults) }

    static func setSendItCommand(_ on: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: sendItKey)
        Log.info("send-it command → \(on)")
    }
    static func sendItCommand(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: sendItKey) as? Bool ?? true
    }

    /// Keep each dictation's audio under recordings/ for the history player. On by default;
    /// off stops saving new recordings and leaves existing ones alone.
    static let saveRecordingsKey = "saveRecordings"
    static func saveRecordings(in defaults: UserDefaults = .standard) -> Bool {
        !SecureMode.isOn(in: defaults) && (defaults.object(forKey: saveRecordingsKey) as? Bool ?? true)
    }

    /// Write the start of each dictation's text to psyflow.log. On by default; off logs only
    /// lengths and timings, for people who share their log in bug reports.
    static let logDictatedTextKey = "logDictatedText"
    static func logDictatedText(in defaults: UserDefaults = .standard) -> Bool {
        !SecureMode.isOn(in: defaults) && (defaults.object(forKey: logDictatedTextKey) as? Bool ?? true)
    }

    /// Keep each dictation's text in History (and so for paste-last and style learning). On by
    /// default; off keeps only counts and timings.
    static let keepHistoryTextKey = "keepHistoryText"
    static func keepHistoryText(in defaults: UserDefaults = .standard) -> Bool {
        !SecureMode.isOn(in: defaults) && (defaults.object(forKey: keepHistoryTextKey) as? Bool ?? true)
    }

    /// Put text on the clipboard when it can't be typed: no text field focused, a remote-desktop
    /// window, or an undo that can't be done in place. On by default.
    static let useClipboardKey = "clipboardFallback"
    static func useClipboard(in defaults: UserDefaults = .standard) -> Bool {
        !SecureMode.isOn(in: defaults) && (defaults.object(forKey: useClipboardKey) as? Bool ?? true)
    }

    /// Appends entries that aren't already present; existing entries are left exactly as they are.
    /// Callers dedupe first (see DictationImporter.newEntries). One write for the whole merge.
    func merge(vocabulary: [String], replacements: [Replacement], snippets: [Snippet]) {
        guard !vocabulary.isEmpty || !replacements.isEmpty || !snippets.isEmpty else { return }
        lock.lock()
        _vocabulary += vocabulary; _replacements += replacements; _snippets += snippets
        let v = _vocabulary, r = _replacements, sn = _snippets
        lock.unlock()
        Self.write(vocabulary: v, replacements: r, snippets: sn, to: fileURL)
    }

    func setVocabulary(_ terms: [String]) {
        let cleaned = Self.normalizeTerms(terms)
        lock.lock(); _vocabulary = cleaned; let reps = _replacements; let snips = _snippets; lock.unlock()
        Self.write(vocabulary: cleaned, replacements: reps, snippets: snips, to: fileURL)
        Log.info("global dictionary updated: \(cleaned.count) term(s)")
    }

    func setReplacements(_ reps: [Replacement]) {
        lock.lock(); _replacements = reps; let vocab = _vocabulary; let snips = _snippets; lock.unlock()
        Self.write(vocabulary: vocab, replacements: reps, snippets: snips, to: fileURL)
    }

    /// Trims entries, drops empty ones and de-dupes triggers by canonical phrase (first wins).
    func setSnippets(_ snippets: [Snippet]) {
        var seen = Set<String>()
        var cleaned: [Snippet] = []
        for var s in snippets {
            s.trigger = s.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            s.replacement = s.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            let canon = SnippetMatcher.canonical(s.trigger)
            guard !canon.isEmpty, !s.replacement.isEmpty, seen.insert(canon).inserted else { continue }
            cleaned.append(s)
        }
        lock.lock(); _snippets = cleaned; let vocab = _vocabulary; let reps = _replacements; lock.unlock()
        Self.write(vocabulary: vocab, replacements: reps, snippets: cleaned, to: fileURL)
        Log.info("snippets updated: \(cleaned.count)")
    }

    /// Adds a snippet, replacing any existing one with the same trigger.
    func addSnippet(_ snippet: Snippet) {
        let canon = SnippetMatcher.canonical(snippet.trigger)
        lock.lock(); let cur = _snippets; lock.unlock()
        setSnippets(cur.filter { SnippetMatcher.canonical($0.trigger) != canon } + [snippet])
    }

    func removeSnippet(trigger: String) {
        let canon = SnippetMatcher.canonical(trigger)
        lock.lock(); let cur = _snippets; lock.unlock()
        setSnippets(cur.filter { SnippetMatcher.canonical($0.trigger) != canon })
    }

    /// Appends a term; `setVocabulary` normalizes and de-dupes.
    func addTerm(_ term: String) {
        let t = term.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        lock.lock(); let cur = _vocabulary; lock.unlock()
        setVocabulary(cur + [t])
    }

    /// Removes a term, matched case-insensitively.
    func removeTerm(_ term: String) {
        lock.lock(); let cur = _vocabulary; lock.unlock()
        setVocabulary(cur.filter { $0.caseInsensitiveCompare(term) != .orderedSame })
    }

    /// Trims, drops empties and de-dupes case-insensitively (first spelling wins). Also used when
    /// merging global and per-mode vocabulary.
    static func normalizeTerms(_ terms: [String]) -> [String] {
        var seen = Set<String>(); var out: [String] = []
        for t in terms.map({ $0.trimmingCharacters(in: .whitespaces) }) where !t.isEmpty {
            if seen.insert(t.lowercased()).inserted { out.append(t) }
        }
        return out
    }

    // MARK: - Persistence

    /// Missing arrays decode as empty, so a partial file still loads instead of being re-seeded.
    private struct Stored: Codable {
        var vocabulary: [String]
        var replacements: [Replacement]
        var snippets: [Snippet]
        init(vocabulary: [String], replacements: [Replacement], snippets: [Snippet]) {
            self.vocabulary = vocabulary; self.replacements = replacements; self.snippets = snippets
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            vocabulary = (try? c.decode([String].self, forKey: .vocabulary)) ?? []
            replacements = (try? c.decode([Replacement].self, forKey: .replacements)) ?? []
            snippets = (try? c.decode([Snippet].self, forKey: .snippets)) ?? []
        }
    }

    private static func load(from url: URL) -> Stored? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: data)
    }

    private static func write(vocabulary: [String], replacements: [Replacement], snippets: [Snippet], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(Stored(vocabulary: vocabulary, replacements: replacements, snippets: snippets)) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
