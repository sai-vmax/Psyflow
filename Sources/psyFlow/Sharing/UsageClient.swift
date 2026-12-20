import Foundation

/// Builds one day's usage-stats tree (UsageCounters.dailyPayload; the server checks it against
/// community/worker/src/usage-schema.mjs). `UsageClient` adds only the usage ID and the day.
protocol UsageDaySource {
    @MainActor func payload(for day: Date) -> [String: Any]?
}

/// Wraps a function as a source:
/// `ClosureUsageSource { UsageCounters.shared.dailyPayload(for: $0, environment: ...) }`.
struct ClosureUsageSource: UsageDaySource {
    let make: @MainActor (Date) -> [String: Any]?
    func payload(for day: Date) -> [String: Any]? { make(day) }
}

/// Opt-in anonymous usage stats, seen only by the project owner (plus platform-wide totals
/// that never show one person). Off by default.
///
/// While on, at most once an hour and only when something changed, it sends UsageCounters'
/// tree for each local day since the last report (re-sending that day, which may have grown)
/// through today, under a random ID of its own. The server replaces each day, so a repeat
/// changes nothing. Never dictated text, app names, custom mode names, times or the leaderboard name,
/// and its ID is never stored or sent alongside the leaderboard ID.
@MainActor
final class UsageClient: ObservableObject {
    static let shared = UsageClient()

    /// The one plain sentence shown next to the toggle.
    nonisolated static let summary = "Sends counts (words, dictations, features used) and your setup (app and macOS version, chip, settings) to the developer under a random ID, at most once an hour. Never what you say or which apps you use."

    /// A first report reaches back this many days before today.
    nonisolated static let firstReportDays = 1
    nonisolated static let maxBackDays = 7

    enum Keys {
        static let enabled = "usage.enabled"
        static let usageId = "usage.id"
        static let lastSentDay = "usage.lastSentDay"
        static let lastSentAt = "usage.lastSentAt"
        static let lastSentPayload = "usage.lastSentPayload"
        static let pendingDelete = "usage.pendingDelete"
    }

    @Published private(set) var isEnabled: Bool
    @Published private(set) var lastError: String?
    @Published private(set) var busy = false

    let baseURL: String
    var isAvailable: Bool { !baseURL.isEmpty }
    var usageId: String? { defaults.string(forKey: Keys.usageId) }

    private let defaults: UserDefaults
    private let transport: SharingTransport
    private let calendar: Calendar
    private let now: () -> Date
    private var source: UsageDaySource?
    private var timer: Timer?

    init(baseURL: String = SharingServer.baseURL,
         defaults: UserDefaults = .standard,
         transport: SharingTransport = URLSessionTransport(),
         calendar: Calendar = .current,
         now: @escaping () -> Date = Date.init,
         source: UsageDaySource? = nil) {
        self.baseURL = baseURL
        self.defaults = defaults
        self.transport = transport
        self.calendar = calendar
        self.now = now
        self.source = source
        self.isEnabled = !baseURL.isEmpty && defaults.bool(forKey: Keys.enabled)
    }

