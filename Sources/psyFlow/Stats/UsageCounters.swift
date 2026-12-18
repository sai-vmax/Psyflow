import Foundation
import Carbon.HIToolbox   // kVK_RightOption, the default push-to-talk key

/// Per-day counters behind the opt-in usage report.
///
/// Only counts and durations are kept. No text, audio, dictionary entries, app names, URLs,
/// paths, or times finer than the local day. Every string that can reach the report comes from
/// a fixed list.
///
/// Counting always runs, whether or not the person opted in: each call is a few integer bumps
/// under a lock, and it lets the report preview show real numbers. Storage depends on
/// `usage.enabled`:
///   on   days are written to usage-counters.json in the support dir and kept for 45 days
///   off  only today is kept, in memory, and an existing counters file is deleted, so someone
///        who never opts in, or opts out, has no file
/// Writes are batched a few seconds after a change and flushed at clean exit.
final class UsageCounters: @unchecked Sendable {

    static let shared = UsageCounters(
        fileURL: ModeStore.supportDir.appendingPathComponent("usage-counters.json"),
        defaults: .standard,
        persists: !isTestProcess)

    static let enabledKey = "usage.enabled"
    static let runningKey = "usage.running"
    static let firstRunKey = "usage.firstRunDay"
    static let keepDays = 45
    static let maxSamples = 500

    // MARK: - Types

    enum Event: String, CaseIterable, Codable {
        // features
        case commandMode, snippetExpanded, correctionApplied, selfCorrectionPass, styleMatchPass
        case emailFormat, translate, undoAIEdit, pasteLast, sendIt
        // outcomes
        case inserted, copiedNoField, remoteClipboard, cancelled, empty, silentMic, tooShort
        case llmRejectedGuard, llmFallback
        // errors
        case sttError, llmError, insertError, modelDownloadError
        // LLM model downloads
        case downloadStarted, downloadCompleted, downloadFailed, downloadCancelled
    }

    enum LatencyKind: String, CaseIterable, Codable { case stt, llm, total }

    enum InsertMethod: String, CaseIterable, Codable { case accessibility, keystrokes, clipboard }

    enum SttBackend: String { case cohere, parakeet }

    static let builtInModes: Set<String> = ["default", "email", "imessage", "slack", "notes",
                                            "document", "code", "transcript"]
    static let importSources: Set<String> = ["superwhisper", "wisprflow", "voiceink", "handy", "file"]
    static let modelTiers: Set<String> = ["none", "light", "standard", "heavy", "max", "custom"]
    static let micKeys = ["builtIn", "usb", "wired", "bluetooth", "other"]
    static let chipTiers: Set<String> = ["", "Pro", "Max", "Ultra"]
    /// Two-letter ISO 639-1 codes known to the system. Anything else is reported as "other".
    static let languageCodes: Set<String> = Set(
        Locale.LanguageCode.isoLanguageCodes.map(\.identifier).filter { $0.count == 2 })

    /// One day's counts. Keys are the raw values of the enums above.
    struct Day: Codable, Equatable {
        var events: [String: Int] = [:]
        var modes: [String: Int] = [:]
        var languages: [String: Int] = [:]
        var importedFrom: [String: Int] = [:]
        var insertMethod: [String: Int] = [:]
        var mic: [String: Int] = [:]
        var latency: [String: Samples] = [:]
        var crashedLastSession = false

        init() {}

        // Missing fields decode as empty so the file survives additions.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            events = (try? c.decode([String: Int].self, forKey: .events)) ?? [:]
            modes = (try? c.decode([String: Int].self, forKey: .modes)) ?? [:]
            languages = (try? c.decode([String: Int].self, forKey: .languages)) ?? [:]
            importedFrom = (try? c.decode([String: Int].self, forKey: .importedFrom)) ?? [:]
            insertMethod = (try? c.decode([String: Int].self, forKey: .insertMethod)) ?? [:]
            mic = (try? c.decode([String: Int].self, forKey: .mic)) ?? [:]
            latency = (try? c.decode([String: Samples].self, forKey: .latency)) ?? [:]
            crashedLastSession = (try? c.decode(Bool.self, forKey: .crashedLastSession)) ?? false
        }

