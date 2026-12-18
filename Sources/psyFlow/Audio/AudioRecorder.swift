import AVFoundation
import CoreAudio
import AudioToolbox

/// Captures microphone audio as 16 kHz mono Float32, the format the speech models expect.
/// Samples are kept in memory and can be written out as a 16-bit PCM WAV.
final class AudioRecorder {
    private var engine = AVAudioEngine()
    private var engineUsed = false
    /// Device the engine's input unit is bound to; nil means it follows the system default.
    private var boundDevice: AudioDeviceID?
    /// `MicrophoneManager.generation` at bind time; -1 forces a rebind on the next start.
    private var boundGeneration = -1
    private let micPrefs: MicrophonePreferences
    private var converter: AVAudioConverter?
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                             sampleRate: 16_000, channels: 1, interleaved: false)!
    private var samples: [Float] = []
    private let lock = NSLock()
    private(set) var isRecording = false

    init(micPrefs: MicrophonePreferences = .shared) {
        self.micPrefs = micPrefs
    }

    /// Single-device view of the priority list, for the older pickers. Reads the first listed device
    /// that is connected; setting a device moves it to the top of the list, and nil clears the list
    /// so the automatic choice applies.
    var preferredDeviceID: AudioDeviceID? {
        get { MicrophoneManager.firstPrioritizedDevice(micPrefs)?.id }
        set {
            guard let id = newValue else { micPrefs.applyLegacyChoice(nil); return }
            if let uid = MicrophoneManager.deviceUID(id) { micPrefs.applyLegacyChoice(uid) }
        }
    }

    /// Smoothed input level (0...1), delivered on the main queue while recording.
    var onLevel: ((Float) -> Void)?
    private var smoothedLevel: Float = 0

    static func requestMicAccess(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    func start() throws {
        guard !isRecording else { return }
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()
        smoothedLevel = 0   // don't carry over the previous session's level

        bindEngine(to: chooseDevice())
        let input = engine.inputNode
        let inFormat = input.inputFormat(forBus: 0)
        // A device that vanished between choosing and binding reports an empty format, and
        // installTap raises an uncatchable exception on it.
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            boundGeneration = -1
            throw NSError(domain: "psyflow.audio", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "input device has no usable format"])
        }
        converter = AVAudioConverter(from: inFormat, to: targetFormat)
        // Multichannel interfaces don't downmix to mono cleanly and the mic is usually on input 1,
        // so take channel 0 only.
        if inFormat.channelCount > 2 { converter?.channelMap = [0] }

        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buffer, _ in
            self?.ingest(buffer)
        }
        engineUsed = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            // Remove the tap just installed. A second tap on bus 0 makes AVAudioEngine raise an
            // uncatchable exception on the next start().
            input.removeTap(onBus: 0)
            converter = nil
            boundGeneration = -1   // start over with a fresh engine next time
            throw error
        }
        isRecording = true
        Log.info("recording @ \(Int(inFormat.sampleRate))Hz/\(inFormat.channelCount)ch → 16kHz mono")
    }

    /// Resolves the device for this recording. A device that died since the last listing is caught
    /// here and the choice is made again from a fresh listing.
    private func chooseDevice() -> AudioDeviceID? {
        var pick = MicrophoneManager.resolveInput(micPrefs)
        if let p = pick, !MicrophoneManager.isAlive(p.device.id) {
            MicrophoneManager.invalidate()
            pick = MicrophoneManager.resolveInput(micPrefs)
        }
        guard let p = pick else {
            Log.info("input: no physical input found, using system default")
            UsageCounters.shared.mic(.other)
            return nil
        }
        let why: String
        switch p.reason {
        case .priority(let i): why = "priority #\(i + 1)"
        case .systemDefault: why = "system default"
        case .automatic: why = "automatic"
        }
        Log.info("input: \(p.device.name) [\(p.device.transport.label)] (\(why))")
        UsageCounters.shared.mic(p.device.transport)
        return p.device.id
    }

    /// Points the engine's input unit at `device` without touching the system default input.
    /// The engine is reused while the device and the device list are unchanged. Otherwise a fresh
    /// engine is made, because a used engine can keep the old device's format after a switch.
    private func bindEngine(to device: AudioDeviceID?) {
        let gen = MicrophoneManager.generation
        if device == boundDevice, gen == boundGeneration { return }

        if engineUsed {
            engine = AVAudioEngine()
            engineUsed = false
        }
        boundDevice = nil
        boundGeneration = gen
        guard let device else { return }
        guard let unit = engine.inputNode.audioUnit else {
            Log.warn("input unit unavailable; using system default")
            return
        }
        var d = device
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                          kAudioUnitScope_Global, 0, &d,
                                          UInt32(MemoryLayout<AudioDeviceID>.size))
        if status == noErr {
            boundDevice = device
        } else {
            Log.warn("could not set input device \(device): \(status)")
            boundGeneration = -1
        }
    }

    /// Stops recording and returns the captured 16 kHz mono samples and their duration in seconds.
    @discardableResult
    func stop() -> (samples: [Float], duration: Double) {
        guard isRecording else { return ([], 0) }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRecording = false
        lock.lock(); let raw = samples; lock.unlock()
        // Trim leading and trailing silence to cut latency and hallucinations. Falls back to the raw
        // buffer when no speech is found with confidence.
        let out = VAD.trimSilence(raw)
        let dur = Double(out.count) / 16_000.0
        let trimmed = raw.count - out.count
        Log.info("captured \(raw.count) samples; trimmed \(trimmed) silent → \(out.count) (\(String(format: "%.2f", dur))s)")
        return (out, dur)
    }

    private func ingest(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return buffer
        }
        if let err { Log.warn("convert: \(err.localizedDescription)"); return }
        guard let ch = out.floatChannelData?[0] else { return }
        let n = Int(out.frameLength)
        lock.lock(); samples.append(contentsOf: UnsafeBufferPointer(start: ch, count: n)); lock.unlock()
        emitLevel(ch, n)
    }

    /// Computes the buffer's RMS level, scales and smooths it to 0...1, and publishes it on main.
    private func emitLevel(_ ch: UnsafeMutablePointer<Float>, _ n: Int) {
        guard onLevel != nil, n > 0 else { return }
        var sum: Float = 0
        for i in 0..<n { let s = ch[i]; sum += s * s }
        let rms = (sum / Float(n)).squareRoot()
        // Voice RMS is small, so boost and clamp, then smooth with a fast attack and slow decay.
        let target = min(1, rms * 12)
        let a: Float = target > smoothedLevel ? 0.5 : 0.15
        smoothedLevel += (target - smoothedLevel) * a
        let level = smoothedLevel
        DispatchQueue.main.async { self.onLevel?(level) }
    }

    /// Writes 16 kHz mono samples to a 16-bit PCM WAV file.
    static func writeWAV(_ samples: [Float], to url: URL) throws {
        let sampleRate: UInt32 = 16_000
        let bitsPerSample: UInt16 = 16
        let channels: UInt16 = 1
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(samples.count) * UInt32(bitsPerSample / 8)

        var d = Data()
        func le<T: FixedWidthInteger>(_ v: T) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append("RIFF".data(using: .ascii)!); le(UInt32(36) + dataSize); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); le(UInt32(16)); le(UInt16(1)); le(channels)
        le(sampleRate); le(byteRate); le(blockAlign); le(bitsPerSample)
        d.append("data".data(using: .ascii)!); le(dataSize)
        for s in samples {
            let clamped = max(-1.0, min(1.0, s))
            le(Int16(clamped * 32767.0))
        }
        try d.write(to: url)
    }
}
