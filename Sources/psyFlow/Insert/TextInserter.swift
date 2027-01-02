import AppKit
import ApplicationServices
import Carbon.HIToolbox   // IsSecureEventInputEnabled

/// Inserts text at the cursor without using the clipboard.
///
/// The default path types the text as Unicode keystrokes on the HID event tap, which works in
/// Electron and web inputs. Native Cocoa text fields get a faster Accessibility insert, used only
/// when the focused element is a real native control: Chromium web content reports the same
/// `AXTextField`/`AXTextArea` roles and returns `.success` from a selected-text write that does nothing.
final class TextInserter {

    private var electronCache: [String: Bool] = [:]   // keyed by bundle id

    /// Browsers always get typed input: their editable content is web content where AX insertion
    /// does nothing, and the native address bar accepts keystrokes too.
    private static let browserBundleIDs: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview",
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "com.brave.Browser", "com.brave.Browser.beta",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta",
        "company.thebrowser.Browser",          // Arc
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
    ]

    /// Remote-desktop clients. The target field is on another machine and these clients ignore
    /// synthesized keystrokes, so text goes to the clipboard instead (see `copyForRemoteWindow`).
    /// Find more IDs with `osascript -e 'id of app "…"'`.
    private static let remoteClientBundleIDs: Set<String> = [
        "tv.parsec.www",                 // Parsec
        "com.apple.ScreenSharing",       // macOS Screen Sharing
        "com.apple.RemoteDesktop",       // Apple Remote Desktop
        "com.philandro.anydesk",         // AnyDesk
        "com.p5sys.jump.mac.viewer",     // Jump Desktop
        "com.p5sys.jump.mac.viewer.st",  // Jump Desktop (Mac App Store)
        moonlightBundleID,               // Moonlight
    ]
    private static let moonlightBundleID = "com.moonlight-stream.Moonlight"

    /// Set on synthesized modifier keys so `HotkeyManager` doesn't take them for the push-to-talk key.
    static let syntheticEventTag: Int64 = 0x7073_7946   // 'psyF'

    /// `chatNewlines`: type line breaks as ⌥Return, since a plain Return sends the message in chat apps.
    /// `pressReturn`: press Return once the text is in. Empty text with `pressReturn` just presses it.
    func insert(_ text: String, chatNewlines: Bool = false, pressReturn: Bool = false) {
        guard !text.isEmpty || pressReturn else { return }
        if isRemoteClientFront() {
            if !text.isEmpty { copyForRemoteWindow(text) }
            if frontBundleID == Self.moonlightBundleID {
                DispatchQueue.global(qos: .userInitiated).async {
                    self.pasteInMoonlight(hasText: !text.isEmpty, pressReturn: pressReturn)
                }
            }
            return
        }
        if !text.isEmpty, axInsertTrustworthy(), insertViaAccessibility(text) {
            Log.info("inserted via Accessibility (no clipboard)")
            UsageCounters.shared.insert(.accessibility)
            if pressReturn {
                // Give the app a moment to commit the AX edit before the key arrives.
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.05) {
                    self.postReturn(CGEventSource(stateID: .hidSystemState))
                }
            }
            return
        }
        Log.info("inserting via synthesized keystrokes (HID, no clipboard)")
        if !text.isEmpty { UsageCounters.shared.insert(.keystrokes) }
        DispatchQueue.global(qos: .userInitiated).async {
            let typed = self.typeUnicode(text, chatNewlines: chatNewlines)
            if pressReturn, typed { self.postReturn(CGEventSource(stateID: .hidSystemState)) }
        }
    }

    /// Replaces the clipboard with `text`. Call on main.
    func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    // MARK: - Remote desktop

    private var frontBundleID: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

    func isRemoteClientFront() -> Bool { Self.isRemoteClient(frontBundleID) }

    static func isRemoteClient(_ bundleID: String?) -> Bool {
        bundleID.map(remoteClientBundleIDs.contains) ?? false
    }

    /// Puts the text on the clipboard to be pasted into the remote window with ⌘V.
    ///
    /// A synthesized ⌘V doesn't work either: clients such as Parsec read the keyboard below the
    /// CGEvent layer. The clipboard does sync to the remote machine, so the previous clipboard
    /// contents are replaced on purpose. Call on main.
    private func copyForRemoteWindow(_ text: String) {
        copyToClipboard(text)
        UsageCounters.shared.count(.remoteClipboard); UsageCounters.shared.insert(.clipboard)
        Log.info("copied \(text.utf16.count) UTF-16 units to clipboard for remote window")
    }

    /// Moonlight sends key codes only, so typed text arrives as "aaa", and it doesn't sync the
    /// clipboard. Its ⌃⌥⇧V shortcut types the Mac clipboard on the host.
    private func pasteInMoonlight(hasText: Bool, pressReturn: Bool) {
        if IsSecureEventInputEnabled() {
            Log.warn("Secure Input is active — can't press ⌃⌥⇧V in Moonlight; text is on the clipboard")
            UsageCounters.shared.count(.insertError)
            return
        }
        let src = CGEventSource(stateID: .hidSystemState)
        if hasText {
            for ev in Self.moonlightPasteEvents(src) {
                ev.post(tap: .cghidEventTap)
                usleep(2_500)
            }
            Log.info("pressed ⌃⌥⇧V to type the clipboard through Moonlight")
        }
        guard pressReturn else { return }
        if hasText { usleep(150_000) }   // text and keys are sent separately; let the text land first
        postReturn(src)
    }

    /// ⌃⌥⇧V with the modifiers as their own events, since Moonlight ignores the flags on the V.
    static func moonlightPasteEvents(_ src: CGEventSource?) -> [CGEvent] {
        let control = CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | UInt64(NX_DEVICELCTLKEYMASK))
        let option = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | UInt64(NX_DEVICELALTKEYMASK))
        let shift = CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | UInt64(NX_DEVICELSHIFTKEYMASK))
        let all: CGEventFlags = [control, option, shift]
        let steps: [(key: Int, down: Bool, flags: CGEventFlags)] = [
            (kVK_Control, true, control),
            (kVK_Option, true, [control, option]),
            (kVK_Shift, true, all),
            (kVK_ANSI_V, true, all),
            (kVK_ANSI_V, false, all),
            (kVK_Shift, false, [control, option]),
            (kVK_Option, false, control),
            (kVK_Control, false, []),
        ]
        return steps.compactMap { step in
            guard let ev = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(step.key), keyDown: step.down)
            else { return nil }
            if step.key != kVK_ANSI_V { ev.type = .flagsChanged }
            ev.flags = step.flags
            ev.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
            return ev
        }
    }

    // MARK: - Accessibility insert

    private func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused else { return nil }
        return (focused as! AXUIElement)
    }

    /// True only for a native Cocoa text field or area with a settable selection. Electron apps and
    /// web content report success from an AX write without inserting anything.
    private func axInsertTrustworthy() -> Bool {
        let front = NSWorkspace.shared.frontmostApplication
        if isElectron(front) { return false }
        if let bid = front?.bundleIdentifier, Self.browserBundleIDs.contains(bid) { return false }
        guard let element = focusedElement() else { return false }

        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = (roleRef as? String) ?? ""
        guard role == (kAXTextFieldRole as String) || role == (kAXTextAreaRole as String) else { return false }

        // Chromium maps web <input>/<textarea> to the same roles.
        if isWebContent(element) { return false }

        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success
        else { return false }
        return settable.boolValue
    }

    private func insertViaAccessibility(_ text: String) -> Bool {
        guard let element = focusedElement() else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFTypeRef) == .success
    }

    // MARK: - Focused field

    enum FieldState { case editable, notEditable, unknown }

    private static let textRoles: Set<String> = [
        kAXTextFieldRole as String, kAXTextAreaRole as String, kAXComboBoxRole as String,
    ]
    /// Roles that never take typed text. Anything not listed here or in `textRoles` is `unknown`,
    /// since plenty of apps expose a window or a group even when typing works.
    private static let nonTextRoles: Set<String> = [
        kAXListRole as String, kAXOutlineRole as String, kAXTableRole as String, kAXBrowserRole as String,
        kAXRowRole as String, kAXCellRole as String, kAXButtonRole as String, kAXCheckBoxRole as String,
        kAXRadioButtonRole as String, kAXPopUpButtonRole as String, kAXMenuButtonRole as String,
        kAXSliderRole as String, kAXImageRole as String, kAXStaticTextRole as String, "AXLink",
    ]

    /// Whether the focused element takes text. `unknown` (insert as usual) when Accessibility isn't
    /// granted or the app doesn't say.
    func focusedFieldState() -> FieldState {
        guard AXIsProcessTrusted(), !isRemoteClientFront(), let el = focusedElement() else { return .unknown }
        let role = Self.axString(el, kAXRoleAttribute as String) ?? ""
        if Self.textRoles.contains(role) { return .editable }
        // Web content inside an editable region (contenteditable, designMode) reports this.
        var ancestor: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, "AXEditableAncestor" as CFString, &ancestor) == .success,
           ancestor != nil { return .editable }
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(el, kAXSelectedTextRangeAttribute as CFString, &settable) == .success,
           settable.boolValue { return .editable }
        if Self.nonTextRoles.contains(role) { return .notEditable }
        // A page with nothing focused. Outside browsers a web area can be an editor (Mail compose).
        if role == "AXWebArea", let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           Self.browserBundleIDs.contains(bid) { return .notEditable }
        return .unknown
    }

    /// Up to `maxLength` UTF-16 units just before the cursor (or before the selection). "" at the
    /// start of a field; nil when the app doesn't expose it.
    func textBeforeCursor(maxLength: Int = 64) -> String? {
        guard AXIsProcessTrusted(), let el = focusedElement(), let sel = Self.selectedRange(el) else { return nil }
        let caret = sel.location
        if caret == 0 { return "" }
        let start = max(0, caret - maxLength)
        return Self.string(el, in: CFRange(location: start, length: caret - start))
    }

    /// If the text right before the cursor is `expected`, selects it and inserts `replacement` in its
    /// place. Returns false, changing nothing, when that can't be confirmed through Accessibility.
    func replaceBeforeCursor(_ expected: String, with replacement: String) -> Bool {
        guard !expected.isEmpty, AXIsProcessTrusted(), let el = focusedElement(),
              let sel = Self.selectedRange(el), sel.length == 0 else { return false }
        let len = expected.utf16.count
        guard sel.location >= len else { return false }
        let target = CFRange(location: sel.location - len, length: len)
        guard Self.string(el, in: target) == expected else { return false }

        var r = target
        guard let value = AXValueCreate(.cfRange, &r),
              AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, value) == .success
        else { return false }
        // Some web views report success without moving the selection; typing would then append.
        guard let now = Self.selectedRange(el), now.location == target.location, now.length == target.length else {
            return false
        }
        insert(replacement)
        return true
    }

    private static func axString(_ el: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v as? String
    }

    private static func selectedRange(_ el: AXUIElement) -> CFRange? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(ref as! AXValue, .cfRange, &range), range.location >= 0 else { return nil }
        return range
    }

    /// Text in `range`, from the parameterized attribute or, failing that, from the full value.
    private static func string(_ el: AXUIElement, in range: CFRange) -> String? {
        var r = range
        if let param = AXValueCreate(.cfRange, &r) {
            var out: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString,
                                                          param, &out) == .success,
               let s = out as? String { return s }
        }
        guard let full = axString(el, kAXValueAttribute as String) else { return nil }
        let ns = full as NSString
        guard range.location + range.length <= ns.length else { return nil }
        return ns.substring(with: NSRange(location: range.location, length: range.length))
    }

    // MARK: - Web and Electron detection

    /// True if the app bundle contains `Electron Framework.framework`. Avoids a bundle-id list.
    private func isElectron(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return false }
        let key = app.bundleIdentifier ?? app.bundleURL?.path ?? ""
        if let cached = electronCache[key] { return cached }
        var result = false
        if let bundleURL = app.bundleURL {
            let fw = bundleURL.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
            result = FileManager.default.fileExists(atPath: fw.path)
        }
        electronCache[key] = result
        return result
    }

    /// True if the element is web content: it exposes `AXDOM*` attributes, which native controls
    /// never have, or an ancestor is an `AXWebArea`. The ancestor walk is deep because web DOMs
    /// nest deeply.
    private func isWebContent(_ element: AXUIElement) -> Bool {
        var names: CFArray?
        if AXUIElementCopyAttributeNames(element, &names) == .success,
           let names = names as? [String], names.contains(where: { $0.hasPrefix("AXDOM") }) {
            return true
        }
        var current: AXUIElement? = element
        var depth = 0
        while let el = current, depth < 80 {
            var roleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef) == .success,
               (roleRef as? String) == "AXWebArea" { return true }
            var parentRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &parentRef) == .success,
                  let parentRef else { return false }
            current = (parentRef as! AXUIElement)
            depth += 1
        }
        return false
    }

    // MARK: - Synthesized typing

    /// Returns false when Secure Input blocked typing.
    @discardableResult
    private func typeUnicode(_ text: String, chatNewlines: Bool = false) -> Bool {
        // Secure Input (password fields) blocks synthesized keystrokes; log it instead of failing silently.
        if IsSecureEventInputEnabled() {
            Log.warn("Secure Input is active (password field?) — synthesized keystrokes are blocked; text NOT inserted")
            UsageCounters.shared.count(.insertError)
            return false
        }
        guard !text.isEmpty else { return true }
        let src = CGEventSource(stateID: .hidSystemState)
        // Web and Electron fields drop a literal "\n" keystroke, so send a real Return between lines.
        let lines = text.components(separatedBy: "\n")
        for (idx, line) in lines.enumerated() {
            typeRun(line, src)
            if idx < lines.count - 1 { postReturn(src, withOption: chatNewlines) }
        }
        Log.info("typed \(text.utf16.count) UTF-16 units (\(lines.count) line(s)) via synthesized keystrokes (HID tap)")
        return true
    }

    /// Types one line as Unicode keystrokes in small chunks.
    private func typeRun(_ text: String, _ src: CGEventSource?) {
        let units = Array(text.utf16)
        let chunkSize = 8
        var i = 0
        while i < units.count {
            var end = min(i + chunkSize, units.count)
            // Don't split a surrogate pair across two events.
            if end < units.count, (0xD800...0xDBFF).contains(units[end - 1]) { end += 1 }
            let slice = Array(units[i ..< end])
            for keyDown in [true, false] {
                guard let ev = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: keyDown) else { continue }
                ev.flags = []   // ignore a still-held hotkey modifier
                var buf = slice
                ev.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: &buf)
                ev.post(tap: .cghidEventTap)   // Chromium and Electron only honor the HID tap
            }
            i = end
            usleep(2_500)   // lets slower editor input handlers keep up
        }
    }

    /// Posts Return (virtual key 0x24).
    private func postReturn(_ src: CGEventSource?, withOption: Bool = false) {
        for keyDown in [true, false] {
            guard let ev = CGEvent(keyboardEventSource: src, virtualKey: 0x24, keyDown: keyDown) else { continue }
            ev.flags = withOption ? .maskAlternate : []   // ⌥Return: newline without sending in chat apps
            ev.post(tap: .cghidEventTap)
        }
        usleep(3_000)
    }
}
