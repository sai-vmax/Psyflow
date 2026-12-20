import XCTest
@testable import psyFlow

final class StatsTests: XCTestCase {
    private func tempStore() -> (StatsStore, URL) {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("psyflow_hist_\(UUID().uuidString).jsonl")
        return (StatsStore(fileURL: url), url)
    }

    private func seed(_ s: StatsStore) {
        s.record(DictationRecord(timestamp: Date(), appBundleID: "com.apple.mail", appName: "Mail",
                                 modeKey: "email", words: 3, characters: 13, audioSeconds: 2,
                                 processingSeconds: 0.1, text: "one two three"))
        s.record(DictationRecord(timestamp: Date(), appBundleID: "x", appName: "Notes", modeKey: "d",
                                 words: 9, characters: 40, audioSeconds: 4, processingSeconds: 0.2,
                                 text: "a b c d e f g h i"))
    }

    func testCountsAndRecent() {
        let (s, url) = tempStore(); defer { try? FileManager.default.removeItem(at: url) }
        seed(s)
        XCTAssertEqual(s.totalWords, 12)
        XCTAssertEqual(s.recent(1).first?.text, "a b c d e f g h i")   // most-recent first
    }

    func testAverageWPM() {
        let (s, url) = tempStore(); defer { try? FileManager.default.removeItem(at: url) }
        seed(s)
        XCTAssertEqual(Int(s.averageWPM.rounded()), 120)   // 12 words / 0.1 audio-min
    }

    func testWordsByAppRanking() {
        let (s, url) = tempStore(); defer { try? FileManager.default.removeItem(at: url) }
        seed(s)
        XCTAssertEqual(s.wordsByApp().first?.app, "Notes")   // 9 > 3
    }

    func testTimeSavedAndWordsSince() {
        let (s, url) = tempStore(); defer { try? FileManager.default.removeItem(at: url) }
        seed(s)
        XCTAssertGreaterThan(s.timeSavedMinutes, 0)
        XCTAssertEqual(s.words(since: .distantPast), 12)
        XCTAssertGreaterThanOrEqual(s.currentStreakDays, 1)
    }

    func testTimeSavedAddsUpDayByDay() {
        // Day 1 saves 10 min (500 words, 2.5 min speaking); day 2 speaks longer than typing
        // would take and counts as zero, not minus.
        let cal = Calendar.current
        let d1 = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: Date()))!.addingTimeInterval(3600)
        let d2 = cal.startOfDay(for: Date()).addingTimeInterval(3600)
        func r(_ t: Date, _ words: Int, _ audio: Double) -> DictationRecord {
            DictationRecord(timestamp: t, appBundleID: nil, appName: nil, modeKey: "x", words: words, characters: words * 5,
                            audioSeconds: audio, processingSeconds: 0)
        }
        let recs = [r(d1, 500, 150), r(d2, 10, 600)]
        XCTAssertEqual(StatsStore.timeSavedByDay(recs), 10, accuracy: 1e-9)
        XCTAssertEqual(StatsStore.timeSaved(recs), 0.25, accuracy: 1e-9, "one floor over both days")
    }

    func testPersistsAcrossReload() {
        let (s, url) = tempStore(); defer { try? FileManager.default.removeItem(at: url) }
        seed(s)
        XCTAssertEqual(StatsStore(fileURL: url).totalWords, 12)   // reloaded from disk
    }

    func testLocalTokensAndCostSaved() {
        let (s, url) = tempStore(); defer { try? FileManager.default.removeItem(at: url) }
        seed(s)
        XCTAssertEqual(s.localTokens, 13)   // 13/4=3 + 40/4=10
        XCTAssertGreaterThan(s.estimatedCostSaved, 0)
    }

    func testSnapshotISOTimeIsSortable() {
        let (s, url) = tempStore(); defer { try? FileManager.default.removeItem(at: url) }
        seed(s)
        let iso = StatsWindow.snapshot(from: s).history.first?.isoTime ?? ""
        XCTAssertNotNil(iso.range(of: #"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$"#, options: .regularExpression),
                        "CSV-export time must be sortable yyyy-MM-dd HH:mm:ss; got \"\(iso)\"")
    }
}

final class StatFormatTests: XCTestCase {
    func testDurationScales() {
        XCTAssertEqual(StatFormat.duration(minutes: 0), "0 min")
        XCTAssertEqual(StatFormat.duration(minutes: 45.4), "45 min")
        XCTAssertEqual(StatFormat.duration(minutes: 60), "1 h")
        XCTAssertEqual(StatFormat.duration(minutes: 192), "3 h 12 min")
        XCTAssertEqual(StatFormat.duration(minutes: 7012), "4 d 20 h")
        XCTAssertEqual(StatFormat.duration(minutes: 10_080 * 3 + 1_440 * 2), "3 wk 2 d")
        XCTAssertEqual(StatFormat.duration(minutes: 43_200 * 5 + 10_080), "5 mo 1 wk")
        XCTAssertEqual(StatFormat.duration(minutes: 525_600 + 43_200 * 2), "1 yr 2 mo")
    }

    func testCounts() {
        XCTAssertEqual(StatFormat.count(360_032), "360,032")
        XCTAssertEqual(StatFormat.wpm(180.6), "181")
    }
}

final class SubscriptionSavedTests: XCTestCase {
    private func store(_ entries: [(String, Int)]) -> StatsStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("subs-\(UUID()).jsonl")
        let s = StatsStore(fileURL: url)
        let f = ISO8601DateFormatter()
        for (day, words) in entries {
            s.record(DictationRecord(timestamp: f.date(from: day + "T12:00:00Z")!, appBundleID: "x", appName: "X",
                                     modeKey: "d", words: words, characters: words * 5, audioSeconds: 10,
                                     processingSeconds: 0.1, text: nil))
        }
        return s
    }

    func testOnlyMonthsWithAHeavyWeekCount() {
        // March 2026: one week over the free tier. April: light use. May: two heavy weeks, still one month.
        let s = store([("2026-03-10", 1_500), ("2026-03-11", 800),
                       ("2026-04-14", 300),
                       ("2026-05-05", 2_500), ("2026-05-19", 2_200)])
        XCTAssertEqual(s.paidMonths.count, 2)
        XCTAssertEqual(s.subscriptionSavedUSD, 2 * StatsStore.paidPlanMonthlyUSD)
    }

    func testLightUseSavesNothing() {
        XCTAssertEqual(store([("2026-06-02", 1_999)]).subscriptionSavedUSD, 0)
    }
}

final class SpeedTests: XCTestCase {
    private func rec(_ words: Int, _ seconds: Double, snippet: Bool? = nil) -> DictationRecord {
        DictationRecord(timestamp: Date(), appBundleID: "x", appName: "X", modeKey: "d", words: words,
                        characters: words * 5, audioSeconds: seconds, processingSeconds: 0.1, text: nil, snippet: snippet)
    }

    func testSnippetsDontInflateSpeed() {
        let normal = Array(repeating: rec(30, 10), count: 10)          // 180 wpm
        XCTAssertEqual(StatsStore.speedWPM(records: normal), 180)
        XCTAssertEqual(StatsStore.speedWPM(records: normal + [rec(60, 1, snippet: true)]), 180)
    }

    func testOnlyRecentShortDictationsCount() {
        let old = Array(repeating: rec(10, 10), count: 50)             // 60 wpm, pushed out by newer ones
        let recent = Array(repeating: rec(30, 10), count: 100)         // 180 wpm
        XCTAssertEqual(StatsStore.speedWPM(records: old + recent + [rec(2_000, 600)]), 180)
    }
}

