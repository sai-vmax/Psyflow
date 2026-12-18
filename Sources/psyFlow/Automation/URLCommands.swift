import Foundation

/// Parses `psyflow://` automation URLs. The host is the command; query items carry parameters.
///
///   psyflow://record              — start dictation
///   psyflow://record?mode=email   — pin the "email" profile, then start
///   psyflow://stop                — stop and transcribe
///   psyflow://toggle              — start if idle, otherwise stop and transcribe
///   psyflow://cancel              — abort the current dictation
///   psyflow://mode?key=email      — pin a profile ("auto" returns to by-app selection)
///   psyflow://settings            — open Settings
///   psyflow://dashboard           — open the dashboard
///   psyflow://open?pane=dictionary — open a page of the main window
///   psyflow://setup               — open the setup guide
enum PsyflowURL {
    case record
    case recordMode(String)
    case stop
    case toggle
    case cancel
    case mode(String?)        // nil means auto
    case settings
    case dashboard
    case open(String)
    case setup

    static func parse(_ url: URL) -> PsyflowURL? {
        guard url.scheme?.lowercased() == "psyflow" else { return nil }
        let host = (url.host ?? "").lowercased()
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        func q(_ name: String) -> String? { comps?.queryItems?.first { $0.name == name }?.value }

        switch host {
        case "record", "start":
            if let m = q("mode"), !m.isEmpty { return .recordMode(m) }
            return .record
        case "stop":               return .stop
        case "toggle":             return .toggle
        case "cancel":             return .cancel
        case "settings":           return .settings
        case "dashboard", "stats": return .dashboard
        case "open":               return q("pane").map { .open($0.lowercased()) }
        case "setup":              return .setup
        case "mode":
            let k = (q("key") ?? q("mode"))
            return .mode((k?.lowercased() == "auto" || k == nil) ? nil : k)
        default:
            return nil
        }
    }
}
