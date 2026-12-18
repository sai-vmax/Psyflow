import XCTest
@testable import psyFlow

final class UsageCountersTests: XCTestCase {
    private var tempFiles: [URL] = []
    private var suites: [String] = []

    override func tearDown() {
        for url in tempFiles { try? FileManager.default.removeItem(at: url) }
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        super.tearDown()
    }

    private func makeDefaults(enabled: Bool) -> UserDefaults {
        let name = "psyflow.usage.tests.\(UUID().uuidString)"
        suites.append(name)
        let d = UserDefaults(suiteName: name)!
        d.set(enabled, forKey: UsageCounters.enabledKey)
        return d
    }

    private func makeCounters(enabled: Bool, now: @escaping () -> Date = Date.init,
                              defaults: UserDefaults? = nil) -> (UsageCounters, URL) {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("psyflow_usage_\(UUID().uuidString).json")
        tempFiles.append(url)
        let c = UsageCounters(fileURL: url, defaults: defaults ?? makeDefaults(enabled: enabled),
                              persists: true, now: now, saveDelay: 60)
        return (c, url)
    }

    private func env(records: [DictationRecord] = []) -> UsageCounters.Environment {
        UsageCounters.Environment(
            appVersion: "1.4.2", macOS: "15.2", cpuBrand: "Apple M3 Pro",
            memoryBytes: 36 * 1_073_741_824, languageCode: "en", cleanupLevel: .standard,
            modelTier: "standard", sttBackend: .cohere, overlay: false, sounds: true, sendIt: true,
            launchAtLogin: true, customHotkey: false, avoidBluetooth: true,
            customModes: 0, dictionaryTerms: 12, snippets: 3, corrections: 50, records: records)
    }

    private func record(_ date: Date, words: Int, chars: Int, audio: Double) -> DictationRecord {
        DictationRecord(timestamp: date, appBundleID: "com.example.app", appName: "Example",
                        modeKey: "email", words: words, characters: chars, audioSeconds: audio,
                        processingSeconds: 0.2, text: "secret words here")
    }

    // MARK: Shape

    func testPayloadKeysAreExact() {
        let (c, _) = makeCounters(enabled: false)
        c.latency(.stt, ms: 120)
        let p = c.dailyPayload(for: Date(), environment: env())

        XCTAssertEqual(Set(p.keys), ["env", "usage", "features", "outcomes", "insertMethod", "mic",
                                     "latencyMs", "downloads", "crashedLastSession"])
        let e = p["env"] as! [String: Any]
        XCTAssertEqual(Set(e.keys), ["appVersion", "macOS", "chip", "memoryGB", "language", "cleanupLevel",
                                     "modelTier", "sttBackend", "settings", "sizes", "daysSinceInstall"])
        XCTAssertEqual(Set((e["chip"] as! [String: Any]).keys), ["family", "tier"])
        XCTAssertEqual(Set((e["settings"] as! [String: Bool]).keys),
                       ["overlay", "sounds", "sendIt", "launchAtLogin", "customHotkey", "avoidBluetooth"])
        XCTAssertEqual(Set((e["sizes"] as! [String: String]).keys),
                       ["customModes", "dictionaryTerms", "snippets", "corrections"])
        XCTAssertEqual(Set((p["usage"] as! [String: Any]).keys),
                       ["dictations", "words", "audioSeconds", "minutesSaved", "tokens", "cloudCostUSD",
                        "wpm", "modes", "languages"])
        XCTAssertEqual(Set((p["features"] as! [String: Any]).keys),
                       ["commandMode", "snippetExpanded", "correctionApplied", "selfCorrectionPass",
                        "styleMatchPass", "emailFormat", "translate", "undoAIEdit", "pasteLast", "sendIt",
                        "importedFrom"])
        let o = p["outcomes"] as! [String: Any]
        XCTAssertEqual(Set(o.keys), ["inserted", "copiedNoField", "remoteClipboard", "cancelled", "empty",
                                     "silentMic", "tooShort", "llmRejectedGuard", "llmFallback", "errors"])
        XCTAssertEqual(Set((o["errors"] as! [String: Int]).keys), ["stt", "llm", "insert", "modelDownload"])
        XCTAssertEqual(Set((p["insertMethod"] as! [String: Int]).keys), ["accessibility", "keystrokes", "clipboard"])
        XCTAssertEqual(Set((p["mic"] as! [String: Int]).keys), ["builtIn", "usb", "wired", "bluetooth", "other"])
        XCTAssertEqual(Set((p["downloads"] as! [String: Int]).keys), ["started", "completed", "failed", "cancelled"])
        // Only kinds with samples appear.
        XCTAssertEqual(Set((p["latencyMs"] as! [String: Int]).keys), ["sttP50", "sttP90"])
        XCTAssertEqual(p["crashedLastSession"] as? Bool, false)
    }

