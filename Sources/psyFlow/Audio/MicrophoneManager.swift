import CoreAudio
import AVFoundation

struct MicDevice: Equatable {
    let id: AudioDeviceID
    let name: String
    let uid: String?     // stable across replug and reboot, unlike `id`
    var transport: MicTransport = .other
    var isAlive = true
    var isVirtual = false

    var candidate: MicCandidate? {
        uid.map { MicCandidate(uid: $0, name: name, transport: transport,
                               isAlive: isAlive, isVirtual: isVirtual, isInput: true) }
    }
}

/// Lists CoreAudio input devices and picks the one to record from. Never changes the system default
/// input; the recorder binds its own audio unit to the chosen device instead.
enum MicrophoneManager {

    struct Resolution: Equatable {
        let device: MicDevice
        let reason: MicSelection.Reason
    }

    /// Stand-in device list for `--screenshots`, so README images never show real hardware. Nil otherwise.
    static var demoDevices: [MicDevice]?

    static func inputDevices() -> [MicDevice] {
        if let demoDevices { return demoDevices }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard hasInput(id) else { return nil }
            let label = name(id) ?? "Microphone \(id)"
            // macOS's temporary devices for audio taps (including Psyflow's own media check).
            if label.hasPrefix("CADefaultDeviceAggregate") { return nil }
            let uid = deviceUID(id)
            let transport = transportType(id)
            return MicDevice(id: id, name: label, uid: uid, transport: transport, isAlive: isAlive(id),
                             isVirtual: transport == .virtual || MicSelection.isLoopback(name: label, uid: uid))
        }
    }

    // MARK: Cached state

    private static let lock = NSLock()
    private static var cachedDevices: [MicDevice]?
    private static var cachedDefaultUID: String??
    private static var listening = false
    private static var _generation = 0

    /// Bumped whenever the device list changes. The recorder rebuilds its engine when this moves,
    /// since a stale `AudioDeviceID` can be reused by a different device after a replug.
    static var generation: Int { lock.lock(); defer { lock.unlock() }; return _generation }

    /// Input devices, re-read only after CoreAudio reports a change.
    static func currentInputDevices() -> [MicDevice] {
        startMonitoring()
        lock.lock()
        if let cachedDevices { lock.unlock(); return cachedDevices }
        lock.unlock()
        let fresh = inputDevices()
        lock.lock(); cachedDevices = fresh; lock.unlock()
        return fresh
    }

    private static func currentDefaultUID() -> String? {
        startMonitoring()
        lock.lock()
        if let cachedDefaultUID { lock.unlock(); return cachedDefaultUID }
        lock.unlock()
        let uid = defaultInputID().flatMap(deviceUID)
        lock.lock(); cachedDefaultUID = .some(uid); lock.unlock()
        return uid
    }

    /// Drops cached state, e.g. after a device turned out to be dead at record start.
    static func invalidate() {
        lock.lock(); cachedDevices = nil; cachedDefaultUID = nil; _generation &+= 1; lock.unlock()
    }

    /// Installs CoreAudio listeners once. Device changes only refresh the cache and post
    /// `.micDevicesChanged`; a recording in progress keeps its device.
    static func startMonitoring() {
        lock.lock()
        guard !listening else { lock.unlock(); return }
        listening = true
        lock.unlock()

        let sys = AudioObjectID(kAudioObjectSystemObject)
        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(sys, &devicesAddr, .main) { _, _ in
            invalidate()
            NotificationCenter.default.post(name: .micDevicesChanged, object: nil)
        }
        var defaultAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(sys, &defaultAddr, .main) { _, _ in
            lock.lock(); cachedDefaultUID = nil; lock.unlock()
            NotificationCenter.default.post(name: .micDevicesChanged, object: nil)
        }
    }

    /// The device the next recording should use, or nil to leave the audio unit on the system default.
    static func resolveInput(_ prefs: MicrophonePreferences = .shared) -> Resolution? {
        let devices = currentInputDevices()
        guard let choice = MicSelection.choose(from: devices.compactMap(\.candidate),
                                               priority: prefs.priority,
                                               avoidBluetooth: prefs.avoidBluetooth,
                                               systemDefaultUID: currentDefaultUID()),
              let device = devices.first(where: { $0.uid == choice.uid }) else { return nil }
        return Resolution(device: device, reason: choice.reason)
    }

    /// First priority entry that is connected right now, ignoring the automatic fallback.
    static func firstPrioritizedDevice(_ prefs: MicrophonePreferences = .shared) -> MicDevice? {
        let devices = currentInputDevices()
        for uid in prefs.priority {
            if let d = devices.first(where: { $0.uid == uid && $0.isAlive }) { return d }
        }
        return nil
    }

    /// Device UID such as "BuiltInMicrophoneDevice". Unlike `AudioDeviceID` it survives replug and
    /// reboot, so the mic choice is saved by UID.
    static func deviceUID(_ id: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var cf: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &cf) == noErr else { return nil }
        return cf as String
    }

    /// Resolves a saved UID to the current `AudioDeviceID`, or nil if the device isn't connected.
    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        inputDevices().first { $0.uid == uid }?.id
    }

    static func defaultInputID() -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &id) == noErr else { return nil }
        return id
    }

    static func isAlive(_ id: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var alive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &alive) == noErr else { return false }
        return alive != 0
    }

    static func transportType(_ id: AudioDeviceID) -> MicTransport {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var raw: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &raw) == noErr else { return .other }
        switch raw {
        case kAudioDeviceTransportTypeBuiltIn:
            return .builtIn
        case kAudioDeviceTransportTypeUSB:
            return .usb
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return .bluetooth
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate,
             kAudioDeviceTransportTypeAutoAggregate:
            return .virtual
        case kAudioDeviceTransportTypePCI, kAudioDeviceTransportTypeFireWire,
             kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypeHDMI,
             kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeAVB:
            return .wired
        default:
            return .other
        }
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<UInt32>.size) else { return false }
        // Raw allocation: AudioBufferList.allocate traps on 0 buffers (output-only devices).
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size),
                                                   alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return false }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        for buffer in list where buffer.mNumberChannels > 0 { return true }
        return false
    }

    private static func name(_ id: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr else { return nil }
        return name as String
    }
}
