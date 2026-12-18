import Foundation
import AVFoundation
import FluidAudio

/// Dev tool: `psyFlow --abtest <count> <out.jsonl>`. Re-transcribes recordings listed in the local
/// history.jsonl in both Cohere transcript modes, runs each through the text stages, and writes one
/// JSON line per recording. Run from the signed .app so it reads the app's defaults.
enum ABTest {
    static func runAndExit(count: Int, outPath: String) -> Never {
        func awaitSync<T>(_ op: @escaping () async -> T) -> T {
            let sem = DispatchSemaphore(value: 0)
            var result: T!
            Task.detached { result = await op(); sem.signal() }
            sem.wait()
            return result
        }

        let support = ModeStore.supportDir
        let modes = ModeStore()
        let globals = GlobalSettings()
        let styleCards = StyleCardStore()   // main-thread only; cards are copied below

        // Smart-cleanup modes, 3–30 s, audio file present; sampled evenly across history.
        struct Pick { var audio: URL; var mode: Mode; var historyText: String; var timestamp: String; var seconds: Double }
        var candidates: [Pick] = []
        let historyURL = support.appendingPathComponent("history.jsonl")
        let lines = (try? String(contentsOf: historyURL, encoding: .utf8))?.split(separator: "\n") ?? []
        for line in lines {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let rel = obj["audioPath"] as? String,
                  let key = obj["modeKey"] as? String,
                  let secs = obj["audioSeconds"] as? Double, secs >= 3, secs <= 30,
                  obj["snippet"] == nil,
                  let mode = modes.mode(forKey: key), mode.smartCleanup, !mode.commandMode else { continue }
            let url = support.appendingPathComponent(rel)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            candidates.append(Pick(audio: url, mode: mode, historyText: obj["text"] as? String ?? "",
                                   timestamp: obj["timestamp"] as? String ?? "", seconds: secs))
        }
        guard !candidates.isEmpty else { print("no usable recordings"); exit(1) }
        let n = min(count, candidates.count)
        let stride = Double(candidates.count) / Double(n)
        let picks = (0..<n).map { candidates[min(candidates.count - 1, Int(Double($0) * stride))] }
        var cards: [String: StyleCard] = [:]
        for p in picks { if let c = styleCards.card(for: p.mode.key) { cards[p.mode.key] = c } }
        print("candidates=\(candidates.count) picked=\(n) aiCleanup=\(globals.aiCleanup)")

        let cohere = CohereTranscriber()
        cohere.idleUnloadAfter = 3600
        let llm = LlamaCppCleanup.makeDefault()
        FileManager.default.createFile(atPath: outPath, contents: nil)
        guard let out = FileHandle(forWritingAtPath: outPath) else { print("cannot write \(outPath)"); exit(1) }

        for (i, pick) in picks.enumerated() {
            guard let samples = readWAV(pick.audio) else { print("skip unreadable \(pick.audio.lastPathComponent)"); continue }
            let effective = DictationController.effectiveMode(pick.mode, globals: globals)
            let card = cards[pick.mode.key]
            var row: [String: Any] = ["file": pick.audio.lastPathComponent, "mode": pick.mode.key,
                                      "seconds": pick.seconds, "timestamp": pick.timestamp,
                                      "history": pick.historyText]
            for (label, tm) in [("verbatim", CohereAsrConfig.TranscriptMode.verbatim), ("clean", .clean)] {
                let result = awaitSync { () async -> (String, String, String, Double)? in
                    guard let r = try? await cohere.transcribe(samples: samples, transcriptMode: tm) else { return nil }
                    let (basic, text) = await runStages(r.text, mode: pick.mode, effective: effective,
                                                        card: card, llm: llm, globals: globals)
                    return (r.text, basic, text, r.processingTime)
                }
                guard let (raw, basic, final, secs) = result else { continue }
                row["\(label)_raw"] = raw
                row["\(label)_basic"] = basic
                row["\(label)_final"] = final
                row["\(label)_secs"] = secs
            }
            if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
                out.write(data); out.write(Data("\n".utf8))
            }
            print("[\(i + 1)/\(n)] \(pick.mode.key) \(pick.audio.lastPathComponent)")
        }
        try? out.close()
        llm?.server.shutdown()   // don't leave a server running after the tool exits
        print("wrote \(outPath)")
        exit(0)
    }

    /// Runs the post-STT text stages in live order. Returns (after BasicCleanup, final).
    static func runStages(_ raw: String, mode: Mode, effective: Mode, card: StyleCard?,
                          llm: LlamaCppCleanup?, globals: GlobalSettings) async -> (String, String) {
        let basic = await BasicCleanup().process(raw, mode: effective, context: nil, hint: nil)
        var text = basic
        if let llm, !mode.prompt.isEmpty || mode.translateToEnglish {
            text = await llm.process(text, mode: effective, context: nil, hint: nil)
        } else if effective.aiTone, let card, !card.examples.isEmpty, let llm {
            if let t = await llm.styleClean(text, examples: card.examples, vocabulary: effective.vocabulary) { text = t }
        } else if effective.smartCleanup, globals.cleanupLevel.runsFlowPass(cueSpoken: SelfCorrection.hasCue(text)), let llm {
            if let t = await llm.flowClean(text, vocabulary: effective.vocabulary) { text = t }
        }
        let rules = StyleEngine.rules(preset: StyleEngine.preset(for: mode), card: card)
        text = StyleEngine.apply(text, rules: rules, vocabulary: effective.vocabulary)
        return (basic, text)
    }

    /// `psyFlow --sttprobe <modeKey> <a.wav> [b.wav …]`: transcribes each file and prints raw,
    /// after-BasicCleanup and final text, tab-separated.
    static func probeFilesAndExit(modeKey: String, paths: [String]) -> Never {
        func awaitSync<T>(_ op: @escaping () async -> T) -> T {
            let sem = DispatchSemaphore(value: 0)
            var result: T!
            Task.detached { result = await op(); sem.signal() }
            sem.wait()
            return result
        }
        let modes = ModeStore()
        guard let mode = modes.mode(forKey: modeKey) else { print("unknown mode \(modeKey)"); exit(2) }
        let globals = GlobalSettings()
        let card = StyleCardStore().card(for: mode.key)
        let effective = DictationController.effectiveMode(mode, globals: globals)
        let llm = LlamaCppCleanup.makeDefault()
        let cohere = CohereTranscriber()
        for path in paths {
            guard let samples = readWAV(URL(fileURLWithPath: path)) else { print("\(path)\tUNREADABLE"); continue }
            let line = awaitSync { () async -> String in
                guard let r = try? await cohere.transcribe(samples: samples, mode: effective) else { return "STT FAILED" }
                let (basic, final) = await runStages(r.text, mode: mode, effective: effective,
                                                     card: card, llm: llm, globals: globals)
                return [r.text, basic, final].map { $0.replacingOccurrences(of: "\n", with: "⏎") }.joined(separator: "\t")
            }
            print("\((path as NSString).lastPathComponent)\t\(line)")
        }
        llm?.server.shutdown()   // don't leave a server running after the tool exits
        exit(0)
    }

    /// Reads a 16 kHz mono Float32 WAV as written by AudioRecorder.writeWAV.
    private static func readWAV(_ url: URL) -> [Float]? {
        guard let file = try? AVAudioFile(forReading: url),
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                         frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buf)) != nil,
              let ch = buf.floatChannelData else { return nil }
        guard file.processingFormat.sampleRate == 16_000 else { return nil }
        return Array(UnsafeBufferPointer(start: ch[0], count: Int(buf.frameLength)))
    }
}