        func count(_ e: Event) -> Int { events[e.rawValue] ?? 0 }
    }

    /// Up to `maxSamples` latency samples, reservoir-sampled once full. `seen` counts all of them.
    struct Samples: Codable, Equatable {
        var values: [Int] = []
        var seen = 0
    }

    private struct Stored: Codable {
        var version = 1
        var days: [String: Day]
    }

    // MARK: - State

    private let fileURL: URL
    private let defaults: UserDefaults
    private let persists: Bool
    private let calendar: Calendar
    private let now: () -> Date
    private let saveDelay: TimeInterval
    private let queue = DispatchQueue(label: "psyflow.usage-counters", qos: .utility)

    private let lock = NSLock()
    private var days: [String: Day] = [:]
    private var dirty = false
    private var saveScheduled = false
    private var launched = false

    /// `persists` false keeps everything in memory and never touches the file (tests).
    init(fileURL: URL, defaults: UserDefaults, persists: Bool = true, calendar: Calendar = .autoupdatingCurrent,
         now: @escaping () -> Date = Date.init, saveDelay: TimeInterval = 5) {
        self.fileURL = fileURL
        self.defaults = defaults
        self.persists = persists
        self.calendar = calendar
        self.now = now
        self.saveDelay = saveDelay
        guard persists else { return }
        if writesFile {
            days = Self.load(from: fileURL)
            prune(keepingFrom: dayKey(now()))
        } else {
            queue.async { self.removeFile() }
        }
    }

    private var writesFile: Bool { persists && defaults.bool(forKey: Self.enabledKey) }

    static var isTestProcess: Bool {
        NSClassFromString("XCTestCase") != nil
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    // MARK: - Counting

    func count(_ event: Event) {
        update { $0.events[event.rawValue, default: 0] += 1 }
    }

    /// Built-in mode keys are kept; any other mode is counted as "custom".
    func mode(_ key: String) {
        let k = Self.modeKey(key)
        update { $0.modes[k, default: 0] += 1 }
    }

    /// ISO 639-1 code only; anything else counts as "other".
    func language(_ code: String) {
        let k = Self.languageKey(code)
        update { $0.languages[k, default: 0] += 1 }
    }

    func mic(_ transport: MicTransport) {
        let k = Self.micKey(transport)
        update { $0.mic[k, default: 0] += 1 }
    }

    func insert(_ method: InsertMethod) {
        update { $0.insertMethod[method.rawValue, default: 0] += 1 }
    }

    /// Takes an import source name ("Wispr Flow", "voiceink", ...). Unknown names count as "file".
    func importedFrom(_ source: String) {
        let k = Self.importKey(source)
        update { $0.importedFrom[k, default: 0] += 1 }
    }

    /// Counts a dictionary import. Files read in place from the other app are counted under that
    /// app; files the person picked count as "file".
    func imported(_ preview: DictationImporter.ImportPreview) {
        importedFrom(Self.isInPlaceImport(preview.origin) ? preview.source : "file")
    }

    func latency(_ kind: LatencyKind, ms: Int) {
        guard ms >= 0 else { return }
        let v = min(ms, 600_000)
        update { day in
            var s = day.latency[kind.rawValue] ?? Samples()
            s.seen += 1
            if s.values.count < Self.maxSamples {
                s.values.append(v)
            } else {
                let j = Int.random(in: 0..<s.seen)
                if j < Self.maxSamples { s.values[j] = v }
            }
            day.latency[kind.rawValue] = s
        }
    }

    func latency(_ kind: LatencyKind, since start: DispatchTime) {
        let ns = DispatchTime.now().uptimeNanoseconds &- start.uptimeNanoseconds
        latency(kind, ms: Int(ns / 1_000_000))
    }

    // MARK: - Launch and exit

    /// Call once at launch. A "running" flag left over from the previous launch means it didn't
    /// exit cleanly; that is recorded on today's counts.
    func markLaunch() {
        let crashed = defaults.bool(forKey: Self.runningKey)
        defaults.set(true, forKey: Self.runningKey)
        if defaults.string(forKey: Self.firstRunKey) == nil {
            defaults.set(dayKey(now()), forKey: Self.firstRunKey)
        }
        lock.lock(); launched = true; lock.unlock()
        if crashed { update { $0.crashedLastSession = true } }
    }

    /// Call from applicationWillTerminate. Clears the running flag and writes pending counts.
    func markCleanExit() {
        lock.lock(); let wasLaunched = launched; lock.unlock()
        guard wasLaunched else { return }   // a second instance that quits at once
        defaults.set(false, forKey: Self.runningKey)
        queue.sync { flushNow() }
    }

    // MARK: - Storage

    private func update(_ change: (inout Day) -> Void) {
        lock.lock()
        let key = dayKey(now())
        change(&days[key, default: Day()])
        dirty = true
        let schedule = !saveScheduled
        saveScheduled = true
        lock.unlock()
        if schedule {
            queue.asyncAfter(deadline: .now() + saveDelay) { [weak self] in self?.flushNow() }
        }
    }

    /// Writes pending counts now. Used by tests and at exit.
    func flush() { queue.sync { flushNow() } }

    /// Runs on `queue`.
    private func flushNow() {
        let writes = writesFile
        lock.lock()
        saveScheduled = false
        let today = dayKey(now())
        if writes {
            prune(keepingFrom: today)
        } else {
            days = days.filter { $0.key == today }
        }
        let snapshot = days
        let needsWrite = dirty
        dirty = false
        lock.unlock()

        guard persists else { return }
        guard writes else { removeFile(); return }
        guard needsWrite else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard let data = try? enc.encode(Stored(days: snapshot)) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    private func removeFile() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// Caller holds the lock (or is in init).
    private func prune(keepingFrom today: String) {
        guard let todayDate = Self.date(fromKey: today, calendar: calendar),
              let cutoff = calendar.date(byAdding: .day, value: -(Self.keepDays - 1), to: todayDate) else { return }
        let cutoffKey = dayKey(cutoff)
        days = days.filter { $0.key >= cutoffKey && $0.key <= today }
    }

    private static func load(from url: URL) -> [String: Day] {
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return [:] }
        return stored.days.filter { isDayKey($0.key) }
    }

    /// Snapshot of one day's counts.
    func counts(for day: Date) -> Day {
        lock.lock(); defer { lock.unlock() }
        return days[dayKey(day)] ?? Day()
    }

    // MARK: - Day keys

    func dayKey(_ date: Date) -> String { Self.dayKey(date, calendar: calendar) }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(fromKey key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func isDayKey(_ key: String) -> Bool {
        key.count == 10 && key.split(separator: "-").compactMap { Int($0) }.count == 3
    }

    // MARK: - Payload

    /// Setup facts for one report. `live(...)` reads them from the app; tests build them by hand.
    struct Environment {
        var appVersion: String
        var macOS: String              // "15.2"
        var cpuBrand: String           // machdep.cpu.brand_string; reduced to family and tier
        var memoryBytes: UInt64
        var languageCode: String       // system language
        var cleanupLevel: CleanupLevel
        var modelTier: String          // none / light / standard / heavy / max / custom
        var sttBackend: SttBackend
        var overlay: Bool
        var sounds: Bool
        var sendIt: Bool
        var launchAtLogin: Bool
        var customHotkey: Bool
        var avoidBluetooth: Bool
        var customModes: Int
        var dictionaryTerms: Int
        var snippets: Int
        var corrections: Int
        var records: [DictationRecord]  // history; only the report day's records are used
    }

    /// The report for one local day. Key names are fixed; the server reads them as they are.
    func dailyPayload(for day: Date, environment env: Environment) -> [String: Any] {
        Self.payload(counts: counts(for: day), day: day, environment: env,
                     firstRunDay: defaults.string(forKey: Self.firstRunKey), calendar: calendar)
    }

    static func payload(counts d: Day, day: Date, environment env: Environment, firstRunDay: String?,
                        calendar: Calendar) -> [String: Any] {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let recs = env.records.filter { $0.timestamp >= start && $0.timestamp < end }
        let words = recs.reduce(0) { $0 + max(0, $1.words) }
        let audio = recs.reduce(0.0) { $0 + max(0, $1.audioSeconds) }
        let tokens = StatsStore.localTokens(recs)

        // Install day: the stored first-run day, or the oldest history record if that is earlier.
        var first = firstRunDay.flatMap { date(fromKey: $0, calendar: calendar) }
        if let oldest = env.records.map(\.timestamp).min() {
            let o = calendar.startOfDay(for: oldest)
            first = min(first ?? o, o)
        }
        let installDays = first.map { calendar.dateComponents([.day], from: $0, to: start).day ?? 0 } ?? 0

        let chip = chip(fromBrand: env.cpuBrand)
        let n: (Event) -> Int = { d.count($0) }

        let envDict: [String: Any] = [
            "appVersion": versionString(env.appVersion, components: 3),
            "macOS": versionString(env.macOS, components: 2),
            "chip": ["family": chip.family, "tier": chip.tier],
            "memoryGB": memoryClass(bytes: env.memoryBytes),
            "language": languageKey(env.languageCode),
            "cleanupLevel": env.cleanupLevel.rawValue,
            "modelTier": modelTiers.contains(env.modelTier) ? env.modelTier : "custom",
            "sttBackend": env.sttBackend.rawValue,
            "settings": [
                "overlay": env.overlay, "sounds": env.sounds, "sendIt": env.sendIt,
                "launchAtLogin": env.launchAtLogin, "customHotkey": env.customHotkey,
                "avoidBluetooth": env.avoidBluetooth,
            ],
            "sizes": [
                "customModes": sizeBucket(env.customModes),
                "dictionaryTerms": sizeBucket(env.dictionaryTerms),
                "snippets": sizeBucket(env.snippets),
                "corrections": sizeBucket(env.corrections),
            ],
            "daysSinceInstall": daysBucket(installDays),
        ]

        let usage: [String: Any] = [
            "dictations": recs.count,
            "words": words,
            "audioSeconds": Int(audio.rounded()),
            "minutesSaved": rounded(StatsStore.timeSaved(recs), places: 1),
            "tokens": tokens,
            "cloudCostUSD": rounded(StatsStore.costSaved(tokens: tokens), places: 4),
            "wpm": Int(StatsStore.wpm(words: words, audioSeconds: audio).rounded()),
            "modes": d.modes.filter { builtInModes.contains($0.key) || $0.key == "custom" },
            "languages": d.languages.filter { languageCodes.contains($0.key) || $0.key == "other" },
        ]

        let features: [String: Any] = [
            "commandMode": n(.commandMode), "snippetExpanded": n(.snippetExpanded),
            "correctionApplied": n(.correctionApplied), "selfCorrectionPass": n(.selfCorrectionPass),
            "styleMatchPass": n(.styleMatchPass), "emailFormat": n(.emailFormat),
            "translate": n(.translate), "undoAIEdit": n(.undoAIEdit), "pasteLast": n(.pasteLast),
            "sendIt": n(.sendIt),
            "importedFrom": d.importedFrom.filter { importSources.contains($0.key) },
        ]

        let outcomes: [String: Any] = [
            "inserted": n(.inserted), "copiedNoField": n(.copiedNoField),
            "remoteClipboard": n(.remoteClipboard), "cancelled": n(.cancelled), "empty": n(.empty),
            "silentMic": n(.silentMic), "tooShort": n(.tooShort),
            "llmRejectedGuard": n(.llmRejectedGuard), "llmFallback": n(.llmFallback),
            "errors": [
                "stt": n(.sttError), "llm": n(.llmError), "insert": n(.insertError),
                "modelDownload": n(.modelDownloadError),
            ],
        ]

        var insertMethod: [String: Any] = [:]
        for m in InsertMethod.allCases { insertMethod[m.rawValue] = d.insertMethod[m.rawValue] ?? 0 }
        var mic: [String: Any] = [:]
        for k in micKeys { mic[k] = d.mic[k] ?? 0 }

        var latency: [String: Any] = [:]
        for kind in LatencyKind.allCases {
            let sorted = (d.latency[kind.rawValue]?.values ?? []).sorted()
            if let p50 = percentile(sorted, 50) { latency["\(kind.rawValue)P50"] = p50 }
            if let p90 = percentile(sorted, 90) { latency["\(kind.rawValue)P90"] = p90 }
        }

        return [
            "env": envDict,
            "usage": usage,
            "features": features,
            "outcomes": outcomes,
            "insertMethod": insertMethod,
            "mic": mic,
            "latencyMs": latency,
            "downloads": [
                "started": n(.downloadStarted), "completed": n(.downloadCompleted),
                "failed": n(.downloadFailed), "cancelled": n(.downloadCancelled),
            ],
            "crashedLastSession": d.crashedLastSession,
        ]
    }

    // MARK: - Coarsening

    static func modeKey(_ key: String) -> String { builtInModes.contains(key) ? key : "custom" }

    static func languageKey(_ code: String) -> String {
        let c = code.lowercased()
        return languageCodes.contains(c) ? c : "other"
    }

    static func micKey(_ t: MicTransport) -> String {
        switch t {
        case .builtIn: return "builtIn"
        case .usb: return "usb"
        case .wired: return "wired"
        case .bluetooth: return "bluetooth"
        case .virtual, .other: return "other"
        }
    }

    static func importKey(_ source: String) -> String {
        let k = source.lowercased().filter { $0.isLetter }
        return importSources.contains(k) ? k : "file"
    }

    /// Files `DictationImporter.detect` reads in place, by their path under the home folder.
    private static let inPlaceImportSuffixes = [
        "/Documents/superwhisper/settings/settings.json",
        "/Library/Application Support/Wispr Flow/flow.sqlite",
        "/Library/Application Support/com.prakashjoshipax.VoiceInk/dictionary.store",
        "/Library/Application Support/com.pais.handy/settings_store.json",
    ]

    static func isInPlaceImport(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return inPlaceImportSuffixes.contains { path.hasSuffix($0) }
    }

    /// "Apple M3 Pro" -> ("M3", "Pro"), "Apple M5" -> ("M5", ""). Anything else is ("Apple", "").
    static func chip(fromBrand brand: String) -> (family: String, tier: String) {
        let ns = brand as NSString
        guard let m = chipPattern.firstMatch(in: brand, range: NSRange(location: 0, length: ns.length)) else {
            return ("Apple", "")
        }
        let family = "M" + ns.substring(with: m.range(at: 1))
        let tierRange = m.range(at: 2)
        let tier = tierRange.location == NSNotFound ? "" : ns.substring(with: tierRange).capitalized
        return (family, chipTiers.contains(tier) ? tier : "")
    }

    // M1 through M9, so a new generation still reports a family.
    private static let chipPattern = try! NSRegularExpression(
        pattern: #"\bM([1-9])\b(?:\s+(Pro|Max|Ultra)\b)?"#, options: .caseInsensitive)

    static let memoryClasses = [8, 16, 24, 32, 48, 64, 96, 128]

    /// Largest class at or below the installed memory: 18 GB is "16", 36 GB is "32", 192 GB "128+".
    static func memoryClass(bytes: UInt64) -> String {
        let gb = Int((Double(bytes) / 1_073_741_824).rounded())
        if gb >= 128 { return "128+" }
        return String(memoryClasses.last { $0 <= gb } ?? 8)
    }

    static func sizeBucket(_ n: Int) -> String {
        switch n {
        case ..<1: return "0"
        case 1...9: return "1-9"
        case 10...49: return "10-49"
        default: return "50+"
        }
    }

    static func daysBucket(_ n: Int) -> String {
        switch n {
        case ..<1: return "0"
        case 1...6: return "1-6"
        case 7...29: return "7-29"
        case 30...89: return "30-89"
        default: return "90+"
        }
    }

    /// Nearest-rank percentile of an ascending list; nil when empty.
    static func percentile(_ sorted: [Int], _ p: Double) -> Int? {
        guard !sorted.isEmpty else { return nil }
        let rank = Int((p / 100 * Double(sorted.count)).rounded(.up))
        return sorted[min(sorted.count - 1, max(0, rank - 1))]
    }

    /// Leading numeric components only ("1.4.2 (88)" -> "1.4.2"); "0" if there are none.
    static func versionString(_ s: String, components: Int) -> String {
        var parts: [String] = []
        for piece in s.split(separator: ".", omittingEmptySubsequences: false) {
            let digits = piece.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty, parts.count < components else { break }
            parts.append(String(digits.prefix(6)))
            if digits.count != piece.count { break }
        }
        return parts.isEmpty ? "0" : parts.joined(separator: ".")
    }

    private static func rounded(_ v: Double, places: Int) -> Double {
        let f = pow(10, Double(places))
        return (v * f).rounded() / f
    }
}

// MARK: - Live environment

extension UsageCounters.Environment {
    /// Reads setup facts from the running app. Call on main.
    static func live(settings: GlobalSettings, modes: ModeStore, records: [DictationRecord],
                     sttBackend: UsageCounters.SttBackend = .cohere) -> Self {
        let defaults = UserDefaults.standard
        let models = ModelManager.shared
        let tier: String
        if let kind = ModelTier.Kind.allCases.first(where: { models.isActive($0) }) {
            tier = kind.rawValue
        } else {
            tier = models.activeModel == nil ? "none" : "custom"
        }
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let hotkey = defaults.integer(forKey: "pttKeyCode")   // HotkeyManager's key; 0 = default
        return Self(
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0",
            macOS: "\(v.majorVersion).\(v.minorVersion)",
            cpuBrand: cpuBrand(),
            memoryBytes: ProcessInfo.processInfo.physicalMemory,
            languageCode: Locale.current.language.languageCode?.identifier ?? "",
            cleanupLevel: settings.cleanupLevel,
            modelTier: tier,
            sttBackend: sttBackend,
            overlay: defaults.bool(forKey: "recordingOverlayEnabled"),
            sounds: SoundEffects.shared.enabled,
            sendIt: settings.sendItCommand,
            launchAtLogin: LoginItem.isEnabled,
            customHotkey: hotkey != 0 && hotkey != kVK_RightOption,
            avoidBluetooth: MicrophonePreferences.shared.avoidBluetooth,
            customModes: modes.modes.filter { !UsageCounters.builtInModes.contains($0.key) }.count,
            dictionaryTerms: settings.vocabulary.count,
            snippets: settings.snippets.count,
            corrections: settings.replacements.count,
            records: records)
    }

    static func cpuBrand() -> String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0) == 0 else { return "" }
        return String(cString: buf)
    }
}
