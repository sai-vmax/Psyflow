import AppKit

/// Keeps a single instance running, since two would both arm the hotkey and dictate twice. A newer
/// instance brings the running one to the front and quits.
///
/// Only the bundled .app is guarded; a bare binary has no bundle ID, so dev runs are never blocked.
enum SingleInstance {
    struct Info: Equatable { let launchDate: Date?; let pid: Int32 }

    /// True if `me` should quit. The oldest instance survives (earliest launch, then lowest pid), so
    /// exactly one stays even when two launch at once.
    static func shouldDefer(me: Info, others: [Info]) -> Bool {
        for o in others {
            let od = o.launchDate ?? .distantFuture
            let md = me.launchDate ?? .distantFuture
            let otherIsPrimary = od != md ? od < md : o.pid < me.pid
            if otherIsPrimary { return true }
        }
        return false
    }

    /// The running instance this process should defer to and activate, or nil to keep running.
    static func existingInstanceToDeferTo() -> NSRunningApplication? {
        let me = NSRunningApplication.current
        guard let bundleID = Bundle.main.bundleIdentifier else { return nil }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != me.processIdentifier }
        guard !others.isEmpty else { return nil }

        let meInfo = Info(launchDate: me.launchDate, pid: me.processIdentifier)
        let othersInfo = others.map { Info(launchDate: $0.launchDate, pid: $0.processIdentifier) }
        guard shouldDefer(me: meInfo, others: othersInfo) else { return nil }

        // Same ordering shouldDefer uses.
        return others.min {
            let ad = $0.launchDate ?? .distantFuture, bd = $1.launchDate ?? .distantFuture
            return ad != bd ? ad < bd : $0.processIdentifier < $1.processIdentifier
        }
    }
}