    func testEnvValues() {
        let (c, _) = makeCounters(enabled: false)
        let e = c.dailyPayload(for: Date(), environment: env())["env"] as! [String: Any]
        XCTAssertEqual(e["appVersion"] as? String, "1.4.2")
        XCTAssertEqual(e["macOS"] as? String, "15.2")
        XCTAssertEqual(e["chip"] as? [String: String], ["family": "M3", "tier": "Pro"])
        XCTAssertEqual(e["memoryGB"] as? String, "32")
        XCTAssertEqual(e["language"] as? String, "en")
        XCTAssertEqual(e["cleanupLevel"] as? String, "standard")
        XCTAssertEqual(e["modelTier"] as? String, "standard")
        XCTAssertEqual(e["sttBackend"] as? String, "cohere")
        XCTAssertEqual(e["sizes"] as? [String: String],
                       ["customModes": "0", "dictionaryTerms": "10-49", "snippets": "1-9", "corrections": "50+"])
    }

    // MARK: Coarsening

    func testChipParsing() {
        XCTAssertTrue(UsageCounters.chip(fromBrand: "Apple M3 Pro") == ("M3", "Pro"))
        XCTAssertTrue(UsageCounters.chip(fromBrand: "Apple M5") == ("M5", ""))
        XCTAssertTrue(UsageCounters.chip(fromBrand: "Apple M1 Max") == ("M1", "Max"))
        XCTAssertTrue(UsageCounters.chip(fromBrand: "Apple M2 Ultra") == ("M2", "Ultra"))
        XCTAssertTrue(UsageCounters.chip(fromBrand: "Apple M4 Pro (Virtual)") == ("M4", "Pro"))
        XCTAssertTrue(UsageCounters.chip(fromBrand: "Apple processor") == ("Apple", ""))
        XCTAssertTrue(UsageCounters.chip(fromBrand: "") == ("Apple", ""))
        XCTAssertTrue(UsageCounters.chip(fromBrand: "Intel(R) Core(TM) i9-9980HK") == ("Apple", ""))
    }

    func testMemoryClass() {
        let gb: (Double) -> UInt64 = { UInt64($0 * 1_073_741_824) }
        XCTAssertEqual(UsageCounters.memoryClass(bytes: gb(8)), "8")
        XCTAssertEqual(UsageCounters.memoryClass(bytes: gb(4)), "8")
        XCTAssertEqual(UsageCounters.memoryClass(bytes: gb(16)), "16")
        XCTAssertEqual(UsageCounters.memoryClass(bytes: gb(18)), "16")
        XCTAssertEqual(UsageCounters.memoryClass(bytes: gb(24)), "24")
        XCTAssertEqual(UsageCounters.memoryClass(bytes: gb(36)), "32")
        XCTAssertEqual(UsageCounters.memoryClass(bytes: gb(48)), "48")
        XCTAssertEqual(UsageCounters.memoryClass(bytes: gb(64)), "64")
        XCTAssertEqual(UsageCounters.memoryClass(bytes: gb(96)), "96")
        XCTAssertEqual(UsageCounters.memoryClass(bytes: gb(128)), "128+")
        XCTAssertEqual(UsageCounters.memoryClass(bytes: gb(192)), "128+")
    }

    func testBuckets() {
        XCTAssertEqual([0, 1, 9, 10, 49, 50, 500, -3].map(UsageCounters.sizeBucket),
                       ["0", "1-9", "1-9", "10-49", "10-49", "50+", "50+", "0"])
        XCTAssertEqual([0, 1, 6, 7, 29, 30, 89, 90, 1000].map(UsageCounters.daysBucket),
                       ["0", "1-6", "1-6", "7-29", "7-29", "30-89", "30-89", "90+", "90+"])
    }

