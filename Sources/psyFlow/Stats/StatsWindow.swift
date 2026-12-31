import AppKit
import SwiftUI

/// Builds the dashboard snapshot shown in the main window's Activity pane.
enum StatsWindow {
    /// Midnight six days ago: with today, a rolling 7-day window.
    static func lastSevenDaysStart(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -6, to: today) ?? today
    }

    /// Midnight on January 1 of this year.
    static func yearStart(now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .year, for: now)?.start ?? calendar.startOfDay(for: now)
    }

    static func snapshot(from s: StatsStore) -> StatsSnapshot {
        let df = DateFormatter()
        df.dateFormat = "MMM d, h:mm a"
        let isoDF = DateFormatter()
        isoDF.dateFormat = "yyyy-MM-dd HH:mm:ss"   // sortable, for CSV export
        // The last 7 days including today, like the leaderboard. A calendar week would show the
        // same numbers as "today" on its first day.
        let weekStart = Self.lastSevenDaysStart()
        var snap = StatsSnapshot()
        snap.wordsToday = s.wordsToday
        snap.wordsWeek = s.words(since: weekStart)
        snap.timeSavedTodayMin = s.timeSavedMinutesToday
        snap.timeSavedWeekMin = s.timeSavedMinutes(since: weekStart)
        let yearStart = Self.yearStart()
        snap.wordsYear = s.words(since: yearStart)
        snap.timeSavedYearMin = s.timeSavedMinutes(since: yearStart)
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