    /// Call once at launch with UsageCounters as the source. Checks hourly; the first check is
    /// delayed by a random few minutes so it doesn't line up with the leaderboard's requests.
    func attach(source: UsageDaySource) {
        self.source = source
        timer?.invalidate()
        DispatchQueue.main.asyncAfter(deadline: .now() + Double.random(in: 300...3000)) { [weak self] in
            Task { @MainActor in
                await self?.tick()
                self?.timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                    Task { @MainActor in await self?.tick() }
                }
            }
        }
    }

    private func tick() async {
        if defaults.bool(forKey: Keys.pendingDelete) { await deleteServerData() }
        await reportIfDue()
    }

    // MARK: On / off

    func setEnabled(_ on: Bool) async {
        lastError = nil
        if on {
            guard isAvailable, !SecureMode.isOn(in: defaults) else { return }
            if usageId == nil { defaults.set(UUID().uuidString.lowercased(), forKey: Keys.usageId) }
            defaults.removeObject(forKey: Keys.pendingDelete)
            defaults.set(true, forKey: Keys.enabled)
            isEnabled = true
            await reportIfDue()
        } else {
            defaults.set(false, forKey: Keys.enabled)
            isEnabled = false
            guard usageId != nil else { return }
            defaults.set(true, forKey: Keys.pendingDelete)
            await deleteServerData()
        }
    }

    /// Deletes this ID's data on the server; on success forgets the ID. Retried on the hourly
    /// check until it goes through.
    @discardableResult
    func deleteServerData() async -> Bool {
        guard let id = usageId else { defaults.removeObject(forKey: Keys.pendingDelete); return true }
        guard isAvailable else { forget(); return true }
        busy = true
        defer { busy = false }
        do {
            let body = try JSONEncoder().encode(["usageId": id])
            let (status, _) = try await transport.send(method: "DELETE", url: SharingServer.url(baseURL, "/v1/usage"), body: body)
            guard (200..<300).contains(status) || status == 404 else {
                lastError = "Sharing is off. Deleting what was already sent will be retried."
                return false
            }
        } catch {
            lastError = "Sharing is off. Deleting what was already sent will be retried."
            return false
        }
        forget()
        return true
    }

    private func forget() {
        for k in [Keys.usageId, Keys.lastSentDay, Keys.lastSentAt, Keys.lastSentPayload, Keys.pendingDelete] {
            defaults.removeObject(forKey: k)
        }
        lastError = nil
    }

    // MARK: Reports

    /// Each day's tree as a JSON object with "day" added. Days with no dictations are left
    /// out, except today.
    private func days(from start: Date, through today: Date) -> [[String: Any]] {
        guard let source else { return [] }
        var out: [[String: Any]] = []
        var day = start
        while day <= today {
            if var obj = source.payload(for: day), JSONSerialization.isValidJSONObject(obj) {
                let dictations = (obj["usage"] as? [String: Any])?["dictations"] as? Int ?? 0
                if dictations > 0 || day == today {
                    obj["day"] = SharingDay.string(day, calendar: calendar)
                    out.append(obj)
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out
    }

    private func reportObject(usageId: String) -> [String: Any] {
        let today = calendar.startOfDay(for: now())
        let earliest = calendar.date(byAdding: .day, value: -Self.maxBackDays, to: today) ?? today
        var start = calendar.date(byAdding: .day, value: -Self.firstReportDays, to: today) ?? today
        if let last = defaults.string(forKey: Keys.lastSentDay), let d = SharingDay.date(last, calendar: calendar) {
            start = max(d, earliest)
        }
        return ["usageId": usageId, "days": days(from: min(start, today), through: today)]
    }

    nonisolated static func encode(_ object: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    /// The report that would go out now, as sent. Nil until turned on.
    func pendingReport() -> Data? {
        guard let id = usageId else { return nil }
        return Self.encode(reportObject(usageId: id))
    }

    /// Exactly what the next report would contain, today included. Before opting in the ID is a placeholder.
    func previewJSON() -> String {
        let data = Self.encode(reportObject(usageId: usageId ?? "(random ID, created when you turn this on)"))
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// Sends if on, an hour has passed since the last report, and something changed.
    func reportIfDue() async {
        guard isAvailable, isEnabled, !busy, !SecureMode.isOn(in: defaults), let body = pendingReport(),
              let json = String(data: body, encoding: .utf8) else { return }
        if let last = defaults.object(forKey: Keys.lastSentAt) as? Date, now().timeIntervalSince(last) < 3600 { return }
        guard json != defaults.string(forKey: Keys.lastSentPayload) else { return }
        busy = true
        defer { busy = false }
        do {
            let (status, _) = try await transport.send(method: "POST", url: SharingServer.url(baseURL, "/v1/usage"), body: body)
            if (200..<300).contains(status) {
                defaults.set(SharingDay.string(now(), calendar: calendar), forKey: Keys.lastSentDay)
                defaults.set(json, forKey: Keys.lastSentPayload)
                defaults.set(now(), forKey: Keys.lastSentAt)
            } else if status == 429 {
                defaults.set(now(), forKey: Keys.lastSentAt)
            }
        } catch {
            // Offline; the next hourly check tries again.
        }
    }
}
