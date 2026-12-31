import Foundation

struct DayWords: Codable, Equatable {
    var day: String     // yyyy-MM-dd, local calendar
    var words: Int
    var minutesSaved: Double
}

/// An Apple silicon chip as UsageCounters.chip(fromBrand:) reports it: "M3" + "Pro".
struct ChipInfo: Codable, Equatable, Hashable {
    var family: String   // "M1".."M9", or "Apple"
    var tier: String     // "", "Pro", "Max", "Ultra"

    /// "M3 Pro", "M5", "Apple".
    var label: String { tier.isEmpty ? family : "\(family) \(tier)" }

    /// This Mac's chip, using the same detection as usage stats.
    static func current() -> ChipInfo {
        let c = UsageCounters.chip(fromBrand: UsageCounters.Environment.cpuBrand())
        return ChipInfo(family: c.family, tier: c.tier)
    }
}

/// Families (and their tiers) that people on the board show, for the filter menu.
struct ChipFamily: Codable, Equatable, Hashable {
    var family: String
    var tiers: [String]
}

/// A board filter: one family, optionally one tier ("" is the plain chip).
struct ChipFilter: Equatable, Hashable {
    var family: String
    var tier: String?

    var label: String {
        guard let tier else { return family }
        return tier.isEmpty ? "\(family) (base)" : "\(family) \(tier)"
    }

    var query: String {
        var q = "&chip=\(family)"
        if let tier { q += "&tier=\(tier.isEmpty ? "base" : tier)" }
        return q
    }
}

/// One leaderboard report. These are the only fields that leave the Mac for the leaderboard.
/// `chip` is left out entirely when the person hides it.
struct LeaderboardReport: Codable, Equatable {
    var installId: String
    /// Left out on a Mac added to someone's entry: the entry already has the name.
    var displayName: String?
    var appVersion: String
    var days: [DayWords]
    var wpm: Int
    var streak: Int
    var chip: ChipInfo?
    /// Set on the batches that carry the full history after joining.
    var backfill: Bool?
    var backfillComplete: Bool?
}

/// What a profile preview needs: joined or not, the name, the chip badge if shown, and the
/// owner-given badge ("creator") once the server has reported one.
struct LeaderboardProfile: Equatable {
    var joined: Bool
    var displayName: String?
    var chipBadge: String?
    var badge: String? = nil
}

enum LeaderboardSort: String, CaseIterable, Identifiable, Codable {
    case words, wpm, streak, time
    var id: String { rawValue }
    var label: String {
        switch self {
        case .words: return "Total words"
        case .wpm: return "Words per minute"
        case .streak: return "Day streak"
        case .time: return "Time saved"
        }
    }
    var shortLabel: String {
        switch self {
        case .words: return "Words"
        case .wpm: return "Speed"
        case .streak: return "Streak"
        case .time: return "Time saved"
        }
    }
}

enum LeaderboardRange: String, CaseIterable, Identifiable, Codable {
    case today, week, month, year, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .today: return "Today"
        case .week: return "Last 7 days"
        case .month: return "Last 30 days"
        case .year: return "Year to date"
        case .all: return "All time"
        }
    }
    var shortLabel: String {
        switch self {
        case .today: return "Today"
        case .week: return "7 days"
        case .month: return "30 days"
        case .year: return "YTD"
        case .all: return "All time"
        }
    }
    /// Speed and streak need a month or more to mean anything.
    var sorts: [LeaderboardSort] {
        switch self {
        case .today, .week: return [.words, .time]
        case .month, .year, .all: return LeaderboardSort.allCases
        }
    }
}

struct LeaderboardEntry: Codable, Equatable, Identifiable {
    var rank: Int
    var name: String
    var words: Int
    var minutesSaved: Double?
    var wpm: Int
    var streak: Int
    var chip: ChipInfo?
    var badge: String?
    var id: String { name }
}

struct LeaderboardPage: Codable, Equatable {
    var range: LeaderboardRange
    var sort: LeaderboardSort
    var chip: String?
    var tier: String?
    var total: Int
    var entries: [LeaderboardEntry]
    var chips: [ChipFamily]?

    var filter: ChipFilter? { chip.map { ChipFilter(family: $0, tier: tier) } }
}

