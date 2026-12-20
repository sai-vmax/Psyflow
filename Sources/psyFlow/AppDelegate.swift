import AppKit
import AVFoundation
import Carbon   // kInternetEventClass / kAEGetURL / keyDirectObject (AppleEvent constants)

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBar: StatusBarController!
    private let dictation = DictationController()
    private let hotkey = HotkeyManager()
    private let cohere = CohereTranscriber()
    private let hud = RecordingHUD()
    private let updater = Updater()
    private var pasteLastShortcut: GlobalShortcut?
    private var undoAIEditShortcut: GlobalShortcut?
    private var armTimer: Timer?
    private var appModel: SettingsModel?     // shared view-model for the main window (strong ref)
    private var llama: LlamaCppCleanup?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // If another instance is running, bring it forward and quit; two instances would both arm the
        // hotkey and both play cues. Runs before any other setup so this instance touches nothing.
        if let existing = SingleInstance.existingInstanceToDeferTo() {
            Log.warn("another Psyflow instance (pid \(existing.processIdentifier)) already running — activating it and quitting this one")
            existing.activate(options: [.activateAllWindows])
            NSApp.terminate(nil)
            return
        }

        if UserDefaults.standard.bool(forKey: UsageCounters.runningKey) {
            Log.warn("previous session ended without a clean quit (crash, force quit or power loss)")
        }
        UsageCounters.shared.markLaunch()   // flags a crash if the last run didn't exit cleanly
        statusBar = StatusBarController(controller: dictation)
        updater.start()
        statusBar.updater = updater

        // psyflow:// automation URLs.
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))

        // Fan dictation state and mic level out to the menu bar, the HUD and the main window.
        dictation.onStateChange = { [weak self] state in
            guard let self else { return }
            self.statusBar.update(for: state)
            if self.overlayEnabled { self.hud.update(for: state) }
            self.appModel?.dictationState = state
            self.appModel?.activeProfileName = self.activeProfileName()
        }
        dictation.onLevel = { [weak self] level in
            guard let self else { return }
            if self.overlayEnabled { self.hud.setLevel(level) }
            self.appModel?.level = level
        }
        dictation.onAccepted = { [weak self] in self?.statusBar.signalAccepted() }
        // A milestone style rebuild finished: show a menu-bar note and refresh the style status lines.
        dictation.onStyleLearned = { [weak self] totalWords in
            guard let self else { return }
            self.statusBar.setStatus("✨ Writing style updated — learned from \(totalWords.formatted()) words")
            self.appModel?.styleSummary = self.dictation.styleSummaryText
            self.appModel?.styleProgress = self.dictation.styleProgressText
        }
        // StatsStore isn't observable, so refresh the history lists by hand, as showMain() does.
        dictation.onDictationLogged = { [weak self] in
            guard let self else { return }
            self.appModel?.stats  = StatsWindow.snapshot(from: self.dictation.stats)
            self.appModel?.recent = self.appModel?.stats.history ?? []
            LeaderboardClient.shared.dictationLogged()
        }

        // Cohere Transcribe runs in-process; load status goes to the menu bar.
        dictation.transcriber = cohere
        cohere.onStatus = { [weak self] s in
            DispatchQueue.main.async {
                self?.statusBar.setStatus(s)
                OnboardingWindow.shared.noteSpeechStatus(s)
            }
        }
        cohere.preload()

        // Optional LLM cleanup, available only when a llama.cpp binary and GGUF model are installed.
        // The server starts lazily and stays warm.
        llama = LlamaCppCleanup.makeDefault()
        dictation.llmCleanup = llama
        ModelManager.shared.onActiveModelChange = { [weak self] in self?.reloadLLM() }
        // Secure mode changes which models may load, stops sharing and update checks.
        NotificationCenter.default.addObserver(forName: SecureMode.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySecureMode() }
        }

        // Restore the saved input device before building the model so Settings shows it.
        dictation.restorePreferredMic()

        // Built after the LLM is resolved so the model name is available.
        dictation.onNotice = { [weak self] msg in self?.showNotice(msg) }
        let p = GlobalShortcut.pasteLastDefault
        pasteLastShortcut = GlobalShortcut(keyCode: p.keyCode, modifiers: p.modifiers) { [weak self] in self?.dictation.pasteLastDictation() }
        pasteLastShortcut?.register()
        let u = GlobalShortcut.undoAIEditDefault
        undoAIEditShortcut = GlobalShortcut(keyCode: u.keyCode, modifiers: u.modifiers) { [weak self] in self?.dictation.undoAIEdit() }
        undoAIEditShortcut?.register()
        LeaderboardClient.shared.attach(stats: dictation.stats)
        UsageClient.shared.attach(source: ClosureUsageSource { [weak dictation] day in
            guard let d = dictation else { return nil }
            return UsageCounters.shared.dailyPayload(for: day, environment: .live(settings: d.globalSettings,
                                                                                   modes: d.modes, records: d.stats.records))
        })
        appModel = buildModel()

        hotkey.onStart = { [weak self] in self?.dictation.startRecording() }
        hotkey.onStopAndProcess = { [weak self] in self?.dictation.stopAndProcess() }
        hotkey.onCancel = { [weak self] in self?.dictation.cancel() }

        statusBar.hotkeyName = hotkey.currentKeyName
        statusBar.onSetHotkey = { [weak self] in self?.hotkey.startLearning() }
        statusBar.onOpenSettings = { [weak self] in self?.openSettings() }
        statusBar.onOpenDashboard = { [weak self] in self?.showMain(pane: .activity) }
        statusBar.onOpenModes = { [weak self] in self?.showMain(pane: .modes) }
        hotkey.onLearned = { [weak self] name in
            DispatchQueue.main.async {
                self?.statusBar.hotkeyName = name
                self?.appModel?.hotkeyName = name
                self?.statusBar.setStatus("PTT key set: \(name)")
            }
        }

        // Setup asks for the permissions itself, one at a time; otherwise ask here.
        statusBar.onShowOnboarding = { [weak self] in self?.showOnboarding(from: .welcome, repair: false) }
        let onboardingShown = maybeShowOnboarding()
        if !onboardingShown {
            AudioRecorder.requestMicAccess { granted in
                if !granted { Log.warn("microphone permission not granted") }
            }
        }

        // Without Accessibility access, prompt once and keep polling until it is granted.
        if !onboardingShown { hotkey.promptForAccessibility() }
        if !hotkey.start() {
            armTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] t in
                guard let self else { t.invalidate(); return }
                if self.hotkey.start() { t.invalidate(); self.armTimer = nil }
            }
        }

        // Enable launch at login on first run only, so turning it off later sticks.
        if !UserDefaults.standard.bool(forKey: "didConfigureAutostart") {
            LoginItem.setEnabled(true)
            UserDefaults.standard.set(true, forKey: "didConfigureAutostart")
            Log.info("auto-start on login enabled (first run)")
        }

        if !onboardingShown { showMain(pane: .home) }

        Log.info("Psyflow launched — log file at \(Log.fileURL.path)")
    }

    /// Reopens the main window when the Dock icon is clicked.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain(pane: appModel?.pane ?? .home)
        return true
    }

    /// Secure mode switched: reload the cleanup model under the origin rule, stop update checks,
    /// and turn sharing off (leaving the leaderboard deletes what it holds).
    @MainActor private func applySecureMode() {
        reloadLLM()
        updater.applySecureMode()
        guard SecureMode.isOn() else { return }
        Task { @MainActor in
            if UsageClient.shared.isEnabled { await UsageClient.shared.setEnabled(false) }
            if LeaderboardClient.shared.profile.joined { _ = await LeaderboardClient.shared.leave() }
        }
    }

    /// Picks up a model downloaded or chosen in Settings without a relaunch.
    private func reloadLLM() {
        guard let binary = LlamaServer.defaultBinary(), let model = LlamaCppCleanup.allowedDefaultModel() else {
            llama?.server.shutdown()
            llama = nil
            dictation.llmCleanup = nil
            return
        }
        if let llama, llama.server.binaryURL == binary {
            llama.server.switchModel(to: model)
        } else {
            llama?.server.shutdown()
            llama = LlamaCppCleanup(server: LlamaServer(binary: binary, model: model))
            dictation.llmCleanup = llama
            Log.info("LLM cleanup available: \(model.lastPathComponent)")
        }
    }

    private func activeProfileName() -> String {
        if let key = dictation.modes.manualSelection, let m = dictation.modes.mode(forKey: key) { return m.name }
        return "Auto (by app)"
    }

    /// Whether the floating waveform HUD shows while recording. Off by default.
    private var overlayEnabled: Bool { UserDefaults.standard.bool(forKey: "recordingOverlayEnabled") }

    /// Refreshes the shared model and brings the main window forward at `pane`.
    private func showMain(pane: MainPane) {
        let m = appModel ?? buildModel()
        appModel = m
        m.stats = StatsWindow.snapshot(from: dictation.stats)
        m.recent = m.stats.history          // already most-recent-first
        m.profiles = dictation.modes.modes
        m.activeProfileName = activeProfileName()
        m.dictationState = dictation.state
        m.cleanupLevel = dictation.globalSettings.cleanupLevel
        m.sendItCommand = dictation.globalSettings.sendItCommand
        m.recordingOverlay = overlayEnabled
        m.styleSummary = dictation.styleSummaryText
        m.styleProgress = dictation.styleProgressText
        m.styleLearning = dictation.styleCards.learningEnabled
        m.snippets = dictation.globalSettings.snippets
        refreshDictionary()
        m.pane = pane
        MainWindow.shared.show(model: m)
    }

    /// Recomputes dictionary terms and suggestions on the shared model.
    private func refreshDictionary() {
        guard let m = appModel else { return }
        let terms = dictation.globalSettings.vocabulary
        m.dictionaryTerms = terms
        m.corrections = dictation.globalSettings.replacements
        m.globalVocabulary = terms.joined(separator: ", ")
        m.dictionarySuggestions = DictionarySuggester.candidates(from: dictation.stats.records, existing: terms)
    }

    // MARK: Onboarding

    /// Shows setup on first launch, or at Permissions when one went missing. Returns whether it showed.
    private func maybeShowOnboarding() -> Bool {
        let progress = OnboardingProgress()
        let gs = dictation.globalSettings
        let hasData = !dictation.stats.records.isEmpty || !gs.vocabulary.isEmpty
            || !gs.replacements.isEmpty || !gs.snippets.isEmpty
        switch OnboardingLaunch.decide(completed: progress.completed,
                                       micGranted: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                                       axGranted: hotkey.isTrusted(),
                                       hasExistingData: hasData,
                                       savedStep: progress.savedStep) {
        case .none:
            return false
        case .markCompleted:
            progress.markCompleted()
            return false
        case .show(let step, let repair):
            showOnboarding(from: step, repair: repair)
            return true
        }
    }

    private func showOnboarding(from step: OnboardingStep, repair: Bool) {
        if OnboardingWindow.shared.isOpen { OnboardingWindow.shared.bringForward(); return }
        let progress = OnboardingProgress()
        if step == .welcome && !repair { progress.restart() }
        let hooks = OnboardingHooks(
            isTrusted: { [weak self] in self?.hotkey.isTrusted() ?? false },
            promptAccessibility: { [weak self] in self?.hotkey.promptForAccessibility() },
            armHotkey: { [weak self] in _ = self?.hotkey.start() },
            hotkeyName: { [weak self] in self?.hotkey.currentKeyName ?? "" },
            learnHotkey: { [weak self] in self?.hotkey.startLearning() },
            speechReady: { [weak self] in self?.cohere.isReady ?? false },
            loadSpeech: { [weak self] in self?.cohere.preload() },
            settings: dictation.globalSettings,
            onImported: { [weak self] in self?.appModel?.onDictionaryImported?() },
            finish: { [weak self] in
                OnboardingWindow.shared.finish()
                _ = self?.hotkey.start()
                self?.showMain(pane: .home)
            },
            closedEarly: { [weak self] in self?.showMain(pane: .home) })
        let model = OnboardingModel(start: step, repair: repair, hooks: hooks, progress: progress,
                                    speechStatus: OnboardingWindow.shared.speechStatus)
        OnboardingWindow.shared.show(model: model)
    }

    /// Best guess at what started the quit, for the log: a ⌘Q, the menu, or the system.
    private static func quitReason() -> String {
        if let e = NSApp.currentEvent {
            if e.type == .keyDown, e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "q" {
                return "⌘Q in \(NSApp.keyWindow?.title ?? "no window")"
            }
            if e.type == .leftMouseUp || e.type == .leftMouseDown { return "menu or button click" }
        }
        if let reply = NSAppleEventManager.shared().currentAppleEvent,
           reply.eventID == kAEQuitApplication {
            return "quit request from another app or the system"
        }
        return "other"
    }

    private func showNotice(_ message: String) {
        statusBar.setStatus(message)
        hud.showNotice(message)
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.info("Psyflow quitting (\(Self.quitReason()))")
        dictation.cancel()        // stops any recording and resumes paused media
        hotkey.stop()
        pasteLastShortcut?.unregister()
        undoAIEditShortcut?.unregister()
        llama?.server.shutdown()
        UsageCounters.shared.markCleanExit()
        Log.flush()
    }

    // MARK: psyflow:// URL automation

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let str = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: str), let cmd = PsyflowURL.parse(url) else { return }
        Log.info("psyflow:// command → \(str)")
        DispatchQueue.main.async { self.dispatch(cmd) }
    }

    private func dispatch(_ cmd: PsyflowURL) {
        switch cmd {
        case .record:            dictation.startRecording()
        case .recordMode(let k): dictation.modes.setManual(k); dictation.startRecording()
        case .stop:              dictation.stopAndProcess()
        case .toggle:            dictation.toggle()
        case .cancel:            dictation.cancel()
        case .mode(let k):       dictation.modes.setManual(k)
        case .settings:          showMain(pane: .settings)
        case .dashboard:         showMain(pane: .activity)
        case .open(let name):    if let p = MainPane(rawValue: name) { showMain(pane: p) }
        case .setup:             showOnboarding(from: .welcome, repair: false)
        }
    }

    // MARK: Settings window

    private func openSettings() { showMain(pane: .settings) }

    /// Builds the shared view model and wires its callbacks to the app components.
    private func buildModel() -> SettingsModel {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let model = SettingsModel(
            hotkeyName: hotkey.currentKeyName,
            holdThreshold: hotkey.holdThreshold,
            pauseMedia: dictation.pauseMediaEnabled,
            launchAtLogin: LoginItem.isEnabled,
            soundEffects: SoundEffects.shared.enabled,
            selectedMicID: dictation.preferredMicID,
            globalVocabulary: dictation.globalSettings.vocabulary.joined(separator: ", "),
            mics: MicrophoneManager.inputDevices(),
            profiles: dictation.modes.modes,
            stats: StatsWindow.snapshot(from: dictation.stats),
            appVersion: version,
            llmModel: llama?.server.modelURL.lastPathComponent)

        model.changeHotkey = { [weak self] in
            self?.hotkey.startLearning()
            let a = NSAlert()
            a.messageText = "Set Push-to-Talk Key"
            a.informativeText = "Press and hold the key you want to use for Psyflow now (e.g. Right ⌘, Right ⌥, fn). It binds to the next modifier key you press."
            a.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
        }
        model.applyHoldThreshold = { [weak self] v in self?.hotkey.holdThreshold = v }
        model.applyPauseMedia = { [weak self] v in self?.dictation.pauseMediaEnabled = v }
        model.applyLaunchAtLogin = { LoginItem.setEnabled($0) }
        model.applySoundEffects = { SoundEffects.shared.enabled = $0 }
        model.applyMic = { [weak self] id in
            self?.dictation.preferredMicID = id
            Log.info("input device set via Settings")
        }
        model.applyGlobalVocabulary = { [weak self] terms in self?.dictation.globalSettings.setVocabulary(terms) }
        model.addDictionaryTerm = { [weak self] t in self?.dictation.globalSettings.addTerm(t); self?.refreshDictionary() }
        model.removeDictionaryTerm = { [weak self] t in self?.dictation.globalSettings.removeTerm(t); self?.refreshDictionary() }
        model.addCorrection = { [weak self] heard, written in
            guard let self else { return }
            let gs = self.dictation.globalSettings
            var reps = gs.replacements.filter { $0.from.caseInsensitiveCompare(heard) != .orderedSame }
            reps.append(Replacement(from: heard, to: written))
            gs.setReplacements(reps)
            self.refreshDictionary()
        }
        model.removeCorrection = { [weak self] heard in
            guard let self else { return }
            let gs = self.dictation.globalSettings
            gs.setReplacements(gs.replacements.filter { $0.from.caseInsensitiveCompare(heard) != .orderedSame })
            self.refreshDictionary()
        }
        model.snippets = dictation.globalSettings.snippets
        model.addSnippet = { [weak self] s in
            self?.dictation.globalSettings.addSnippet(s)
            self?.appModel?.snippets = self?.dictation.globalSettings.snippets ?? []
        }
        model.removeSnippet = { [weak self] trigger in
            self?.dictation.globalSettings.removeSnippet(trigger: trigger)
            self?.appModel?.snippets = self?.dictation.globalSettings.snippets ?? []
        }
        model.cleanupLevel = dictation.globalSettings.cleanupLevel
        model.globalSettings = dictation.globalSettings
        model.onDictionaryImported = { [weak self] in
            guard let self else { return }
            self.appModel?.dictionaryTerms = self.dictation.globalSettings.vocabulary
            self.appModel?.snippets = self.dictation.globalSettings.snippets
        }
        model.applyCleanupLevel = { [weak self] in self?.dictation.globalSettings.setCleanupLevel($0) }
        model.sendItCommand = dictation.globalSettings.sendItCommand
        model.applySendItCommand = { [weak self] in self?.dictation.globalSettings.setSendItCommand($0) }
        model.autoEnter = dictation.globalSettings.autoEnter
        model.applyAutoEnter = { [weak self] in self?.dictation.globalSettings.setAutoEnter($0) }
        model.pasteLastShortcut = pasteLastShortcut?.displayName ?? "⌃⌥V"
        model.undoAIEditShortcut = undoAIEditShortcut?.displayName ?? "⌃⌥Z"
        model.recordingOverlay = overlayEnabled
        model.applyRecordingOverlay = { [weak self] on in
            UserDefaults.standard.set(on, forKey: "recordingOverlayEnabled")
            if !on { self?.hud.update(for: .idle) }   // hide immediately
        }
        model.styleSummary = dictation.styleSummaryText
        model.styleProgress = dictation.styleProgressText
        model.styleLearning = dictation.styleCards.learningEnabled
        model.applyStyleLearning = { [weak self] on in self?.dictation.styleCards.setLearningEnabled(on) }
        model.rebuildStyle = { [weak self] in self?.dictation.maybeLearnStyle(force: true) }
        model.openProfilesFolder = {
            let dir = ModeStore.supportDir.appendingPathComponent("modes")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            NSWorkspace.shared.open(dir)
        }
        model.reloadProfiles = { [weak self] in
            self?.dictation.modes.reload()
            self?.appModel?.profiles = self?.dictation.modes.modes ?? []
        }
        model.onSaveMode = { [weak self] mode in
            self?.dictation.modes.save(mode)
            self?.appModel?.profiles = self?.dictation.modes.modes ?? []
        }
        model.onDeleteMode = { [weak self] key in
            self?.dictation.modes.delete(key: key)
            self?.appModel?.profiles = self?.dictation.modes.modes ?? []
        }
        model.toggleRecord = { [weak self] in self?.dictation.toggle() }
        return model
    }
}
