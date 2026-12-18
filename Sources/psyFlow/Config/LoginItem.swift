import Foundation
import ServiceManagement

/// Launch at login through SMAppService (macOS 13+), registering the main app with no helper bundle.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    static func setEnabled(_ on: Bool) -> Bool {
        do {
            if on {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            }
            Log.info("launch at login → \(on)")
            return true
        } catch {
            Log.warn("launch-at-login change failed: \(error.localizedDescription)")
            return false
        }
    }
}
