import AppKit
import AVFoundation
import FluidAudio
import SwiftUI

/// What setup needs from the rest of the app.
struct OnboardingHooks {
    var isTrusted: () -> Bool
    var promptAccessibility: () -> Void
    var armHotkey: () -> Void
    var hotkeyName: () -> String
    var learnHotkey: () -> Void
    var speechReady: () -> Bool
    var loadSpeech: () -> Void
    var settings: GlobalSettings
    var onImported: () -> Void
    /// "Start dictating" on the last step. Setup is already marked done.
    var finish: () -> Void
    /// The window was closed before the end. Progress is kept.
    var closedEarly: () -> Void
}

/// State for the setup window: the current step, live permission status and the speech model.
final class OnboardingModel: ObservableObject {
    @Published private(set) var step: OnboardingStep
    @Published private(set) var forward = true
    let steps: [OnboardingStep]
    /// Setup was done before and a permission went missing; only Permissions is shown.
    let repair: Bool

    @Published private(set) var micStatus: AVAuthorizationStatus
    @Published private(set) var axGranted: Bool
    @Published private(set) var systemAudio: SystemAudioPermission.Status
    @Published private(set) var axNeedsRelaunch = false
    @Published private(set) var hotkeyName: String
    @Published private(set) var learningKey = false
    @Published private(set) var speech: SpeechModelState = .loading
    @Published var practiceFocused = false

    @Published var imported: ImportTally { didSet { progress.imported = imported } }
    @Published var skippedCleanup: Bool { didSet { progress.skippedCleanup = skippedCleanup } }
    /// nil until the first scan finishes. Kept here so Back and Continue don't rescan.
    @Published var importPreviews: [DictationImporter.ImportPreview]?
    @Published var importStatus: [String: String] = [:]

    let hooks: OnboardingHooks
    let progress: OnboardingProgress
    private var axRequestedAt: Date?
    private var lastSpeechStatus: String?
    private var timer: Timer?
    private var activeObserver: NSObjectProtocol?

    var micGranted: Bool { micStatus == .authorized }

    init(start: OnboardingStep, repair: Bool, hooks: OnboardingHooks,
         progress: OnboardingProgress = OnboardingProgress(), speechStatus: String? = nil) {
        self.steps = repair ? [.permissions] : OnboardingStep.allCases
        self.step = repair ? .permissions : start
        self.repair = repair
        self.hooks = hooks
        self.progress = progress
        self.lastSpeechStatus = speechStatus
        self.micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        self.axGranted = hooks.isTrusted()
        self.systemAudio = SystemAudioPermission.status()
        self.hotkeyName = hooks.hotkeyName()
        self.imported = progress.imported
        self.skippedCleanup = progress.skippedCleanup
        if !repair { progress.savedStep = step }
        updateSpeech()
    }

    // MARK: Lifecycle

    func start() {
        if !hooks.speechReady() { hooks.loadSpeech() }   // no-op while a load is running
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.returnedToApp()
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
        activeObserver = nil
    }

    func refresh() {
        micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        let trusted = hooks.isTrusted()
        if trusted && !axGranted { hooks.armHotkey() }
        axGranted = trusted
        if trusted { axNeedsRelaunch = false }
        systemAudio = SystemAudioPermission.status()
        let name = hooks.hotkeyName()
        if name != hotkeyName { hotkeyName = name; learningKey = false }
        updateSpeech()
    }

    /// Coming back from System Settings without Accessibility registering usually means macOS
    /// needs the app restarted, or an old entry in the list points at a previous build.
    private func returnedToApp() {
        refresh()
        if let t = axRequestedAt, Date().timeIntervalSince(t) > 3, !axGranted { axNeedsRelaunch = true }
    }

    func noteSpeechStatus(_ status: String) {
        lastSpeechStatus = status
        updateSpeech()
    }

    private func updateSpeech() {
        guard speech != .ready else { return }   // stays ready even if the model idles out later
        speech = .derive(ready: hooks.speechReady(), lastStatus: lastSpeechStatus, cached: SpeechModelFiles.cached)
    }

    // MARK: Navigation

    var canGoBack: Bool { !repair && step != steps.first }
    var isLast: Bool { step == steps.last }
    var canContinue: Bool { step.canContinue(micGranted: micGranted, axGranted: axGranted, speech: speech) }
    var stepNumber: Int { (steps.firstIndex(of: step) ?? 0) }

    func next() {
        guard canContinue else { return }
        if isLast { finish(); return }
        go(to: steps[stepNumber + 1], forward: true)
    }