struct LeaderboardMe: Codable, Equatable {
    var name: String?
    var chip: ChipInfo?
    var badge: String?
    var minutesSaved: Double?
    /// The owner allowed this install's whole history; re-send it while not complete.
    var historyImport: Bool?
    var historyComplete: Bool?
    var rank: Int?
    var total: Int
    var words: Int
    var wpm: Int
    var streak: Int
    var wpmTopPercent: Int?
    /// This Mac was added to someone else's entry.
    var linked: Bool?
    /// Macs on the entry, this one included.
    var macs: Int?
}

/// Words and time saved for one range, every Mac on the entry together.
struct RangeTotals: Codable, Equatable {
    var words: Int
    var minutesSaved: Double
}

/// The entry's figures for the Activity page's "All my Macs" view, as the leaderboard counts them.
struct LeaderboardTotals: Codable, Equatable {
    var macs: Int
    var wpm: Int
    var streak: Int
    var today: RangeTotals
    var week: RangeTotals
    var month: RangeTotals
    var year: RangeTotals
    var all: RangeTotals
}

enum LinkCodeResult: Equatable {
    case code(String, expires: Date)
    case failed(String)
}

enum NameAvailability: Equatable {
    case available
    case taken(suggestion: String?)
    case invalid(String)
    case unknown
}

enum JoinResult: Equatable {
    case joined
    case invalid(String)
    case taken(suggestion: String?)
    case failed(String)
}

/// The opt-in public leaderboard. Off until the person joins under a display name.
///
/// While joined, a couple of minutes after you stop dictating (at most once a minute, and only
/// when something changed), the app sends its word count for each local day since the last
/// report (absolute values, today included), its current speaking speed and its day streak. No text, app names, modes or times.
/// Its random ID is separate from the usage-stats ID and never sent with it.
@MainActor
final class LeaderboardClient: ObservableObject {
    static let shared = LeaderboardClient()

    /// Shown in the join form when there's history the server won't count.
    nonisolated static let joinWindowNotice = "Only your last 30 days of activity will be added to the leaderboard. Anything before that won't count."

    /// The one plain sentence shown wherever joining is offered.
    nonisolated static let summary = "Shares your daily word counts and time saved, speaking speed and day streak under a display name you pick. Never what you say or which apps you use."

    /// Days per request; a longer history goes in several backfill batches.
    nonisolated static let maxDaysPerReport = 400
    /// Days before joining the server keeps (unless the owner allows the whole history).
    nonisolated static let joinWindowDays = 30
    /// Never two ordinary reports closer than this; the server allows one a minute.
    nonisolated static let minReportGap: TimeInterval = 60
    /// A report goes out this long after the last dictation, so a burst of dictations is one report...
    nonisolated static let settleDelay: TimeInterval = 120
    /// ...but no later than this after the first unreported one, during long stretches of dictation.
    nonisolated static let maxReportDelay: TimeInterval = 600
    /// Background check for what dictation doesn't trigger: a new day, a failed send.
    nonisolated static let fallbackInterval: TimeInterval = 900

    enum Keys {
        static let installId = "leaderboard.installId"
        static let displayName = "leaderboard.displayName"
        static let lastReportDay = "leaderboard.lastReportDay"
        static let lastSentPayload = "leaderboard.lastSentPayload"
        static let lastSentAt = "leaderboard.lastSentAt"
        static let removed = "leaderboard.removed"
        static let showChip = "leaderboard.showChip"
        static let badge = "leaderboard.badge"
        /// The full history has been sent since joining (or since the owner asked for it).
        static let backfillDone = "leaderboard.backfillDone"
        /// Last day of the most recent backfill batch, so an interrupted backfill resumes.
        static let backfillCursor = "leaderboard.backfillCursor"
        /// The server asked to wait until then (429).
        static let retryAt = "leaderboard.retryAt"
        /// This Mac was added to another Mac's entry with a code.
        static let linked = "leaderboard.linked"
        /// Macs on the entry, as the server last said.
        static let macs = "leaderboard.macs"
    }

