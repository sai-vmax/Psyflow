import AppKit
import SwiftUI

/// Builds the dashboard snapshot shown in the main window's Activity pane.
enum StatsWindow {
    static func snapshot(from s: StatsStore) -> StatsSnapshot {
        let df = DateFormatter()
        df.dateFormat = "MMM d, h:mm a"
        let isoDF = DateFormatter()
        isoDF.dateFormat = "yyyy-MM-dd HH:mm:ss"   // sortable, for CSV export
        let weekStart = Calendar.current.dateInterval(of: .weekOfYear, for: Date())?.start
            ?? Calendar.current.startOfDay(for: Date())
        var snap = StatsSnapshot()
        snap.wordsToday = s.wordsToday
        snap.wordsWeek = s.words(since: weekStart)
        snap.timeSavedTodayMin = s.timeSavedMinutesToday
        snap.timeSavedWeekMin = s.timeSavedMinutes(since: weekStart)
        snap.wordsAll = s.totalWords
        snap.timeSavedMin = s.timeSavedMinutes
        snap.avgWPM = s.averageWPM
        snap.streak = s.currentStreakDays
        snap.localTokens = s.localTokens
        snap.costSaved = s.estimatedCostSaved
        snap.subscriptionSaved = s.subscriptionSavedUSD
        snap.topApps = s.wordsByApp().map { AppStat(app: $0.app, words: $0.words) }
        let supportDir = ModeStore.supportDir
        snap.history = s.recent().map {
            HistoryItem(time: df.string(from: $0.timestamp),
                        isoTime: isoDF.string(from: $0.timestamp),
                        app: $0.appName ?? $0.appBundleID ?? "Unknown",
                        mode: $0.modeKey,
                        text: $0.text ?? "(no text)",
                        audioPath: $0.audioPath.map { supportDir.appendingPathComponent($0).path })
        }
        return snap
    }
}
