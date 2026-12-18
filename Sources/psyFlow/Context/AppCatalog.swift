import Foundation

/// Maps the front app or URL to a short format hint for the kind of text that belongs there. Used to
/// pick a mode and to guide LLM cleanup. URL rules win over app rules.
final class AppCatalog {
    static let shared = AppCatalog()

    private struct Rule { let hint: String }

    // URL substring → hint
    private let urlRules: [(needle: String, hint: String)] = [
        ("mail.google.com",   "email"),
        ("outlook.",          "email"),
        ("web.whatsapp.com",  "casual text message"),
        ("messenger.com",     "casual chat message"),
        ("slack.com",         "concise Slack message"),
        ("discord.com",       "casual Discord message"),
        ("notion.so",         "structured notes"),
        ("github.com",        "technical comment or issue"),
        ("docs.google.com",   "document prose"),
        ("officeapps.live.com", "document prose"),     // Word / Office for the web
        ("linkedin.com",      "professional post"),
        ("x.com",             "short social post"),
        ("twitter.com",       "short social post"),
    ]

    // bundle id → hint
    private let appRules: [String: String] = [
        "com.apple.mail":               "email",
        "com.superhuman.electron":      "email",
        "com.tinyspeck.slackmacgap":    "concise Slack message",
        "com.hnc.Discord":              "casual Discord message",
        "com.apple.MobileSMS":          "casual text message",
        "net.whatsapp.WhatsApp":        "casual text message",
        "com.apple.Notes":              "structured notes",
        "notion.id":                    "structured notes",
        "com.microsoft.VSCode":         "code or technical text (keep symbols, no auto-capitalize)",
        "com.todesktop.230313mzl4w4u92":"code or technical text (keep symbols)",   // Cursor
        "com.apple.dt.Xcode":           "code or technical text (keep symbols)",
        "com.figma.Desktop":            "short UI copy",
        "com.apple.iWork.Pages":        "document prose",
        "com.microsoft.Word":           "document prose",
        "md.obsidian":                  "structured notes",
    ]

    func formatHint(bundleID: String?, url: String?) -> String? {
        if let url = url?.lowercased() {
            for r in urlRules where url.contains(r.needle) { return r.hint }
        }
        if let bid = bundleID, let h = appRules[bid] { return h }
        return nil
    }
}
