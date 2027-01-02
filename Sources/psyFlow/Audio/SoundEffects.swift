import AVFoundation

/// Soft push-to-talk cues: a rising tone when recording starts and a falling one when it stops.
/// Plays bundled WAVs, or synthesizes a similar tone when they are missing (e.g. a bare debug
/// binary with no Resources). Enabled by default; the toggle lives in UserDefaults.
final class SoundEffects {
    static let shared = SoundEffects()
    private static let key = "soundEffectsEnabled"

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.key) }
    }

    private static let volume: Float = 0.35
    private static let sampleRate = 44_100.0

    private let lock = NSLock()
    private var players: [String: AVAudioPlayer] = [:]   // retained so playback isn't cut off

    private init() {}

    func recordingStarted() { play("record-start") }
    func recordingStopped() { play("record-stop") }
    /// No insert or empty cue: the start/stop pair is the feedback, and a third sound after
    /// processing reads as a delayed echo.
    func dictationInserted() {}
    func dictationEmpty()   {}

    private func play(_ cue: String) {
        guard enabled, let p = player(for: cue) else { return }
        p.volume = Self.volume
        p.currentTime = 0
        p.play()
    }

    private func player(for cue: String) -> AVAudioPlayer? {
        lock.lock(); defer { lock.unlock() }
        if let p = players[cue] { return p }
        let p = makePlayer(for: cue)
        p?.prepareToPlay()
        players[cue] = p
        return p
    }

    /// Where a cue's WAV can come from, first match wins: your own file in the support folder's
    /// sounds/, a local build's Resources/sounds, then the cues that ship with the app.
    static func candidates(for cue: String, supportDir: URL = ModeStore.supportDir,
                           resources: URL? = Bundle.main.resourceURL) -> [URL] {
        [supportDir.appendingPathComponent("sounds/\(cue).wav"),
         resources?.appendingPathComponent("sounds/\(cue).wav"),
         resources?.appendingPathComponent("cues/\(cue).wav")].compactMap { $0 }
    }

    /// The first WAV that loads; otherwise a synthesized tone (a bare binary has no Resources).
    private func makePlayer(for cue: String) -> AVAudioPlayer? {
        for url in Self.candidates(for: cue) where FileManager.default.fileExists(atPath: url.path) {
            if let p = try? AVAudioPlayer(contentsOf: url) { return p }
        }
        return try? AVAudioPlayer(data: Self.synth(cue))
    }

    // MARK: Synthesized fallback

    private static func synth(_ cue: String) -> Data {
        switch cue {   // durations match the bundled cues
        case "record-start": return tone(from: 440, to: 660, dur: 0.18, attack: 0.010, decay: 4.5, harmonic2: 0.18)
        case "record-stop":  return tone(from: 520, to: 240, dur: 0.22, attack: 0.008, decay: 4.0, harmonic2: 0.15)
        default:             return tone(from: 200, to: 170, dur: 0.16, attack: 0.008, decay: 4.0, harmonic2: 0.00)
        }
    }

    /// A sine blip gliding from `f0` to `f1`: raised-cosine attack, exponential decay, and a short
    /// linear release so it can't click. `harmonic2` mixes in a faint second harmonic.
    private static func tone(from f0: Double, to f1: Double, dur: Double,
                             attack: Double, decay: Double, harmonic2: Double) -> Data {
        let sr = sampleRate
        let n = max(1, Int(dur * sr))
        let release = min(0.006, dur * 0.1)
        let relStart = dur - release
        var samples = [Float](repeating: 0, count: n)
        var phase = 0.0
        for i in 0..<n {
            let t = Double(i) / sr
            let f = f0 + (f1 - f0) * (t / dur)
            phase += 2 * .pi * f / sr
            var env = t < attack ? 0.5 * (1 - cos(.pi * t / attack))
                                 : exp(-decay * (t - attack) / max(0.0001, dur - attack))
            if t > relStart { env *= max(0, (dur - t) / release) }
            let s = (sin(phase) + harmonic2 * sin(2 * phase)) / (1 + harmonic2)
            samples[i] = Float(0.6 * env * s)
        }
        return wav(samples, sampleRate: Int(sr))
    }

    /// Minimal 16-bit PCM mono WAV in memory.
    private static func wav(_ samples: [Float], sampleRate: Int) -> Data {
        let channels: UInt16 = 1, bits: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(channels) * UInt32(bits / 8)
        let blockAlign = channels * (bits / 8)
        let dataSize = UInt32(samples.count) * UInt32(bits / 8)
        var d = Data()
        func le<T: FixedWidthInteger>(_ v: T) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append("RIFF".data(using: .ascii)!); le(UInt32(36) + dataSize); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); le(UInt32(16)); le(UInt16(1)); le(channels)
        le(UInt32(sampleRate)); le(byteRate); le(blockAlign); le(bits)
        d.append("data".data(using: .ascii)!); le(dataSize)
        for s in samples { let c = max(-1, min(1, s)); le(Int16(c * 32767)) }
        return d
    }
}