    func back() {
        guard canGoBack else { return }
        go(to: steps[stepNumber - 1], forward: false)
    }

    /// Sets the direction first, then changes step on the next pass so the outgoing view
    /// picks up the right transition.
    private func go(to target: OnboardingStep, forward: Bool) {
        self.forward = forward
        practiceFocused = false
        if !repair { progress.savedStep = target }
        DispatchQueue.main.async {
            withAnimation(.smooth(duration: 0.32)) { self.step = target }
        }
    }

    private func finish() {
        stop()
        progress.markCompleted()
        hooks.finish()
    }

    // MARK: Actions

    func requestMic() {
        if micStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { [weak self] in self?.refresh() }
            }
        } else {
            SystemSettingsPane.open(.microphone)
        }
    }

    func requestAccessibility() {
        axRequestedAt = Date()
        hooks.promptAccessibility()
        SystemSettingsPane.open(.accessibility)
    }

    func requestSystemAudio() {
        let asked = systemAudio == .unknown && SystemAudioPermission.request { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        if !asked { SystemSettingsPane.open(.systemAudio) }
    }

    func learnKey() {
        learningKey = true
        hooks.learnHotkey()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.learningKey = false }
    }

    /// Quits and opens the app again, back on this step.
    func relaunch() {
        if !repair { progress.savedStep = step }
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        do { try p.run() } catch { Log.warn("relaunch failed: \(error.localizedDescription)"); return }
        NSApp.terminate(nil)
    }

    /// Only a real app bundle can be reopened.
    var canRelaunch: Bool { Bundle.main.bundleURL.pathExtension == "app" }
}

/// The setup window. One at a time; reopening brings the open one forward.
final class OnboardingWindow: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindow()
    private var window: NSWindow?
    private(set) var model: OnboardingModel?
    private var finishing = false
    /// The speech engine's latest status, kept so a window opened later knows about a failure.
    private(set) var speechStatus: String?

    var isOpen: Bool { window?.isVisible == true && model != nil }

    func show(model: OnboardingModel) {
        if isOpen { bringForward(); return }
        self.model = model
        finishing = false
        let host = NSHostingController(rootView: OnboardingView(model: model))
        host.sizingOptions = []
        let w = window ?? SetupWindow(contentRect: NSRect(origin: .zero, size: OnboardingView.size),
                                      styleMask: [.titled, .closable, .miniaturizable],
                                      backing: .buffered, defer: false)
        w.contentViewController = host
        w.setContentSize(OnboardingView.size)
        w.title = "Set Up Psyflow"
        w.isReleasedWhenClosed = false
        w.delegate = self
        if window == nil { w.center() }
        window = w
        model.start()
        bringForward()
    }

    /// Closes after the last step, without the closed-early callback.
    func finish() {
        finishing = true
        window?.close()
    }

    func noteSpeechStatus(_ status: String) {
        speechStatus = status
        model?.noteSpeechStatus(status)
    }

    func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        let m = model
        model = nil
        m?.stop()
        if !finishing { m?.hooks.closedEarly() }
        finishing = false
    }
}

/// Esc does nothing here; setup only ends from its last step or the close button.
private final class SetupWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) {}
}

/// The speech model files on disk, as `CohereTranscriber` downloads them.
enum SpeechModelFiles {
    static let approxBytes: Int64 = 585_000_000

    static var cached: Bool {
        let dir = MLModelConfigurationUtils.defaultModelsDirectory()
            .appendingPathComponent(CohereAsrConfig.Model.transcribe2Nano.repo.folderName)
        return FileManager.default.fileExists(atPath: dir.path)
    }
}

enum SystemSettingsPane: String {
    case microphone = "Privacy_Microphone"
    case accessibility = "Privacy_Accessibility"
    case systemAudio = "Privacy_ScreenCapture"   // "Screen & System Audio Recording"

    static func open(_ pane: SystemSettingsPane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// System Audio Recording (macOS 14.4+), used to tell whether media is really playing before
/// pausing it. There's no public call to read or request it, so this goes through TCC directly and
/// reports `.unknown` if those calls aren't there.
/// System Audio Recording has no public API to check or request. macOS asks by itself the first time
/// Psyflow listens for playing audio, so setup only offers a shortcut to the Settings page.
enum SystemAudioPermission {
    enum Status { case granted, denied, unknown }

    static var isSupported: Bool {
        if #available(macOS 14.4, *) { return true }
        return false
    }

    static func status() -> Status { .unknown }

    /// Always false: there is no public prompt, so the caller opens System Settings instead.
    @discardableResult
    static func request(_ done: @escaping (Bool) -> Void) -> Bool { false }
}
