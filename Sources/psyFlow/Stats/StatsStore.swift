import Foundation

struct DictationRecord: Codable {
    var timestamp: Date
    var appBundleID: String?
    var appName: String?
    var modeKey: String
    var words: Int
    var characters: Int
    var audioSeconds: Double
    var processingSeconds: Double
    // Fields below are optional so older records still decode.
    var text: String?
    var audioPath: String?     // WAV path relative to the support dir
    var snippet: Bool?         // snippet expansion or URL; excluded from style learning
}

/// Append-only dictation history in a JSONL file, plus the aggregates shown on the dashboard.
final class StatsStore {
    static let typingWPM = 40.0   // baseline typing speed for "time saved"
    /// Subscription cost avoided: each calendar month with a week above a typical free tier adds
    /// one month of a typical paid dictation plan (billed yearly).
    static let paidPlanMonthlyUSD = 12.0
    static let freeTierWordsPerWeek = 2_000

    private let fileURL: URL
    private(set) var records: [DictationRecord] = []

    /// `fileURL` defaults to history.jsonl in the support dir; tests pass a temp file.
    init(fileURL: URL? = nil) {
        let dir = ModeStore.supportDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? dir.appendingPathComponent("history.jsonl")
        load()
    }

    func record(_ r: DictationRecord) {
        records.append(r)
        guard let line = try? JSONEncoder.iso.encode(r), let s = String(data: line, encoding: .utf8),
              let data = (s + "\n").data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            // Never fall back to write(to:) here; it would overwrite the history.
            if let fh = try? FileHandle(forWritingTo: fileURL) {
                fh.seekToEndOfFile(); fh.write(data); try? fh.close()
            } else {
                Log.warn("history append failed (existing file not writable) — record kept in memory only")
            }
        } else {
            try? data.write(to: fileURL)
        }
    }

    private func load() {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
        for line in text.split(separator: "\n") {
            if let d = line.data(using: .utf8), let r = try? JSONDecoder.iso.decode(DictationRecord.self, from: d) {
                records.append(r)
            }
        }
    }

    /// Newest first.
    func recent(_ limit: Int = 200) -> [DictationRecord] { Array(records.suffix(limit).reversed()) }

    // MARK: Aggregates

    var totalWords: Int { records.reduce(0) { $0 + $1.words } }
    var totalAudioSeconds: Double { records.reduce(0) { $0 + $1.audioSeconds } }

    /// Assumed cloud API price per million output tokens, for the "cost saved" estimate.
    static let cloudPricePerMTokens = 30.0

    /// Rough count of tokens processed on-device, at about 4 characters per token.
    var localTokens: Int { Self.localTokens(records) }
    static func localTokens(_ recs: [DictationRecord]) -> Int { recs.reduce(0) { $0 + max(1, $1.characters / 4) } }

    var estimatedCostSaved: Double { Self.costSaved(tokens: localTokens) }
    static func costSaved(tokens: Int) -> Double { Double(tokens) / 1_000_000.0 * cloudPricePerMTokens }

    /// All-time minutes saved versus typing at `typingWPM`, minus time spent speaking, added
    /// up day by day like the leaderboard.
    var timeSavedMinutes: Double { Self.timeSavedByDay(records) }

    var timeSavedMinutesToday: Double {
        let start = Calendar.current.startOfDay(for: Date())
        return Self.timeSaved(records.filter { $0.timestamp >= start })
    }

    /// Months (year*12+month) in which some Monday-to-Sunday week ending in that month went over the
    /// free-tier word count.
    var paidMonths: Set<Int> {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        var weekWords: [Date: Int] = [:]
        for r in records {
            guard let start = cal.dateInterval(of: .weekOfYear, for: r.timestamp)?.start else { continue }
            weekWords[start, default: 0] += r.words
        }
        var months = Set<Int>()
        for (start, words) in weekWords where words > Self.freeTierWordsPerWeek {
            let end = cal.date(byAdding: .day, value: 6, to: start) ?? start
            let c = cal.dateComponents([.year, .month], from: end)
            months.insert((c.year ?? 0) * 12 + (c.month ?? 0))
        }
        return months
    }

    var subscriptionSavedUSD: Double { Double(paidMonths.count) * Self.paidPlanMonthlyUSD }

    func timeSavedMinutes(since: Date) -> Double { Self.timeSavedByDay(records.filter { $0.timestamp >= since }) }

    /// One day's (or one batch's) minutes saved. Never below zero.
    static func timeSaved(_ recs: [DictationRecord]) -> Double {
        let words = recs.reduce(0) { $0 + $1.words }
        let audio = recs.reduce(0) { $0 + $1.audioSeconds }
        return max(0, Double(words) / typingWPM - audio / 60.0)
    }

    /// Minutes saved per local day, each day floored at zero, then added up: the same total the
    /// leaderboard gets from its daily figures. (Floored once over a long span, a day of slow
    /// speech would eat into other days' savings.)
    static func timeSavedByDay(_ recs: [DictationRecord], calendar: Calendar = .current) -> Double {
        Dictionary(grouping: recs) { calendar.startOfDay(for: $0.timestamp) }.values.reduce(0) { $0 + timeSaved($1) }
    }

    func words(since: Date) -> Int { records.filter { $0.timestamp >= since }.reduce(0) { $0 + $1.words } }

    var wordsToday: Int {
        words(since: Calendar.current.startOfDay(for: Date()))
    }

    /// Words per minute of recorded audio.
    /// Speaking speed, the same everywhere (Activity, Home, leaderboard): words per minute of
    /// recording over the last 100 dictations that have words and run under 400 s. Snippet
    /// expansions are left out, since a short trigger inserts a long template.
    var averageWPM: Double { Double(Self.speedWPM(records: records)) }

    static func speedWPM(records: [DictationRecord]) -> Int {
        let recent = records.filter { $0.words > 0 && $0.audioSeconds > 0 && $0.audioSeconds < 400 && $0.snippet != true }
            .suffix(100)
        let words = recent.reduce(0) { $0 + $1.words }
        let minutes = recent.reduce(0.0) { $0 + $1.audioSeconds } / 60
        return minutes > 0 ? Int((Double(words) / minutes).rounded()) : 0
    }
    static func wpm(words: Int, audioSeconds: Double) -> Double {
        let mins = audioSeconds / 60.0
        return mins > 0 ? Double(words) / mins : 0
    }

    func wordsByApp() -> [(app: String, words: Int)] {
        var map: [String: Int] = [:]
        for r in records { map[r.appName ?? r.appBundleID ?? "Unknown", default: 0] += r.words }
        return map.map { ($0.key, $0.value) }.sorted { $0.words > $1.words }
    }

    /// Consecutive days with a dictation, ending today or yesterday.
    var currentStreakDays: Int {
        let cal = Calendar.current
        let days = Set(records.map { cal.startOfDay(for: $0.timestamp) })
        guard !days.isEmpty else { return 0 }
        var streak = 0
        var day = cal.startOfDay(for: Date())
        if !days.contains(day) { day = cal.date(byAdding: .day, value: -1, to: day)! ; if !days.contains(day) { return 0 } }
        while days.contains(day) { streak += 1; day = cal.date(byAdding: .day, value: -1, to: day)! }
        return streak
    }
}

extension JSONEncoder { static let iso: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }() }
extension JSONDecoder { static let iso: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }() }
