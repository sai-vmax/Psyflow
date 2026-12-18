import Foundation

/// Loads dictation profiles from disk and selects the right one for the current context.
///
/// Mode files are read from the bundle's Resources/modes, then from
/// ~/Library/Application Support/psyFlow/modes, which overrides by key.
final class ModeStore {
    private(set) var modes: [Mode] = []
    private(set) var manualSelection: String?   // mode key pinned from the menu; nil means auto
    private static let manualKey = "pinnedModeKey"

    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("psyFlow", isDirectory: true)
    }
    private var userModesDir: URL { Self.supportDir.appendingPathComponent("modes", isDirectory: true) }

    init() {
        manualSelection = UserDefaults.standard.string(forKey: Self.manualKey)
        reload()
    }

    func reload() {
        var loaded: [String: Mode] = [:]

        // A bare binary (tests, --probe) has no bundle Resources, so allow a modes dir via env.
        // Lowest priority: bundled and user modes override it by key.
        if let dev = ProcessInfo.processInfo.environment["PSYFLOW_MODES_DIR"] {
            for m in Self.loadModes(in: URL(fileURLWithPath: dev)) { loaded[m.key] = m }
        }
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("modes") {
            for m in Self.loadModes(in: bundled) { loaded[m.key] = m }
        }
        // user modes override bundled ones by key
        try? FileManager.default.createDirectory(at: userModesDir, withIntermediateDirectories: true)
        for m in Self.loadModes(in: userModesDir) { loaded[m.key] = m }

        if loaded.isEmpty {
            var d = Mode(key: "default", name: "Default")
            d.autocapitalizeInsert = true
            loaded[d.key] = d
        }
        modes = loaded.values.sorted { $0.name < $1.name }
        // Drop a pin to a mode that no longer exists, or the menu would keep checking a missing mode.
        if let pin = manualSelection, !modes.contains(where: { $0.key == pin }) {
            Log.warn("pinned profile '\(pin)' no longer exists — clearing pin")
            setManual(nil)
        }
        Log.info("loaded \(modes.count) mode(s): \(modes.map { $0.name }.joined(separator: ", "))")
    }

    private static func loadModes(in dir: URL) -> [Mode] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return [] }
        var out: [Mode] = []
        for f in files where f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f) else { continue }
            do { out.append(try JSONDecoder().decode(Mode.self, from: data)) }
            catch { Log.warn("skipping mode \(f.lastPathComponent): \(error)") }
        }
        return out
    }

    func mode(forKey key: String) -> Mode? { modes.first { $0.key == key } }

    var defaultMode: Mode { mode(forKey: "default") ?? modes.first ?? Mode(key: "default", name: "Default") }

    func setManual(_ key: String?) {
        manualSelection = key
        let d = UserDefaults.standard
        if let key { d.set(key, forKey: Self.manualKey) } else { d.removeObject(forKey: Self.manualKey) }
    }

    /// Saves a mode as JSON in the user modes dir, overriding any bundled mode with the same key,
    /// and reloads.
    func save(_ mode: Mode) {
        try? FileManager.default.createDirectory(at: userModesDir, withIntermediateDirectories: true)
        let url = userModesDir.appendingPathComponent("\(mode.key).json")
        do {
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(mode).write(to: url)
            Log.info("saved profile '\(mode.name)' → \(url.lastPathComponent)")
            reload()
        } catch {
            Log.warn("save profile failed: \(error.localizedDescription)")
        }
    }

    /// Deletes a user mode file. A bundled mode with the same key reappears on reload.
    func delete(key: String) {
        try? FileManager.default.removeItem(at: userModesDir.appendingPathComponent("\(key).json"))
        reload()
    }

    /// Picks the active mode: the pinned selection, else the most specific app/URL match, else default.
    func activeMode(appBundleID: String?, url: String?) -> Mode {
        if let key = manualSelection, let m = mode(forKey: key) { return m }
        let scored = modes.compactMap { m -> (Mode, Int)? in
            guard let s = m.activationScore(appBundleID: appBundleID, url: url) else { return nil }
            return (m, s)
        }
        if let best = scored.max(by: { $0.1 < $1.1 })?.0 { return best }
        return defaultMode
    }
}
