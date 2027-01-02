import XCTest
import AVFoundation
@testable import psyFlow

final class VADTests: XCTestCase {
    func testTrimsSilence() {
        var buf = [Float](repeating: 0, count: 16_000)
        buf += (0..<8_000).map { _ in Float.random(in: -0.3...0.3) }
        buf += [Float](repeating: 0, count: 16_000)
        XCTAssertLessThan(VAD.trimSilence(buf).count, buf.count)
    }
    func testTinyBufferUnchanged() {
        XCTAssertEqual(VAD.trimSilence([Float](repeating: 0.1, count: 40)).count, 40)
    }
    func testPureSilenceNotOverTrimmed() {
        XCTAssertEqual(VAD.trimSilence([Float](repeating: 0, count: 16_000)).count, 16_000)
    }
}

final class AppCatalogTests: XCTestCase {
    private let c = AppCatalog.shared
    func testMailAppHint() { XCTAssertEqual(c.formatHint(bundleID: "com.apple.mail", url: nil), "email") }
    func testGmailURLHint() { XCTAssertEqual(c.formatHint(bundleID: nil, url: "https://mail.google.com/mail/u/6/#inbox"), "email") }
    func testURLBeatsApp() {
        XCTAssertEqual(c.formatHint(bundleID: "com.apple.mail", url: "https://github.com/x/y"),
                       "technical comment or issue")
    }
    func testWordAndDocsAreDocumentProse() {
        XCTAssertEqual(c.formatHint(bundleID: "com.microsoft.Word", url: nil), "document prose")
        XCTAssertEqual(c.formatHint(bundleID: nil, url: "https://docs.google.com/document/d/abc"), "document prose")
    }
    func testUnknownIsNil() {
        XCTAssertNil(c.formatHint(bundleID: "com.unknown.app", url: "https://example.com"))
    }
}

final class URLCommandTests: XCTestCase {
    func testOpenPaneAndSetup() {
        guard case .open("leaderboard")? = PsyflowURL.parse(URL(string: "psyflow://open?pane=Leaderboard")!) else {
            return XCTFail("open pane")
        }
        guard case .setup? = PsyflowURL.parse(URL(string: "psyflow://setup")!) else { return XCTFail("setup") }
        XCTAssertNil(PsyflowURL.parse(URL(string: "psyflow://open")!))
    }

    private func tag(_ s: String) -> String {
        guard let u = URL(string: s), let cmd = PsyflowURL.parse(u) else { return "nil" }
        switch cmd {
        case .record: return "record"
        case .recordMode(let m): return "recordMode(\(m))"
        case .stop: return "stop"; case .toggle: return "toggle"; case .cancel: return "cancel"
        case .mode(let k): return "mode(\(k ?? "auto"))"
        case .settings: return "settings"; case .dashboard: return "dashboard"
        case .open(let p): return "open(\(p))"; case .setup: return "setup"
        }
    }
    func testRecord() { XCTAssertEqual(tag("psyflow://record"), "record") }
    func testRecordWithMode() { XCTAssertEqual(tag("psyflow://record?mode=email"), "recordMode(email)") }
    func testModeAuto() { XCTAssertEqual(tag("psyflow://mode?key=auto"), "mode(auto)") }
    func testAutoCaseInsensitive() { XCTAssertEqual(tag("psyflow://mode?key=AUTO"), "mode(auto)") }
    func testModeKeyVerbatim() { XCTAssertEqual(tag("psyflow://mode?key=email"), "mode(email)") }
    func testStopToggleCancelDashboard() {
        XCTAssertEqual(tag("psyflow://toggle"), "toggle")
        XCTAssertEqual(tag("psyflow://stop"), "stop")
        XCTAssertEqual(tag("psyflow://cancel"), "cancel")
        XCTAssertEqual(tag("psyflow://stats"), "dashboard")
    }
    func testWrongSchemeAndUnknownHost() {
        XCTAssertEqual(tag("https://example.com"), "nil")
        XCTAssertEqual(tag("psyflow://bogus"), "nil")
    }
}

