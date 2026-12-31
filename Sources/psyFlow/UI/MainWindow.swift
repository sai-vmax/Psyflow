import AppKit
import SwiftUI
import CoreAudio

/// Sidebar sections of the main window.
enum MainPane: String, CaseIterable, Identifiable {
    case home, activity, leaderboard, modes, dictionary, snippets, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return "Home"; case .activity: return "Activity"; case .leaderboard: return "Leaderboard"
        case .modes: return "Modes"
        case .dictionary: return "Dictionary"; case .snippets: return "Snippets"
        case .settings: return "Settings"
        }
    }
    var icon: String {
        switch self {
        case .home: return "waveform"; case .activity: return "chart.bar.fill"; case .leaderboard: return "trophy"
        case .modes: return "person.crop.rectangle.stack"; case .dictionary: return "character.book.closed"
        case .snippets: return "text.insert"; case .settings: return "gearshape"
        }
    }
}

/// The main window: a sidebar of sections and a detail pane, backed by the live `SettingsModel`.
final class MainWindow {
    static let shared = MainWindow()
    private var window: NSWindow?

    func show(model: SettingsModel) {
        if window == nil {
            let host = NSHostingController(rootView: MainView(model: model))
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.title = "Psyflow"
            w.setContentSize(NSSize(width: 840, height: 560))
            w.minSize = NSSize(width: 720, height: 480)
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct MainView: View {
    @ObservedObject var model: SettingsModel
    @State private var editing: Mode?
    @State private var showingImport = false
    @State private var rank: (value: String, label: String)?
    @State private var allMacs: LeaderboardTotals?
    @State private var newHeard = ""
    @State private var newWritten = ""
    @State private var newTerm: String = ""
    @State private var dictSearch: String = ""

    private var paneSelection: Binding<MainPane?> {
        Binding(get: { model.pane }, set: { if let v = $0 { model.pane = v } })
    }

    var body: some View {
        NavigationSplitView {
            List(MainPane.allCases, selection: paneSelection) { p in
                Label(p.title, systemImage: p.icon).tag(p)
            }
            .navigationSplitViewColumnWidth(min: 168, ideal: 188, max: 220)
            .navigationTitle("Psyflow")
        } detail: {
            Group {
                switch model.pane {
                case .home:       HomePane(model: model)
                case .activity:
                    DashboardView(snapshot: model.stats, leaderboardRank: rank,
                                  onOpenLeaderboard: { model.pane = .leaderboard }, allMacs: allMacs)
                        .navigationTitle("Activity")
                        .task {
                            await LeaderboardClient.shared.refreshBeforeViewing()
                            rank = await LeaderboardClient.shared.myRankSummary()
                            allMacs = await LeaderboardClient.shared.totals()
                        }
                case .leaderboard: LeaderboardView()
                case .modes:      modesPane
                case .dictionary: dictionaryPane
                case .snippets:   SnippetsPane(model: model)
                case .settings:   SettingsPane(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(item: $editing) { m in
            ModeEditorView(
                mode: m,
                onSave: { saved in model.onSaveMode?(saved); editing = nil },
                onDelete: { key in model.onDeleteMode?(key); editing = nil },
                onCancel: { editing = nil })
        }
    }

    // MARK: Modes

    private var modesPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(model.profiles, id: \.key) { mode in
                Button { editing = mode } label: {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(mode.name).font(.headline)
                                if !mode.prompt.isEmpty || mode.commandMode {
                                    Text(mode.commandMode ? "Command" : "AI").font(.caption2)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                                }
                            }
                            let summary = activationSummary(mode)
                            if !summary.isEmpty {
                                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary).font(.caption)
                    }
                    .contentShape(Rectangle()).padding(.vertical, 3)
                }
                .buttonStyle(.plain)
            }
            Divider()
            HStack {
                Button { editing = Mode(key: "profile-\(UUID().uuidString.prefix(8))", name: "New Profile") }
                    label: { Label("New Profile", systemImage: "plus") }
                Spacer()
                Text("\(model.profiles.count) profile\(model.profiles.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .navigationTitle("Modes")
    }

    private func activationSummary(_ m: Mode) -> String {
        if m.key == "default" { return "Everywhere else" }
        if !m.smartCleanup { return "Exactly as spoken, nothing changed" }
        var parts: [String] = []
        if !m.activationApps.isEmpty { parts.append("\(m.activationApps.count) app\(m.activationApps.count == 1 ? "" : "s")") }
        if !m.activationSites.isEmpty { parts.append("\(m.activationSites.count) site\(m.activationSites.count == 1 ? "" : "s")") }
        return parts.isEmpty ? "Switch to it from the menu bar" : parts.joined(separator: " · ")
    }

    // MARK: Dictionary

    private var filteredTerms: [String] {
        let q = dictSearch.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return model.dictionaryTerms }
        return model.dictionaryTerms.filter { $0.lowercased().contains(q) }
    }

    private func addNewTerm() {
        let t = newTerm.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        model.addDictionaryTerm?(t)
        newTerm = ""
    }

    private func addCorrection() {
        let heard = newHeard.trimmingCharacters(in: .whitespaces)
        let written = newWritten.trimmingCharacters(in: .whitespaces)
        guard !heard.isEmpty, !written.isEmpty else { return }
        model.addCorrection?(heard, written)
        newHeard = ""; newWritten = ""
    }

    private var dictionaryPane: some View {
        Form {
            if let settings = model.globalSettings {
                Section {
                    HStack {
                        Text("Coming from another dictation app?")
                        Spacer()
                        Button("Import…") { showingImport = true }
                    }
                }
                .sheet(isPresented: $showingImport) {
                    ImportView(settings: settings,
                               onImported: { model.onDictionaryImported?() },
                               onClose: { showingImport = false })
                }
            }
            Section("Add a word or phrase") {
                HStack {
                    TextField("e.g. Kubernetes", text: $newTerm).onSubmit { addNewTerm() }
                    Button("Add") { addNewTerm() }
                        .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Names, brands, or jargon Psyflow should always spell this way — in every profile, "
                     + "for both plain dictation and AI cleanup.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack(spacing: 8) {
                    TextField("When I hear…", text: $newHeard).onSubmit { addCorrection() }
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    TextField("Write…", text: $newWritten).onSubmit { addCorrection() }
                    Button("Add") { addCorrection() }
                        .disabled(newHeard.trimmingCharacters(in: .whitespaces).isEmpty
                                  || newWritten.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(model.corrections, id: \.from) { c in
                    HStack {
                        Text(c.from).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                        Text(c.to)
                        Spacer()
                        Button { model.removeCorrection?(c.from) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove")
                    }
                }
            } header: {
                Text("Corrections")
            } footer: {
                Text("For words Psyflow keeps mishearing, like a short name. Matches whole words, ignoring case.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Your dictionary — \(model.dictionaryTerms.count)") {
                if model.dictionaryTerms.isEmpty {
                    Text("No terms yet.").font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search", text: $dictSearch).textFieldStyle(.plain)
                    }
                    ForEach(filteredTerms, id: \.self) { term in
                        HStack {
                            Text(term)
                            Spacer()
                            Button { model.removeDictionaryTerm?(term) } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove")
                        }
                    }
                    if filteredTerms.isEmpty {
                        Text("No matches for “\(dictSearch)”.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            if !model.dictionarySuggestions.isEmpty {
                Section("Suggested from your dictation") {
                    ForEach(model.dictionarySuggestions, id: \.self) { s in
                        HStack {
                            Text(s)
                            Spacer()
                            Button { model.addDictionaryTerm?(s) } label: {
                                Label("Add", systemImage: "plus.circle.fill")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Text("Psyflow noticed these names/terms in your recent dictations.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Dictionary")
    }
}

// MARK: - Snippets pane

/// Voice snippets. A trigger said alone inserts the saved text verbatim (or opens the link); in a
/// short phrase it expands in place. In longer dictations the words are treated as speech.
private struct SnippetsPane: View {
    @ObservedObject var model: SettingsModel
    @State private var newTrigger = ""
    @State private var newReplacement = ""
    @State private var newOpenURL = false

    private func addNew() {
        let t = newTrigger.trimmingCharacters(in: .whitespaces)
        let r = newReplacement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !r.isEmpty else { return }
        model.addSnippet?(Snippet(trigger: t, replacement: r, openURL: newOpenURL))
        newTrigger = ""; newReplacement = ""; newOpenURL = false
    }

    var body: some View {
        Form {
            Section("New snippet") {
                TextField("Trigger phrase, e.g. “sign off”", text: $newTrigger)
                TextEditor(text: $newReplacement).frame(minHeight: 64).font(.body)
                    .overlay(alignment: .topLeading) {
                        if newReplacement.isEmpty {
                            Text("Text to insert, or a link")
                                .foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                Toggle("Open as a link instead of typing it", isOn: $newOpenURL)
                HStack {
                    Spacer()
                    Button("Add snippet") { addNew() }
                        .disabled(newTrigger.trimmingCharacters(in: .whitespaces).isEmpty
                                  || newReplacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Text("Say just the trigger and the snippet is inserted exactly as saved. Inside a short "
                     + "phrase (“send them my linkedin”) it expands in place; in longer dictation the "
                     + "trigger is left as spoken. In command mode, the snippet becomes the instruction.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Your snippets — \(model.snippets.count)") {
                if model.snippets.isEmpty {
                    Text("No snippets yet. Try one: trigger “sign off” → your email signature.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(model.snippets, id: \.trigger) { snip in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("“\(snip.trigger)”").font(.body.weight(.medium))
                                    if snip.openURL {
                                        Label("opens link", systemImage: "link")
                                            .font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                                    }
                                }
                                Text(snip.replacement)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                            Spacer()
                            Button { model.removeSnippet?(snip.trigger) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove")
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Snippets")
    }
}

// MARK: - Home pane

private struct HomePane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Spacer(minLength: 10)
                Text(stateTitle).font(.title2.weight(.semibold))

                Button { model.toggleRecord?() } label: {
                    ZStack {
                        Circle().fill(recordColor).frame(width: 124, height: 124)
                            .shadow(color: recordColor.opacity(0.4), radius: 14)
                        if model.dictationState == .idle {
                            Image(nsImage: BrandMark.wave(size: 70)).interpolation(.high)
                        } else {
                            Image(systemName: recordIcon).font(.system(size: 44, weight: .medium)).foregroundStyle(.white)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help("Click to start/stop, or use your push-to-talk key")

                Capsule()
                    .fill(Color.red.opacity(model.dictationState == .recording ? 0.9 : 0))
                    .frame(width: 60 + CGFloat(model.level) * 180, height: 6)
                    .animation(.easeOut(duration: 0.08), value: model.level)
                    .opacity(model.dictationState == .recording ? 1 : 0)
                    .frame(height: 6)

                Text(hint).font(.callout).foregroundStyle(.secondary)

                HStack(spacing: 34) {
                    metric(StatFormat.count(model.stats.wordsToday), "Words today")
                    metric(StatFormat.duration(minutes: model.stats.timeSavedMin), "Time saved all time")
                    metric(StatFormat.count(model.stats.streak), "Day streak")
                }
                .padding(.top, 8)
                Text("Profile: \(model.activeProfileName)  ·  AI cleanup: \(ModelTier.displayName(file: model.llmModel))")
                    .font(.caption).foregroundStyle(.secondary)
                Text("\(StatFormat.money(model.stats.costSaved + model.stats.subscriptionSaved)) saved by dictating on your Mac")
                    .font(.caption).foregroundStyle(.secondary)
                if !model.styleSummary.isEmpty {
                    Text(model.styleSummary)
                        .font(.caption).foregroundStyle(.secondary)
                }

                if !model.recent.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recent").font(.headline)
                        ForEach(model.recent.prefix(5)) { item in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "text.quote").foregroundStyle(.tertiary).font(.caption)
                                Text(item.text).lineLimit(2)
                                Spacer()
                                Text(item.app).font(.caption).foregroundStyle(.secondary)
                            }
                            .font(.callout)
                            Divider()
                        }
                    }
                    .frame(maxWidth: 480)
                    .padding(.top, 10)
                }
                Spacer(minLength: 10)
            }
            .padding(36)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Psyflow")
    }

    private var stateTitle: String {
        switch model.dictationState {
        case .idle: return "Ready"
        case .recording: return "Listening…"
        case .processing: return "Transcribing…"
        }
    }
    private var hint: String {
        switch model.dictationState {
        case .idle: return "Hold \(model.hotkeyName) to talk, or click the button, and start speaking."
        case .recording: return "Release your key (or click) to insert."
        case .processing: return "Cleaning up and inserting your text…"
        }
    }
    private var recordIcon: String {
        switch model.dictationState {
        case .idle: return "mic.fill"; case .recording: return "stop.fill"; case .processing: return "waveform"
        }
    }
    private var recordColor: Color {
        switch model.dictationState {
        case .idle: return .accentColor; case .recording: return .red; case .processing: return .gray
        }
    }
    private func metric(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 26, weight: .bold, design: .rounded))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Settings pane (General)

private struct SettingsPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("Shortcut") {
                HStack {
                    Text("Push-to-talk key"); Spacer()
                    Text(model.hotkeyName).foregroundStyle(.secondary)
                    Button("Change…") { model.changeHotkey?() }
                }
                Text("Hold to talk · quick-tap to toggle hands-free · Esc cancels")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Paste last dictation"); Spacer()
                    Text(model.pasteLastShortcut).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Undo AI edit"); Spacer()
                    Text(model.undoAIEditShortcut).foregroundStyle(.secondary)
                }
            }
            Section("Cleanup") {
                Picker("Cleanup", selection: $model.cleanupLevel) {
                    ForEach(CleanupLevel.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: model.cleanupLevel) { _, v in model.applyCleanupLevel?(v) }
                Text(model.cleanupLevel.caption)
                    .font(.caption).foregroundStyle(.secondary)
                Text("A mode with Smart cleanup off (Transcript) always gets raw text.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Behavior") {
                VStack(alignment: .leading) {
                    HStack {
                        Text("Hold threshold"); Spacer()
                        Text(String(format: "%.2fs", model.holdThreshold)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Slider(value: $model.holdThreshold, in: 0.15...0.6, step: 0.05)
                        .onChange(of: model.holdThreshold) { _, v in model.applyHoldThreshold?(v) }
                }
                Toggle("Pause media while dictating", isOn: $model.pauseMedia)
                    .onChange(of: model.pauseMedia) { _, v in model.applyPauseMedia?(v) }
                Toggle("Say “send it” to press Enter", isOn: $model.sendItCommand)
                    .onChange(of: model.sendItCommand) { _, v in model.applySendItCommand?(v) }
                Picker("Press Enter after dictating", selection: $model.autoEnter) {
                    Text("Off").tag(GlobalSettings.AutoEnter.off)
                    Text("In chat apps").tag(GlobalSettings.AutoEnter.chat)
                    Text("Always").tag(GlobalSettings.AutoEnter.always)
                }
                .onChange(of: model.autoEnter) { _, v in model.applyAutoEnter?(v) }
                Toggle("Launch Psyflow at login", isOn: $model.launchAtLogin)
                    .onChange(of: model.launchAtLogin) { _, v in model.applyLaunchAtLogin?(v) }
                Toggle("Play sound effects", isOn: $model.soundEffects)
                    .onChange(of: model.soundEffects) { _, v in model.applySoundEffects?(v) }
                Toggle("Show floating recording overlay", isOn: $model.recordingOverlay)
                    .onChange(of: model.recordingOverlay) { _, v in model.applyRecordingOverlay?(v) }
            }
            Section("Microphone") { MicrophonePriorityView() }
            Section("Writing style") {
                Toggle("Learn my writing style from dictations", isOn: $model.styleLearning)
                    .onChange(of: model.styleLearning) { _, v in model.applyStyleLearning?(v) }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.styleSummary.isEmpty ? "No style card yet." : model.styleSummary)
                        Text(model.styleProgress).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Rebuild now") { model.rebuildStyle?() }
                        .disabled(!model.styleLearning)
                }
                Text("Psyflow periodically relearns how you write per context (texts vs. Slack vs. email) "
                     + "from your own dictations — all on-device. Each profile picks its style preset in "
                     + "Modes; the learned card refines it and powers “Match my voice with AI”.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("AI cleanup model") { ModelSetupView() }
            PrivacySettingsSection(onManageLeaderboard: { model.pane = .leaderboard })
            Section {
                HStack {
                    Image(nsImage: BrandMark.badge(size: 22))
                    Text("Psyflow v\(model.appVersion)")
                    Spacer()
                    Text("Free and open source · runs entirely on your Mac").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }
}