    func testDaysSinceInstallUsesOldestOfFirstRunAndHistory() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let tenAgo = cal.date(byAdding: .day, value: -10, to: today)!
        let p1 = UsageCounters.payload(counts: .init(), day: today, environment: env(),
                                       firstRunDay: UsageCounters.dayKey(tenAgo, calendar: cal), calendar: cal)
        XCTAssertEqual((p1["env"] as! [String: Any])["daysSinceInstall"] as? String, "7-29")

        let old = cal.date(byAdding: .day, value: -120, to: today)!
        let p2 = UsageCounters.payload(counts: .init(), day: today,
                                       environment: env(records: [record(old, words: 1, chars: 4, audio: 1)]),
                                       firstRunDay: UsageCounters.dayKey(tenAgo, calendar: cal), calendar: cal)
        XCTAssertEqual((p2["env"] as! [String: Any])["daysSinceInstall"] as? String, "90+")

        let p3 = UsageCounters.payload(counts: .init(), day: today, environment: env(), firstRunDay: nil, calendar: cal)
        XCTAssertEqual((p3["env"] as! [String: Any])["daysSinceInstall"] as? String, "0")
    }

    func testVersionStrings() {
        XCTAssertEqual(UsageCounters.versionString("1.4.2", components: 3), "1.4.2")
        XCTAssertEqual(UsageCounters.versionString("1.4.2 (88)", components: 3), "1.4.2")
        XCTAssertEqual(UsageCounters.versionString("2.0-beta", components: 3), "2.0")
        XCTAssertEqual(UsageCounters.versionString("15.2.1", components: 2), "15.2")
        XCTAssertEqual(UsageCounters.versionString("hello", components: 3), "0")
    }

    func testPercentiles() {
        XCTAssertNil(UsageCounters.percentile([], 50))
        XCTAssertEqual(UsageCounters.percentile([7], 50), 7)
        XCTAssertEqual(UsageCounters.percentile([7], 90), 7)
        let hundred = Array(1...100)
        XCTAssertEqual(UsageCounters.percentile(hundred, 50), 50)
        XCTAssertEqual(UsageCounters.percentile(hundred, 90), 90)
        XCTAssertEqual(UsageCounters.percentile([10, 20, 30, 40], 50), 20)
        XCTAssertEqual(UsageCounters.percentile([10, 20, 30, 40], 90), 40)
        XCTAssertEqual(UsageCounters.percentile([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 90), 9)
    }

    func testLatencySamplesAreCappedAndPercentilesReported() {
        let (c, _) = makeCounters(enabled: false)
        for ms in 1...1_000 { c.latency(.total, ms: ms) }
        c.latency(.llm, ms: -5)   // ignored
        let s = c.counts(for: Date()).latency["total"]!
        XCTAssertEqual(s.values.count, UsageCounters.maxSamples)
        XCTAssertEqual(s.seen, 1_000)
        let lat = c.dailyPayload(for: Date(), environment: env())["latencyMs"] as! [String: Int]
        XCTAssertEqual(Set(lat.keys), ["totalP50", "totalP90"])
        // Reservoir sample of 1...1000: the median lands near 500.
        XCTAssertTrue((300...700).contains(lat["totalP50"]!))
        XCTAssertGreaterThan(lat["totalP90"]!, lat["totalP50"]!)
    }

    func testModeAndLanguageWhitelisting() {
        let (c, _) = makeCounters(enabled: false)
        for k in ["default", "email", "email", "imessage", "slack", "notes", "document", "code", "transcript"] { c.mode(k) }
        c.mode("my-secret-client-mode")
        c.mode("Project Falcon")
        c.language("en"); c.language("FR"); c.language("klingon-ish"); c.language("")
        c.importedFrom("Wispr Flow"); c.importedFrom("VoiceInk"); c.importedFrom("/tmp/list.csv")

        let p = c.dailyPayload(for: Date(), environment: env())
        let usage = p["usage"] as! [String: Any]
        XCTAssertEqual(usage["modes"] as? [String: Int],
                       ["default": 1, "email": 2, "imessage": 1, "slack": 1, "notes": 1, "document": 1,
                        "code": 1, "transcript": 1, "custom": 2])
        XCTAssertEqual(usage["languages"] as? [String: Int], ["en": 1, "fr": 1, "other": 2])
        let features = p["features"] as! [String: Any]
        XCTAssertEqual(features["importedFrom"] as? [String: Int], ["wisprflow": 1, "voiceink": 1, "file": 1])
    }

    func testImportSourceFromPreview() {
        let (c, _) = makeCounters(enabled: false)
        let home = URL(fileURLWithPath: "/tmp/someone")
        c.imported(.init(source: "Handy",
                         origin: home.appendingPathComponent("Library/Application Support/com.pais.handy/settings_store.json")))
        c.imported(.init(source: "Wispr Flow", origin: home.appendingPathComponent("Downloads/dictionary.csv")))
        XCTAssertEqual(c.counts(for: Date()).importedFrom, ["handy": 1, "file": 1])
    }

    func testCountsLandInTheRightSections() {
        let (c, _) = makeCounters(enabled: false)
        c.count(.snippetExpanded); c.count(.snippetExpanded)
        c.count(.inserted); c.count(.llmFallback); c.count(.sttError); c.count(.modelDownloadError)
        c.count(.downloadStarted); c.count(.downloadCompleted)
        c.insert(.keystrokes); c.insert(.clipboard)
        c.mic(.builtIn); c.mic(.virtual); c.mic(.bluetooth)

        let p = c.dailyPayload(for: Date(), environment: env())
        XCTAssertEqual((p["features"] as! [String: Any])["snippetExpanded"] as? Int, 2)
        let o = p["outcomes"] as! [String: Any]
        XCTAssertEqual(o["inserted"] as? Int, 1)
        XCTAssertEqual(o["llmFallback"] as? Int, 1)
        XCTAssertEqual(o["errors"] as? [String: Int], ["stt": 1, "llm": 0, "insert": 0, "modelDownload": 1])
        XCTAssertEqual(p["insertMethod"] as? [String: Int], ["accessibility": 0, "keystrokes": 1, "clipboard": 1])
        XCTAssertEqual(p["mic"] as? [String: Int], ["builtIn": 1, "usb": 0, "wired": 0, "bluetooth": 1, "other": 1])
        XCTAssertEqual(p["downloads"] as? [String: Int], ["started": 1, "completed": 1, "failed": 0, "cancelled": 0])
    }

    func testUsageMatchesStatsStoreFormulas() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let noon = today.addingTimeInterval(12 * 3600)
        let yesterday = cal.date(byAdding: .day, value: -1, to: noon)!
        let recs = [record(noon, words: 30, chars: 160, audio: 12),
                    record(noon.addingTimeInterval(60), words: 90, chars: 480, audio: 24),
                    record(yesterday, words: 999, chars: 5000, audio: 100)]
        let (c, _) = makeCounters(enabled: false)
        let usage = c.dailyPayload(for: noon, environment: env(records: recs))["usage"] as! [String: Any]

        let todays = Array(recs.prefix(2))
        XCTAssertEqual(usage["dictations"] as? Int, 2)
        XCTAssertEqual(usage["words"] as? Int, 120)
        XCTAssertEqual(usage["audioSeconds"] as? Int, 36)
        XCTAssertEqual(usage["tokens"] as? Int, StatsStore.localTokens(todays))
        XCTAssertEqual(usage["tokens"] as? Int, 160)
        XCTAssertEqual(usage["minutesSaved"] as! Double, (StatsStore.timeSaved(todays) * 10).rounded() / 10, accuracy: 1e-9)
        XCTAssertEqual(usage["cloudCostUSD"] as! Double, 0.0048, accuracy: 1e-9)
        XCTAssertEqual(usage["wpm"] as? Int, 200)   // 120 words / 0.6 min
    }

    // MARK: Privacy

    /// Every string in the payload, keys included, must come from a fixed set or be a bare
    /// version number. Free text from the records, mode keys or import names must never appear.
    func testNoFreeTextInPayload() {
        let (c, _) = makeCounters(enabled: false)
        c.mode("Acme Corp contract"); c.mode("email")
        c.language("en"); c.language("not a code")
        c.importedFrom("https://example.com/secret"); c.importedFrom("superwhisper")
        Event.allCases.forEach { c.count($0) }
        UsageCounters.LatencyKind.allCases.forEach { c.latency($0, ms: 42) }
        MicTransport.allCases.forEach { c.mic($0) }
        UsageCounters.InsertMethod.allCases.forEach { c.insert($0) }
        var e = env(records: [record(Date(), words: 3, chars: 17, audio: 2)])
        e.appVersion = "1.2.3 build <script>"
        e.cpuBrand = "Apple M9 Turbo Hyper"
        e.languageCode = "Jordan's Mac"
        e.modelTier = "/tmp/models/secret.gguf"
        let p = c.dailyPayload(for: Date(), environment: e)

        var allowed: Set<String> = [
            // keys
            "env", "usage", "features", "outcomes", "insertMethod", "mic", "latencyMs", "downloads",
            "crashedLastSession", "appVersion", "macOS", "chip", "family", "tier", "memoryGB", "language",
            "cleanupLevel", "modelTier", "sttBackend", "settings", "overlay", "sounds", "sendIt",
            "launchAtLogin", "customHotkey", "avoidBluetooth", "sizes", "customModes", "dictionaryTerms",
            "snippets", "corrections", "daysSinceInstall", "dictations", "words", "audioSeconds",
            "minutesSaved", "tokens", "cloudCostUSD", "wpm", "modes", "languages", "commandMode",
            "snippetExpanded", "correctionApplied", "selfCorrectionPass", "styleMatchPass", "emailFormat",
            "translate", "undoAIEdit", "pasteLast", "importedFrom", "inserted", "copiedNoField",
            "remoteClipboard", "cancelled", "empty", "silentMic", "tooShort", "llmRejectedGuard",
            "llmFallback", "errors", "stt", "llm", "insert", "modelDownload", "accessibility",
            "keystrokes", "clipboard", "builtIn", "usb", "wired", "bluetooth", "other", "started",
            "completed", "failed", "sttP50", "sttP90", "llmP50", "llmP90", "totalP50", "totalP90",
            // values
            "", "Pro", "Max", "Ultra", "Apple", "none", "light", "standard", "heavy", "max", "custom",
            "cohere", "parakeet", "0", "1-9", "10-49", "50+", "1-6", "7-29", "30-89", "90+",
            "8", "16", "24", "32", "48", "64", "96", "128+", "file",
        ]
        allowed.formUnion((1...9).map { "M\($0)" })
        allowed.formUnion(UsageCounters.builtInModes)
        allowed.formUnion(UsageCounters.importSources)
        allowed.formUnion(UsageCounters.languageCodes)
        let version = try! NSRegularExpression(pattern: #"^\d{1,6}(\.\d{1,6}){0,2}$"#)

        var seen: [String] = []
        func walk(_ v: Any) {
            if let d = v as? [String: Any] {
                for (k, x) in d { seen.append(k); walk(x) }
            } else if let s = v as? String {
                seen.append(s)
            } else {
                XCTAssertTrue(v is Int || v is Double || v is Bool, "unexpected value \(v)")
            }
        }
        walk(p)
        for s in seen {
            let ok = allowed.contains(s)
                || version.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
            XCTAssertTrue(ok, "free text in payload: \(s)")
        }
        let out = p["env"] as! [String: Any]
        XCTAssertEqual(out["appVersion"] as? String, "1.2.3")
        XCTAssertEqual(out["chip"] as? [String: String], ["family": "M9", "tier": ""])
        XCTAssertEqual(out["language"] as? String, "other")
        XCTAssertEqual(out["modelTier"] as? String, "custom")
        let json = String(data: try! JSONSerialization.data(withJSONObject: p), encoding: .utf8)!
        for leak in ["secret", "Acme", "Example", "com.example", "Jordan", "script", "https"] {
            XCTAssertFalse(json.contains(leak), "payload contains \(leak)")
        }
    }

    // MARK: Storage

    func testDisabledKeepsTodayInMemoryAndWritesNoFile() {
        let (c, url) = makeCounters(enabled: false)
        c.count(.inserted)
        c.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(c.counts(for: Date()).count(.inserted), 1)
    }

    func testEnabledWritesAndReloads() {
        let defaults = makeDefaults(enabled: true)
        let (c, url) = makeCounters(enabled: true, defaults: defaults)
        c.count(.inserted); c.count(.inserted); c.mode("email"); c.latency(.stt, ms: 80)
        c.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let again = UsageCounters(fileURL: url, defaults: defaults, persists: true, saveDelay: 60)
        let day = again.counts(for: Date())
        XCTAssertEqual(day.count(.inserted), 2)
        XCTAssertEqual(day.modes, ["email": 1])
        XCTAssertEqual(day.latency["stt"]?.values, [80])

        let text = try! String(contentsOf: url, encoding: .utf8)
        XCTAssertNil(text.range(of: #"\d{2}:\d{2}"#, options: .regularExpression), "file holds a time of day")
    }

    func testOptingOutDeletesTheFile() {
        let defaults = makeDefaults(enabled: true)
        let (c, url) = makeCounters(enabled: true, defaults: defaults)
        c.count(.inserted)
        c.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        defaults.set(false, forKey: UsageCounters.enabledKey)
        c.count(.inserted)
        c.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(c.counts(for: Date()).count(.inserted), 2)
    }

    func testOldDaysArePruned() {
        let cal = Calendar.current
        var clock = cal.date(byAdding: .day, value: -60, to: Date())!
        let defaults = makeDefaults(enabled: true)
        let (c, _) = makeCounters(enabled: true, now: { clock }, defaults: defaults)
        c.count(.inserted)          // 60 days ago
        clock = cal.date(byAdding: .day, value: 20, to: clock)!
        c.count(.cancelled)         // 40 days ago
        clock = Date()
        c.count(.empty)
        c.flush()
        XCTAssertEqual(c.counts(for: cal.date(byAdding: .day, value: -60, to: Date())!).count(.inserted), 0)
        XCTAssertEqual(c.counts(for: cal.date(byAdding: .day, value: -40, to: Date())!).count(.cancelled), 1)
        XCTAssertEqual(c.counts(for: Date()).count(.empty), 1)
    }

    func testCrashFlag() {
        let defaults = makeDefaults(enabled: false)
        let (first, _) = makeCounters(enabled: false, defaults: defaults)
        first.markLaunch()
        XCTAssertFalse(first.counts(for: Date()).crashedLastSession)
        // No clean exit: the next launch sees the flag.
        let (second, _) = makeCounters(enabled: false, defaults: defaults)
        second.markLaunch()
        XCTAssertTrue(second.counts(for: Date()).crashedLastSession)
        second.markCleanExit()
        let (third, _) = makeCounters(enabled: false, defaults: defaults)
        third.markLaunch()
        XCTAssertFalse(third.counts(for: Date()).crashedLastSession)
        XCTAssertNotNil(defaults.string(forKey: UsageCounters.firstRunKey))
    }

    func testCleanExitWithoutLaunchLeavesFlag() {
        let defaults = makeDefaults(enabled: false)
        defaults.set(true, forKey: UsageCounters.runningKey)
        let (c, _) = makeCounters(enabled: false, defaults: defaults)
        c.markCleanExit()   // a second instance quitting at once must not clear the first's flag
        XCTAssertTrue(defaults.bool(forKey: UsageCounters.runningKey))
    }

    func testConcurrentCounting() {
        let (c, _) = makeCounters(enabled: false)
        DispatchQueue.concurrentPerform(iterations: 2_000) { i in
            c.count(.inserted)
            c.latency(.stt, ms: i)
        }
        XCTAssertEqual(c.counts(for: Date()).count(.inserted), 2_000)
        XCTAssertEqual(c.counts(for: Date()).latency["stt"]?.seen, 2_000)
    }

    func testSharedInstanceNeverWritesDuringTests() {
        XCTAssertTrue(UsageCounters.isTestProcess)
    }
}

private typealias Event = UsageCounters.Event
