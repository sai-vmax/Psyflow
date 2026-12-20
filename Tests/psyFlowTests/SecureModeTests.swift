import XCTest
@testable import psyFlow

final class SecureModeTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "secure-\(UUID())")!
    }

    func testAlliedOriginsOnly() {
        XCTAssertTrue(SecureMode.allows(origin: "US"))
        XCTAssertTrue(SecureMode.allows(origin: "CA"))
        XCTAssertTrue(SecureMode.allows(origin: "FR"))
        XCTAssertFalse(SecureMode.allows(origin: "CN"))
        XCTAssertFalse(SecureMode.allows(origin: "RU"))
        XCTAssertFalse(SecureMode.allows(origin: nil), "a file Psyflow didn't ship has no known maker")
    }

    func testShippedCleanupModelsCarryTheirOrigin() {
        XCTAssertEqual(ModelTier.origin(forFile: "Qwen2.5-7B-Instruct-Q4_K_M.gguf"), "CN")
        XCTAssertEqual(ModelTier.origin(forFile: "/some/dir/Qwen2.5-3B-Instruct-Q4_K_M.gguf"), "CN")
        XCTAssertEqual(ModelTier.origin(forFile: "granite-4.0-h-small-Q4_K_M.gguf"), "US")
        XCTAssertNil(ModelTier.origin(forFile: "my-own-model.gguf"))
        for tier in ModelTier.catalog { XCTAssertEqual(tier.origin.count, 2, "\(tier.model) needs an ISO country") }
    }

    func testCleanupModelRuleOnlyAppliesInSecureMode() {
        let d = freshDefaults()
        XCTAssertTrue(SecureMode.allowsCleanupModel(file: "Qwen2.5-7B-Instruct-Q4_K_M.gguf", in: d))
        XCTAssertTrue(SecureMode.allowsCleanupModel(file: "my-own-model.gguf", in: d))
        d.set(true, forKey: SecureMode.key)
        XCTAssertFalse(SecureMode.allowsCleanupModel(file: "Qwen2.5-7B-Instruct-Q4_K_M.gguf", in: d))
        XCTAssertFalse(SecureMode.allowsCleanupModel(file: "my-own-model.gguf", in: d))
    }

    func testSecureModeTurnsEveryStorageSwitchOff() {
        let d = freshDefaults()
        XCTAssertTrue(GlobalSettings.saveRecordings(in: d))
        XCTAssertTrue(GlobalSettings.logDictatedText(in: d))
        XCTAssertTrue(GlobalSettings.keepHistoryText(in: d))
        XCTAssertTrue(GlobalSettings.useClipboard(in: d))
        for key in [GlobalSettings.saveRecordingsKey, GlobalSettings.logDictatedTextKey,
                    GlobalSettings.keepHistoryTextKey, GlobalSettings.useClipboardKey] {
            d.set(true, forKey: key)   // the person's own choices stay on…
        }
        d.set(true, forKey: SecureMode.key)
        XCTAssertFalse(GlobalSettings.saveRecordings(in: d))   // …but Secure mode wins
        XCTAssertFalse(GlobalSettings.logDictatedText(in: d))
        XCTAssertFalse(GlobalSettings.keepHistoryText(in: d))
        XCTAssertFalse(GlobalSettings.useClipboard(in: d))
        d.set(false, forKey: SecureMode.key)
        XCTAssertTrue(GlobalSettings.saveRecordings(in: d), "turning Secure mode off restores the person's choices")
    }

    func testNewSwitchesCanBeTurnedOffOnTheirOwn() {
        let d = freshDefaults()
        d.set(false, forKey: GlobalSettings.keepHistoryTextKey)
        d.set(false, forKey: GlobalSettings.useClipboardKey)
        XCTAssertFalse(GlobalSettings.keepHistoryText(in: d))
        XCTAssertFalse(GlobalSettings.useClipboard(in: d))
        XCTAssertTrue(GlobalSettings.saveRecordings(in: d))
    }

    func testSetPostsOnlyOnARealChange() {
        let d = freshDefaults()
        XCTAssertFalse(SecureMode.isManaged(in: d))
        var posts = 0
        let token = NotificationCenter.default.addObserver(forName: SecureMode.changed, object: nil, queue: nil) { _ in posts += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        SecureMode.set(true, in: d)
        SecureMode.set(true, in: d)
        XCTAssertTrue(SecureMode.isOn(in: d))
        SecureMode.set(false, in: d)
        XCTAssertFalse(SecureMode.isOn(in: d))
        XCTAssertEqual(posts, 2)
    }
}
