import AppKit
import SwiftUI
import CoreAudio

/// State and callbacks for the Settings window. Rebuilt by AppDelegate each time the window opens.
final class SettingsModel: ObservableObject {
    /// The app-wide dictionary, for the import sheet. Set by AppDelegate.
    var globalSettings: GlobalSettings?
    var onDictionaryImported: (() -> Void)?
    // General
    @Published var hotkeyName: String
    @Published var holdThreshold: Double
    @Published var pauseMedia: Bool
    @Published var launchAtLogin: Bool
    @Published var soundEffects: Bool
    @Published var selectedMicID: AudioDeviceID?
    @Published var globalVocabulary: String   // comma-separated app-wide dictionary terms
    let mics: [MicDevice]

    // Profiles + activity
    @Published var profiles: [Mode]
    @Published var stats: StatsSnapshot
    let appVersion: String
    let llmModel: String?     // nil when LLM cleanup isn't installed

    // Live dictation state for the Home pane, forwarded from DictationController.
    @Published var dictationState: DictationController.State = .idle
    @Published var level: Float = 0
    @Published var pane: MainPane = .home
    @Published var activeProfileName: String = "Auto"
    var toggleRecord: (() -> Void)?

    // Global dictionary terms and suggestions.
    @Published var dictionaryTerms: [String] = []
    @Published var dictionarySuggestions: [String] = []
    var addDictionaryTerm: ((String) -> Void)?
    var removeDictionaryTerm: ((String) -> Void)?
    /// Corrections: a heard word or phrase and what to write instead ("Ky" → "Kai").
    @Published var corrections: [Replacement] = []
    var addCorrection: ((String, String) -> Void)?
    var removeCorrection: ((String) -> Void)?

    // Voice snippets: spoken trigger to saved text or link.
    @Published var snippets: [Snippet] = []
    var addSnippet: ((Snippet) -> Void)?
    var removeSnippet: ((String) -> Void)?   // by trigger

    // Cleanup level. Both it and the send-it switch live in UserDefaults, so they read and write
    // there unless the app swaps in its own callback.
    @Published var cleanupLevel: CleanupLevel = GlobalSettings.cleanupLevel()
    var applyCleanupLevel: ((CleanupLevel) -> Void)? = { GlobalSettings.setCleanupLevel($0) }
    // The old switches, now derived from the level. Not shown in the UI.
    @Published var smartCleanup: Bool = true
    var applySmartCleanup: ((Bool) -> Void)?
    @Published var aiCleanup: Bool = false
    var applyAICleanup: ((Bool) -> Void)?

    // "send it" at the end of a dictation presses Return.
    @Published var sendItCommand: Bool = GlobalSettings.sendItCommand()
    @Published var autoEnter: GlobalSettings.AutoEnter = GlobalSettings.autoEnter()
    var applyAutoEnter: ((GlobalSettings.AutoEnter) -> Void)?
    var applySendItCommand: ((Bool) -> Void)? = { GlobalSettings.setSendItCommand($0) }

    // Fixed global shortcuts, shown in Settings.
    @Published var pasteLastShortcut: String = "⌃⌥V"
    @Published var undoAIEditShortcut: String = "⌃⌥Z"

    // Floating waveform overlay while recording. Off by default.
    @Published var recordingOverlay: Bool = false
    var applyRecordingOverlay: ((Bool) -> Void)?

    // Per-context writing style, relearned at word-count milestones.
    @Published var styleSummary: String = ""     // e.g. "Learned from 12,400 words · 4 contexts · Jul 1"
    @Published var styleProgress: String = ""    // e.g. "Next style update at 15,000 words (now 12,400)."
    @Published var styleLearning: Bool = true
    var applyStyleLearning: ((Bool) -> Void)?
    var rebuildStyle: (() -> Void)?

    // Recent dictations for the Home list.
    @Published var recent: [HistoryItem] = []

    // Actions into the app
    var changeHotkey: (() -> Void)?
    var applyHoldThreshold: ((Double) -> Void)?
    var applyPauseMedia: ((Bool) -> Void)?
    var applyLaunchAtLogin: ((Bool) -> Void)?
    var applySoundEffects: ((Bool) -> Void)?
    var applyMic: ((AudioDeviceID?) -> Void)?
    var applyGlobalVocabulary: (([String]) -> Void)?
    var openProfilesFolder: (() -> Void)?
    var reloadProfiles: (() -> Void)?
    var onSaveMode: ((Mode) -> Void)?
    var onDeleteMode: ((String) -> Void)?

    init(hotkeyName: String, holdThreshold: Double, pauseMedia: Bool, launchAtLogin: Bool,
         soundEffects: Bool, selectedMicID: AudioDeviceID?, globalVocabulary: String, mics: [MicDevice],
         profiles: [Mode], stats: StatsSnapshot, appVersion: String, llmModel: String?) {
        self.hotkeyName = hotkeyName
        self.holdThreshold = holdThreshold
        self.pauseMedia = pauseMedia
        self.launchAtLogin = launchAtLogin
        self.soundEffects = soundEffects
        self.selectedMicID = selectedMicID
        self.globalVocabulary = globalVocabulary
        self.mics = mics
        self.profiles = profiles
        self.stats = stats
        self.appVersion = appVersion
        self.llmModel = llmModel
    }
}

