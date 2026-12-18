import XCTest
@testable import psyFlow

final class CleanupLevelTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "psyflow.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func settings() -> GlobalSettings {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("psyflow_test_\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return GlobalSettings(fileURL: url, defaults: defaults)
    }

    func testMigrationFromOldSwitches() {
        XCTAssertEqual(CleanupLevel.migrated(smartCleanup: nil, aiCleanup: nil), .standard)
        XCTAssertEqual(CleanupLevel.migrated(smartCleanup: true, aiCleanup: false), .standard)
        XCTAssertEqual(CleanupLevel.migrated(smartCleanup: true, aiCleanup: true), .heavy)
        XCTAssertEqual(CleanupLevel.migrated(smartCleanup: nil, aiCleanup: true), .heavy)
        XCTAssertEqual(CleanupLevel.migrated(smartCleanup: false, aiCleanup: true), .none)
        XCTAssertEqual(CleanupLevel.migrated(smartCleanup: false, aiCleanup: nil), .none)
    }

    func testExistingInstallKeepsItsBehavior() {
        defaults.set(true, forKey: "aiCleanupEnabled")
        let gs = settings()
        XCTAssertEqual(gs.cleanupLevel, .heavy)
        XCTAssertTrue(gs.aiCleanup)
        XCTAssertTrue(gs.smartCleanup)

        defaults.set(false, forKey: "smartCleanupEnabled")
        XCTAssertEqual(gs.cleanupLevel, .none)
        XCTAssertFalse(gs.smartCleanup)
    }

    func testStoredLevelWinsOverOldSwitches() {
        defaults.set(false, forKey: "smartCleanupEnabled")
        let gs = settings()
        gs.setCleanupLevel(.light)
        XCTAssertEqual(gs.cleanupLevel, .light)
        XCTAssertTrue(gs.smartCleanup)
        XCTAssertFalse(gs.aiCleanup)
        // The old keys are left as they were.
        XCTAssertEqual(defaults.object(forKey: "smartCleanupEnabled") as? Bool, false)
    }

    func testOldSettersMapOntoLevels() {
        let gs = settings()
        gs.setAICleanup(true);     XCTAssertEqual(gs.cleanupLevel, .heavy)
        gs.setAICleanup(false);    XCTAssertEqual(gs.cleanupLevel, .standard)
        gs.setSmartCleanup(false); XCTAssertEqual(gs.cleanupLevel, .none)
        gs.setSmartCleanup(true);  XCTAssertEqual(gs.cleanupLevel, .standard)
        gs.setCleanupLevel(.light)
        gs.setSmartCleanup(true);  XCTAssertEqual(gs.cleanupLevel, .light)
        gs.setAICleanup(false);    XCTAssertEqual(gs.cleanupLevel, .light)
    }

    func testFlowPassByLevel() {
        XCTAssertFalse(CleanupLevel.none.runsFlowPass(cueSpoken: true))
        XCTAssertFalse(CleanupLevel.light.runsFlowPass(cueSpoken: true))
        XCTAssertTrue(CleanupLevel.standard.runsFlowPass(cueSpoken: true))
        XCTAssertFalse(CleanupLevel.standard.runsFlowPass(cueSpoken: false))
        XCTAssertTrue(CleanupLevel.heavy.runsFlowPass(cueSpoken: false))
    }

    func testModeWithoutSmartCleanupStaysRaw() {
        let gs = settings()
        gs.setCleanupLevel(.heavy)
        var transcript = Mode(key: "t", name: "Transcript"); transcript.smartCleanup = false
        XCTAssertFalse(DictationController.effectiveMode(transcript, globals: gs).smartCleanup)
        gs.setCleanupLevel(.none)
        XCTAssertFalse(DictationController.effectiveMode(Mode(key: "d", name: "D"), globals: gs).smartCleanup)
    }

    func testSendItSettingDefaultsOn() {
        let gs = settings()
        XCTAssertTrue(gs.sendItCommand)
        gs.setSendItCommand(false)
        XCTAssertFalse(gs.sendItCommand)
    }
}

final class SendItCommandTests: XCTestCase {
    func testStripsTrailingCommand() {
        XCTAssertEqual(SendItCommand.strip("Sounds good, send it."), "Sounds good")
        XCTAssertEqual(SendItCommand.strip("Sounds good, send it"), "Sounds good")
        XCTAssertEqual(SendItCommand.strip("I'll be there at 5. Send it."), "I'll be there at 5.")
        XCTAssertEqual(SendItCommand.strip("Are you coming? Send it!"), "Are you coming?")
        XCTAssertEqual(SendItCommand.strip("On my way, SEND IT."), "On my way")
        XCTAssertEqual(SendItCommand.strip("  Done, send it.  "), "Done")
    }

    func testWholeDictation() {
        XCTAssertEqual(SendItCommand.strip("Send it."), "")
        XCTAssertEqual(SendItCommand.strip("send it"), "")
    }

    func testOrdinarySpeechIsLeftAlone() {
        XCTAssertNil(SendItCommand.strip("Can you send it?"))
        XCTAssertNil(SendItCommand.strip("Please send it to Bob."))
        XCTAssertNil(SendItCommand.strip("I'll send it."))
        XCTAssertNil(SendItCommand.strip("Don't resend it."))
        XCTAssertNil(SendItCommand.strip("Send it, then call me."))
        XCTAssertNil(SendItCommand.strip("Hello there."))
    }
}

