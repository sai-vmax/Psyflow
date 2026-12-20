import AppKit
import Sparkle

/// Sparkle updates from the appcast at SUFeedURL (Info.plist).
///
/// Scheduled checks follow SUEnableAutomaticChecks and SUScheduledCheckInterval. Builds without a
/// real SUPublicEDKey (bare SwiftPM runs, local .app builds before the key is set) never start
/// Sparkle, so they don't check, prompt, or fail signature validation.
@MainActor
final class Updater: NSObject, NSMenuItemValidation {
    nonisolated static let placeholderKey = "REPLACE_WITH_PUBLIC_ED_KEY"

    private var controller: SPUStandardUpdaterController?

    // Nonisolated so it can be a stored property of AppDelegate. Sparkle is created in start().
    nonisolated override init() { super.init() }

    var isEnabled: Bool { controller != nil }

    /// Starts Sparkle if this bundle carries a public key. Safe to call more than once.
    func start(bundle: Bundle = .main) {
        guard controller == nil else { return }
        guard Self.isConfigured(bundle.infoDictionary) else {
            Log.info("updates off: no SUPublicEDKey in this build")
            return
        }
        guard !SecureMode.isOn() else {
            Log.info("updates off: secure mode")
            return
        }
        controller = SPUStandardUpdaterController(startingUpdater: true,
                                                  updaterDelegate: nil,
                                                  userDriverDelegate: nil)
    }

    /// Turning Secure mode on stops scheduled checks for the rest of this run; off restarts them.
    func applySecureMode() {
        if SecureMode.isOn() {
            controller?.updater.automaticallyChecksForUpdates = false
        } else if controller == nil {
            start()
        } else {
            controller?.updater.automaticallyChecksForUpdates = true
        }
    }

    /// User-initiated check. Shows the update window, or "you're up to date".
    @objc func checkForUpdates(_ sender: Any?) {
        controller?.checkForUpdates(sender)
    }

    /// "Check for Updates…" for the status menu, or nil when updates are off.
    func menuItem() -> NSMenuItem? {
        guard isEnabled, !SecureMode.isOn() else { return nil }
        let item = NSMenuItem(title: "Check for Updates…",
                              action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        item.target = self
        return item
    }

    // Greys the item out while a check is already running.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard menuItem.action == #selector(checkForUpdates(_:)) else { return true }
        return controller?.updater.canCheckForUpdates ?? false
    }

    nonisolated static func isConfigured(_ info: [String: Any]?) -> Bool {
        guard let key = info?["SUPublicEDKey"] as? String else { return false }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != placeholderKey
    }
}
