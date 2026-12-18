import Foundation
import AVFoundation

/// Headless self-test, run with `psyFlow --selftest`. Exercises app logic and transcribes the clip at
/// /tmp/psyflow_selftest.wav with Parakeet (generate it with `say` and `afconvert`). Needs no GUI,
/// microphone or permissions.
enum SelfTest {
    static func runAndExit() -> Never {
        var pass = 0, fail = 0
        func check(_ name: String, _ cond: Bool) {
            print(cond ? "  ✅ \(name)" : "  ❌ \(name)")
            if cond { pass += 1 } else { fail += 1 }
        }
        // Blocks until an async op finishes; this runs from a synchronous CLI context.
        func awaitSync<T>(_ op: @escaping () async -> T) -> T {
            let sem = DispatchSemaphore(value: 0)
            var result: T!
            Task.detached { result = await op(); sem.signal() }
            sem.wait()
            return result
        }

        print("psyFlow self-test\n─ logic ─")

        // Profile activation
        var email = Mode(key: "email", name: "Email")
        email.activationApps = ["com.apple.mail"]
        email.activationSites = ["mail.google.com"]
        check("profile matches by app", email.activationScore(appBundleID: "com.apple.mail", url: nil) != nil)
        check("profile matches by URL", email.activationScore(appBundleID: nil, url: "https://mail.google.com/u/0") != nil)
        check("profile rejects non-match", email.activationScore(appBundleID: "com.apple.Safari", url: "https://x.com") == nil)
        // App and site triggers are OR'd: a site match activates the mode even when the browser
        // itself isn't in the mode's app list.
        check("profile activates via site when app doesn't match (Gmail-in-Chrome)",
              email.activationScore(appBundleID: "com.google.Chrome", url: "https://mail.google.com/mail/u/6/#inbox") != nil)
        check("site match scores higher than app match",
              (email.activationScore(appBundleID: "x", url: "https://mail.google.com/") ?? 0)
                > (email.activationScore(appBundleID: "com.apple.mail", url: nil) ?? 0))
        check("triggerless profile never auto-activates",
              Mode(key: "d", name: "D").activationScore(appBundleID: "com.apple.mail", url: "https://mail.google.com/") == nil)

        // App catalog hints
        check("catalog: mail → email", AppCatalog.shared.formatHint(bundleID: "com.apple.mail", url: nil) == "email")
        check("catalog: whatsapp URL hint", AppCatalog.shared.formatHint(bundleID: nil, url: "https://web.whatsapp.com/") != nil)
        check("catalog: URL rule wins over app rule",
              AppCatalog.shared.formatHint(bundleID: "com.apple.mail", url: "https://github.com/x/y") == "technical comment or issue")
        check("catalog: gmail URL → email", AppCatalog.shared.formatHint(bundleID: nil, url: "https://mail.google.com/mail/u/6/#inbox") == "email")
        check("catalog: unknown → nil", AppCatalog.shared.formatHint(bundleID: "com.unknown.app", url: "https://example.com") == nil)

        // psyflow:// automation URL parsing
        func tag(_ s: String) -> String {
            guard let u = URL(string: s), let c = PsyflowURL.parse(u) else { return "nil" }
            switch c {
            case .record: return "record"
            case .recordMode(let m): return "recordMode(\(m))"
            case .stop: return "stop"; case .toggle: return "toggle"; case .cancel: return "cancel"
            case .mode(let k): return "mode(\(k ?? "auto"))"
            case .settings: return "settings"; case .dashboard: return "dashboard"
            case .open(let p): return "open(\(p))"; case .setup: return "setup"
            }
        }
        check("url: record", tag("psyflow://record") == "record")
        check("url: record?mode=email", tag("psyflow://record?mode=email") == "recordMode(email)")
        check("url: mode?key=auto → auto", tag("psyflow://mode?key=auto") == "mode(auto)")
        check("url: AUTO (any case) → auto", tag("psyflow://mode?key=AUTO") == "mode(auto)")
        check("url: mode key passed through verbatim", tag("psyflow://mode?key=email") == "mode(email)")
        check("url: toggle/stop/cancel/dashboard", tag("psyflow://toggle") == "toggle" && tag("psyflow://stop") == "stop"
              && tag("psyflow://cancel") == "cancel" && tag("psyflow://stats") == "dashboard")
        check("url: wrong scheme → nil", tag("https://example.com") == "nil")
        check("url: unknown host → nil", tag("psyflow://bogus") == "nil")

        // Deterministic cleanup
        let bc = BasicCleanup()
        var m = Mode(key: "d", name: "D"); m.autocapitalizeInsert = true
        m.replacements = [Replacement(from: "haldan nine", to: "Halden Nine")]
        let cleaned = awaitSync { await bc.process("haldan nine is great", mode: m, context: nil, hint: nil) }
        check("cleanup applies replacement", cleaned.contains("Halden Nine"))
        check("cleanup capitalizes first letter", cleaned.first == "D")
        let cleanedUpper = awaitSync { await bc.process("HALDAN NINE rocks", mode: m, context: nil, hint: nil) }
        check("replacement is case-insensitive", cleanedUpper.contains("Halden Nine"))

        // Vocabulary normalization
        var vm = Mode(key: "v", name: "V"); vm.vocabulary = ["psyFlow", "Parakeet"]
        let voc = awaitSync { await bc.process("i love psyflow and parakeet", mode: vm, context: nil, hint: nil) }
        check("vocabulary snaps to canonical casing", voc.contains("psyFlow") && voc.contains("Parakeet"))
        // A vocabulary term must not rewrite a longer word that contains it.
        var vm2 = Mode(key: "v2", name: "V2"); vm2.autocapitalizeInsert = false; vm2.vocabulary = ["Swift"]
        let vb = awaitSync { await bc.process("swiftly we use swift here", mode: vm2, context: nil, hint: nil) }
        check("vocabulary respects word boundaries", vb.contains("swiftly") && vb.contains("Swift "))
        // Non-word edges (C++, .NET) still match without spurious boundaries.
        var vm3 = Mode(key: "v3", name: "V3"); vm3.autocapitalizeInsert = false; vm3.vocabulary = ["C++", ".NET"]
        let vc = awaitSync { await bc.process("i use c++ and .net daily", mode: vm3, context: nil, hint: nil) }
        check("vocabulary normalizes symbol-bearing terms (C++/.NET)", vc.contains("C++") && vc.contains(".NET"))

        // Smart cleanup strips spoken filler words when the mode enables it.
        var fm = Mode(key: "f", name: "F"); fm.autocapitalizeInsert = false; fm.smartCleanup = true
        let fo = awaitSync { await bc.process("um so uh i think we should ship", mode: fm, context: nil, hint: nil) }
        check("smart cleanup strips fillers", fo == "so i think we should ship")
        var fm2 = fm; fm2.smartCleanup = false
        let fo2 = awaitSync { await bc.process("um so uh i think", mode: fm2, context: nil, hint: nil) }
        check("smart cleanup off keeps raw transcript", fo2 == "um so uh i think")
        let fo3 = awaitSync { await bc.process("the, um, report is, uh, ready", mode: fm, context: nil, hint: nil) }
        check("smart cleanup tidies fillers mid-sentence", fo3 == "the, report is, ready")

        // Global dictionary: merges into a mode's vocabulary and persists to disk
        let gsTmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("psyflow_selftest_settings_\(UUID().uuidString).json")
        try? FileManager.default.removeItem(at: gsTmp)
        let gs = GlobalSettings(fileURL: gsTmp)
        check("global dictionary starts empty on first run",
              gs.vocabulary.isEmpty)
        check("normalizeTerms de-dupes case-insensitively",
              GlobalSettings.normalizeTerms(["Shay", "shay", " Telefyx "]).count == 2)
        var gm = Mode(key: "g", name: "G"); gm.autocapitalizeInsert = false; gm.vocabulary = ["psyFlow"]
        gm.vocabulary = GlobalSettings.normalizeTerms(gs.vocabulary + gm.vocabulary)  // simulate the merge
        let gout = awaitSync { await bc.process("i met shay about telefyx and psyflow", mode: gm, context: nil, hint: nil) }
        check("global dictionary normalizes names everywhere",
              gout.contains("Shay") && gout.contains("Telefyx") && gout.contains("psyFlow"))
        gs.setVocabulary(["Acme", "Widgets", "acme"])  // dupe should collapse
        let gs2 = GlobalSettings(fileURL: gsTmp)
        check("global dictionary persists + de-dupes across reload",
              gs2.vocabulary == ["Acme", "Widgets"])
        // An existing but emptied dictionary must stay empty after reload.
        gs2.setVocabulary([])
        let gs3 = GlobalSettings(fileURL: gsTmp)
        check("emptied dictionary is not re-seeded", gs3.vocabulary.isEmpty)
        try? FileManager.default.removeItem(at: gsTmp)

        // App hint suppresses auto-capitalize for code
        var cm = Mode(key: "c", name: "C"); cm.autocapitalizeInsert = true
        let code = awaitSync { await bc.process("let x = 1", mode: cm, context: nil, hint: "code or technical text") }
        check("code hint suppresses capitalize", code.first == "l")

        // Literal punctuation (spoken → symbols)
        var lm = Mode(key: "l", name: "L"); lm.literalPunctuation = true; lm.autocapitalizeInsert = false
        let lit = awaitSync { await bc.process("hello comma world period", mode: lm, context: nil, hint: nil) }
        check("literal punctuation maps words → symbols", lit == "hello, world.")
        let litQ = awaitSync { await bc.process("what time is it question mark", mode: lm, context: nil, hint: nil) }
        check("literal punctuation: question mark, no space before", litQ == "what time is it?")
        let litNL = awaitSync { await bc.process("first line new line second", mode: lm, context: nil, hint: nil) }
        check("literal punctuation: new line → newline char", litNL.contains("\n"))

        // VAD trims leading/trailing silence
        var buf = [Float](repeating: 0, count: 16_000)                      // 1s silence
        buf += (0..<8_000).map { _ in Float.random(in: -0.3...0.3) }        // 0.5s "speech"
        buf += [Float](repeating: 0, count: 16_000)                         // 1s silence
        check("VAD trims silence", VAD.trimSilence(buf).count < buf.count)
        check("VAD: tiny buffer returned unchanged", VAD.trimSilence([Float](repeating: 0.1, count: 40)).count == 40)
        check("VAD: pure silence not over-trimmed", VAD.trimSilence([Float](repeating: 0, count: 16_000)).count == 16_000)

        // Stats store, backed by a temp file
        let histTmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("psyflow_selftest_history_\(UUID().uuidString).jsonl")
        try? FileManager.default.removeItem(at: histTmp)
        let stats = StatsStore(fileURL: histTmp)
        stats.record(DictationRecord(timestamp: Date(), appBundleID: "com.apple.mail", appName: "Mail", modeKey: "email",
                                     words: 3, characters: 13, audioSeconds: 2, processingSeconds: 0.1,
                                     text: "one two three"))
        stats.record(DictationRecord(timestamp: Date(), appBundleID: "x", appName: "Notes", modeKey: "d",
                                     words: 9, characters: 40, audioSeconds: 4, processingSeconds: 0.2,
                                     text: "a b c d e f g h i"))
        check("stats counts words", stats.totalWords == 12)
        check("stats history keeps text (most-recent-first)", stats.recent(1).first?.text == "a b c d e f g h i")
        check("stats averageWPM", Int(stats.averageWPM.rounded()) == 120)   // 12 words / 0.1 audio-min
        check("stats wordsByApp ranks busiest first", stats.wordsByApp().first?.app == "Notes")
        check("local tokens estimate (~chars/4)", stats.localTokens == 13)   // 13/4=3 + 40/4=10
        check("estimated cost saved is positive", stats.estimatedCostSaved > 0)
        check("stats persists across reload", StatsStore(fileURL: histTmp).totalWords == 12)
        try? FileManager.default.removeItem(at: histTmp)

        // Mode JSON with missing keys decodes with defaults
        let minimalJSON = Data(#"{"key":"k","name":"Min"}"#.utf8)
        let dm = try? JSONDecoder().decode(Mode.self, from: minimalJSON)
        check("Mode decodes from partial JSON with defaults",
              dm?.key == "k" && dm?.voiceModelID == "parakeet-tdt-v3" && dm?.autocapitalizeInsert == true)
        var roundTrip = Mode(key: "rt", name: "RT"); roundTrip.prompt = "hello"; roundTrip.commandMode = true
        if let enc = try? JSONEncoder().encode(roundTrip),
           let dec = try? JSONDecoder().decode(Mode.self, from: enc) {
            check("Mode survives encode→decode round-trip", dec.prompt == "hello" && dec.commandMode)
        } else { check("Mode survives encode→decode round-trip", false) }

        // Global replacements persist
        let gsr = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("psyflow_gsr_\(UUID().uuidString).json")
        try? FileManager.default.removeItem(at: gsr)
        let gsrStore = GlobalSettings(fileURL: gsr)
        gsrStore.setReplacements([Replacement(from: "teh", to: "the")])
        check("global replacements persist across reload",
              GlobalSettings(fileURL: gsr).replacements.first?.to == "the")
        try? FileManager.default.removeItem(at: gsr)

        // Stats aggregates (same temp store: 12 words, 6 s audio)
        check("stats timeSaved is positive", stats.timeSavedMinutes > 0)
        check("stats words(since: distantPast) counts all", stats.words(since: .distantPast) == 12)
        check("stats streak ≥ 1 after a record today", stats.currentStreakDays >= 1)

        // App catalog: more URL and app rules
        check("catalog: outlook URL → email", AppCatalog.shared.formatHint(bundleID: nil, url: "https://outlook.office.com/mail") == "email")
        check("catalog: slack URL hint", (AppCatalog.shared.formatHint(bundleID: nil, url: "https://app.slack.com/x") ?? "").contains("Slack"))
        check("catalog: VS Code app → code hint", (AppCatalog.shared.formatHint(bundleID: "com.microsoft.VSCode", url: nil) ?? "").contains("code"))

        // Replacement, vocabulary and autocapitalize together
        var combo = Mode(key: "combo", name: "Combo"); combo.autocapitalizeInsert = true
        combo.replacements = [Replacement(from: "haldan nine", to: "Halden Nine")]
        combo.vocabulary = ["psyFlow"]
        let comboOut = awaitSync { await bc.process("haldan nine ships psyflow today", mode: combo, context: nil, hint: nil) }
        check("combined cleanup applies replacement+vocab+capitalize",
              comboOut.hasPrefix("Halden Nine") && comboOut.contains("psyFlow"))
        let blank = awaitSync { await bc.process("   \n  ", mode: combo, context: nil, hint: nil) }
        check("cleanup trims whitespace-only input to empty", blank.isEmpty)

        // Fuzzy dictionary: near-miss STT output snaps to a vocabulary term.
        let userDict = ["Shay", "Telefyx", "LowPeak", "psyflow", "Sanelle"]
        check("dictionary: 'tele fix' → Telefyx",
              FuzzyVocabulary.correct("met with tele fix today", vocabulary: userDict) == "met with Telefyx today")
        check("dictionary: 'low peak' → LowPeak",
              FuzzyVocabulary.correct("the low peak demo", vocabulary: userDict) == "the LowPeak demo")
        check("dictionary: 'Zanelle' → Sanelle (1-edit brand match)",
              FuzzyVocabulary.correct("Zanelle launches monday", vocabulary: userDict) == "Sanelle launches monday")
        check("dictionary: short terms never fuzzy ('say' ≠ Shay)",
              FuzzyVocabulary.correct("say hello to them", vocabulary: userDict) == "say hello to them")
        let fuzzEnd = awaitSync { () -> String in
            var m = Mode(key: "fz", name: "FZ"); m.autocapitalizeInsert = false; m.vocabulary = userDict
            return await bc.process("um, tell tele fix that low peak signed", mode: m, context: nil, hint: nil)
        }
        check("dictionary: end-to-end through BasicCleanup", fuzzEnd == "tell Telefyx that LowPeak signed")

        // Snippets: a spoken trigger expands to saved text or opens a link.
        let snipList = [Snippet(trigger: "sign off", replacement: "Best,\nSia"),
                        Snippet(trigger: "my linkedin", replacement: "linkedin.com/in/shay", openURL: true)]
        check("snippets: whole-utterance match tolerates STT punctuation",
              SnippetMatcher.wholeMatch("Sign off.", snippets: snipList)?.replacement == "Best,\nSia")
        check("snippets: inline expansion mid-sentence",
              SnippetMatcher.expandInline("here is my linkedin thanks", snippets: snipList)
                == "here is linkedin.com/in/shay thanks")
        check("snippets: open-as-link parses with https scheme added",
              SnippetMatcher.urlToOpen(snipList[1])?.absoluteString == "https://linkedin.com/in/shay")
        check("snippets: extra words don't false-trigger whole match",
              SnippetMatcher.wholeMatch("please sign off now", snippets: snipList) == nil)
        let snipTmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("psyflow_selftest_snips_\(UUID().uuidString).json")
        let sgs = GlobalSettings(fileURL: snipTmp)
        sgs.addSnippet(Snippet(trigger: "intro email", replacement: "Hi,\n\nI'm Shay.", openURL: false))
        check("snippets: persist across reload",
              GlobalSettings(fileURL: snipTmp).snippets.first?.replacement == "Hi,\n\nI'm Shay.")
        try? FileManager.default.removeItem(at: snipTmp)

        // Style presets: casual drops the trailing period, prose adds it.
        let casualRules = StyleEngine.rules(preset: .casual, card: nil)
        check("style: casual drops trailing period on short msg",
              StyleEngine.apply("Sounds good.", rules: casualRules) == "Sounds good")
        check("style: casual keeps question mark",
              StyleEngine.apply("You coming?", rules: casualRules) == "You coming?")
        check("style: prose ensures terminal punctuation + caps the start",
              StyleEngine.apply("the numbers look strong", rules: StyleEngine.rules(preset: .prose, card: nil))
                == "The numbers look strong.")
        check("style: verbatim trims short-line trailing period, never rewords/recases",
              StyleEngine.apply("Sounds good.", rules: StyleEngine.rules(preset: .verbatim, card: nil)) == "Sounds good")
        var styleMode = Mode(key: "sm", name: "SM"); styleMode.activationApps = ["com.apple.MobileSMS"]
        check("style: .auto infers casual from Messages app", StyleEngine.preset(for: styleMode) == .casual)

        // Style learning: cards from history and rebuild milestones.
        let styleRecs = (0..<10).map { i in
            DictationRecord(timestamp: Date(), appBundleID: nil, appName: nil, modeKey: "imessage",
                            words: 6, characters: 30, audioSeconds: 2, processingSeconds: 0.1,
                            text: "hey are we still on tonight \(i)")
        }
        let learned = StyleLearner.learn(from: styleRecs)
        check("style: learner builds a card per context",
              learned["imessage"]?.sampleCount == 10 && !(learned["imessage"]?.examples.isEmpty ?? true))
        check("style: milestone math (first build + 5k boundaries)",
              StyleCardStore.rebuildDue(totalWords: 600, wordsAtLastBuild: 0, hasBuilt: false, enabled: true)
                && !StyleCardStore.rebuildDue(totalWords: 4_900, wordsAtLastBuild: 600, hasBuilt: true, enabled: true)
                && StyleCardStore.rebuildDue(totalWords: 5_100, wordsAtLastBuild: 4_900, hasBuilt: true, enabled: true))
        check("style: Mode decodes style/aiTone defaults from old JSON",
              (try? JSONDecoder().decode(Mode.self, from: Data(#"{"key":"k","name":"Old"}"#.utf8)))
                .map { $0.style == "auto" && $0.aiTone == false } ?? false)

        // Mic enumeration must not crash
        let mics = MicrophoneManager.inputDevices()
        check("mic enumeration without crash", true)
        print("    input devices: \(mics.isEmpty ? "(none)" : mics.map { $0.name }.joined(separator: ", "))")

        // Real on-device STT
        print("─ real Parakeet STT ─")
        let wav = URL(fileURLWithPath: "/tmp/psyflow_selftest.wav")
        if FileManager.default.fileExists(atPath: wav.path) {
            let sem = DispatchSemaphore(value: 0)
            var text = "", err: String?
            Task {
                do {
                    let samples = try loadWAV16k(wav)
                    print("    loaded \(samples.count) samples (\(String(format: "%.1f", Double(samples.count)/16000))s)")
                    let r = try await ParakeetTranscriber().transcribe(samples: samples, mode: Mode(key: "d", name: "D"))
                    text = r.text
                } catch { err = "\(error)" }
                sem.signal()
            }
            sem.wait()
            if let err {
                check("Parakeet transcription (error: \(err))", false)
            } else {
                print("    heard: \"\(text)\"")
                let low = text.lowercased()
                check("Parakeet transcribed expected words", low.contains("quick") && low.contains("fox"))
            }
        } else {
            print("  ⚠️  /tmp/psyflow_selftest.wav missing — skipped (generate it first)")
        }

        // Local LLM cleanup, only when a llama.cpp binary and GGUF model are installed
        print("─ LLM cleanup (optional) ─")
        if let llm = LlamaCppCleanup.makeDefault() {
            print("    model: \(llm.server.modelURL.lastPathComponent) — starting server…")
            var em = Mode(key: "e", name: "E")
            em.prompt = "Rewrite the user's text as one clean, well-punctuated sentence. Output only the sentence."
            let result = awaitSync { await llm.process("hey can you send me the q3 report by friday thanks", mode: em, context: nil, hint: nil) }
            print("    LLM → \"\(result)\"")
            check("LLM cleanup produced non-empty output", !result.isEmpty)
            // Few-shot style pass against the real model.
            let toned = awaitSync {
                await llm.styleClean("Um, sounds good, I will see you at eight.",
                                     examples: ["sounds good man", "yeah ok see you there", "lol no way"])
            }
            print("    styleClean → \"\(toned ?? "(nil)")\"")
            check("LLM styleClean produced non-empty output", toned?.isEmpty == false)
            llm.server.shutdown()
        } else {
            print("  ⚠️  llama.cpp binary/model not installed — LLM cleanup skipped")
        }

        print("\n\(pass) passed, \(fail) failed")
        exit(fail == 0 ? 0 : 1)
    }

    /// Reads a WAV file as 16 kHz mono Float32.
    static func loadWAV16k(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        guard let conv = AVAudioConverter(from: file.processingFormat, to: target),
              let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw NSError(domain: "selftest", code: 1) }
        try file.read(into: inBuf)
        let outCap = AVAudioFrameCount(Double(file.length) * 16_000 / file.processingFormat.sampleRate) + 4096
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outCap) else { throw NSError(domain: "selftest", code: 2) }
        var fed = false; var err: NSError?
        conv.convert(to: outBuf, error: &err) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true; status.pointee = .haveData; return inBuf
        }
        if let err { throw err }
        guard let ch = outBuf.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: ch, count: Int(outBuf.frameLength)))
    }
}