final class CursorAdjustTests: XCTestCase {
    private func fit(_ text: String, after before: String?, vocab: [String] = []) -> String {
        CursorAdjust.adjust(text, before: before, vocabulary: vocab)
    }

    func testUnreadableOrEmptyFieldIsUnchanged() {
        XCTAssertEqual(fit("Hello there.", after: nil), "Hello there.")
        XCTAssertEqual(fit("Hello there.", after: ""), "Hello there.")
    }

    func testSpaceAfterWordOrClosingPunctuation() {
        XCTAssertEqual(fit("See you soon.", after: "Done."), " See you soon.")
        XCTAssertEqual(fit("See you soon.", after: "Done!"), " See you soon.")
        XCTAssertEqual(fit("See you soon.", after: "(done.)"), " See you soon.")
        XCTAssertEqual(fit("42", after: "page"), " 42")
    }

    func testNoSpaceAfterWhitespaceOrOpener() {
        XCTAssertEqual(fit("Hello.", after: "Done. "), "Hello.")
        XCTAssertEqual(fit("Hello.", after: "Line one\n"), "Hello.")
        XCTAssertEqual(fit("Hello", after: "call ("), "Hello")
        XCTAssertEqual(fit("Hello", after: "She said \""), "Hello")
        XCTAssertEqual(fit("john", after: "@"), "john")
    }

    func testNoSpaceBeforePunctuation() {
        XCTAssertEqual(fit(", and then", after: "first"), ", and then")
    }

    func testContinuingSentenceLowercasesAndDropsPeriod() {
        XCTAssertEqual(fit("See you soon.", after: "Thanks,"), " see you soon")
        XCTAssertEqual(fit("The red one.", after: "I want "), "the red one")
        XCTAssertEqual(fit("And then we left.", after: "We ate dinner"), " and then we left")
        XCTAssertEqual(fit("Don't worry.", after: "Okay, "), "don't worry")
        XCTAssertEqual(fit("Sounds good.", after: "He said \"fine\""), " sounds good")
    }

    func testLongContinuationKeepsPeriod() {
        XCTAssertEqual(fit("The meeting moved to Thursday afternoon at three.", after: "Also,"),
                       " the meeting moved to Thursday afternoon at three.")
    }

    func testMultiSentenceKeepsPeriods() {
        XCTAssertEqual(fit("Yes. Talk soon.", after: "Thanks,"), " yes. Talk soon.")
    }

    func testCapitalsKeptForPronounNamesAcronymsAndTerms() {
        XCTAssertEqual(fit("I think so.", after: "Well,"), " I think so")
        XCTAssertEqual(fit("I'm in.", after: "Well,"), " I'm in")
        XCTAssertEqual(fit("I'll check.", after: "Sure,"), " I'll check")
        XCTAssertEqual(fit("NASA called.", after: "Guess what,"), " NASA called")
        XCTAssertEqual(fit("Sarah agreed.", after: "and"), " Sarah agreed")
        XCTAssertEqual(fit("Bob agreed.", after: "and"), " Bob agreed")
        XCTAssertEqual(fit("Monday works.", after: "So"), " Monday works")
        XCTAssertEqual(fit("Acme ships today.", after: "Good news,", vocab: ["acme"]), " Acme ships today")
    }

    func testSentenceStartKeepsCapital() {
        XCTAssertEqual(fit("The red one.", after: "Done. "), "The red one.")
        XCTAssertEqual(fit("The red one.", after: "Really?"), " The red one.")
        XCTAssertEqual(fit("The red one.", after: "- "), "The red one.")
        XCTAssertEqual(fit("The red one.", after: "1. "), "The red one.")
        XCTAssertEqual(fit("The red one.", after: "Notes\n  "), "The red one.")
    }

    func testCommonWordsList() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "/usr/share/dict/web2"))
        XCTAssertTrue(CommonWords.isLowercase("the"))
        XCTAssertTrue(CommonWords.isLowercase("sounds"))
        XCTAssertTrue(CommonWords.isLowercase("wanted"))
        XCTAssertFalse(CommonWords.isLowercase("sarah"))
        XCTAssertFalse(CommonWords.isLowercase("monday"))
    }
}

final class SilenceCheckTests: XCTestCase {
    func testSilence() {
        XCTAssertTrue(SilenceCheck.isSilent([Float](repeating: 0, count: 16_000)))
        XCTAssertTrue(SilenceCheck.isSilent((0..<16_000).map { _ in Float.random(in: -0.001...0.001) }))
    }

    func testSpeechLevelSignalIsNotSilent() {
        let tone = (0..<16_000).map { Float(sin(Double($0) * 0.05)) * 0.05 }
        XCTAssertFalse(SilenceCheck.isSilent(tone))
    }

    func testOneLoudClickIsNotSilent() {
        var s = [Float](repeating: 0, count: 16_000)
        s[8_000] = 0.3
        XCTAssertFalse(SilenceCheck.isSilent(s))
    }
}
