import XCTest
@testable import psyFlow

final class GlobalSettingsTests: XCTestCase {
    private func tempURL() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("psyflow_test_\(UUID().uuidString).json")
    }

    func testFirstRunStartsWithEmptyDictionary() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let gs = GlobalSettings(fileURL: url)
        XCTAssertTrue(gs.vocabulary.isEmpty)
    }

    func testNormalizeTermsDedupesCaseInsensitively() {
        XCTAssertEqual(GlobalSettings.normalizeTerms(["Shay", "shay", " Telefyx "]), ["Shay", "Telefyx"])
    }

    func testPersistsAcrossReload() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let gs = GlobalSettings(fileURL: url)
        gs.setVocabulary(["Acme", "Widgets", "acme"])   // dupe collapses
        XCTAssertEqual(GlobalSettings(fileURL: url).vocabulary, ["Acme", "Widgets"])
    }

    func testEmptiedDictionaryNotReseeded() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        GlobalSettings(fileURL: url).setVocabulary([])
        XCTAssertTrue(GlobalSettings(fileURL: url).vocabulary.isEmpty)
    }

    func testAddAndRemoveTerm() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let gs = GlobalSettings(fileURL: url)
        gs.setVocabulary([])
        gs.addTerm("Foo"); gs.addTerm("foo")          // second is a dupe
        XCTAssertEqual(gs.vocabulary, ["Foo"])
        gs.removeTerm("FOO")                           // case-insensitive removal
        XCTAssertTrue(gs.vocabulary.isEmpty)
    }

    func testReplacementsPersist() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        GlobalSettings(fileURL: url).setReplacements([Replacement(from: "teh", to: "the")])
        XCTAssertEqual(GlobalSettings(fileURL: url).replacements.first?.to, "the")
    }

    func testAutoEnterRules() {
        XCTAssertFalse(GlobalSettings.shouldPressEnter(sendIt: false, autoEnter: .off, chatApp: true))
        XCTAssertTrue(GlobalSettings.shouldPressEnter(sendIt: true, autoEnter: .off, chatApp: false))
        XCTAssertTrue(GlobalSettings.shouldPressEnter(sendIt: false, autoEnter: .chat, chatApp: true))
        XCTAssertFalse(GlobalSettings.shouldPressEnter(sendIt: false, autoEnter: .chat, chatApp: false))
        XCTAssertTrue(GlobalSettings.shouldPressEnter(sendIt: false, autoEnter: .always, chatApp: false))
    }

    func testAutoEnterDefaultsOff() {
        let d = UserDefaults(suiteName: "autoenter-\(UUID())")!
        XCTAssertEqual(GlobalSettings.autoEnter(in: d), .off)
    }

    func testLocalStorageSwitchesDefaultOnAndTurnOff() {
        let d = UserDefaults(suiteName: "local-storage-\(UUID())")!
        XCTAssertTrue(GlobalSettings.saveRecordings(in: d))
        XCTAssertTrue(GlobalSettings.logDictatedText(in: d))
        d.set(false, forKey: GlobalSettings.saveRecordingsKey)
        d.set(false, forKey: GlobalSettings.logDictatedTextKey)
        XCTAssertFalse(GlobalSettings.saveRecordings(in: d))
        XCTAssertFalse(GlobalSettings.logDictatedText(in: d))
    }
}