final class DictionarySuggesterTests: XCTestCase {
    private func rec(_ text: String) -> DictationRecord {
        DictationRecord(timestamp: Date(), appBundleID: nil, appName: nil, modeKey: "d",
                        words: text.split(separator: " ").count, characters: text.count,
                        audioSeconds: 1, processingSeconds: 0, text: text)
    }

    func testSurfacesRecurringAndBrandNames() {
        let history = [rec("met with Acme today"), rec("Acme called again"), rec("ship the DataHive build")]
        let s = DictionarySuggester.candidates(from: history, existing: [])
        XCTAssertTrue(s.contains("DataHive"), "internal-caps brand word")     // strong signal
        XCTAssertTrue(s.contains("Acme"), "recurring capitalized name")      // recurs ≥2
    }

    func testExcludesExistingAndCommonWords() {
        let history = [rec("Acme and Acme"), rec("The The The")]
        let s = DictionarySuggester.candidates(from: history, existing: ["acme"])
        XCTAssertFalse(s.contains("Acme"), "already in dictionary")
        XCTAssertFalse(s.contains("The"), "common stop word")
    }
}

final class LogRotationTests: XCTestCase {
    private func tempLog() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("psyflow_rot_\(UUID().uuidString).log")
    }

    func testRotatesWhenOverLimit() {
        let url = tempLog(), backup = url.appendingPathExtension("1")
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: backup) }
        try? Data(repeating: 65, count: 2048).write(to: url)
        XCTAssertTrue(Log.rotate(url, maxBytes: 1024))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "original is moved aside")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path), "backup (.1) created")
    }

    func testDoesNotRotateUnderLimit() {
        let url = tempLog(); defer { try? FileManager.default.removeItem(at: url) }
        try? Data(repeating: 65, count: 100).write(to: url)
        XCTAssertFalse(Log.rotate(url, maxBytes: 1024))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testRotateReplacesStaleBackup() {
        let url = tempLog(), backup = url.appendingPathExtension("1")
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: backup) }
        try? Data("stale".utf8).write(to: backup)                 // pre-existing old backup
        try? Data(repeating: 66, count: 4096).write(to: url)
        XCTAssertTrue(Log.rotate(url, maxBytes: 1024))
        XCTAssertEqual((try? Data(contentsOf: backup))?.count, 4096, "backup is replaced by the rotated file")
    }
}

final class MicrophoneManagerTests: XCTestCase {
    func testUnknownUIDResolvesNil() {
        XCTAssertNil(MicrophoneManager.deviceID(forUID: "psyflow.nonexistent.\(UUID().uuidString)"))
    }
    func testEnumerationDoesNotCrash() {
        _ = MicrophoneManager.inputDevices()   // output-only devices must not trap
    }
}

final class UsableAudioTests: XCTestCase {
    // Parakeet rejects < 300 ms of 16 kHz audio; the pipeline must treat an accidental key tap as an
    // empty dictation, not a transcription error.
    func testEmptyAndTinyBuffersAreUnusable() {
        XCTAssertFalse(DictationController.hasUsableAudio(sampleCount: 0))
        XCTAssertFalse(DictationController.hasUsableAudio(sampleCount: 4_799))   // 299.9 ms
    }
    func testFloorAndAboveAreUsable() {
        XCTAssertTrue(DictationController.hasUsableAudio(sampleCount: 4_800))    // exactly 300 ms
        XCTAssertTrue(DictationController.hasUsableAudio(sampleCount: 16_000))   // 1 s
    }
}

final class SingleInstanceTests: XCTestCase {
    typealias I = SingleInstance.Info
    private let t100 = Date(timeIntervalSince1970: 100)
    private let t200 = Date(timeIntervalSince1970: 200)

