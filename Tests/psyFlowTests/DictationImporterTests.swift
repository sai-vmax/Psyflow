import SQLite3
import XCTest
@testable import psyFlow

final class DictationImporterTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("psyflow_import_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: Helpers

    private func write(_ text: String, to rel: String) throws -> URL {
        let url = dir.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func makeDB(_ rel: String, _ sql: String) throws -> URL {
        let url = dir.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        if rc != SQLITE_OK { XCTFail(err.map { String(cString: $0) } ?? "sqlite error \(rc)") }
        return url
    }

    private func settings(vocabulary: [String] = [], replacements: [Replacement] = [],
                          snippets: [Snippet] = []) -> GlobalSettings {
        let gs = GlobalSettings(fileURL: dir.appendingPathComponent("settings.json"))
        gs.setVocabulary(vocabulary)
        gs.setReplacements(replacements)
        gs.setSnippets(snippets)
        return gs
    }

    private let superwhisperJSON = """
    {
      "favoriteModelIDs": ["model-a"],
      "modeKeys": ["default"],
      "vocabulary": ["Kubernetes", "Acme", " ", "acme"],
      "replacements": [
        {"id": "1", "original": "jordan lee", "with": "Jordan Lee"},
        {"id": "2", "original": "um", "with": ""},
        {"id": "3", "original": "", "with": "ignored"}
      ]
    }
    """

    private let wisprSchema = """
    CREATE TABLE Dictionary (id VARCHAR(36) PRIMARY KEY, phrase VARCHAR(255) NOT NULL, replacement VARCHAR(255),
      teamDictionaryId VARCHAR(36) NOT NULL DEFAULT '00000000-0000-0000-0000-000000000000',
      createdAt DATETIME NOT NULL, modifiedAt DATETIME NOT NULL, isDeleted TINYINT(1) NOT NULL DEFAULT 0,
      source VARCHAR(255), isSnippet TINYINT(1) NOT NULL DEFAULT 0);
    INSERT INTO Dictionary VALUES ('a', 'Kubernetes', NULL, '00000000-0000-0000-0000-000000000000', '2026-01-01', '2026-01-01', 0, 'manual', 0);
    INSERT INTO Dictionary VALUES ('b', 'acme corp', 'Acme Corp', '00000000-0000-0000-0000-000000000000', '2026-01-02', '2026-01-02', 0, 'manual', 0);
    INSERT INTO Dictionary VALUES ('c', 'my sig', 'Best, Jordan', '00000000-0000-0000-0000-000000000000', '2026-01-03', '2026-01-03', 0, 'manual', 1);
    INSERT INTO Dictionary VALUES ('d', 'Gone', NULL, '00000000-0000-0000-0000-000000000000', '2026-01-04', '2026-01-04', 1, 'manual', 0);
    """

    private let voiceInkSchema = """
    CREATE TABLE ZVOCABULARYWORD (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZDATEADDED TIMESTAMP, ZWORD VARCHAR);
    CREATE TABLE ZWORDREPLACEMENT (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER, ZISENABLED INTEGER,
      ZDATEADDED TIMESTAMP, ZID BLOB, ZORIGINALTEXT VARCHAR, ZREPLACEMENTTEXT VARCHAR);
    INSERT INTO ZVOCABULARYWORD VALUES (1, 1, 1, 100, 'Kubernetes');
    INSERT INTO ZVOCABULARYWORD VALUES (2, 1, 1, 200, 'Acme');
    INSERT INTO ZWORDREPLACEMENT VALUES (1, 2, 1, 1, 100, NULL, 'jordan lee, jordan li', 'Jordan Lee');
    INSERT INTO ZWORDREPLACEMENT VALUES (2, 2, 1, 0, 200, NULL, 'off rule', 'Off');
    """

    private let handyJSON = """
    {"settings": {"push_to_talk": true, "selected_language": "auto",
                  "custom_words": ["Kubernetes", "Jordan Lee", "kubernetes", ""],
                  "custom_filler_words": ["basically"], "word_correction_threshold": 0.18}}
    """

    // MARK: Detection

    func testDetectFindsEachAppUnderHome() throws {
        _ = try write(superwhisperJSON, to: "Documents/superwhisper/settings/settings.json")
        _ = try makeDB("Library/Application Support/Wispr Flow/flow.sqlite", wisprSchema)
        _ = try makeDB("Library/Application Support/com.prakashjoshipax.VoiceInk/dictionary.store", voiceInkSchema)
        _ = try write(handyJSON, to: "Library/Application Support/com.pais.handy/settings_store.json")

        let found = DictationImporter.detect(home: dir)
        XCTAssertEqual(found.map(\.source), ["Superwhisper", "Wispr Flow", "VoiceInk", "Handy"])
    }

    func testHandySettingsStore() throws {
        let url = try write(handyJSON, to: "settings_store.json")
        let p = try DictationImporter.handySettings(url)
        XCTAssertEqual(p.vocabulary, ["Kubernetes", "Jordan Lee"])
        XCTAssertTrue(p.replacements.isEmpty)    // filler words are not replacements
        XCTAssertTrue(p.snippets.isEmpty)
        XCTAssertEqual(try DictationImporter.preview(fileAt: url).source, "Handy")

        let empty = try write(#"{"settings": {"custom_words": []}}"#, to: "empty/settings_store.json")
        XCTAssertTrue(try DictationImporter.handySettings(empty).isEmpty)
    }

    func testDetectWithNothingInstalled() {
        XCTAssertTrue(DictationImporter.detect(home: dir).isEmpty)
    }

    // MARK: Formats

    func testSuperwhisperSettings() throws {
        let url = try write(superwhisperJSON, to: "settings.json")
        let p = try DictationImporter.superwhisperSettings(url)
        XCTAssertEqual(p.vocabulary, ["Kubernetes", "Acme"])
        XCTAssertEqual(p.replacements.map(\.from), ["jordan lee", "um"])
        XCTAssertEqual(p.replacements.map(\.to), ["Jordan Lee", ""])
        XCTAssertTrue(p.snippets.isEmpty)
        XCTAssertEqual(p.summary, "2 terms, 2 replacements")

        // A picked file is recognized by its contents.
        XCTAssertEqual(try DictationImporter.preview(fileAt: url).source, "Superwhisper")
    }

    func testWisprFlowDatabase() throws {
        let url = try makeDB("flow.sqlite", wisprSchema)
        let p = try DictationImporter.wisprFlowDatabase(url)
        XCTAssertEqual(p.vocabulary, ["Kubernetes"])                       // deleted row skipped
        XCTAssertEqual(p.replacements.map(\.from), ["acme corp"])
        XCTAssertEqual(p.replacements.map(\.to), ["Acme Corp"])
        XCTAssertEqual(p.snippets, [Snippet(trigger: "my sig", replacement: "Best, Jordan")])
    }

    func testDatabaseIsReadFromACopy() throws {
        let url = try makeDB("flow.sqlite", wisprSchema)
        let before = try Data(contentsOf: url)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        _ = try DictationImporter.wisprFlowDatabase(url)
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date,
                       attrs[.modificationDate] as? Date)
        let siblings = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertFalse(siblings.contains { $0.hasPrefix("flow.sqlite-") })   // no journal or shm left beside it
    }

    func testWisprFlowCSV() throws {
        let csv = "Kubernetes\r\nacme corp,Acme Corp\n\"Lee, Jordan\",Jordan Lee\n\n\"say \"\"hi\"\"\",hello\n"
        let url = try write(csv, to: "dictionary.csv")
        let p = try DictationImporter.preview(fileAt: url)
        XCTAssertEqual(p.source, "Wispr Flow")
        XCTAssertEqual(p.vocabulary, ["Kubernetes"])
        XCTAssertEqual(p.replacements.map(\.from), ["acme corp", "Lee, Jordan", "say \"hi\""])
        XCTAssertEqual(p.replacements.map(\.to), ["Acme Corp", "Jordan Lee", "hello"])
    }

    func testWisprFlowSnippetsJSON() throws {
        let json = #"[{"name": "my sig", "text": "Best, Jordan"}, {"name": "addr", "text": "1 Main St", "extra": 1}]"#
        let p = try DictationImporter.preview(fileAt: try write(json, to: "snippets.json"))
        XCTAssertEqual(p.source, "Wispr Flow")
        XCTAssertEqual(p.snippets.map(\.trigger), ["my sig", "addr"])
        XCTAssertEqual(p.snippets.map(\.replacement), ["Best, Jordan", "1 Main St"])
    }

    func testVoiceInkStore() throws {
        let url = try makeDB("dictionary.store", voiceInkSchema)
        let p = try DictationImporter.voiceInkStore(url)
        XCTAssertEqual(p.vocabulary, ["Kubernetes", "Acme"])
        // Each comma-separated variant becomes its own rule; the disabled rule is left out.
        XCTAssertEqual(p.replacements.map(\.from), ["jordan lee", "jordan li"])
        XCTAssertEqual(Set(p.replacements.map(\.to)), ["Jordan Lee"])
    }

    func testVoiceInkDictionaryExport() throws {
        let json = """
        {"format": "voiceink.dictionary", "schemaVersion": 1, "exportedAt": "2026-01-01T00:00:00Z",
         "vocabulary": [{"term": "Kubernetes", "createdAt": "2026-01-01T00:00:00Z"}, {"term": "Acme"}],
         "replacements": [{"sources": ["jordan lee", "jordan li"], "replacement": "Jordan Lee"}]}
        """
        let p = try DictationImporter.preview(fileAt: try write(json, to: "VoiceInk Dictionary.json"))
        XCTAssertEqual(p.source, "VoiceInk")
        XCTAssertEqual(p.vocabulary, ["Kubernetes", "Acme"])
        XCTAssertEqual(p.replacements.map(\.from), ["jordan lee", "jordan li"])
    }

    func testVoiceInkSettingsBackup() throws {
        let json = """
        {"version": "1.0", "customPrompts": [], "modeConfigs": [],
         "vocabularyWords": [{"word": "Kubernetes"}],
         "wordReplacements": {"acme corp, acme co": "Acme Corp"}}
        """
        let p = try DictationImporter.preview(fileAt: try write(json, to: "backup.json"))
        XCTAssertEqual(p.source, "VoiceInk")
        XCTAssertEqual(p.vocabulary, ["Kubernetes"])
        XCTAssertEqual(p.replacements.map(\.from), ["acme corp", "acme co"])
    }

    func testUnknownFileIsRejected() throws {
        let url = try write(#"{"something": "else"}"#, to: "other.json")
        XCTAssertThrowsError(try DictationImporter.preview(fileAt: url))
        XCTAssertThrowsError(try DictationImporter.preview(fileAt: try write("not json", to: "x.json")))
    }

    // MARK: Merge

    func testMergeAddsOnlyNewEntriesAndKeepsExisting() throws {
        let existingReps = [Replacement(from: "Jordan Lee", to: "J. Lee"), Replacement(from: "teh", to: "the")]
        let existingSnips = [Snippet(trigger: "My sig", replacement: "Cheers, J")]
        let gs = settings(vocabulary: ["kubernetes", "Widgets"], replacements: existingReps, snippets: existingSnips)

        var p = DictationImporter.ImportPreview(source: "Test", origin: dir)
        p.vocabulary = ["Kubernetes", "Acme"]
        p.replacements = [Replacement(from: "jordan lee", to: "Jordan Lee"), Replacement(from: "acme co", to: "Acme Co")]
        p.snippets = [Snippet(trigger: "my sig.", replacement: "Best, Jordan"), Snippet(trigger: "addr", replacement: "1 Main St")]

        let r = DictationImporter.apply(p, to: gs)
        XCTAssertEqual(r, DictationImporter.ImportResult(addedTerms: 1, addedReplacements: 1, addedSnippets: 1, skipped: 3))

        // Existing entries come first, unchanged; new ones follow.
        XCTAssertEqual(gs.vocabulary, ["kubernetes", "Widgets", "Acme"])
        XCTAssertEqual(gs.replacements.map(\.from), ["Jordan Lee", "teh", "acme co"])
        XCTAssertEqual(gs.replacements.map(\.to), ["J. Lee", "the", "Acme Co"])
        XCTAssertEqual(gs.snippets, existingSnips + [Snippet(trigger: "addr", replacement: "1 Main St")])

        // Persisted, too.
        let reloaded = GlobalSettings(fileURL: dir.appendingPathComponent("settings.json"))
        XCTAssertEqual(reloaded.vocabulary, ["kubernetes", "Widgets", "Acme"])
        XCTAssertEqual(reloaded.replacements.count, 3)
        XCTAssertEqual(reloaded.snippets.count, 2)
    }

    func testImportingTwiceAddsNothing() throws {
        let gs = settings()
        let url = try makeDB("flow.sqlite", wisprSchema)
        let p = try DictationImporter.wisprFlowDatabase(url)

        let first = DictationImporter.apply(p, to: gs)
        XCTAssertEqual(first.added, 3)
        let second = DictationImporter.apply(p, to: gs)
        XCTAssertEqual(second.added, 0)
        XCTAssertEqual(second.skipped, 3)
        XCTAssertEqual(gs.vocabulary, ["Kubernetes"])
        XCTAssertEqual(gs.replacements.count, 1)
        XCTAssertEqual(gs.snippets.count, 1)
    }

    func testNothingNewLeavesSettingsFileUntouched() throws {
        let gs = settings(vocabulary: ["Acme"])
        let url = dir.appendingPathComponent("settings.json")
        let before = try Data(contentsOf: url)
        var p = DictationImporter.ImportPreview(source: "Test", origin: dir)
        p.vocabulary = ["ACME"]
        XCTAssertEqual(DictationImporter.apply(p, to: gs).added, 0)
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testDuplicatesWithinOneSourceCollapse() {
        var p = DictationImporter.ImportPreview(source: "Test", origin: dir)
        p.vocabulary = ["Acme", "acme", "  "]
        p.replacements = [Replacement(from: "Foo", to: "Bar"), Replacement(from: "foo ", to: "Baz"),
                          Replacement(from: "same", to: "same")]
        p.snippets = [Snippet(trigger: "Sign off", replacement: "Thanks"), Snippet(trigger: "sign-off", replacement: "Bye"),
                      Snippet(trigger: "empty", replacement: " ")]
        let c = DictationImporter.cleaned(p)
        XCTAssertEqual(c.vocabulary, ["Acme"])
        XCTAssertEqual(c.replacements.map(\.to), ["Bar"])
        XCTAssertEqual(c.snippets.map(\.replacement), ["Thanks"])
    }
}
