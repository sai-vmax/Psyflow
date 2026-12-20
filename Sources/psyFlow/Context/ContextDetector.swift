import AppKit

/// Where the dictation is going: front app, browser URL and focused field. Used to pick the
/// profile and to give the LLM a formatting hint.
struct DictationContext {
    var appBundleID: String?
    var appName: String?
    var url: String?            // active tab URL when the front app is a supported browser
    var formatHint: String?     // e.g. "email", "a chat message"
    var fieldRole: String?      // AX role of the focused element
    var fieldLabel: String?     // first of the field's title, description, placeholder
    var selection: String?      // selected text when dictation started
    var codeIdentifiers: [String] = []   // code mode: identifiers visible in the focused editor
}

final class ContextDetector {

    /// AppleScript that returns the active tab URL, by browser bundle ID.
    private static let browserScripts: [String: String] = [
        "com.apple.Safari":        "tell application \"Safari\" to return URL of front document",
        "com.google.Chrome":       "tell application \"Google Chrome\" to return URL of active tab of front window",
        "com.google.Chrome.beta":  "tell application \"Google Chrome Beta\" to return URL of active tab of front window",
        "com.brave.Browser":       "tell application \"Brave Browser\" to return URL of active tab of front window",
        "com.microsoft.edgemac":   "tell application \"Microsoft Edge\" to return URL of active tab of front window",
        "company.thebrowser.Browser": "tell application \"Arc\" to return URL of active tab of front window",
    ]

    func current() -> DictationContext {
        var ctx = DictationContext()
        if let app = NSWorkspace.shared.frontmostApplication {
            ctx.appBundleID = app.bundleIdentifier
            ctx.appName = app.localizedName
        }
        if let bid = ctx.appBundleID, let script = Self.browserScripts[bid] {
            ctx.url = Self.runAppleScript(script)
        }

        // The focused field's role and label often say more about the text than the app does.
        let field = focusedFieldInfo()
        ctx.fieldRole = field.role
        ctx.fieldLabel = field.label
        if field.role != nil || field.label != nil {
            Log.info("field: role=\(field.role ?? "?") label=\(field.label ?? "-")")
        }

        ctx.formatHint = Self.resolveHint(
            fieldHint: Self.fieldHint(role: field.role, label: field.label),
            catalogHint: AppCatalog.shared.formatHint(bundleID: ctx.appBundleID, url: ctx.url))
        return ctx
    }

    /// The field hint wins over the app/URL catalog hint, except that the generic "a chat message"
    /// guess never overrides an email context (webmail compose bodies are labeled "Message Body").
    static func resolveHint(fieldHint: String?, catalogHint: String?) -> String? {
        if catalogHint == "email", fieldHint == "a chat message" { return catalogHint }
        return fieldHint ?? catalogHint
    }

    private func focusedFieldInfo() -> (role: String?, label: String?) {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused else { return (nil, nil) }
        let el = focused as! AXUIElement
        let role = Self.axString(el, kAXRoleAttribute as String)
        let label = Self.axString(el, kAXTitleAttribute as String)
            ?? Self.axString(el, kAXDescriptionAttribute as String)
            ?? Self.axString(el, kAXPlaceholderValueAttribute as String)
        return (role, label)
    }

    private static func axString(_ el: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        if let s = v as? String, !s.isEmpty { return s }
        return nil
    }

    /// Maps a recognizable field label to a hint about the kind of text.
    private static func fieldHint(role: String?, label: String?) -> String? {
        guard let label = label?.lowercased(), !label.isEmpty else { return nil }
        if label.contains("search") || label.contains("find")        { return "short search query" }
        if label.contains("subject")                                  { return "email subject line" }
        if label.contains("url") || label.contains("address bar")     { return "a URL" }
        if label.contains("message") || label.contains("reply")
            || label.contains("comment") || label.contains("chat")    { return "a chat message" }
        if label.contains("password")                                 { return nil } // never reformat
        return nil
    }

    /// All text in the focused element (an editor's visible document, for example), capped.
    /// VS Code-based editors expose it only with "Screen Reader Optimized" turned on.
    func focusedText(maxCharacters: Int = 300_000) -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element as! AXUIElement, kAXValueAttribute as CFString, &value) == .success,
              let s = value as? String, !s.isEmpty else { return nil }
        return s.count > maxCharacters ? String(s.prefix(maxCharacters)) : s
    }

    /// Selected text in the focused element, if the app exposes it through Accessibility.
    func selectedText() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused else { return nil }
        var value: CFTypeRef?
        let el = element as! AXUIElement
        if AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &value) == .success,
           let s = value as? String, !s.isEmpty { return s }
        return nil
    }

    private static func runAppleScript(_ source: String) -> String? {
        var err: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return nil }
        let out = script.executeAndReturnError(&err)
        if let err = err { Log.warn("AppleScript: \(err[NSAppleScript.errorMessage] ?? "?")"); return nil }
        let s = out.stringValue
        return (s?.isEmpty == false) ? s : nil
    }
}