    func testNoOtherInstanceStays() {
        XCTAssertFalse(SingleInstance.shouldDefer(me: I(launchDate: t100, pid: 10), others: []))
    }
    func testDefersToEarlierInstance() {
        XCTAssertTrue(SingleInstance.shouldDefer(me: I(launchDate: t200, pid: 30),
                                                 others: [I(launchDate: t100, pid: 20)]))
    }
    func testOldestInstanceStays() {
        XCTAssertFalse(SingleInstance.shouldDefer(me: I(launchDate: t100, pid: 20),
                                                  others: [I(launchDate: t200, pid: 30)]))
    }
    func testTieBreakByPID() {
        // Same launch time → lower pid is primary.
        XCTAssertTrue(SingleInstance.shouldDefer(me: I(launchDate: t100, pid: 30),
                                                 others: [I(launchDate: t100, pid: 20)]))
        XCTAssertFalse(SingleInstance.shouldDefer(me: I(launchDate: t100, pid: 10),
                                                  others: [I(launchDate: t100, pid: 20)]))
    }
    func testDefersIfAnyOtherIsPrimary() {
        // A mix: one newer, one older → still defer (the older one is primary).
        XCTAssertTrue(SingleInstance.shouldDefer(me: I(launchDate: t200, pid: 25),
                                                 others: [I(launchDate: t200, pid: 99),
                                                          I(launchDate: t100, pid: 40)]))
    }
}

/// Smart Cleanup on requests the speech model's `.clean` transcript; raw modes get `.verbatim`.
final class CohereTranscriptModeTests: XCTestCase {
    func testSmartCleanupModesUseCleanTranscript() {
        XCTAssertTrue(CohereTranscriber.usesCleanTranscript(for: Mode(key: "default", name: "Default")))
    }

    func testRawModesStayVerbatim() {
        var raw = Mode(key: "transcript", name: "Transcript")
        raw.smartCleanup = false
        XCTAssertFalse(CohereTranscriber.usesCleanTranscript(for: raw))
    }
}

