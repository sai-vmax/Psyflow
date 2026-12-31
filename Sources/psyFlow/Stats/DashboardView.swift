import SwiftUI
import AppKit
import AVFoundation

/// Stats snapshot taken when the dashboard opens, so SwiftUI doesn't observe the store.
struct StatsSnapshot {
    var wordsToday = 0
    var wordsWeek = 0
    var wordsYear = 0
    var wordsAll = 0
    var timeSavedMin = 0.0
    var timeSavedTodayMin = 0.0
    var timeSavedWeekMin = 0.0
    var timeSavedYearMin = 0.0
    var avgWPM = 0.0
    var streak = 0
    var localTokens = 0
    var costSaved = 0.0
    var subscriptionSaved = 0.0
    var topApps: [AppStat] = []
    var history: [HistoryItem] = []
}

struct AppStat: Identifiable { let id = UUID(); let app: String; let words: Int }
struct HistoryItem: Identifiable {
    let id = UUID()
    let time: String           // e.g. "Jun 30, 3:45 PM"
    let isoTime: String        // "yyyy-MM-dd HH:mm:ss", for CSV export
    let app: String
    let mode: String
    let text: String
    var audioPath: String?     // recording WAV, if kept
}

/// Plays one history recording at a time. Holds the player so playback isn't cut off.
final class AudioPreview {
    static let shared = AudioPreview()
    private var player: AVAudioPlayer?
    func play(_ path: String) {
        player = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
        player?.play()
    }
}

struct DashboardView: View {
    let snapshot: StatsSnapshot
    @State private var search = ""
    @State private var tab = Tab.stats
    /// Shown only when the person is on the leaderboard, e.g. ("#12", "Last 7 days · Top 10% speed").
    var leaderboardRank: (value: String, label: String)? = nil
    var onOpenLeaderboard: (() -> Void)? = nil
    /// Every Mac on the person's leaderboard entry together; nil unless there's more than one.
    var allMacs: LeaderboardTotals? = nil
    @State private var scope: Scope

    init(snapshot: StatsSnapshot, leaderboardRank: (value: String, label: String)? = nil,
         onOpenLeaderboard: (() -> Void)? = nil, allMacs: LeaderboardTotals? = nil, initialScope: Scope = .thisMac) {
        self.snapshot = snapshot
        self.leaderboardRank = leaderboardRank
        self.onOpenLeaderboard = onOpenLeaderboard
        self.allMacs = allMacs
        _scope = State(initialValue: initialScope)
    }

    enum Tab: String, CaseIterable { case stats = "Stats", history = "History" }
    enum Scope: String, CaseIterable { case thisMac = "This Mac", allMacs = "All my Macs" }

    /// The figures the top cards show: this Mac's history, or the entry's from the server.
    private struct Figures {
        var words: (today: Int, week: Int, year: Int, all: Int)
        var minutes: (today: Double, week: Double, year: Double, all: Double)
        var streak: Int
        var wpm: Double
    }

