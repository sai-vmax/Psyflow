import AppKit
import CoreAudio

/// Pauses playing media when dictation starts and resumes it when dictation ends.
///
/// Spotify and Music are driven by their player state over AppleScript, so only a player that is
/// actually playing gets paused and later resumed. A blind media-key toggle is unsafe because a paused
/// player keeps the output device open. Other sources fall back to the system Play/Pause key, gated on
/// metering their real output. Work runs on a serial background queue so record-start never blocks.
final class MediaController {
    private static let key = "pauseMediaEnabled"
    /// Persisted; defaults to on.
    var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.key) }
    }

    init() { enabled = UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true }

    private let q = DispatchQueue(label: "com.psyflow.media")
    private var pausedSpotify = false
    private var pausedMusic = false
    private var pausedGeneric = false
    private static let NX_KEYTYPE_PLAY: Int32 = 16

    /// Bumped on every pause/resume request. `doPause` can take seconds (process-tap setup), so a short
    /// dictation may already have ended by the time it decides. A pause whose epoch is stale is dropped.
    private let epochLock = NSLock()
    private var epoch = 0

    private func bumpEpoch() -> Int {
        epochLock.lock(); defer { epochLock.unlock() }
        epoch &+= 1; return epoch
    }

    private func isStale(_ e: Int) -> Bool {
        epochLock.lock(); defer { epochLock.unlock() }
        return epoch != e
    }

    func pauseForDictation() {
        guard enabled else { return }
        let e = bumpEpoch()
        q.async { [weak self] in self?.doPause(epoch: e) }
    }

    func resumeAfterDictation() {
        _ = bumpEpoch()
        q.async { [weak self] in self?.doResume() }
    }

    // MARK: - Queue-confined work

    private func doPause(epoch e: Int) {
        pausedSpotify = false; pausedMusic = false; pausedGeneric = false
        guard !isStale(e) else { Log.info("media: dictation already ended — skipping pause"); return }
        let spotify = Self.isRunning("com.spotify.client")
        let music = Self.isRunning("com.apple.Music")

        if spotify, Self.playerState("Spotify") == "playing", !isStale(e) {
            Self.run("tell application \"Spotify\" to pause")
            pausedSpotify = true; Log.info("media paused: Spotify")
        }
        if music, Self.playerState("Music") == "playing", !isStale(e) {
            Self.run("tell application \"Music\" to pause")
            pausedMusic = true; Log.info("media paused: Music")
        }

        // Play/Pause-key fallback for other sources. Skipped after an AppleScript pause: the system
        // Now Playing session usually still points at Spotify/Music, so the toggle would undo it.
        guard !pausedSpotify && !pausedMusic else { return }

        if #available(macOS 14.4, *), let others = Self.otherEmitterProcesses() {
            // A running output is not proof of playback: a paused browser tab keeps its audio engine
            // running on silence. Meter the real signal and toggle only when it is audible. If metering
            // fails, do nothing; missing a pause is better than starting paused media.
            if others.isEmpty {
                Log.info("media: no other audio processes — not pausing")
            } else if Self.isAudiblyPlaying(processObjects: others.map { $0.id }) == true {
                guard !isStale(e) else {
                    Log.info("media: dictation already ended while metering — skipping stale pause")
                    return
                }
                sendPlayPauseKey(); pausedGeneric = true
                Log.info("media paused: system key (audible: \(others.map { $0.label }.sorted().joined(separator: ", ")))")
                verifyToggleDidNotStartKnownPlayers(context: "pause")
            } else {
                Log.info("media: other audio processes are silent (paused video?) — not toggling")
            }
        } else if !spotify && !music {
            // Before macOS 14.4: device-level check only, and only when no known player is running,
            // since a paused player holds the device open.
            if !Self.isOutputActive() {
                Log.info("media: nothing playing — not pausing")
            } else if isStale(e) {
                Log.info("media: dictation already ended — skipping stale pause")
            } else {
                sendPlayPauseKey(); pausedGeneric = true; Log.info("media paused: system key")
            }
        }
    }

    private func doResume() {
        if pausedSpotify { Self.run("tell application \"Spotify\" to play"); Log.info("media resumed: Spotify") }
        if pausedMusic { Self.run("tell application \"Music\" to play"); Log.info("media resumed: Music") }
        if pausedGeneric {
            sendPlayPauseKey(); Log.info("media resumed: system key")
            verifyToggleDidNotStartKnownPlayers(context: "resume")
        }
        pausedSpotify = false; pausedMusic = false; pausedGeneric = false
    }

    /// If the system routed the Play/Pause toggle to a paused Spotify or Music (the real source never
    /// registered a Now Playing session), that player just started. Pause it again.
    private func verifyToggleDidNotStartKnownPlayers(context: String) {
        usleep(450_000)   // let the toggle land
        for (app, bundleID, weStartedIt) in [("Spotify", "com.spotify.client", pausedSpotify),
                                             ("Music", "com.apple.Music", pausedMusic)] {
            guard !weStartedIt, Self.isRunning(bundleID), Self.playerState(app) == "playing" else { continue }
            Self.run("tell application \"\(app)\" to pause")
            if context == "pause" { pausedGeneric = false }   // wrong target; don't toggle again on resume
            Log.warn("media: system key mis-hit paused \(app) during \(context) — corrected")
        }
    }

    // MARK: - Helpers

    private static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private static func playerState(_ app: String) -> String? {
        run("tell application \"\(app)\" to player state as text")?.lowercased()
    }

    @discardableResult
    private static func run(_ source: String) -> String? {
        var err: NSDictionary?
        guard let s = NSAppleScript(source: source) else { return nil }
        let out = s.executeAndReturnError(&err)
        if let err { Log.warn("media AppleScript: \(err[NSAppleScript.errorMessage] ?? "?")"); return nil }
        return out.stringValue
    }

    /// Posts a Play/Pause media-key press (down+up) to the HID event tap.
    private func sendPlayPauseKey() {
        func post(_ down: Bool) {
            let flagsRaw: UInt = down ? 0xA00 : 0xB00
            let data1 = (Int(Self.NX_KEYTYPE_PLAY) << 16) | ((down ? 0xA : 0xB) << 8)
            let ev = NSEvent.otherEvent(with: .systemDefined,
                                        location: .zero,
                                        modifierFlags: NSEvent.ModifierFlags(rawValue: flagsRaw),
                                        timestamp: 0, windowNumber: 0, context: nil,
                                        subtype: 8, data1: data1, data2: -1)
            ev?.cgEvent?.post(tap: .cghidEventTap)
        }
        post(true); post(false)
    }

    /// Meters the output of the given processes for about 250 ms through a private process tap.
    /// Returns nil when the tap can't be created (usually the System Audio Recording permission is
    /// missing); callers must then leave media alone.
    @available(macOS 14.4, *)
    private static func isAudiblyPlaying(processObjects: [AudioObjectID]) -> Bool? {
        guard !processObjects.isEmpty else { return false }
        let desc = CATapDescription(stereoMixdownOfProcesses: processObjects)
        desc.isPrivate = true
        var tapID = AudioObjectID(0)
        guard AudioHardwareCreateProcessTap(desc, &tapID) == noErr, tapID != 0 else {
            Log.warn("media: process-tap creation failed (System Audio Recording permission not granted?)")
            return nil
        }
        defer { AudioHardwareDestroyProcessTap(tapID) }

        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey as String: "psyflow audibility meter",
            kAudioAggregateDeviceUIDKey as String: "com.psyflow.meter." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey as String: true,
            kAudioAggregateDeviceTapAutoStartKey as String: true,
            kAudioAggregateDeviceTapListKey as String: [[kAudioSubTapUIDKey as String: desc.uuid.uuidString]],
        ]
        var aggID = AudioObjectID(0)
        guard AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &aggID) == noErr, aggID != 0 else {
            Log.warn("media: meter aggregate device failed")
            return nil
        }
        defer { AudioHardwareDestroyAggregateDevice(aggID) }

        let peakLock = NSLock()
        var peak: Float = 0
        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, nil) { _, inInputData, _, _, _ in
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            var localPeak: Float = 0
            for buf in abl {
                guard let data = buf.mData else { continue }
                let n = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
                let samples = data.assumingMemoryBound(to: Float.self)
                for i in 0..<n { localPeak = max(localPeak, abs(samples[i])) }
            }
            peakLock.lock(); peak = max(peak, localPeak); peakLock.unlock()
        }
        guard status == noErr, let procID else { return nil }
        guard AudioDeviceStart(aggID, procID) == noErr else {
            AudioDeviceDestroyIOProcID(aggID, procID); return nil
        }
        usleep(250_000)
        AudioDeviceStop(aggID, procID)
        AudioDeviceDestroyIOProcID(aggID, procID)

        peakLock.lock(); let p = peak; peakLock.unlock()
        Log.info(String(format: "media: meter peak %.4f over 250ms", p))
        return p > 0.003                       // silence floor
    }

    /// CoreAudio process objects currently running output, with a display label. Excludes this app
    /// and Spotify/Music, which are handled through AppleScript. Returns nil before macOS 14.4.
    private static func otherEmitterProcesses() -> [(id: AudioObjectID, label: String)]? {
        guard #available(macOS 14.4, *) else { return nil }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr, size > 0 else { return nil }
        var procs = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &procs) == noErr else { return nil }

        let myPID = ProcessInfo.processInfo.processIdentifier
        let ignored: Set<String> = ["com.spotify.client", "com.apple.music"]
        var out: [(id: AudioObjectID, label: String)] = []
        for p in procs {
            var running = UInt32(0); var rSize = UInt32(MemoryLayout<UInt32>.size)
            var rAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(p, &rAddr, 0, nil, &rSize, &running) == noErr, running != 0 else { continue }

            var pid = pid_t(0); var pSize = UInt32(MemoryLayout<pid_t>.size)
            var pAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            let havePID = AudioObjectGetPropertyData(p, &pAddr, 0, nil, &pSize, &pid) == noErr
            if havePID, pid == myPID { continue }   // this app's own cue sounds

            // CFType property data is returned at +1; take it retained or it leaks on every call.
            var cf: Unmanaged<CFString>?; var bSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var bAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            let bid = AudioObjectGetPropertyData(p, &bAddr, 0, nil, &bSize, &cf) == noErr
                ? (cf?.takeRetainedValue() as String? ?? "") : ""
            if ignored.contains(bid.lowercased()) { continue }
            out.append((id: p, label: bid.isEmpty ? (havePID ? "pid \(pid)" : "unknown") : bid))
        }
        return out
    }

    /// True if the default output device is running. Only meaningful when no known player is open.
    static func isOutputActive() -> Bool {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var devAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &devAddr, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0 else { return false }

        var running = UInt32(0)
        var rSize = UInt32(MemoryLayout<UInt32>.size)
        var runAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(deviceID, &runAddr, 0, nil, &rSize, &running) == noErr else { return false }
        return running != 0
    }
}
