import AppKit
import Carbon.HIToolbox

/// A system-wide key combo such as ⌃⌥V, registered with `RegisterEventHotKey`. Unlike the
/// push-to-talk event tap this needs no Accessibility permission. The combo is taken from every
/// other app while registered.
final class GlobalShortcut {
    let keyCode: UInt32
    let modifiers: UInt32   // Carbon flags: controlKey, optionKey, cmdKey, shiftKey
    private let action: () -> Void
    private let id: UInt32
    private var ref: EventHotKeyRef?

    private static var registered: [UInt32: GlobalShortcut] = [:]   // main thread only
    private static var nextID: UInt32 = 1
    private static var handler: EventHandlerRef?
    private static let signature: OSType = 0x7073_7946   // 'psyF'

    /// ⌃⌥V: insert the last dictation again.
    static let pasteLastDefault = (keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey))
    /// ⌃⌥Z: put back the text from before the LLM edit.
    static let undoAIEditDefault = (keyCode: UInt32(kVK_ANSI_Z), modifiers: UInt32(controlKey | optionKey))

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping () -> Void) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.action = action
        self.id = Self.nextID
        Self.nextID += 1
    }

    /// Registers the combo. Returns false if another app already holds it.
    @discardableResult
    func register() -> Bool {
        guard ref == nil else { return true }
        Self.installHandler()
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else {
            Log.warn("shortcut \(displayName) unavailable (status \(status))")
            ref = nil
            return false
        }
        Self.registered[id] = self
        Log.info("shortcut \(displayName) registered")
        return true
    }

    func unregister() {
        guard let ref else { return }
        UnregisterEventHotKey(ref)
        self.ref = nil
        Self.registered[id] = nil
    }

    deinit { if let ref { UnregisterEventHotKey(ref) } }

    /// For menus and Settings, e.g. "⌃⌥V".
    var displayName: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + Self.keyLabel(keyCode)
    }

    /// Key equivalent and modifier mask for an NSMenuItem showing the same combo.
    var menuKeyEquivalent: String { Self.keyLabel(keyCode).lowercased() }
    var menuModifierMask: NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { m.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { m.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { m.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { m.insert(.command) }
        return m
    }

    private static let letterKeys: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E",
        kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J",
        kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O",
        kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y",
        kVK_ANSI_Z: "Z",
    ]

    /// US-layout label for a letter key.
    private static func keyLabel(_ code: UInt32) -> String { letterKeys[Int(code)] ?? "key \(code)" }

    /// Runs the action once the combo's modifiers are up, so text typed by the action isn't read as
    /// ⌃⌥ shortcuts by apps that look at the live keyboard state. Gives up waiting after a second.
    private func fireAfterRelease(deadline: Date = Date().addingTimeInterval(1)) {
        let held = NSEvent.modifierFlags.intersection([.control, .option, .command, .shift])
        if held.isEmpty || Date() > deadline {
            action()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            self?.fireAfterRelease(deadline: deadline)
        }
    }

    private static func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hk)
            guard status == noErr, hk.signature == GlobalShortcut.signature else { return OSStatus(eventNotHandledErr) }
            GlobalShortcut.registered[hk.id]?.fireAfterRelease()
            return noErr
        }, 1, &spec, nil, &handler)
    }
}
