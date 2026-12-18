import XCTest
@testable import psyFlow

@MainActor
final class UsageClientTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var transport: FakeSharingTransport!
    private let utc = SharingFixtures.utc

    private func env(records: [DictationRecord]) -> UsageCounters.Environment {
        UsageCounters.Environment(
            appVersion: "1.2.3", macOS: "15.2", cpuBrand: "Apple M4 Pro",
            memoryBytes: 24 * 1_073_741_824, languageCode: "en", cleanupLevel: .standard,
            modelTier: "standard", sttBackend: .parakeet, overlay: true, sounds: false, sendIt: false,
            launchAtLogin: true, customHotkey: false, avoidBluetooth: false,
            customModes: 1, dictionaryTerms: 3, snippets: 0, corrections: 0, records: records)
    }

    override func setUp() {
        super.setUp()
        suite = "psyflow.usage.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        transport = FakeSharingTransport()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    /// The real UsageCounters payload builder, fed from `records`.
    private func client(baseURL: String = "https://example.invalid", records: [DictationRecord] = []) -> UsageClient {
        let environment = env(records: records)
        let cal = utc
        let source = ClosureUsageSource { day in
            UsageCounters.payload(counts: .init(), day: day, environment: environment, firstRunDay: nil, calendar: cal)
        }
        return UsageClient(baseURL: baseURL, defaults: defaults, transport: transport, calendar: utc,
                           now: { SharingFixtures.now }, source: source)
    }

    private func rec(_ daysAgo: Int, words: Int, audio: Double = 30, mode: String = "email",
                     text: String = "secret words") -> DictationRecord {
        var r = SharingFixtures.record(daysAgo: daysAgo, words: words, audio: audio, text: text)
        r.modeKey = mode
        return r
    }

    private func sentReport() throws -> [String: Any] {
        let body = try XCTUnwrap(transport.bodies(to: "/v1/usage").last)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    func testOffByDefaultWithNoId() async {
        let c = client(records: [rec(1, words: 100)])
        XCTAssertFalse(c.isEnabled)
        XCTAssertNil(c.usageId)
        _ = c.previewJSON()
        await c.reportIfDue()
        XCTAssertNil(c.usageId)
        XCTAssertTrue(transport.sent.isEmpty)
    }

    func testEmptyEndpointSendsNothing() async {
        let c = client(baseURL: "")
        await c.setEnabled(true)
        XCTAssertFalse(c.isEnabled)
        XCTAssertNil(c.usageId)
        XCTAssertTrue(transport.sent.isEmpty)
    }

    func testPayloadIsUsageCountersTreePlusIdAndDay() async throws {
        let c = client(records: [rec(1, words: 120, text: "the quarterly numbers"), rec(1, words: 80, mode: "client-acme"),
                                 rec(0, words: 30), rec(4, words: 999)])
        await c.setEnabled(true)
        let report = try sentReport()
        XCTAssertEqual(Set(report.keys), ["usageId", "days"])
        let days = try XCTUnwrap(report["days"] as? [[String: Any]])
        XCTAssertEqual(days.compactMap { $0["day"] as? String }, ["2026-12-17", "2026-12-18"], "yesterday and today")
        for day in days {
            XCTAssertEqual(Set(day.keys), ["day", "env", "usage", "features", "outcomes", "insertMethod", "mic",
                                           "latencyMs", "downloads", "crashedLastSession"])
        }
        let usage = try XCTUnwrap(days[0]["usage"] as? [String: Any])
        XCTAssertEqual(usage["words"] as? Int, 200)
        XCTAssertEqual(usage["dictations"] as? Int, 2)

        let body = try XCTUnwrap(transport.bodies(to: "/v1/usage").last)
        // PSYFLOW_DUMP_USAGE=/path swift test ... writes the report, so the server's
        // validator can check it: see community/README.md.
        if let path = ProcessInfo.processInfo.environment["PSYFLOW_DUMP_USAGE"] {
            try body.write(to: URL(fileURLWithPath: path))
        }
        let json = String(decoding: body, as: UTF8.self)
        for leak in ["quarterly", "client-acme", "Mail", "com.example", "recordings", "displayName", "installId", "T10:"] {
            XCTAssertFalse(json.contains(leak), "payload leaked \(leak)")
        }
    }

    func testPreviewMatchesWhatIsSent() async throws {
        let c = client(records: [rec(1, words: 200, audio: 60), rec(0, words: 10)])
        defaults.set(SharingFixtures.now, forKey: UsageClient.Keys.lastSentAt)   // hold the first report back
        await c.setEnabled(true)
        defaults.removeObject(forKey: UsageClient.Keys.lastSentAt)
        let preview = c.previewJSON()
        await c.reportIfDue()
        let body = try XCTUnwrap(transport.bodies(to: "/v1/usage").last)
        XCTAssertEqual(preview, String(decoding: body, as: UTF8.self))
    }

    func testHourlyOnlyWhenChangedAndResendsTheLastDay() async throws {
        final class Box { var records: [DictationRecord] = [] }
        let box = Box()
        box.records = [rec(1, words: 10), rec(0, words: 5)]
        var clock = SharingFixtures.now
        let cal = utc
        let make = env
        let source = ClosureUsageSource { day in
            UsageCounters.payload(counts: .init(), day: day, environment: make(box.records), firstRunDay: nil, calendar: cal)
        }
        let c = UsageClient(baseURL: "https://example.invalid", defaults: defaults, transport: transport, calendar: utc,
                            now: { clock }, source: source)
        await c.setEnabled(true)
        XCTAssertEqual(transport.bodies(to: "/v1/usage").count, 1)

        clock = clock.addingTimeInterval(1800)
        box.records.append(rec(0, words: 7))
        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/usage").count, 1, "less than an hour later")

        clock = clock.addingTimeInterval(1800)
        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/usage").count, 2)
        let days = try XCTUnwrap(sentReport()["days"] as? [[String: Any]])
        XCTAssertEqual(days.compactMap { $0["day"] as? String }, ["2026-12-18"], "the last report's day, re-sent with today's total")
        XCTAssertEqual((days[0]["usage"] as? [String: Any])?["words"] as? Int, 12)

        clock = clock.addingTimeInterval(3600)
        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/usage").count, 2, "nothing changed")
    }

    func testTurningOffDeletesServerDataAndForgetsTheId() async throws {
        let c = client(records: [rec(1, words: 10)])
        await c.setEnabled(true)
        let id = try XCTUnwrap(c.usageId)
        await c.setEnabled(false)
        let req = try XCTUnwrap(transport.sent.last)
        XCTAssertEqual(req.method, "DELETE")
        XCTAssertEqual(req.url.path, "/v1/usage")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: req.body ?? Data()) as? [String: String], ["usageId": id])
        XCTAssertNil(c.usageId)
        XCTAssertFalse(c.isEnabled)
    }

    func testFailedDeleteIsKeptForRetry() async {
        let c = client(records: [rec(1, words: 10)])
        await c.setEnabled(true)
        transport.status = 503
        await c.setEnabled(false)
        XCTAssertNotNil(c.usageId)
        XCTAssertTrue(defaults.bool(forKey: UsageClient.Keys.pendingDelete))
        XCTAssertNotNil(c.lastError)
        transport.status = 200
        let deleted = await c.deleteServerData()
        XCTAssertTrue(deleted)
        XCTAssertNil(c.usageId)
        XCTAssertFalse(defaults.bool(forKey: UsageClient.Keys.pendingDelete))
    }

    func testIdsAreIndependent() async throws {
        let lbTransport = FakeSharingTransport()
        lbTransport.replies["/v1/name"] = (200, Data(#"{"ok":true,"displayName":"Night-Owl"}"#.utf8))
        let leaderboard = LeaderboardClient(baseURL: "https://example.invalid", defaults: defaults, transport: lbTransport,
                                            appVersion: "1.2.3", calendar: utc, now: { SharingFixtures.now })
        leaderboard.attach { [self] in [rec(0, words: 10)] }
        _ = await leaderboard.join(name: "Night-Owl")

        let usage = client(records: [rec(1, words: 10)])
        await usage.setEnabled(true)

        let lbId = try XCTUnwrap(leaderboard.installId)
        let usageId = try XCTUnwrap(usage.usageId)
        XCTAssertNotEqual(lbId, usageId)

        // Neither payload carries the other's ID or name, and they never share a transport.
        let usageJSON = transport.sent.compactMap(\.body).map { String(decoding: $0, as: UTF8.self) }.joined()
        let lbJSON = lbTransport.sent.compactMap(\.body).map { String(decoding: $0, as: UTF8.self) }.joined()
        XCTAssertFalse(usageJSON.contains(lbId))
        XCTAssertFalse(usageJSON.contains("Night-Owl"))
        XCTAssertFalse(lbJSON.contains(usageId))
        XCTAssertTrue(transport.sent.allSatisfy { $0.url.path.hasPrefix("/v1/usage") })

        // Leaving the leaderboard leaves usage stats alone.
        _ = await leaderboard.leave()
        XCTAssertEqual(usage.usageId, usageId)
    }

    func testCustomSourceIsUsedAsIs() async throws {
        let tree: [String: Any] = ["usage": ["dictations": 3, "words": 40], "crashedLastSession": false]
        let c = UsageClient(baseURL: "https://example.invalid", defaults: defaults, transport: transport, calendar: utc,
                            now: { SharingFixtures.now }, source: ClosureUsageSource { _ in tree })
        await c.setEnabled(true)
        let days = try XCTUnwrap(sentReport()["days"] as? [[String: Any]])
        XCTAssertEqual(Set(days[0].keys), ["day", "usage", "crashedLastSession"])
    }
}

/// The subscription rule must match the server's on the same fixture.
final class SubscriptionParityTests: XCTestCase {
    func testPaidMonthsMatchTheServerFixture() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("psyflow-sub-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = StatsStore(fileURL: file)
        let cal = Calendar.current
        for (day, words) in SubscriptionCases.days {
            let date = try XCTUnwrap(SharingDay.date(day, calendar: cal)).addingTimeInterval(12 * 3600)
            store.record(DictationRecord(timestamp: date, appBundleID: nil, appName: nil, modeKey: "default",
                                         words: words, characters: words * 5, audioSeconds: 10, processingSeconds: 0))
        }
        let months = store.paidMonths.map { v -> String in
            String(format: "%04d-%02d", (v - 1) / 12, (v - 1) % 12 + 1)
        }.sorted()
        XCTAssertEqual(months, SubscriptionCases.months)
        XCTAssertEqual(store.subscriptionSavedUSD, Double(SubscriptionCases.months.count) * StatsStore.paidPlanMonthlyUSD)
    }
}

final class PlatformStatsTests: XCTestCase {
    func testDecodesServerShape() throws {
        let json = #"{"ready":true,"wordsToday":1000,"wordsThisWeek":13000,"wordsAllTime":13000,"minutesSavedToday":20,"minutesSavedThisWeek":240,"minutesSavedAllTime":240,"averageWpm":140,"tokensAllTime":18500,"cloudCostSavedUSDAllTime":0.56,"subscriptionSavedUSDAllTime":24,"peopleActive30d":10,"updatedAt":"2026-12-18T15:00:00.000Z"}"#
        let s = try JSONDecoder().decode(PlatformStats.self, from: Data(json.utf8))
        XCTAssertTrue(s.ready)
        XCTAssertEqual(s.averageWpm, 140)
        XCTAssertEqual(s.subscriptionSavedUSDAllTime, 24)
        let empty = try JSONDecoder().decode(PlatformStats.self, from: Data(#"{"ready":false,"updatedAt":"x"}"#.utf8))
        XCTAssertFalse(empty.ready)
    }

    func testSpeedComparison() {
        XCTAssertEqual(PlatformStatsClient.comparison(mine: 181, average: 142), "27% faster than average")
        XCTAssertEqual(PlatformStatsClient.comparison(mine: 120, average: 150), "20% slower than average")
        XCTAssertEqual(PlatformStatsClient.comparison(mine: 141, average: 142), "About average")
    }

    @MainActor
    func testHiddenUntilReady() async {
        let t = FakeSharingTransport()
        t.reply = Data(#"{"ready":false,"updatedAt":"x"}"#.utf8)
        let c = PlatformStatsClient(baseURL: "https://example.invalid", transport: t)
        await c.load()
        XCTAssertNil(c.stats)
        let unset = PlatformStatsClient(baseURL: "", transport: t)
        await unset.load()
        XCTAssertEqual(t.sent.count, 1, "no request without a server")
    }
}