/// Which speech model files are on disk: decides whether loading touches the network at all.
final class CohereModelFilesTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func touch(_ names: String...) throws {
        for name in names {
            try FileManager.default.createDirectory(at: dir.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    func testEmptyFolderIsMissingEverythingAndCannotLoad() {
        let wanted: Set = ["cohere_encoder_v3.mlmodelc", "vocab.json"]
        XCTAssertEqual(CohereTranscriber.missingFiles(wanted, in: dir), wanted)
        XCTAssertFalse(CohereTranscriber.canLoadFilesOnDisk(in: dir))
    }

    func testInstallFromBeforeTheFullSetStillLoads() throws {
        try touch("cohere_encoder.mlmodelc", "cohere_decoder_cache_external_v3.mlmodelc", "vocab.json")
        XCTAssertTrue(CohereTranscriber.canLoadFilesOnDisk(in: dir))
        XCTAssertEqual(CohereTranscriber.missingFiles(["cohere_encoder_v3.mlmodelc", "vocab.json"], in: dir),
                       ["cohere_encoder_v3.mlmodelc"])
    }

    func testFullSetLoadsAndNeedsNothing() throws {
        try touch("cohere_encoder_v3.mlmodelc", "cohere_decoder_cache_external_v4.mlmodelc", "vocab.json")
        XCTAssertTrue(CohereTranscriber.canLoadFilesOnDisk(in: dir))
        XCTAssertTrue(CohereTranscriber.missingFiles(["cohere_encoder_v3.mlmodelc", "cohere_decoder_cache_external_v4.mlmodelc"], in: dir).isEmpty)
    }

    func testEncoderWithoutDecoderCannotLoad() throws {
        try touch("cohere_encoder_v3.mlmodelc", "vocab.json")
        XCTAssertFalse(CohereTranscriber.canLoadFilesOnDisk(in: dir))
    }
}


/// The chat tone pass may change style, but not the casing of names and acronyms or the sentence breaks.
final class StyleGuardTests: XCTestCase {
    private let source = "I want to say something, but I'm going to give him the chance to respond to my message "
        + "before I bring it up again. At the very least, before the whole company goes on PTO, I want to "
        + "have a call with Chris and him."

    func testNamesAcronymsAndIAreRestored() {
        let toned = "i want to say something but i'm going to give him the chance, at least before the "
            + "whole company goes on pto i want to have a call with chris and him"
        XCTAssertEqual(LlamaCppCleanup.restoreCasing(source: source, output: toned),
                       "I want to say something but I'm going to give him the chance, at least before the "
                       + "whole company goes on PTO I want to have a call with Chris and him")
    }

    func testInnerCapitalsAreRestored() {
        XCTAssertEqual(LlamaCppCleanup.restoreCasing(source: "my new iPhone and the YouTube demo",
                                                     output: "my new iphone and the youtube demo"),
                       "my new iPhone and the YouTube demo")
    }

    func testWordsTheSourceAlsoLowercasesAreLeftAlone() {
        // "Apple" mid-sentence and "apple" elsewhere: the casing isn't fixed, so the output's stays.
        XCTAssertEqual(LlamaCppCleanup.restoreCasing(source: "I bought an apple at the Apple store",
                                                     output: "i bought an apple at the apple store"),
                       "I bought an apple at the apple store")
    }

    func testSentenceStartsAreNotTreatedAsNames() {
        XCTAssertEqual(LlamaCppCleanup.restoreCasing(source: "Sounds good. Talk soon", output: "sounds good. talk soon"),
                       "sounds good. talk soon")
    }

    func testMergingSentencesIsCaught() {
        let runOn = "i want to say something but i'm going to give him the chance to respond before i bring it "
            + "up again at least before the whole company goes on pto i want to have a call with chris and him"
        XCTAssertTrue(LlamaCppCleanup.dropsSentenceBreaks(source: source, output: runOn))
    }

    func testDroppingOnlyTheTrailingPeriodIsFine() {
        XCTAssertFalse(LlamaCppCleanup.dropsSentenceBreaks(source: "Got it. See you at 3.5 miles.",
                                                           output: "got it. see you at 3.5 miles"))
        XCTAssertFalse(LlamaCppCleanup.dropsSentenceBreaks(source: "Sounds good.", output: "sounds good"))
    }
}

/// The LLM passes may reformat numbers but never invent or change them.
final class LLMNumberGuardTests: XCTestCase {
    func testInventedMinutesAndMeridiemAreCaught() {
        XCTAssertTrue(LlamaCppCleanup.inventsNumbers(source: "I'll pick you up at 8 PM", output: "I'll pick you up at 8:30 PM"))
        XCTAssertTrue(LlamaCppCleanup.inventsNumbers(source: "Let's meet at 8:30.", output: "Let's meet at 8:30 AM."))
        XCTAssertTrue(LlamaCppCleanup.inventsNumbers(source: "send $45 today", output: "send $54 today"))
        XCTAssertTrue(LlamaCppCleanup.inventsNumbers(source: "The call is at 10:15 AM tomorrow.", output: "The call is at 10:15 tomorrow"))
    }

    func testSelfCorrectionKeepsTheCorrectedTime() {
        XCTAssertFalse(LlamaCppCleanup.inventsNumbers(source: "Can we meet Monday at 6 PM? Wait, no, at 9:30 PM.",
                                                      output: "Can we meet Monday at 9:30 PM?"))
        XCTAssertTrue(LlamaCppCleanup.inventsNumbers(source: "Can we meet Monday at 6 PM? Wait, no, at 9:30 PM.",
                                                     output: "Can we meet Monday at 9:30 AM?"))
    }

    func testPureReformattingPasses() {
        XCTAssertFalse(LlamaCppCleanup.inventsNumbers(source: "I paid 5 dollars", output: "I paid $5."))
        XCTAssertFalse(LlamaCppCleanup.inventsNumbers(source: "at 8 PM", output: "at 8:00 PM"))
        XCTAssertFalse(LlamaCppCleanup.inventsNumbers(source: "meet me on the twenty-first", output: "Meet me on the 21st"))
        XCTAssertFalse(LlamaCppCleanup.inventsNumbers(source: "We have 2,000 users", output: "we have 2000 users"))
        XCTAssertFalse(LlamaCppCleanup.inventsNumbers(source: "um so yeah call me", output: "So yeah, call me."))
    }
}


final class SelfCorrectionCueTests: XCTestCase {
    func testCuesDetected() {
        XCTAssertTrue(SelfCorrection.hasCue("Can we meet Monday at 6 PM? Wait, no, at 9:30 PM."))
        XCTAssertTrue(SelfCorrection.hasCue("Send it to Mike, actually no, send it to Sarah."))
        XCTAssertTrue(SelfCorrection.hasCue("Order 3 boxes, scratch that, 4 boxes."))
        XCTAssertTrue(SelfCorrection.hasCue("Tuesday. No, Wednesday."))
    }

    func testPlainDictationHasNoCue() {
        XCTAssertFalse(SelfCorrection.hasCue("Can we meet Monday at 9:30 PM?"))
        XCTAssertFalse(SelfCorrection.hasCue("There is no reason to worry about it."))
        XCTAssertFalse(SelfCorrection.hasCue("I know the answer."))
    }
}

final class LLMSpeedTests: XCTestCase {
    func testDeadlineReturnsAFastResult() async {
        let r = await withDeadline(seconds: 1.0) { () async -> String? in "done" }
        XCTAssertEqual(r.value, "done")
        XCTAssertFalse(r.timedOut)
    }

    func testDeadlineGivesUpOnASlowResult() async {
        let start = Date()
        let r = await withDeadline(seconds: 0.1) { () async -> String? in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            return Task.isCancelled ? nil : "late"
        }
        XCTAssertNil(r.value)
        XCTAssertTrue(r.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0, "the slow side is cancelled, not waited for")
    }

    func testBudgetsGrowWithLengthAndStayCapped() {
        XCTAssertLessThan(LLMBudget.tone(words: 5), LLMBudget.tone(words: 40))
        XCTAssertEqual(LLMBudget.tone(words: 10_000), 2.5)
        XCTAssertEqual(LLMBudget.selfCorrection(words: 10_000), 5.0)
        XCTAssertEqual(LLMBudget.prompt(words: 10_000), 8.0)
        XCTAssertLessThan(LLMBudget.tone(words: 20), LLMBudget.selfCorrection(words: 20),
                          "the tone pass is optional polish, so it gets the tightest budget")
    }

    func testPrewarmOnlyWhenAnAIPassCanRun() {
        let plain = Mode(key: "default", name: "Default")
        XCTAssertFalse(DictationController.willUseLLM(mode: plain, level: .none))
        XCTAssertFalse(DictationController.willUseLLM(mode: plain, level: .light))
        XCTAssertTrue(DictationController.willUseLLM(mode: plain, level: .standard))
        XCTAssertTrue(DictationController.willUseLLM(mode: plain, level: .heavy))
        var chat = plain; chat.aiTone = true
        XCTAssertTrue(DictationController.willUseLLM(mode: chat, level: .light))
    }
}

final class CodeDictationTests: XCTestCase {
    func testSpokenFileNamesJoin() {
        XCTAssertEqual(CodeDictation.joinFileNames("check index dot ts for errors"), "check index.ts for errors")
        XCTAssertEqual(CodeDictation.joinFileNames("open package dot JSON"), "open package.json")
        XCTAssertEqual(CodeDictation.joinFileNames("the dot product of two vectors"), "the dot product of two vectors")
    }

    func testTagMakesAnAtMention() {
        XCTAssertEqual(CodeDictation.apply("fix the bug in tag index dot ts", identifiers: []), "fix the bug in @index.ts")
        XCTAssertEqual(CodeDictation.apply("look at index.ts", identifiers: []), "look at index.ts", "plain 'at' stays prose")
    }

    func testSpokenWordsOfIdentifiers() {
        XCTAssertEqual(CodeDictation.spokenWords("getUserByID"), ["get", "user", "by", "id"])
        XCTAssertEqual(CodeDictation.spokenWords("fetch_invoices"), ["fetch", "invoices"])
        XCTAssertEqual(CodeDictation.spokenWords("HTTPServer"), ["http", "server"])
    }

    func testIdentifiersOnScreenReplaceTheirSpokenForm() {
        let screen = "func getUserById(_ id: String) {}\nlet retry_count = 3\nlet user = getUserById(\"a\")"
        let ids = CodeDictation.identifiers(in: screen)
        XCTAssertEqual(ids.first, "getUserById", "most frequent first")
        XCTAssertTrue(ids.contains("retry_count"))
        XCTAssertFalse(ids.contains("user"), "single words are left to the dictionary")
        XCTAssertEqual(CodeDictation.applyIdentifiers("Call get user by ID and bump retry count", ids),
                       "Call getUserById and bump retry_count")
        XCTAssertEqual(CodeDictation.applyIdentifiers("the user said hi", ids), "the user said hi")
    }
}

final class ExactTextGuardTests: XCTestCase {
    func testAlteredOrInventedAddressesAreCaught() {
        XCTAssertTrue(LlamaCppCleanup.altersExactTokens(source: "see example.com", output: "See example.org."))
        XCTAssertTrue(LlamaCppCleanup.altersExactTokens(source: "mail jo@acme.io", output: "Mail jo@acme.com."))
        XCTAssertTrue(LlamaCppCleanup.altersExactTokens(source: "open index.ts", output: "Open index.js."))
    }

    func testKeptOrDroppedAddressesPass() {
        XCTAssertFalse(LlamaCppCleanup.altersExactTokens(source: "see example.com today", output: "See example.com today."))
        XCTAssertFalse(LlamaCppCleanup.altersExactTokens(source: "go to a.com, no wait, b.com", output: "Go to b.com."),
                       "a correction may drop one")
    }

    func testToneMayNotInventContractions() {
        XCTAssertTrue(LlamaCppCleanup.addsContractions(source: "I do not know", output: "I don't know"))
        XCTAssertFalse(LlamaCppCleanup.addsContractions(source: "I don't know", output: "i don't know"))
    }

    func testMoreBacktrackCues() {
        XCTAssertTrue(SelfCorrection.hasCue("send it Friday, never mind, Monday"))
        XCTAssertTrue(SelfCorrection.hasCue("book the room, forget that"))
        XCTAssertTrue(SelfCorrection.hasCue("cancel that last part"))
    }
}

final class SpokenAddressGuardTests: XCTestCase {
    func testWritingOutSpokenAddressesIsAllowed() {
        XCTAssertFalse(LlamaCppCleanup.altersExactTokens(source: "visit example dot com", output: "Visit example.com."))
        XCTAssertFalse(LlamaCppCleanup.altersExactTokens(source: "email jo at acme dot io", output: "Email jo@acme.io."))
        XCTAssertTrue(LlamaCppCleanup.altersExactTokens(source: "visit example dot com", output: "Visit example.org."))
    }
}

final class SoundCueTests: XCTestCase {
    func testYourOwnSoundsWinThenLocalThenShipped() {
        let support = URL(fileURLWithPath: "/tmp/support"), res = URL(fileURLWithPath: "/tmp/App/Resources")
        XCTAssertEqual(SoundEffects.candidates(for: "record-start", supportDir: support, resources: res).map(\.path),
                       ["/tmp/support/sounds/record-start.wav", "/tmp/App/Resources/sounds/record-start.wav",
                        "/tmp/App/Resources/cues/record-start.wav"])
    }

    func testShippedCuesAreInTheRepo() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for cue in ["record-start", "record-stop"] {
            let url = root.appendingPathComponent("Resources/cues/\(cue).wav")
            XCTAssertNoThrow(try AVAudioPlayer(contentsOf: url), cue)
        }
    }
}

final class ActivityWindowTests: XCTestCase {
    func testLastSevenDaysIsNeverJustTodayOnASunday() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        cal.firstWeekday = 1   // US: weeks start on Sunday
        let sunday = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 4))!
        let start = StatsWindow.lastSevenDaysStart(now: sunday, calendar: cal)
        XCTAssertEqual(start, cal.date(from: DateComponents(year: 2026, month: 12, day: 14)),
                       "Sunday the 20th counts back to Monday the 14th, not just today")
    }

    func testYearToDateStartsOnJanuaryFirstLocally() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        // 02:00 UTC on Jan 1 is still Dec 31 in New York.
        let newYearsEve = Date(timeIntervalSince1970: 1_798_768_800) // 2027-01-01 02:00 UTC
        XCTAssertEqual(StatsWindow.yearStart(now: newYearsEve, calendar: cal),
                       cal.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let midYear = cal.date(from: DateComponents(year: 2026, month: 7, day: 4, hour: 12))!
        XCTAssertEqual(StatsWindow.yearStart(now: midYear, calendar: cal), cal.date(from: DateComponents(year: 2026, month: 1, day: 1)))
    }
}