/// The tabbed Settings window: General, Profiles, Activity and About.
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show(model: SettingsModel) {
        let host = NSHostingController(rootView: SettingsView(model: model))
        if window == nil {
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.title = "Psyflow Settings"
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        } else {
            window?.contentViewController = host
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @State private var editing: Mode?
    @State private var localProfiles: [Mode] = []
    @State private var didSeedProfiles = false

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            profiles.tabItem { Label("Profiles", systemImage: "person.crop.rectangle.stack") }
            DashboardView(snapshot: model.stats).tabItem { Label("Activity", systemImage: "chart.bar") }
            about.tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 540, height: 500)
        .padding(.top, 6)
    }

    // MARK: General

    private var general: some View {
        Form {
            Section("Shortcut") {
                HStack {
                    Text("Push-to-talk key")
                    Spacer()
                    Text(model.hotkeyName).foregroundStyle(.secondary)
                    Button("Change…") { model.changeHotkey?() }
                }
                Text("Hold to talk · quick-tap to toggle hands-free · Esc cancels")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Behavior") {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Hold threshold")
                        Spacer()
                        Text(String(format: "%.2fs", model.holdThreshold)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Slider(value: $model.holdThreshold, in: 0.15...0.6, step: 0.05)
                        .onChange(of: model.holdThreshold) { _, v in model.applyHoldThreshold?(v) }
                }
                Toggle("Pause media while dictating", isOn: $model.pauseMedia)
                    .onChange(of: model.pauseMedia) { _, v in model.applyPauseMedia?(v) }
                Toggle("Launch Psyflow at login", isOn: $model.launchAtLogin)
                    .onChange(of: model.launchAtLogin) { _, v in model.applyLaunchAtLogin?(v) }
                Toggle("Play sound effects", isOn: $model.soundEffects)
                    .onChange(of: model.soundEffects) { _, v in model.applySoundEffects?(v) }
            }

            Section("LLM cleanup") {
                HStack {
                    Text("Cleanup model")
                    Spacer()
                    Text(model.llmModel ?? "Not installed").foregroundStyle(.secondary)
                }
                Text(model.llmModel == nil
                     ? "Add a llama.cpp binary + GGUF to enable prompt-based formatting in “super” profiles."
                     : "Runs on-device for profiles that define a prompt (e.g. Email). Kept warm, idle-unloaded.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Microphone") {
                Picker("Input device", selection: $model.selectedMicID) {
                    Text("System Default").tag(Optional<AudioDeviceID>.none)
                    ForEach(model.mics, id: \.id) { dev in
                        Text(dev.name).tag(Optional(dev.id))
                    }
                }
                .onChange(of: model.selectedMicID) { _, v in model.applyMic?(v) }
            }

            Section("Dictionary") {
                TextField("e.g. names, products, jargon", text: $model.globalVocabulary, axis: .vertical)
                    .lineLimit(2...4)
                    .onChange(of: model.globalVocabulary) { _, v in
                        model.applyGlobalVocabulary?(v.split(separator: ",").map(String.init))
                    }
                Text("Comma-separated names/terms normalized to this exact spelling in every profile, "
                     + "on top of each profile's own vocabulary.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Profiles

    private var profiles: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(localProfiles, id: \.key) { mode in
                Button { editing = mode } label: {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(mode.name).font(.headline)
                                if mode.type == "super" {
                                    Text("AI").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                                }
                                Text(mode.language).font(.caption).foregroundStyle(.secondary)
                            }
                            if !activationSummary(mode).isEmpty {
                                Text(activationSummary(mode)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary).font(.caption)
                    }
                    .contentShape(Rectangle())
                    .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
            }
            Divider()
            HStack {
                Button { editing = Mode(key: "profile-\(UUID().uuidString.prefix(8))", name: "New Profile") }
                    label: { Label("New", systemImage: "plus") }
                Button("Open Folder") { model.openProfilesFolder?() }
                Spacer()
                Text("\(localProfiles.count) profile\(localProfiles.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .onAppear { if !didSeedProfiles { localProfiles = model.profiles; didSeedProfiles = true } }
        .sheet(item: $editing) { m in
            ModeEditorView(
                mode: m,
                onSave: { saved in model.onSaveMode?(saved); upsert(saved); editing = nil },
                onDelete: { key in model.onDeleteMode?(key); localProfiles.removeAll { $0.key == key }; editing = nil },
                onCancel: { editing = nil })
        }
    }

    private func upsert(_ mode: Mode) {
        if let i = localProfiles.firstIndex(where: { $0.key == mode.key }) { localProfiles[i] = mode }
        else { localProfiles.append(mode) }
        localProfiles.sort { $0.name < $1.name }
    }

    private func activationSummary(_ m: Mode) -> String {
        var parts: [String] = []
        if !m.activationApps.isEmpty { parts.append("apps: " + m.activationApps.joined(separator: ", ")) }
        if !m.activationSites.isEmpty { parts.append("sites: " + m.activationSites.joined(separator: ", ")) }
        return parts.joined(separator: "  ·  ")
    }

    // MARK: About

    private var about: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 56)).foregroundStyle(.tint)
            Text("Psyflow").font(.system(size: 22, weight: .bold, design: .rounded))
            Text("v\(model.appVersion)").foregroundStyle(.secondary)
            Text("Free, fully-local dictation.\nCohere 2.0 Nano on-device · nothing leaves your Mac.")
                .multilineTextAlignment(.center).font(.callout).foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
