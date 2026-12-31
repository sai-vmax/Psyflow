import AppKit
import SwiftUI

/// `psyFlow --screenshots <dir>`: renders the main window's panes from made-up demo data into
/// PNGs for the README. Nothing is read from the real support folder, no window appears on screen,
/// and no hotkey, microphone, model or server is touched.
enum Screenshots {
    @MainActor static func runAndExit(outDir: String) -> Never {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let out = URL(fileURLWithPath: outDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        MicrophoneManager.demoDevices = demoMics
        let model = demoModel()
        let shots: [(MainPane, String, CGFloat)] = [
            (.home, "home", 640), (.activity, "activity", 760), (.dictionary, "dictionary", 640),
            (.snippets, "snippets", 560), (.modes, "modes", 640), (.settings, "settings", 1300),
        ]
        for (pane, name, height) in shots {
            model.pane = pane
            render(MainView(model: model), size: NSSize(width: 980, height: height),
                   to: out.appendingPathComponent("\(name).png"))
        }
        model.pane = .settings
        render(MainView(model: model), size: NSSize(width: 980, height: 1300),
               to: out.appendingPathComponent("settings-privacy.png"), scrolledToBottom: true)

        // Leaderboard screens, against a stand-in server: nothing is sent anywhere.
        let board = demoLeaderboard()
        let platform = PlatformStatsClient(baseURL: "https://demo.invalid", transport: DemoServer())
        render(LeaderboardView(client: board, platform: platform), size: NSSize(width: 980, height: 640),
               to: out.appendingPathComponent("leaderboard.png"))
        render(LinkCodeSheet(client: board), size: NSSize(width: 480, height: 330),
               to: out.appendingPathComponent("leaderboard-add-mac.png"))
        render(LinkThisMacForm(client: demoLeaderboard(joined: false), onLinked: { _ in }, onBack: {}).padding(24)
                .frame(width: 480), size: NSSize(width: 480, height: 330),
               to: out.appendingPathComponent("leaderboard-link-mac.png"))
        render(DashboardView(snapshot: model.stats, leaderboardRank: ("#3", "Last 7 days · Top 10% speed"),
                             allMacs: DemoServer.totals, initialScope: .allMacs)
                .frame(width: 790), size: NSSize(width: 790, height: 760),
               to: out.appendingPathComponent("activity-all-macs.png"))
        print("wrote \(shots.count + 5) screenshots to \(out.path)")
        exit(0)
    }

    private static func render<V: View>(_ view: V, size: NSSize, to url: URL, scrolledToBottom: Bool = false) {
        // Draw as the active window even though a terminal-launched tool can't take focus.
        let host = NSHostingController(rootView: view.environment(\.controlActiveState, .key))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.title = "Psyflow"
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(size)
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(b)?.isHidden = true }
        // The sharpest screen, so the PNG is at Retina resolution when one is attached.
        let screen = (NSScreen.screens.max { $0.backingScaleFactor < $1.backingScaleFactor } ?? NSScreen.main)?.visibleFrame ?? .zero
        window.setFrameTopLeftPoint(NSPoint(x: screen.minX + 60, y: screen.maxY - 40))
        window.makeKeyAndOrderFront(nil)
        // A terminal-launched tool can't take focus itself; System Events can hand it focus,
        // so controls draw in their active colors.
        let front = Process()
        front.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        front.arguments = ["-e", "tell application \"System Events\" to set frontmost of (first process whose unix id is \(ProcessInfo.processInfo.processIdentifier)) to true"]
        try? front.run(); front.waitUntilExit()
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))   // let lists and forms populate
        if scrolledToBottom, let scroll = tallestScrollView(in: window.contentView) {
            let doc = scroll.documentView?.bounds.height ?? 0
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, doc - scroll.contentView.bounds.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", String(window.windowNumber), url.path]
        try? p.run(); p.waitUntilExit()
        window.orderOut(nil)
    }

    private static func tallestScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        var best: NSScrollView? = view as? NSScrollView
        for sub in view.subviews {
            if let found = tallestScrollView(in: sub),
               (found.documentView?.bounds.height ?? 0) > (best?.documentView?.bounds.height ?? 0) { best = found }
        }
        return best
    }

    // MARK: Demo data

    /// A leaderboard client on throwaway settings, talking to `DemoServer`.
    @MainActor private static func demoLeaderboard(joined: Bool = true) -> LeaderboardClient {
        let defaults = UserDefaults(suiteName: "psyflow-screenshots-\(UUID().uuidString)") ?? .standard
        if joined {
            defaults.set("aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", forKey: LeaderboardClient.Keys.installId)
            defaults.set("Alex", forKey: LeaderboardClient.Keys.displayName)
            defaults.set(true, forKey: LeaderboardClient.Keys.backfillDone)
            defaults.set(2, forKey: LeaderboardClient.Keys.macs)
        }
        return LeaderboardClient(baseURL: "https://demo.invalid", defaults: defaults, transport: DemoServer(),
                                 chip: ChipInfo(family: "M4", tier: "Max"))
    }

    /// Canned replies in the server's formats.
    struct DemoServer: SharingTransport {
        static let totals = LeaderboardTotals(
            macs: 2, wpm: 152, streak: 41,
            today: RangeTotals(words: 2_480, minutesSaved: 46), week: RangeTotals(words: 16_920, minutesSaved: 318),
            month: RangeTotals(words: 61_300, minutesSaved: 1_150), year: RangeTotals(words: 402_150, minutesSaved: 7_540),
            all: RangeTotals(words: 402_150, minutesSaved: 7_540))

        func send(method: String, url: URL, body: Data?) async throws -> (status: Int, data: Data) {
            let range = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "range" }?.value ?? "week"
            switch url.path {
            case "/v1/leaderboard":
                let people: [(String, Int, String?, String?)] = [
                    ("night-owl", 24_310, "M3", "Pro"), ("dana-k", 19_870, "M4", ""), ("Alex", 16_920, "M4", "Max"),
                    ("quietkeys", 15_040, nil, nil), ("mfb", 12_660, "M2", "Max"), ("ops-sam", 9_980, "M1", ""),
                    ("lin", 8_415, "M4", "Pro"), ("writer-j", 6_002, "M3", "")]
                let entries = people.enumerated().map { i, p -> [String: Any] in
                    var e: [String: Any] = ["rank": i + 1, "name": p.0, "words": p.1, "minutesSaved": Double(p.1) / 54,
                                            "wpm": 150 - i * 6, "streak": 30 - i * 3]
                    if let f = p.2 { e["chip"] = ["family": f, "tier": p.3 ?? ""] }
                    return e
                }
                return (200, try JSONSerialization.data(withJSONObject: [
                    "range": range, "sort": "words", "total": 214, "entries": entries,
                    "chips": [["family": "M3", "tiers": ["", "Pro"]], ["family": "M4", "tiers": ["", "Pro", "Max"]]]]))
            case "/v1/me":
                return (200, Data(#"{"name":"Alex","rank":3,"total":214,"words":16920,"minutesSaved":318,"wpm":152,"streak":41,"wpmTopPercent":8,"linked":false,"macs":2}"#.utf8))
            case "/v1/me/totals":
                return (200, try JSONEncoder().encode(Self.totals))
            case "/v1/link/code":
                return (200, Data(#"{"code":"K7P2-XQ9M","expiresIn":600}"#.utf8))
            case "/v1/platform":
                return (200, Data(#"{"ready":false}"#.utf8))
            default:
                return (200, Data("{}".utf8))
            }
        }
    }

    private static func demoModel() -> SettingsModel {
        let historyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("psyflow-demo-\(UUID().uuidString).jsonl")
        let enc = JSONEncoder.iso
        let lines = demoRecords().compactMap { try? enc.encode($0) }.compactMap { String(data: $0, encoding: .utf8) }
        try? (lines.joined(separator: "\n") + "\n").write(to: historyURL, atomically: true, encoding: .utf8)
        let stats = StatsWindow.snapshot(from: StatsStore(fileURL: historyURL))
        try? FileManager.default.removeItem(at: historyURL)

        let model = SettingsModel(
            hotkeyName: "Right ⌘", holdThreshold: 0.25, pauseMedia: true, launchAtLogin: true,
            soundEffects: true, selectedMicID: 101, globalVocabulary: "",
            mics: demoMics,
            profiles: bundledModes(), stats: stats,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.6",
            llmModel: "Qwen2.5-7B-Instruct-Q4_K_M.gguf")
        model.dictionaryTerms = ["Kubernetes", "PostgreSQL", "Acme Health", "Dr. Okafor", "SwiftUI",
                                 "Northwind Capital", "HbA1c", "EBITDA"]
        model.corrections = [Replacement(from: "post gress", to: "Postgres"),
                             Replacement(from: "cube cuddle", to: "kubectl")]
        model.snippets = [Snippet(trigger: "my calendar link", replacement: "https://cal.example.com/demo"),
                          Snippet(trigger: "sign off", replacement: "Thanks,\nAlex"),
                          Snippet(trigger: "standup template",
                                  replacement: "Yesterday:\nToday:\nBlockers:")]
        return model
    }

    private static let demoMics = [
        MicDevice(id: 101, name: "Shure MV7+", uid: "demo-usb", transport: .usb),
        MicDevice(id: 102, name: "MacBook Pro Microphone", uid: "demo-builtin", transport: .builtIn),
        MicDevice(id: 103, name: "AirPods Pro", uid: "demo-bt", transport: .bluetooth)]

    private static func bundledModes() -> [Mode] {
        let dir = [Bundle.main.resourceURL?.appendingPathComponent("modes"),
                   URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("modes")]
            .compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) } ?? URL(fileURLWithPath: "modes")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Mode.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name < $1.name }
    }

    private static func demoRecords() -> [DictationRecord] {
        let samples: [(String, String, String, String)] = [
            ("com.apple.mail", "Mail", "email", "Hi Jordan, thanks for sending the Q3 numbers. Can we move the review to Thursday at 2:30 PM?"),
            ("com.tinyspeck.slackmacgap", "Slack", "slack", "Deploy is green, rolling out to 25% of users now"),
            ("com.apple.MobileSMS", "Messages", "imessage", "Running 10 minutes late, grab a table and I'll be right there"),
            ("com.microsoft.VSCode", "Code", "code", "Add a retry with exponential backoff to fetchInvoices and cap it at 5 attempts"),
            ("com.apple.Notes", "Notes", "notes", "Patient reports improved sleep, HbA1c down to 6.8%, follow up in 3 months"),
            ("com.apple.mail", "Mail", "email", "Attached is the signed agreement. Let me know if Northwind Capital needs anything else."),
            ("com.tinyspeck.slackmacgap", "Slack", "slack", "Can someone review the PostgreSQL migration before 5 PM?"),
            ("com.apple.Notes", "Notes", "notes", "Ideas for the offsite: shorter talks, longer hallway time, one deep-dive workshop"),
        ]
        var out: [DictationRecord] = []
        let now = Date()
        for i in 0..<160 {
            let s = samples[(i * 5) % samples.count]
            let words = s.3.split(separator: " ").count
            // 24 today over the last 9 hours, the rest spread over the previous 5 weeks.
            let when = i < 24 ? now.addingTimeInterval(-Double(i) * 1_350)
                              : now.addingTimeInterval(-86_400 * (1 + Double(i - 24) / 4.0) - Double(i % 9) * 2_400)
            out.append(DictationRecord(timestamp: when, appBundleID: s.0, appName: s.1, modeKey: s.2,
                                       words: words, characters: s.3.count,
                                       audioSeconds: Double(words) / 2.6, processingSeconds: 0.14,
                                       text: s.3, audioPath: nil, snippet: nil))
        }
        return out.sorted { $0.timestamp < $1.timestamp }
    }
}
