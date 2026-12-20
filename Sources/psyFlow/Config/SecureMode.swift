import Foundation

/// Secure mode: one switch for regulated and defense use. While it's on, Psyflow keeps no copy of
/// what you said (no recordings, no dictated text in History or the log), never uses the
/// clipboard, never contacts the Psyflow server (usage stats and leaderboard are off), doesn't
/// check for updates on its own, and only loads models made in the US or an allied country.
///
/// An organization can force it on with a configuration profile that sets `secureMode` to true
/// for com.psyflow.app; the switch is then locked (see docs/MDM.md).
enum SecureMode {
    static let key = "secureMode"
    static let changed = Notification.Name("psyflow.secureModeChanged")

    static func isOn(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    /// True when a configuration profile sets the switch; the app then can't change it.
    static func isManaged(in defaults: UserDefaults = .standard) -> Bool {
        defaults.objectIsForced(forKey: key)
    }

    static func set(_ on: Bool, in defaults: UserDefaults = .standard) {
        guard !isManaged(in: defaults), on != isOn(in: defaults) else { return }
        defaults.set(on, forKey: key)
        Log.info("secure mode → \(on)")
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// Countries whose model makers secure mode accepts: the US, Five Eyes partners, NATO and EU
    /// members, Japan and South Korea. ISO 3166 codes.
    static let alliedOrigins: Set<String> = [
        "US", "CA", "GB", "AU", "NZ",
        "FR", "DE", "NL", "BE", "LU", "IT", "ES", "PT", "IE", "DK", "SE", "FI", "NO", "IS", "PL",
        "CZ", "SK", "HU", "RO", "BG", "HR", "SI", "EE", "LV", "LT", "GR", "AT", "CH",
        "JP", "KR",
    ]

    /// Whether a model from `origin` may load. Unknown origins (files Psyflow didn't ship) never may.
    static func allows(origin: String?) -> Bool {
        guard let origin else { return false }
        return alliedOrigins.contains(origin)
    }

    /// Whether the cleanup model file `name` may load right now.
    static func allowsCleanupModel(file name: String, in defaults: UserDefaults = .standard) -> Bool {
        guard isOn(in: defaults) else { return true }
        return allows(origin: ModelTier.origin(forFile: name))
    }
}