    @Published private(set) var displayName: String?
    @Published private(set) var page: LeaderboardPage?
    @Published private(set) var me: LeaderboardMe?
    @Published private(set) var lastError: String?
    @Published private(set) var busy = false
    @Published private(set) var loading = false
    @Published private(set) var loadFailed = false
    /// The owner took this install off the board.
    @Published private(set) var removed: Bool
    /// Whether reports carry this Mac's chip. On unless the person turns it off.
    @Published private(set) var showChip: Bool
    /// The owner-given badge ("creator"), as last reported by the server.
    @Published private(set) var badge: String?
    /// Chips seen on any board loaded so far, for the filter menu.
    @Published private(set) var knownChips: [ChipFamily] = []
    /// This Mac joined another Mac's entry with a code, so it reports without a name.
    @Published private(set) var linked: Bool
    /// Macs on the entry, this one included.
    @Published private(set) var macs: Int

    /// This Mac's chip, whether or not it's shown.
    let chip: ChipInfo

    let baseURL: String
    var isAvailable: Bool { !baseURL.isEmpty }
    var installId: String? { defaults.string(forKey: Keys.installId) }
    var isJoined: Bool { installId != nil && displayName != nil }

    private let defaults: UserDefaults
    private let transport: SharingTransport
    private let appVersion: String
    private let calendar: Calendar
    private let now: () -> Date
    private var records: () -> [DictationRecord] = { [] }
    private var timer: Timer?
    private var pending: Task<Void, Never>?
    private var firstUnreportedAt: Date?

    init(baseURL: String = SharingServer.baseURL,
         defaults: UserDefaults = .standard,
         transport: SharingTransport = URLSessionTransport(),
         appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0",
         calendar: Calendar = .current,
         now: @escaping () -> Date = Date.init,
         chip: ChipInfo? = nil) {
        self.baseURL = baseURL
        self.defaults = defaults
        self.transport = transport
        self.appVersion = appVersion
        self.calendar = calendar
        self.now = now
        self.chip = chip ?? .current()
        self.displayName = defaults.string(forKey: Keys.displayName)
        self.removed = defaults.bool(forKey: Keys.removed)
        self.showChip = defaults.object(forKey: Keys.showChip) as? Bool ?? true
        self.badge = defaults.string(forKey: Keys.badge)
        self.linked = defaults.bool(forKey: Keys.linked)
        self.macs = max(1, defaults.integer(forKey: Keys.macs))
    }

    private func remember(_ me: LeaderboardMe) {
        defaults.set(me.badge, forKey: Keys.badge)
        badge = me.badge
        if let n = me.macs { defaults.set(n, forKey: Keys.macs); macs = max(1, n) }
        if let l = me.linked { defaults.set(l, forKey: Keys.linked); linked = l }
        // The entry's name, seen from any of its Macs (it moves if the named Mac leaves).
        if let name = me.name, name != displayName { defaults.set(name, forKey: Keys.displayName); displayName = name }
        // The owner allowed the whole history: send it again, once.
        if me.historyImport == true, me.historyComplete == false, defaults.bool(forKey: Keys.backfillDone) {
            defaults.set(false, forKey: Keys.backfillDone)
            defaults.removeObject(forKey: Keys.backfillCursor)
            Task { await reportIfDue() }
        }
    }

    /// For a profile preview (onboarding, Settings).
    var profile: LeaderboardProfile {
        LeaderboardProfile(joined: isJoined, displayName: displayName, chipBadge: isJoined && showChip ? chip.label : nil,
                           badge: isJoined ? badge : nil)
    }

    /// Shows or hides the chip badge. Takes effect with the next update, within a minute.
    func setShowChip(_ on: Bool) async {
        defaults.set(on, forKey: Keys.showChip)
        showChip = on
        await reportIfDue()
    }