final class CleanupFixTests: XCTestCase {
    func testSpokenCancellationsWithoutTheLLM() {
        XCTAssertEqual(SelfCorrection.applyCancellations("Order pizza for the team. Book the conference room for Tuesday. Scratch that."),
                       "Order pizza for the team.")
        XCTAssertEqual(SelfCorrection.applyCancellations("Order pizza. Book the room, scratch that."), "Order pizza.")
        XCTAssertEqual(SelfCorrection.applyCancellations("Never mind, let's go."), "Never mind, let's go.")
        XCTAssertEqual(SelfCorrection.applyCancellations("The HbA1c was 6.8 last visit. Forget that."), "")
        XCTAssertEqual(SelfCorrection.applyCancellations("Scratch that idea, it's great."), "Scratch that idea, it's great.")
    }

    func testRepliesLoseOnlyAWholeWrapper() {
        XCTAssertEqual(LlamaServer.unwrap("\"\"\"\nI do not think that works for me.\n\"\"\""), "I do not think that works for me.")
        XCTAssertEqual(LlamaServer.unwrap("\"Sounds good.\""), "Sounds good.")
        XCTAssertEqual(LlamaServer.unwrap("He said \"hi\" and \"bye\""), "He said \"hi\" and \"bye\"")
    }

    func testOverEditingIsCaught() {
        XCTAssertTrue(LlamaCppCleanup.overEdits(source: "I actually enjoyed the movie a lot.", output: "I enjoyed the movie a lot."))
        XCTAssertTrue(LlamaCppCleanup.overEdits(source: "So I think we should push the launch to Friday.", output: "push launch Friday"))
        XCTAssertTrue(LlamaCppCleanup.overEdits(source: "No worries, we can talk tomorrow.", output: "we can talk tomorrow"))
    }