    private var figures: Figures {
        if scope == .allMacs, let t = allMacs {
            return Figures(words: (t.today.words, t.week.words, t.year.words, t.all.words),
                           minutes: (t.today.minutesSaved, t.week.minutesSaved, t.year.minutesSaved, t.all.minutesSaved),
                           streak: t.streak, wpm: Double(t.wpm))
        }
        let s = snapshot
        return Figures(words: (s.wordsToday, s.wordsWeek, s.wordsYear, s.wordsAll),
                       minutes: (s.timeSavedTodayMin, s.timeSavedWeekMin, s.timeSavedYearMin, s.timeSavedMin),
                       streak: s.streak, wpm: s.avgWPM)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
            .padding(.vertical, 12)
            Divider()
            switch tab {
            case .stats:   statsTab
            case .history: historyTab
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Stats

    private var statsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let all = allMacs {
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Show", selection: $scope) {
                            ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        if scope == .allMacs {
                            Text("Words, time saved, streak and speed from your \(all.macs) Macs, as the leaderboard counts them. "
                                 + "Costs and top apps are this Mac's.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                let f = figures
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                    StatCard(value: StatFormat.count(f.words.today), label: "Words today", icon: "text.word.spacing")
                    StatCard(value: StatFormat.count(f.words.week), label: "Words, last 7 days", icon: "calendar")
                    StatCard(value: StatFormat.count(f.words.year), label: "Words, year to date", icon: "calendar.badge.clock")
                    StatCard(value: StatFormat.count(f.words.all), label: "Words all time", icon: "sum")

                    StatCard(value: StatFormat.duration(minutes: f.minutes.today), label: "Time saved today", icon: "clock")
                    StatCard(value: StatFormat.duration(minutes: f.minutes.week), label: "Time saved, last 7 days",
                             icon: "clock.badge.checkmark")
                    StatCard(value: StatFormat.duration(minutes: f.minutes.year), label: "Time saved, year to date",
                             icon: "clock.arrow.circlepath")
                    StatCard(value: StatFormat.duration(minutes: f.minutes.all), label: "Time saved all time",
                             icon: "hourglass")
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    StatCard(value: StatFormat.count(f.streak), label: "Day streak",
                             icon: "flame")
                    StatCard(value: StatFormat.wpm(f.wpm), label: "Words per minute", icon: "speedometer")
                    Button(action: { onOpenLeaderboard?() }) {
                        if let rank = leaderboardRank {
                            StatCard(value: rank.value, label: rank.label, icon: "trophy")
                        } else {
                            StatCard(value: "Join", label: "See how you rank on the leaderboard", icon: "trophy")
                                .opacity(0.75)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Open the leaderboard")
                }

                card {
                    HStack(alignment: .firstTextBaseline, spacing: 32) {
                        metric(StatFormat.count(snapshot.localTokens), "Tokens processed on your Mac")
                        metric(StatFormat.money(snapshot.costSaved), "Cloud cost avoided")
                        metric(StatFormat.money(snapshot.subscriptionSaved), "Subscription cost avoided")
                        metric(StatFormat.money(snapshot.costSaved + snapshot.subscriptionSaved), "Total saved")
                        Spacer(minLength: 0)
                    }
                    Text("Everything ran locally. Nothing was sent to a server or billed. Subscription cost "
                         + "avoided adds \(StatFormat.money(StatsStore.paidPlanMonthlyUSD)) for each month with a week "
                         + "over \(StatFormat.count(StatsStore.freeTierWordsPerWeek)) words, a typical free-tier "
                         + "limit for paid dictation apps.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                card {
                    Text("Top apps").font(.headline)
                    if snapshot.topApps.isEmpty {
                        Text("No dictations yet. Hold your shortcut and speak.").foregroundStyle(.secondary)
                    } else {
                        let top = Array(snapshot.topApps.prefix(8))
                        let maxWords = max(top.map(\.words).max() ?? 1, 1)
                        ForEach(top) { a in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(a.app)
                                    Spacer()
                                    Text(a.words.formatted()).foregroundStyle(.secondary).monospacedDigit()
                                }
                                GeometryReader { g in
                                    Capsule().fill(Color.accentColor.opacity(0.55))
                                        .frame(width: max(4, g.size.width * CGFloat(a.words) / CGFloat(maxWords)))
                                }
                                .frame(height: 4)
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06)))
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }


    // MARK: History

    private var filteredHistory: [HistoryItem] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return snapshot.history }
        return snapshot.history.filter {
            $0.text.lowercased().contains(q) || $0.app.lowercased().contains(q) || $0.mode.lowercased().contains(q)
        }
    }

    private var historyTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("Search transcripts…", text: $search).textFieldStyle(.plain)
                Spacer()
                Button("Export…") { exportHistory() }
                    .disabled(filteredHistory.isEmpty)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()

            if snapshot.history.isEmpty {
                VStack { Spacer(); Text("No dictations yet.").foregroundColor(.secondary); Spacer() }
            } else if filteredHistory.isEmpty {
                VStack { Spacer(); Text("No matches for “\(search)”.").foregroundColor(.secondary); Spacer() }
            } else {
                List(filteredHistory) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.text).font(.body).textSelection(.enabled).lineLimit(4)
                        HStack(spacing: 8) {
                            Text(item.time)
                            Text("·"); Text(item.app)
                            if item.mode != "default" { Text("·"); Text(item.mode) }
                            Spacer()
                            if let path = item.audioPath, FileManager.default.fileExists(atPath: path) {
                                Button { AudioPreview.shared.play(path) } label: { Image(systemName: "play.circle") }
                                    .buttonStyle(.borderless).help("Play recording")
                            }
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(item.text, forType: .string)
                            } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless).help("Copy")
                        }
                        .font(.caption).foregroundColor(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    /// Exports the filtered history to CSV through a save panel.
    private func exportHistory() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Psyflow History.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        func esc(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var csv = "time,app,mode,text\n"
        for h in filteredHistory {
            csv += [h.isoTime, h.app, h.mode, h.text].map(esc).joined(separator: ",") + "\n"
        }
        try? csv.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// One number on the Activity page.
private struct StatCard: View {
    let value: String
    let label: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.06)))
    }
}
