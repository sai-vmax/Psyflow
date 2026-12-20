import AppKit
import CoreAudio
import ApplicationServices

/// The menu-bar icon and its menu. The menu is rebuilt on open so the mic list and stats stay current.
final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let controller: DictationController
    private let menu = NSMenu()
    private var engineStatus = "Starting speech engine…"
    var hotkeyName = "Right ⌥"
    var onSetHotkey: (() -> Void)?
    var onOpenDashboard: (() -> Void)?
    var onOpenModes: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onShowOnboarding: (() -> Void)?
    var updater: Updater?

    init(controller: DictationController) {
        self.controller = controller
        super.init()
        setIcon(for: .idle)
        menu.delegate = self
        statusItem.menu = menu
    }

    private var greenRevert: DispatchWorkItem?

    /// Shows the dictation state in the menu-bar icon.
    func update(for state: DictationController.State) {
        greenRevert?.cancel(); greenRevert = nil   // a new state cancels a pending "accepted" flash
        setIcon(for: state)
    }

    /// Briefly turns the icon green to confirm an insert, then returns to idle. With the HUD off by
    /// default this is the main confirmation.
    func signalAccepted() {
        greenRevert?.cancel()
        statusItem.button?.contentTintColor = nil
        statusItem.button?.image = BrandMark.menuBarColored(.systemGreen)
        let work = DispatchWorkItem { [weak self] in self?.setIcon(for: .idle) }
        greenRevert = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    /// Sets the engine status line shown in the menu and tooltip.
    func setStatus(_ s: String) {
        engineStatus = s
        statusItem.button?.toolTip = "Psyflow — \(s)"
    }

    private func setIcon(for state: DictationController.State) {
        guard let button = statusItem.button else { return }
        button.contentTintColor = nil   // color is baked into the image
        switch state {
        case .idle:       button.image = BrandMark.menuBar()                       // template, follows bar tint
        case .recording:  button.image = BrandMark.menuBarColored(.systemRed)
        case .processing: button.image = BrandMark.menuBarColored(.systemYellow)
        }
        button.toolTip = "Psyflow — \(engineStatus)"
    }

    // MARK: NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        addDisabled("Psyflow")
        if SecureMode.isOn() { addDisabled(SecureMode.isManaged() ? "🔒 Secure mode (set by your organization)" : "🔒 Secure mode") }
        addDisabled("Hold \(hotkeyName) to talk · tap to toggle")
        addDisabled(engineStatus)
        if !AXIsProcessTrusted() {
            menu.addItem(item("⚠️ Grant Accessibility (required) →", #selector(openAccessibilitySettings)))
        }
        menu.addItem(.separator())

        // Profile picker
        addDisabled("Profile")
        let auto = item("Auto (by app)", #selector(selectAuto))
        auto.state = (controller.modes.manualSelection == nil) ? .on : .off
        menu.addItem(auto)
        for mode in controller.modes.modes {
            let it = item(mode.name, #selector(selectMode(_:)))
            it.representedObject = mode.key
            it.state = (controller.modes.manualSelection == mode.key) ? .on : .off
            menu.addItem(it)
        }
        menu.addItem(.separator())

        // Microphone picker
        let micMenu = NSMenu()
        let def = item("System Default", #selector(selectMic(_:)), menu: micMenu)
        def.representedObject = nil
        def.state = (controller.preferredMicID == nil) ? .on : .off
        micMenu.addItem(def)
        micMenu.addItem(.separator())
        for dev in MicrophoneManager.inputDevices() {
            let it = item(dev.name, #selector(selectMic(_:)), menu: micMenu)
            it.representedObject = NSNumber(value: dev.id)
            it.state = (controller.preferredMicID == dev.id) ? .on : .off
            micMenu.addItem(it)
        }
        let micRoot = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        micRoot.submenu = micMenu
        menu.addItem(micRoot)
        menu.addItem(.separator())

        // Stats / dashboard
        addDisabled("Today: \(StatFormat.count(controller.stats.wordsToday)) words · "
                    + "\(StatFormat.duration(minutes: controller.stats.timeSavedMinutesToday)) saved")
        let paste = item("Paste Last Dictation", #selector(pasteLast), key: "v")
        paste.keyEquivalentModifierMask = [.control, .option]
        menu.addItem(paste)
        let undo = item("Undo AI Edit", #selector(undoAIEdit), key: "z")
        undo.keyEquivalentModifierMask = [.control, .option]
        menu.addItem(undo)
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(openSettings), key: ","))
        menu.addItem(item("Dashboard…", #selector(openStats)))
        menu.addItem(item("Set Push-to-Talk Key…  (now: \(hotkeyName))", #selector(setHotkey)))
        menu.addItem(item("Modes…", #selector(openProfiles)))
        menu.addItem(item("Setup Guide…", #selector(showOnboarding)))
        if let it = updater?.menuItem() { menu.addItem(it) }
        menu.addItem(.separator())
        menu.addItem(item("Quit Psyflow", #selector(quit), key: "q"))
    }

    // MARK: Helpers

    private func addDisabled(_ title: String) {
        let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        it.isEnabled = false
        menu.addItem(it)
    }

    private func item(_ title: String, _ action: Selector, key: String = "", menu owner: NSMenu? = nil) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
        it.target = self
        return it
    }

    // MARK: Actions

    @objc private func selectAuto() { controller.modes.setManual(nil) }
    @objc private func selectMode(_ sender: NSMenuItem) { controller.modes.setManual(sender.representedObject as? String) }
    @objc private func selectMic(_ sender: NSMenuItem) {
        if let n = sender.representedObject as? NSNumber { controller.preferredMicID = AudioDeviceID(n.uint32Value) }
        else { controller.preferredMicID = nil }
        Log.info("input device set to \(sender.title)")
    }
    @objc private func openSettings() { onOpenSettings?() }
    @objc private func pasteLast() { controller.pasteLastDictation() }
    @objc private func undoAIEdit() { controller.undoAIEdit() }
    @objc private func showOnboarding() { onShowOnboarding?() }
    @objc private func openStats() { onOpenDashboard?() }
    @objc private func setHotkey() {
        onSetHotkey?()
        let a = NSAlert()
        a.messageText = "Set Push-to-Talk Key"
        a.informativeText = "Press and hold the key you want to use for Psyflow now (e.g. Right ⌘, Right ⌥, fn…). It binds to the next modifier key you press."
        a.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func openProfiles() { onOpenModes?() }
    @objc private func quit() { NSApplication.shared.terminate(nil) }
}