    func testRealCorrectionsAndFillerRemovalPass() {
        XCTAssertFalse(LlamaCppCleanup.overEdits(source: "Ship it to Austin, or rather, to Dallas.", output: "Ship it to Dallas."))
        XCTAssertFalse(LlamaCppCleanup.overEdits(source: "I think, you know, the API is fine.", output: "I think the API is fine."))
        XCTAssertFalse(LlamaCppCleanup.overEdits(source: "Let me rephrase. The deadline moved to March 3rd.", output: "The deadline moved to March 3rd."))
        XCTAssertFalse(LlamaCppCleanup.overEdits(source: "Call me at 3, no wait, call me at 4.", output: "Call me at 4."))
        XCTAssertFalse(LlamaCppCleanup.overEdits(source: "Sounds good.", output: "sounds good"), "casing and punctuation only")
    }
}

final class NoRewriteGuardTests: XCTestCase {
    func testRewritesWithoutACorrectionAreCaught() {
        let src = "Usually in the HVAC space, owners are approached all day left and right by people trying to buy them out."
        XCTAssertTrue(LlamaCppCleanup.changesWordsWithoutCorrection(source: src,
            output: "Usually in the HVAC space, owners are approached all day and night by people trying to buy them out."))
        XCTAssertTrue(LlamaCppCleanup.changesWordsWithoutCorrection(source: src,
            output: "Owners approached all day by people trying buy them out."))
    }

    func testFillersStuttersCasingAndNumbersAreAllowed() {
        XCTAssertFalse(LlamaCppCleanup.changesWordsWithoutCorrection(source: "We, we need to finalize the, the budget today.",
                                                                     output: "We need to finalize the budget today."))
        XCTAssertFalse(LlamaCppCleanup.changesWordsWithoutCorrection(source: "I was like thinking we could, you know, move the offsite.",
                                                                     output: "I was thinking we could move the offsite."))
        XCTAssertFalse(LlamaCppCleanup.changesWordsWithoutCorrection(source: "Running ten minutes late. Grab a table.",
                                                                     output: "running 10 minutes late, grab a table"))
        XCTAssertFalse(LlamaCppCleanup.changesWordsWithoutCorrection(source: "Call me at 3, no wait, call me at 4.",
                                                                     output: "Call me at 4."), "corrections are judged by the other guards")
    }
}