    /// Call once at launch. Reports follow dictation (`dictationLogged`), with a check every
    /// 15 minutes for anything else. Sends nothing unless joined.
    func attach(stats: StatsStore) {
        attach { [weak stats] in stats?.records ?? [] }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.fallbackInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.reportIfDue() }
        }
        Task { await reportIfDue() }
    }

    /// After each saved dictation: report once dictation settles, or after `maxReportDelay`
    /// of steady dictation.
    func dictationLogged() {
        guard isJoined, !removed else { return }
        let start = firstUnreportedAt ?? now()
        firstUnreportedAt = start
        let delay = Self.reportDelay(firstUnreported: start, now: now())
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.reportIfDue()
        }
    }

    /// Seconds to wait before reporting: `settleDelay`, cut short so the report goes out no
    /// later than `maxReportDelay` after the first unreported dictation.
    nonisolated static func reportDelay(firstUnreported: Date, now: Date) -> TimeInterval {
        max(0, min(settleDelay, maxReportDelay - now.timeIntervalSince(firstUnreported)))
    }

    /// Before showing the board or the rank: send what's new, so this Mac's row is current.
    func refreshBeforeViewing() async {
        pending?.cancel()
        await reportIfDue()
    }

    func attach(records: @escaping () -> [DictationRecord]) {
        self.records = records
    }

    // MARK: Join and leave

    /// Joins under `rawName`. The random ID is kept only if the server accepts the name.
    func join(name rawName: String, showChip: Bool = true) async -> JoinResult {
        guard isAvailable else { return .failed("The leaderboard isn't open yet.") }
        guard !SecureMode.isOn(in: defaults) else { return .failed("Secure mode is on, so Psyflow doesn't contact the leaderboard.") }
        let name: String
        switch NameFilter.validate(rawName) {
        case .success(let n): name = n
        case .failure(let p): return .invalid(p.message)
        }
        let id = installId ?? UUID().uuidString.lowercased()
        busy = true
        defer { busy = false }
        do {
            let body = try JSONEncoder().encode(["installId": id, "displayName": name])
            let (status, data) = try await transport.send(method: "POST", url: SharingServer.url(baseURL, "/v1/name"), body: body)
            let reply = try? JSONDecoder().decode(NameReply.self, from: data)
            switch status {
            case 200..<300:
                defaults.set(id, forKey: Keys.installId)
                defaults.set(reply?.displayName ?? name, forKey: Keys.displayName)
                displayName = reply?.displayName ?? name
                defaults.set(showChip, forKey: Keys.showChip)
                self.showChip = showChip
                lastError = nil
                busy = false   // let the first report go out now
                await reportIfDue()
                return .joined
            case 409 where reply?.code == "taken":
                return .taken(suggestion: reply?.suggestion)
            case 422:
                let problem = reply?.code.flatMap(NameFilter.Problem.init(rawValue:)) ?? .blocked
                return .invalid(problem.message)
            case 403:
                return .failed("This Mac can't join the leaderboard.")
            default:
                return .failed("Couldn't join right now (\(status)). Try again later.")
            }
        } catch {
            return .failed("Couldn't reach the server. Try again later.")
        }
    }

    /// Local rules first, then the server. Sends only the name, never an ID.
    func checkAvailability(_ rawName: String) async -> NameAvailability {
        let name: String
        switch NameFilter.validate(rawName) {
        case .success(let n): name = n
        case .failure(let p): return .invalid(p.message)
        }
        guard isAvailable else { return .unknown }
        var parts = URLComponents()
        parts.queryItems = [URLQueryItem(name: "name", value: name)]
        do {
            let url = try SharingServer.url(baseURL, "/v1/name/check" + (parts.percentEncodedQuery.map { "?" + $0 } ?? ""))
            let (status, data) = try await transport.send(method: "GET", url: url, body: nil)
            guard (200..<300).contains(status), let reply = try? JSONDecoder().decode(NameCheckReply.self, from: data)
            else { return .unknown }
            if reply.available { return .available }
            if reply.code == "taken" { return .taken(suggestion: reply.suggestion) }
            return .invalid((reply.code.flatMap(NameFilter.Problem.init(rawValue:)) ?? .blocked).message)
        } catch {
            return .unknown
        }
    }

    /// Joins the entry another Mac is on, with the code it shows under Add Another Mac. This Mac's
    /// days are added to that entry; a name it had on its own is given up.
    func link(code rawCode: String) async -> JoinResult {
        guard isAvailable else { return .failed("The leaderboard isn't open yet.") }
        guard !SecureMode.isOn(in: defaults) else { return .failed("Secure mode is on, so Psyflow doesn't contact the leaderboard.") }
        guard let code = Self.normalizedCode(rawCode) else {
            return .invalid("Codes are 8 letters and digits, like K7P2-XQ9M.")
        }
        let id = installId ?? UUID().uuidString.lowercased()
        busy = true
        defer { busy = false }
        do {
            let body = try JSONEncoder().encode(["installId": id, "code": code])
            let (status, data) = try await transport.send(method: "POST", url: SharingServer.url(baseURL, "/v1/link"), body: body)
            let reply = try? JSONDecoder().decode(LinkReply.self, from: data)
            switch status {
            case 200..<300:
                let wasJoined = isJoined
                defaults.set(id, forKey: Keys.installId)
                defaults.set(reply?.displayName, forKey: Keys.displayName)
                displayName = reply?.displayName
                defaults.set(true, forKey: Keys.linked)
                linked = true
                defaults.set(reply?.macs ?? 2, forKey: Keys.macs)
                macs = max(1, reply?.macs ?? 2)
                if !wasJoined { defaults.set(showChip, forKey: Keys.showChip) }
                rankCache = nil
                lastError = nil
                busy = false   // send this Mac's history now
                await reportIfDue()
                return .joined
            case 404:
                return .invalid("That code didn't work. Codes work once, for 10 minutes. Make a new one on your other Mac.")
            case 409 where reply?.code == "full":
                return .failed("That entry already has \(Self.maxMacs) Macs.")
            case 409 where reply?.code == "has_macs":
                return .failed("Other Macs are on this Mac's entry. Remove them from it first.")
            case 403:
                return .failed("This Mac can't join the leaderboard.")
            default:
                return .failed("Couldn't add this Mac right now (\(status)). Try again later.")
            }
        } catch {
            return .failed("Couldn't reach the server. Try again later.")
        }
    }

    /// Most Macs on one entry; the server enforces it.
    nonisolated static let maxMacs = 5

    /// "k7p2 xq9m" -> "K7P2XQ9M", or nil when it can't be a code.
    nonisolated static func normalizedCode(_ raw: String) -> String? {
        let c = raw.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        let allowed = Set("23456789ABCDEFGHJKMNPQRSTUVWXYZ")
        return c.count == 8 && c.allSatisfy(allowed.contains) ? c : nil
    }

    /// A one-time code another Mac can use to join this entry, for 10 minutes.
    func makeLinkCode() async -> LinkCodeResult {
        guard isAvailable, isJoined, let id = installId else { return .failed("Join the leaderboard first.") }
        do {
            let body = try JSONEncoder().encode(["installId": id])
            let (status, data) = try await transport.send(method: "POST", url: SharingServer.url(baseURL, "/v1/link/code"), body: body)
            let reply = try? JSONDecoder().decode(LinkCodeReply.self, from: data)
            switch status {
            case 200..<300:
                guard let code = reply?.code else { return .failed("The server sent no code. Try again.") }
                return .code(code, expires: now().addingTimeInterval(reply?.expiresIn ?? 600))
            case 409:
                return .failed("Your entry already has \(Self.maxMacs) Macs. Remove one first.")
            case 429:
                return .failed("That's a lot of codes for one hour. Try again later.")
            default:
                return .failed("Couldn't make a code right now (\(status)). Try again later.")
            }
        } catch {
            return .failed("Couldn't reach the server. Try again later.")
        }
    }

    /// Every Mac on the entry together, for the Activity page. Nil unless joined with more than
    /// one Mac, or offline.
    func totals() async -> LeaderboardTotals? {
        guard isAvailable, isJoined, !removed, !SecureMode.isOn(in: defaults), let id = installId else { return nil }
        do {
            let url = try SharingServer.url(baseURL, "/v1/me/totals?installId=\(id)")
            let (status, data) = try await transport.send(method: "GET", url: url, body: nil)
            guard (200..<300).contains(status) else { return nil }
            let t = try JSONDecoder().decode(LeaderboardTotals.self, from: data)
            defaults.set(t.macs, forKey: Keys.macs)
            macs = max(1, t.macs)
            return t.macs > 1 ? t : nil
        } catch {
            return nil
        }
    }

    /// Deletes everything the leaderboard holds for this Mac. Local state is cleared only once
    /// the server confirms, so a failed attempt can be retried.
    @discardableResult
    func leave() async -> Bool {
        guard let id = installId else { clearLocal(); return true }
        busy = true
        defer { busy = false }
        do {
            let body = try JSONEncoder().encode(["installId": id])
            let (status, _) = try await transport.send(method: "DELETE", url: SharingServer.url(baseURL, "/v1/me"), body: body)
            guard (200..<300).contains(status) || status == 404 else {
                lastError = "The server didn't confirm (\(status)). Try Leave again."
                return false
            }
        } catch {
            lastError = "Couldn't reach the server. Try Leave again."
            return false
        }
        clearLocal()
        return true
    }

    private func clearLocal() {
        for k in [Keys.installId, Keys.displayName, Keys.lastReportDay, Keys.lastSentPayload, Keys.lastSentAt, Keys.removed,
                  Keys.showChip, Keys.badge, Keys.backfillDone, Keys.backfillCursor, Keys.retryAt, Keys.linked, Keys.macs] {
            defaults.removeObject(forKey: k)
        }
        displayName = nil
        linked = false
        macs = 1
        me = nil
        badge = nil
        rankCache = nil
        removed = false
        lastError = nil
    }

    // MARK: Reports

    /// Absolute words and minutes saved per local day, from `since` (nil: the oldest record)
    /// through today. Days with no words are left out, except today. Minutes saved use the
    /// same rule as the Activity page, to one decimal.
    nonisolated static func days(records: [DictationRecord], since: Date?, now: Date,
                                 calendar: Calendar) -> [DayWords] {
        let today = calendar.startOfDay(for: now)
        var byDay: [Date: [DictationRecord]] = [:]
        for r in records { byDay[calendar.startOfDay(for: r.timestamp), default: []].append(r) }
        let oldest = byDay.keys.min() ?? today
        var day = min(since.map { calendar.startOfDay(for: $0) } ?? oldest, today)
        if day < oldest { day = oldest }

        var out: [DayWords] = []
        while day <= today {
            let recs = byDay[day] ?? []
            let words = recs.reduce(0) { $0 + max(0, $1.words) }
            if words > 0 || day == today {
                let minutes = (StatsStore.timeSaved(recs) * 10).rounded() / 10
                out.append(DayWords(day: SharingDay.string(day, calendar: calendar), words: words, minutesSaved: minutes))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out
    }

    /// True when the history has activity from before the 30 days the server keeps on joining.
    nonisolated static func hasActivityBeforeJoinWindow(records: [DictationRecord], now: Date, calendar: Calendar) -> Bool {
        guard let cutoff = calendar.date(byAdding: .day, value: -joinWindowDays, to: calendar.startOfDay(for: now)) else { return false }
        return records.contains { $0.words > 0 && $0.timestamp < cutoff }
    }

    /// For the join form: show `joinWindowNotice`.
    var showsJoinWindowNotice: Bool {
        Self.hasActivityBeforeJoinWindow(records: records(), now: now(), calendar: calendar)
    }

    /// Words per minute over the last 100 dictations that have words and under 400 s of audio.
    nonisolated static func wpm(records: [DictationRecord]) -> Int { StatsStore.speedWPM(records: records) }

    /// Consecutive days with a dictation, ending today, or yesterday if today has none yet
    /// (the same rule as the dashboard's day streak).
    nonisolated static func streak(records: [DictationRecord], now: Date, calendar: Calendar) -> Int {
        let days = Set(records.map { calendar.startOfDay(for: $0.timestamp) })
        var day = calendar.startOfDay(for: now)
        if !days.contains(day) {
            guard let y = calendar.date(byAdding: .day, value: -1, to: day), days.contains(y) else { return 0 }
            day = y
        }
        var n = 0
        while days.contains(day), let prev = calendar.date(byAdding: .day, value: -1, to: day) {
            n += 1
            day = prev
        }
        return n
    }

    /// This Mac's speaking speed, from local history only. 0 when not known.
    var localWPM: Int { Self.wpm(records: records()) }

    /// The request that would go out now. Nil until joined.
    ///
    /// After joining (and once after updating, for people who joined before), the app sends
    /// its whole history in batches of up to `maxDaysPerReport` days; the server keeps what
    /// its rules allow. After that, each report re-sends the last report's day through today.
    func pendingReport() -> LeaderboardReport? {
        guard let id = installId, let name = displayName else { return nil }
        if !defaults.bool(forKey: Keys.backfillDone) {
            let cursor = defaults.string(forKey: Keys.backfillCursor)
                .flatMap { SharingDay.date($0, calendar: calendar) }
                .flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
            let all = Self.days(records: records(), since: cursor, now: now(), calendar: calendar)
            let batch = Array(all.prefix(Self.maxDaysPerReport))
            return makeReport(installId: id, name: name, withChip: showChip, days: batch,
                              backfill: true, complete: all.count <= Self.maxDaysPerReport)
        }
        let since = defaults.string(forKey: Keys.lastReportDay).flatMap { SharingDay.date($0, calendar: calendar) } ?? now()
        return makeReport(installId: id, name: name, withChip: showChip,
                          days: Self.days(records: records(), since: since, now: now(), calendar: calendar))
    }

    private func makeReport(installId: String, name: String, withChip: Bool, days: [DayWords],
                            backfill: Bool = false, complete: Bool = false) -> LeaderboardReport {
        let recs = records()
        return LeaderboardReport(
            installId: installId, displayName: linked ? nil : name, appVersion: appVersion, days: days,
            wpm: Self.wpm(records: recs),
            streak: Self.streak(records: recs, now: now(), calendar: calendar),
            chip: withChip ? chip : nil,
            backfill: backfill ? true : nil,
            backfillComplete: backfill && complete ? true : nil)
    }

    /// Exactly what the next request would contain. Before joining, that's the first one sent
    /// on joining, with placeholders for the ID and name and `draftShowChip` for the checkbox.
    func previewJSON(draftName: String = "", draftShowChip: Bool = true) -> String {
        if let report = pendingReport() { return SharingJSON.string(report) }
        let name = draftName.trimmingCharacters(in: .whitespaces)
        let all = Self.days(records: records(), since: nil, now: now(), calendar: calendar)
        return SharingJSON.string(makeReport(installId: "(random ID, created when you join)",
                                             name: name.isEmpty ? "(your display name)" : name,
                                             withChip: draftShowChip, days: Array(all.prefix(Self.maxDaysPerReport)),
                                             backfill: true, complete: all.count <= Self.maxDaysPerReport))
    }

    /// Sends what's due: the remaining history batches if any, otherwise a report if something
    /// changed and the last one was at least `minReportGap` ago.
    func reportIfDue() async {
        // Each pass sends one request; a long history takes a few, the server allows them.
        guard !SecureMode.isOn(in: defaults) else { return }
        for _ in 0..<100 {
            guard await sendNext() else { return }
        }
    }

    /// One request. True when another backfill batch should follow right away.
    private func sendNext() async -> Bool {
        guard isAvailable, isJoined, !removed, !busy, let report = pendingReport() else { return false }
        let isBackfill = report.backfill == true
        if let wait = defaults.object(forKey: Keys.retryAt) as? Date, now() < wait { return false }
        if !isBackfill, let last = defaults.object(forKey: Keys.lastSentAt) as? Date,
           now().timeIntervalSince(last) < Self.minReportGap { return false }
        guard let body = try? SharingJSON.encode(report), let json = String(data: body, encoding: .utf8) else { return false }
        if !isBackfill, json == defaults.string(forKey: Keys.lastSentPayload) { firstUnreportedAt = nil; return false }

        busy = true
        defer { busy = false }
        do {
            let (status, data) = try await transport.send(method: "POST", url: SharingServer.url(baseURL, "/v1/report"), body: body)
            switch status {
            case 200..<300:
                lastError = nil
                defaults.removeObject(forKey: Keys.retryAt)
                rankCache = nil
                if isBackfill && report.backfillComplete != true {
                    defaults.set(report.days.last?.day, forKey: Keys.backfillCursor)
                    return true
                }
                defaults.set(SharingDay.string(now(), calendar: calendar), forKey: Keys.lastReportDay)
                defaults.set(now(), forKey: Keys.lastSentAt)
                if isBackfill {
                    defaults.set(true, forKey: Keys.backfillDone)
                    defaults.removeObject(forKey: Keys.backfillCursor)
                    // The backfill covered today too, so the ordinary report as it stands now
                    // counts as sent; the next one goes out when something changes.
                    let next = pendingReport().flatMap { try? SharingJSON.encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
                    defaults.set(next, forKey: Keys.lastSentPayload)
                } else {
                    defaults.set(json, forKey: Keys.lastSentPayload)
                }
                firstUnreportedAt = nil
            case 429:
                // Wait as long as the server says (a minute, or the rest of the hour for an old
                // server or a backfill), then the next dictation or check tries again.
                let reply = try? JSONDecoder().decode(RetryReply.self, from: data)
                let wait = min(3600, max(Self.minReportGap, reply?.retryAfter ?? Self.minReportGap))
                defaults.set(now().addingTimeInterval(wait), forKey: Keys.retryAt)
            case 403:
                defaults.set(true, forKey: Keys.removed)
                removed = true
            case 404 where linked:
                // This Mac was taken off the entry (from here or by the entry going away).
                clearLocal()
            default:
                let reply = try? JSONDecoder().decode(NameReply.self, from: data)
                lastError = reply?.code == "taken"
                    ? "Your name was taken while you were away. Leave and join again with another."
                    : "The last update was refused (\(status))."
            }
        } catch {
            // Offline; the next dictation or check tries again.
        }
        return false
    }

    // MARK: The board

    /// Loads the public board, and this Mac's rank if joined. With a chip filter, ranks are
    /// within that chip.
    func load(range: LeaderboardRange, sort: LeaderboardSort, chip filter: ChipFilter? = nil) async {
        guard isAvailable else { return }
        let sort = range.sorts.contains(sort) ? sort : .words
        let query = "?range=\(range.rawValue)&sort=\(sort.rawValue)" + (filter?.query ?? "")
        loading = true
        defer { loading = false }
        do {
            let (status, data) = try await transport.send(method: "GET", url: SharingServer.url(baseURL, "/v1/leaderboard" + query), body: nil)
            guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
            let loaded = try JSONDecoder().decode(LeaderboardPage.self, from: data)
            page = loaded
            if let chips = loaded.chips, !chips.isEmpty { knownChips = chips }
            loadFailed = false
        } catch {
            loadFailed = true
        }
        guard let id = installId else { me = nil; return }
        do {
            let (status, data) = try await transport.send(method: "GET", url: SharingServer.url(baseURL, "/v1/me" + query + "&installId=\(id)"), body: nil)
            if (200..<300).contains(status) {
                let mine = try JSONDecoder().decode(LeaderboardMe.self, from: data)
                me = mine
                remember(mine)
            }
            if status == 403 { defaults.set(true, forKey: Keys.removed); removed = true }
        } catch {
            // The board still shows without your row.
        }
    }

    private var rankCache: (at: Date, value: (value: String, label: String)?)?

    /// For the Activity page: ("#12", "Last 7 days · Top 10% speed"), from the week board by
    /// words and the all-time speed percentile. Nil when not joined, before the server
    /// exists, or offline. Cached for five minutes.
    func myRankSummary() async -> (value: String, label: String)? {
        guard isAvailable, isJoined, !removed, let id = installId else { return nil }
        if let c = rankCache, now().timeIntervalSince(c.at) < 300 { return c.value }
        do {
            let url = try SharingServer.url(baseURL, "/v1/me?range=week&sort=words&installId=\(id)")
            let (status, data) = try await transport.send(method: "GET", url: url, body: nil)
            guard (200..<300).contains(status) else {
                if status == 403 { defaults.set(true, forKey: Keys.removed); removed = true }
                return nil
            }
            let mine = try JSONDecoder().decode(LeaderboardMe.self, from: data)
            remember(mine)
            var label = LeaderboardRange.week.label
            if let badge = Self.badge(topPercent: mine.wpmTopPercent) { label += " · \(badge) speed" }
            let value: (value: String, label: String)? = mine.name == nil ? nil
                : mine.rank.map { ("#\(StatFormat.count($0))", label) } ?? ("—", label + " · not ranked yet")
            rankCache = (now(), value)
            return value
        } catch {
            return nil
        }
    }

    /// "Top 10%" style badge from a 1-based top percentage. Nil past the top half.
    nonisolated static func badge(topPercent: Int?) -> String? {
        guard let p = topPercent, p > 0 else { return nil }
        for cut in [1, 5, 10, 25, 50] where p <= cut { return "Top \(cut)%" }
        return nil
    }
}

private struct RetryReply: Decodable {
    var retryAfter: Double?
}

private struct NameReply: Decodable {
    var displayName: String?
    var code: String?
    var suggestion: String?
}

private struct LinkReply: Decodable {
    var displayName: String?
    var macs: Int?
    var code: String?
}

private struct LinkCodeReply: Decodable {
    var code: String?
    var expiresIn: Double?
}

private struct NameCheckReply: Decodable {
    var available: Bool
    var code: String?
    var suggestion: String?
}
