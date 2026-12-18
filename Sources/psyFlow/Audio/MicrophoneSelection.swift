import Foundation

/// How an input device is attached. Drives the automatic choice and the label shown in Settings.
enum MicTransport: String, Codable, CaseIterable {
    case builtIn, usb, wired, bluetooth, virtual, other

    var label: String {
        switch self {
        case .builtIn: return "Built-in"
        case .usb: return "USB"
        case .wired: return "Wired"
        case .bluetooth: return "Bluetooth"
        case .virtual: return "Virtual"
        case .other: return "Other"
        }
    }
}

/// What the selector needs to know about one device.
struct MicCandidate: Equatable {
    var uid: String
    var name: String
    var transport: MicTransport
    var isAlive = true
    var isVirtual = false
    var isInput = true
}

/// Picks the input device for a recording. Kept free of CoreAudio so it can be tested without hardware.
enum MicSelection {
    enum Reason: Equatable {
        case priority(Int)      // index in the priority list
        case systemDefault      // the system default input, and it passed the filters
        case automatic          // best remaining device by transport
    }

    struct Choice: Equatable {
        let uid: String
        let reason: Reason
    }

    /// Driver names that route app audio back in as a "microphone". Matched case-insensitively
    /// against the device name and UID.
    static let loopbackNames = ["blackhole", "loopback", "soundflower", "zoomaudiodevice", "microsoft teams audio"]

    static func isLoopback(name: String, uid: String? = nil) -> Bool {
        let hay = (name + " " + (uid ?? "")).lowercased()
        return loopbackNames.contains { hay.contains($0) }
    }

    /// Order of the selection:
    /// 1. The first priority entry that is present, alive and has input, whatever its transport.
    /// 2. Otherwise, among real (non-virtual) inputs: the system default if it qualifies, else the
    ///    best by transport. With `avoidBluetooth`, Bluetooth inputs only qualify when nothing else
    ///    is connected, because opening a headset mic switches it to the low-quality call profile.
    /// Returns nil when only virtual inputs exist; the caller then leaves the system default alone.
    static func choose(from devices: [MicCandidate], priority: [String],
                       avoidBluetooth: Bool, systemDefaultUID: String? = nil) -> Choice? {
        let usable = devices.filter { $0.isInput && $0.isAlive }

        for (i, uid) in priority.enumerated() where usable.contains(where: { $0.uid == uid }) {
            return Choice(uid: uid, reason: .priority(i))
        }

        let real = usable.filter { !isVirtual($0) }
        guard !real.isEmpty else { return nil }

        let wired = real.filter { $0.transport != .bluetooth }
        let pool = (avoidBluetooth && !wired.isEmpty) ? wired : real

        if let def = systemDefaultUID, pool.contains(where: { $0.uid == def }) {
            return Choice(uid: def, reason: .systemDefault)
        }
        // min(by:) keeps the first of equal elements, so ties go to enumeration order.
        guard let best = pool.min(by: { rank($0.transport) < rank($1.transport) }) else { return nil }
        return Choice(uid: best.uid, reason: .automatic)
    }

    static func isVirtual(_ d: MicCandidate) -> Bool {
        d.isVirtual || d.transport == .virtual || isLoopback(name: d.name, uid: d.uid)
    }

    private static func rank(_ t: MicTransport) -> Int {
        switch t {
        case .builtIn: return 0
        case .usb: return 1
        case .wired: return 2
        case .other: return 3
        case .bluetooth: return 4
        case .virtual: return 5
        }
    }

    /// Priority list to start from. A stored list always wins; without one, an older single saved
    /// device becomes the only entry so an existing choice carries over.
    static func migratedPriority(stored: [String]?, legacyUID: String?) -> [String] {
        if let stored { return dedupe(stored) }
        if let legacyUID, !legacyUID.isEmpty { return [legacyUID] }
        return []
    }

    /// Moves `uid` to the front, adding it if missing.
    static func promoting(_ uid: String, in list: [String]) -> [String] {
        [uid] + list.filter { $0 != uid }
    }

    static func dedupe(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return list.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

extension Notification.Name {
    /// Posted on the main queue when input devices are added or removed, or the system default input changes.
    static let micDevicesChanged = Notification.Name("psyflow.micDevicesChanged")
}

/// Saved microphone choices. All keys are prefixed "mic."; the older single-device key is read for
/// migration and kept in step with the top of the list, never removed.
final class MicrophonePreferences: ObservableObject {
    static let shared = MicrophonePreferences()

    /// Key used before the priority list existed. Still written by the older pickers.
    static let legacyUIDKey = "preferredMicUID"

    enum Key {
        static let priority = "mic.priority"
        static let avoidBluetooth = "mic.avoidBluetooth"
        static let names = "mic.names"
    }

    /// Device UIDs, most preferred first.
    @Published private(set) var priority: [String]

    @Published var avoidBluetooth: Bool {
        didSet { defaults.set(avoidBluetooth, forKey: Key.avoidBluetooth) }
    }

    /// Last seen name per UID, so entries for disconnected devices still read well.
    @Published private(set) var names: [String: String]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.stringArray(forKey: Key.priority)
        priority = MicSelection.migratedPriority(stored: stored,
                                                 legacyUID: defaults.string(forKey: Self.legacyUIDKey))
        avoidBluetooth = defaults.object(forKey: Key.avoidBluetooth) as? Bool ?? true
        names = defaults.dictionary(forKey: Key.names) as? [String: String] ?? [:]
        if stored == nil, !priority.isEmpty {
            defaults.set(priority, forKey: Key.priority)
        }
    }

    func setPriority(_ list: [String]) {
        let clean = MicSelection.dedupe(list)
        guard clean != priority else { return }
        priority = clean
        defaults.set(clean, forKey: Key.priority)
        // Keep the old key pointing at the top entry so code that still reads it agrees.
        if let top = clean.first { defaults.set(top, forKey: Self.legacyUIDKey) }
    }

    func promote(_ uid: String) { setPriority(MicSelection.promoting(uid, in: priority)) }

    func add(_ uid: String) {
        guard !priority.contains(uid) else { return }
        setPriority(priority + [uid])
    }

    func remove(_ uid: String) { setPriority(priority.filter { $0 != uid }) }

    func move(_ uid: String, by offset: Int) {
        guard let i = priority.firstIndex(of: uid) else { return }
        let j = i + offset
        guard priority.indices.contains(j) else { return }
        var list = priority
        list.swapAt(i, j)
        setPriority(list)
    }

    /// Applies a choice from the older single-device pickers. Selecting the UID already held by the
    /// old key is how the saved choice is restored at launch; that must not undo the list order.
    func applyLegacyChoice(_ uid: String?) {
        guard let uid else { setPriority([]); return }
        if uid == defaults.string(forKey: Self.legacyUIDKey) { return }
        promote(uid)
    }

    func rememberNames(_ devices: [MicDevice]) {
        var next = names
        for d in devices { if let uid = d.uid { next[uid] = d.name } }
        guard next != names else { return }
        names = next
        defaults.set(next, forKey: Key.names)
    }
}
