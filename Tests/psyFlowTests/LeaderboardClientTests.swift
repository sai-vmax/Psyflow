import XCTest
@testable import psyFlow

@MainActor
final class LeaderboardClientTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var transport: FakeSharingTransport!
    private var clock = SharingFixtures.now
    private let utc = SharingFixtures.utc

    override func setUp() {
        super.setUp()
        suite = "psyflow.leaderboard.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        transport = FakeSharingTransport()
        clock = SharingFixtures.now
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func client(baseURL: String = "https://example.invalid",
                        records: @escaping () -> [DictationRecord] = { [] }) -> LeaderboardClient {
        let c = LeaderboardClient(baseURL: baseURL, defaults: defaults, transport: transport,
                                  appVersion: "1.2.3", calendar: utc, now: { [unowned self] in self.clock },
                                  chip: ChipInfo(family: "M3", tier: "Pro"))
        c.attach(records: records)
        return c
    }

    private func rec(_ daysAgo: Int, words: Int, audio: Double = 30, text: String = "secret words") -> DictationRecord {
        SharingFixtures.record(daysAgo: daysAgo, words: words, audio: audio, text: text)
    }

    private func joined(records: [DictationRecord] = []) async -> LeaderboardClient {
        let c = client(records: { records })
        transport.replies["/v1/name"] = (200, Data(#"{"ok":true,"displayName":"Night-Owl"}"#.utf8))
        let r = await c.join(name: "Night-Owl")
        XCTAssertEqual(r, .joined)
        return c
    }

    // MARK: Opt-in

    func testOffByDefaultWithNoId() async {
        let c = client(records: { [self.rec(1, words: 100)] })
        XCTAssertFalse(c.isJoined)
        XCTAssertNil(c.installId)
        XCTAssertNil(c.pendingReport())
        _ = c.previewJSON(draftName: "Sam")
        await c.reportIfDue()
        XCTAssertNil(c.installId)
        XCTAssertTrue(transport.sent.isEmpty)
    }

    func testEmptyEndpointSendsNothing() async {
        let c = client(baseURL: "")
        XCTAssertFalse(c.isAvailable)
        let r = await c.join(name: "Night-Owl")
        guard case .failed = r else { return XCTFail("expected failure") }
        let availability = await c.checkAvailability("Night-Owl")
        XCTAssertEqual(availability, .unknown)
        XCTAssertNil(c.installId)
        XCTAssertTrue(transport.sent.isEmpty)
    }

    func testJoinKeepsIdOnlyOnSuccess() async throws {
        let c = client()
        transport.replies["/v1/name"] = (409, Data(#"{"code":"taken","suggestion":"Night-Owl-2"}"#.utf8))
        let r = await c.join(name: "Night-Owl")
        XCTAssertEqual(r, .taken(suggestion: "Night-Owl-2"))
        XCTAssertNil(c.installId)

        transport.replies["/v1/name"] = (200, Data(#"{"ok":true,"displayName":"Night-Owl-2"}"#.utf8))
        let second = await c.join(name: "Night-Owl-2")
        XCTAssertEqual(second, .joined)
        let id = try XCTUnwrap(c.installId)
        XCTAssertEqual(UUID(uuidString: id)?.uuidString.lowercased(), id)
        XCTAssertEqual(Array(id)[14], "4")
        XCTAssertEqual(c.displayName, "Night-Owl-2")
    }

    func testBlockedNameRejectedLocallyWithGenericMessage() async {
        let c = client()
        let r = await c.join(name: "B1tch")
        XCTAssertEqual(r, .invalid("That name isn't allowed. Please choose another."))
        XCTAssertTrue(transport.sent.isEmpty)
    }

    func testAvailabilitySendsOnlyTheName() async throws {
        let c = client()
        transport.replies["/v1/name/check"] = (200, Data(#"{"available":false,"code":"taken","suggestion":"Night-Owl-2"}"#.utf8))
        let availability = await c.checkAvailability("Night-Owl")
        XCTAssertEqual(availability, .taken(suggestion: "Night-Owl-2"))
        let url = try XCTUnwrap(transport.sent.last?.url)
        XCTAssertEqual(url.query, "name=Night-Owl")
        XCTAssertNil(transport.sent.last?.body)
    }

    // MARK: Payload

    func testPayloadKeysAreExactAndCarryNoText() async throws {
        _ = await joined(records: [rec(0, words: 40, text: "the quarterly numbers"), rec(2, words: 80, text: "call the lawyer")])
        let body = try XCTUnwrap(transport.bodies(to: "/v1/report").first)
        // The first request after joining is the history backfill.
        XCTAssertEqual(SharingFixtures.keys(body), ["installId", "displayName", "appVersion", "days", "wpm", "streak", "chip",
                                                    "backfill", "backfillComplete"])
        let chip = try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["chip"] as? [String: String])
        XCTAssertEqual(chip, ["family": "M3", "tier": "Pro"])
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        for day in try XCTUnwrap(obj["days"] as? [[String: Any]]) {
            XCTAssertEqual(Set(day.keys), ["day", "words", "minutesSaved"])
        }
        let json = String(decoding: body, as: UTF8.self)
        for leak in ["quarterly", "lawyer", "Mail", "com.example", "email", "recordings", "T10:"] {
            XCTAssertFalse(json.contains(leak), "payload leaked \(leak)")
        }
    }

    func testChipLeftOutWhenHidden() async throws {
        let c = client(records: { [self.rec(0, words: 10)] })
        transport.replies["/v1/name"] = (200, Data(#"{"ok":true,"displayName":"Night-Owl"}"#.utf8))
        _ = await c.join(name: "Night-Owl", showChip: false)
        let body = try XCTUnwrap(transport.bodies(to: "/v1/report").first)
        XCTAssertEqual(SharingFixtures.keys(body), ["installId", "displayName", "appVersion", "days", "wpm", "streak",
                                                    "backfill", "backfillComplete"])
        XCTAssertFalse(c.previewJSON().contains("\"chip\""))
        XCTAssertNil(c.profile.chipBadge)

        // Turning it on changes the next report.
        clock = clock.addingTimeInterval(3600)
        await c.setShowChip(true)
        let next = try XCTUnwrap(transport.bodies(to: "/v1/report").last)
        XCTAssertTrue(SharingFixtures.keys(next).contains("chip"))
        XCTAssertEqual(c.profile, LeaderboardProfile(joined: true, displayName: "Night-Owl", chipBadge: "M3 Pro"))
    }

    func testDraftPreviewFollowsTheCheckbox() {
        let c = client()
        XCTAssertTrue(c.previewJSON(draftName: "Sam", draftShowChip: true).contains("\"family\" : \"M3\""))
        XCTAssertFalse(c.previewJSON(draftName: "Sam", draftShowChip: false).contains("\"chip\""))
        XCTAssertEqual(c.profile, LeaderboardProfile(joined: false, displayName: nil, chipBadge: nil))
    }

    func testChipLabelsAndFilterQueries() async throws {
        XCTAssertEqual(ChipInfo(family: "M3", tier: "Pro").label, "M3 Pro")
        XCTAssertEqual(ChipInfo(family: "M5", tier: "").label, "M5")
        XCTAssertEqual(ChipFilter(family: "M3", tier: nil).query, "&chip=M3")
        XCTAssertEqual(ChipFilter(family: "M3", tier: "").query, "&chip=M3&tier=base")
        XCTAssertEqual(ChipFilter(family: "M3", tier: "Max").query, "&chip=M3&tier=Max")

        let c = await joined()
        transport.replies["/v1/leaderboard"] = (200, Data(#"{"range":"all","sort":"words","chip":"M3","tier":"Pro","total":1,"entries":[{"rank":1,"name":"Night-Owl","words":10,"wpm":150,"streak":2,"chip":{"family":"M3","tier":"Pro"}}],"chips":[{"family":"M3","tiers":["","Pro"]}]}"#.utf8))
        await c.load(range: .all, sort: .words, chip: ChipFilter(family: "M3", tier: "Pro"))
        let url = try XCTUnwrap(transport.sent.first { $0.url.path == "/v1/leaderboard" }?.url)
        XCTAssertEqual(url.query, "range=all&sort=words&chip=M3&tier=Pro")
        XCTAssertEqual(c.page?.entries.first?.chip, ChipInfo(family: "M3", tier: "Pro"))
        XCTAssertEqual(c.page?.filter, ChipFilter(family: "M3", tier: "Pro"))
        XCTAssertEqual(c.knownChips, [ChipFamily(family: "M3", tiers: ["", "Pro"])])
    }

    func testCreatorBadgeOnRowsMeAndProfile() async throws {
        let c = await joined()
        XCTAssertNil(c.profile.badge)
        transport.replies["/v1/leaderboard"] = (200, Data(#"{"range":"all","sort":"words","total":2,"entries":[{"rank":1,"name":"Night-Owl","words":10,"wpm":150,"streak":2,"chip":null,"badge":"creator"},{"rank":2,"name":"Ada","words":5,"wpm":120,"streak":1,"chip":null}]}"#.utf8))
        transport.replies["/v1/me"] = (200, Data(#"{"name":"Night-Owl","chip":null,"badge":"creator","rank":1,"total":2,"words":10,"wpm":150,"streak":2,"wpmTopPercent":50}"#.utf8))
        await c.load(range: .all, sort: .words)
        XCTAssertEqual(c.page?.entries.map(\.badge), ["creator", nil])
        XCTAssertEqual(c.me?.badge, "creator")
        XCTAssertEqual(c.profile.badge, "creator")
        XCTAssertEqual(defaults.string(forKey: LeaderboardClient.Keys.badge), "creator", "kept for the profile preview")

        transport.replies["/v1/me"] = (200, Data(#"{"name":"Night-Owl","chip":null,"rank":1,"total":2,"words":10,"wpm":150,"streak":2,"wpmTopPercent":50}"#.utf8))
        await c.load(range: .all, sort: .words)
        XCTAssertNil(c.profile.badge, "cleared when the server drops it")

        transport.replies["/v1/me"] = (200, Data(#"{"name":"Night-Owl","badge":"creator","rank":1,"total":2,"words":10,"wpm":150,"streak":2}"#.utf8))
        await c.load(range: .all, sort: .words)
        _ = await c.leave()
        XCTAssertNil(c.profile.badge)
        XCTAssertNil(defaults.string(forKey: LeaderboardClient.Keys.badge))
    }

    func testThisMacsChipUsesTheUsageStatsParser() {
        XCTAssertTrue(["M1", "M2", "M3", "M4", "M5", "M6", "M7", "M8", "M9", "Apple"].contains(ChipInfo.current().family))
    }

    func testPreviewMatchesWhatIsSent() async throws {
        var records = [rec(1, words: 200, audio: 60)]
        let c = client(records: { records })
        // Before joining, the preview is the first request joining sends (with placeholders).
        let draft = c.previewJSON(draftName: "Night-Owl")
        XCTAssertTrue(draft.contains("\"backfill\" : true"))
        transport.replies["/v1/name"] = (200, Data(#"{"ok":true,"displayName":"Night-Owl"}"#.utf8))
        _ = await c.join(name: "Night-Owl")
        let first = String(decoding: try XCTUnwrap(transport.bodies(to: "/v1/report").first), as: UTF8.self)
        XCTAssertEqual(draft.replacingOccurrences(of: "(random ID, created when you join)", with: try XCTUnwrap(c.installId)), first)

        // After that, the preview is the next ordinary report, byte for byte.
        records.append(rec(0, words: 30))
        let preview = c.previewJSON()
        clock = clock.addingTimeInterval(3600)
        await c.reportIfDue()
        XCTAssertEqual(preview, String(decoding: try XCTUnwrap(transport.bodies(to: "/v1/report").last), as: UTF8.self))
    }

    // MARK: Days, speed, streak

    func testDaysAreAbsoluteWithMinutesAndIncludeToday() {
        let recs = [rec(0, words: 30, audio: 6), rec(0, words: 20, audio: 6), rec(2, words: 100, audio: 30), rec(40, words: 999, audio: 60)]
        let d = LeaderboardClient.days(records: recs, since: nil, now: clock, calendar: utc)
        XCTAssertEqual(d.map(\.day), ["2026-11-08", "2026-12-16", "2026-12-18"], "the whole history, no cap")
        XCTAssertEqual(d.map(\.words), [999, 100, 50])
        // Same rule as the Activity page: words / 40 wpm minus time spent speaking.
        XCTAssertEqual(d[1].minutesSaved, 2.0, accuracy: 0.001)    // 100/40 - 30/60
        XCTAssertEqual(d[2].minutesSaved, 1.1, accuracy: 0.001)    // 50/40 - 12/60 = 1.05 -> 1.1
    }

    func testDaysResendTheLastReportDay() throws {
        let recs = [rec(3, words: 5), rec(1, words: 70), rec(0, words: 0)]
        let since = try XCTUnwrap(SharingDay.date("2026-12-17", calendar: utc))
        let d = LeaderboardClient.days(records: recs, since: since, now: clock, calendar: utc)
        XCTAssertEqual(d.map(\.day), ["2026-12-17", "2026-12-18"])
        XCTAssertEqual(d.map(\.words), [70, 0])
    }

    func testJoinWindowNoticeOnlyForOlderHistory() {
        func shows(_ daysAgo: [Int]) -> Bool {
            LeaderboardClient.hasActivityBeforeJoinWindow(records: daysAgo.map { rec($0, words: 10) }, now: clock, calendar: utc)
        }
        XCTAssertFalse(shows([]))
        XCTAssertFalse(shows([0, 5, 30]), "30 days back is still counted")
        XCTAssertTrue(shows([0, 31]))
        XCTAssertFalse(LeaderboardClient.hasActivityBeforeJoinWindow(records: [rec(90, words: 0)], now: clock, calendar: utc),
                       "an empty dictation isn't activity")
        XCTAssertEqual(LeaderboardClient.joinWindowNotice,
                       "Only your last 30 days of activity will be added to the leaderboard. Anything before that won't count.")
        let c = client(records: { [self.rec(45, words: 10)] })
        XCTAssertTrue(c.showsJoinWindowNotice)
    }

    func testJoinSendsTheWholeHistoryInBatches() async throws {
        let history = (0..<900).map { rec($0, words: 10 + $0 % 7) }
        let c = client(records: { history })
        transport.replies["/v1/name"] = (200, Data(#"{"ok":true,"displayName":"Night-Owl"}"#.utf8))
        _ = await c.join(name: "Night-Owl")
        let bodies = transport.bodies(to: "/v1/report").map { try! JSONSerialization.jsonObject(with: $0) as! [String: Any] }
        XCTAssertEqual(bodies.count, 3, "900 days in batches of 400")
        XCTAssertEqual(bodies.map { ($0["days"] as! [Any]).count }, [400, 400, 100])
        XCTAssertEqual(bodies.map { $0["backfill"] as? Bool }, [true, true, true])
        XCTAssertEqual(bodies.map { $0["backfillComplete"] as? Bool }, [nil, nil, true])
        let sentDays = bodies.flatMap { ($0["days"] as! [[String: Any]]).map { $0["day"] as! String } }
        XCTAssertEqual(Set(sentDays).count, 900, "every day once, none repeated")
        XCTAssertTrue(defaults.bool(forKey: LeaderboardClient.Keys.backfillDone))

        // After that, ordinary hourly reports from the last report's day.
        clock = clock.addingTimeInterval(3600)
        transport.sent.removeAll()
        await c.reportIfDue()
        XCTAssertTrue(transport.sent.isEmpty, "nothing changed since the backfill")
    }

    func testInterruptedBackfillResumesFromItsCursor() async throws {
        let history = (0..<500).map { rec($0, words: 10) }
        let c = client(records: { history })
        transport.replies["/v1/name"] = (200, Data(#"{"ok":true,"displayName":"Night-Owl"}"#.utf8))
        transport.queued["/v1/report"] = [(200, Data("{}".utf8)), (429, Data("{}".utf8))]
        _ = await c.join(name: "Night-Owl")
        XCTAssertEqual(transport.bodies(to: "/v1/report").count, 2)
        XCTAssertFalse(defaults.bool(forKey: LeaderboardClient.Keys.backfillDone))
        let cursor = try XCTUnwrap(defaults.string(forKey: LeaderboardClient.Keys.backfillCursor))

        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/report").count, 2, "waits after a 429")
        clock = clock.addingTimeInterval(LeaderboardClient.minReportGap)
        await c.reportIfDue()
        let last = try XCTUnwrap(transport.bodies(to: "/v1/report").last)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: last) as? [String: Any])
        let days = try XCTUnwrap(obj["days"] as? [[String: Any]])
        XCTAssertEqual(days.count, 100, "only what's left")
        XCTAssertGreaterThan(days.first?["day"] as? String ?? "", cursor)
        XCTAssertTrue(defaults.bool(forKey: LeaderboardClient.Keys.backfillDone))
    }

    func testAlreadyJoinedPeopleSendTheirHistoryOnce() async throws {
        // Someone who joined before this version: joined, but no backfill flag yet.
        defaults.set("aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", forKey: LeaderboardClient.Keys.installId)
        defaults.set("Night-Owl", forKey: LeaderboardClient.Keys.displayName)
        defaults.set("2026-12-17", forKey: LeaderboardClient.Keys.lastReportDay)
        defaults.set(clock, forKey: LeaderboardClient.Keys.lastSentAt)
        let c = client(records: { [self.rec(0, words: 10), self.rec(120, words: 40)] })
        await c.reportIfDue()
        let body = try XCTUnwrap(transport.bodies(to: "/v1/report").first)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual((obj["days"] as? [[String: Any]])?.first?["day"] as? String, "2026-08-20", "from the oldest day, despite the hourly limit")
        XCTAssertEqual(obj["backfillComplete"] as? Bool, true)
        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/report").count, 1, "once")
    }

    func testGrantedHistoryImportTriggersOneResend() async throws {
        let c = await joined(records: [rec(0, words: 10), rec(200, words: 40)])
        transport.sent.removeAll()
        transport.replies["/v1/me"] = (200, Data(#"{"name":"Night-Owl","rank":1,"total":1,"words":10,"wpm":0,"streak":1,"historyImport":true,"historyComplete":false}"#.utf8))
        await c.load(range: .all, sort: .words)
        try await Task.sleep(nanoseconds: 50_000_000)
        let resent = transport.bodies(to: "/v1/report")
        XCTAssertEqual(resent.count, 1)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: resent[0]) as? [String: Any])
        XCTAssertEqual((obj["days"] as? [Any])?.count, 2, "the whole history again")
        XCTAssertEqual(obj["backfillComplete"] as? Bool, true)

        // Once complete, no more re-sends.
        transport.replies["/v1/me"] = (200, Data(#"{"name":"Night-Owl","rank":1,"total":1,"words":10,"wpm":0,"streak":1,"historyImport":true,"historyComplete":true}"#.utf8))
        await c.load(range: .all, sort: .words)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(transport.bodies(to: "/v1/report").count, 1)
    }

    func testWPMUsesLast100QualifyingDictations() {
        var recs: [DictationRecord] = []
        recs.append(rec(9, words: 10_000, audio: 60))              // pushed out by the 100 below
        recs += (0..<100).map { _ in rec(1, words: 150, audio: 60) }
        recs.append(rec(0, words: 900, audio: 500))                // too long, ignored
        recs.append(rec(0, words: 0, audio: 20))                   // no words, ignored
        recs.append(rec(0, words: 50, audio: 0))                   // no audio, ignored
        XCTAssertEqual(LeaderboardClient.wpm(records: recs), 150)
        XCTAssertEqual(LeaderboardClient.wpm(records: [rec(0, words: 100, audio: 45)]), 133)
        XCTAssertEqual(LeaderboardClient.wpm(records: []), 0)
    }

    func testStreak() {
        func s(_ days: [Int]) -> Int {
            LeaderboardClient.streak(records: days.map { rec($0, words: 1) }, now: clock, calendar: utc)
        }
        XCTAssertEqual(s([0, 1, 2, 4]), 3)
        XCTAssertEqual(s([1, 2]), 2, "today without a dictation yet keeps yesterday's streak")
        XCTAssertEqual(s([2, 3]), 0)
        XCTAssertEqual(s([]), 0)
    }

    // MARK: Sending

    func testSendsAtMostOnceAMinuteAndOnlyWhenChanged() async {
        var records = [rec(0, words: 100)]
        let c = await joined(records: [])
        c.attach { records }
        defaults.removeObject(forKey: LeaderboardClient.Keys.lastSentAt)
        defaults.removeObject(forKey: LeaderboardClient.Keys.lastSentPayload)
        transport.sent.removeAll()

        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/report").count, 1)

        clock = clock.addingTimeInterval(30)
        records.append(rec(0, words: 50))
        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/report").count, 1, "less than a minute later")

        clock = clock.addingTimeInterval(30)
        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/report").count, 2)

        clock = clock.addingTimeInterval(3600)
        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/report").count, 2, "nothing changed")
    }

    func testReportWaitsForDictationToSettleButNotForever() {
        let start = SharingFixtures.now
        XCTAssertEqual(LeaderboardClient.reportDelay(firstUnreported: start, now: start), LeaderboardClient.settleDelay)
        XCTAssertEqual(LeaderboardClient.reportDelay(firstUnreported: start, now: start.addingTimeInterval(540)), 60)
        XCTAssertEqual(LeaderboardClient.reportDelay(firstUnreported: start, now: start.addingTimeInterval(900)), 0)
    }

    func testServerWaitIsHonored() async {
        var records = [rec(0, words: 100)]
        let c = await joined(records: [])
        c.attach { records }
        defaults.removeObject(forKey: LeaderboardClient.Keys.lastSentAt)
        transport.sent.removeAll()
        records.append(rec(0, words: 5))
        transport.queued["/v1/report"] = [(429, Data(#"{"error":"one report per hour","retryAfter":1500}"#.utf8))]
        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/report").count, 1)

        clock = clock.addingTimeInterval(1400)
        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/report").count, 1, "still inside the server's wait")

        clock = clock.addingTimeInterval(100)
        await c.reportIfDue()
        XCTAssertEqual(transport.bodies(to: "/v1/report").count, 2)
        XCTAssertNil(defaults.object(forKey: LeaderboardClient.Keys.retryAt))
    }

    func testReportBeforeViewingRefreshesTheRank() async throws {
        var records = [rec(0, words: 100)]
        let c = await joined(records: [])
        c.attach { records }
        transport.replies["/v1/me"] = (200, Data(#"{"name":"Night-Owl","rank":3,"total":9,"words":100,"wpm":150,"streak":1}"#.utf8))
        _ = await c.myRankSummary()
        let meCalls = { self.transport.sent.filter { $0.url.path == "/v1/me" }.count }
        XCTAssertEqual(meCalls(), 1)

        clock = clock.addingTimeInterval(120)
        records.append(rec(0, words: 40))
        await c.refreshBeforeViewing()
        _ = await c.myRankSummary()
        XCTAssertEqual(meCalls(), 2, "a new report drops the cached rank")
    }

    func testFailedReportIsRetried() async {
        let c = await joined(records: [rec(0, words: 10)])
        defaults.removeObject(forKey: LeaderboardClient.Keys.lastSentAt)
        defaults.removeObject(forKey: LeaderboardClient.Keys.lastSentPayload)
        transport.status = 500
        await c.reportIfDue()
        XCTAssertNil(defaults.string(forKey: LeaderboardClient.Keys.lastSentPayload))
        transport.status = 200
        await c.reportIfDue()
        XCTAssertNotNil(defaults.string(forKey: LeaderboardClient.Keys.lastSentPayload))
    }

    // MARK: Leave

    func testLeaveDeletesThenClears() async throws {
        let c = await joined()
        let id = try XCTUnwrap(c.installId)
        let left = await c.leave()
        XCTAssertTrue(left)
        let req = try XCTUnwrap(transport.sent.last)
        XCTAssertEqual(req.method, "DELETE")
        XCTAssertEqual(req.url.path, "/v1/me")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: req.body ?? Data()) as? [String: String], ["installId": id])
        XCTAssertNil(c.installId)
        XCTAssertFalse(c.isJoined)
    }

    func testLeaveKeepsIdWhenServerFails() async {
        let c = await joined()
        transport.status = 503
        let left = await c.leave()
        XCTAssertFalse(left)
        XCTAssertNotNil(c.installId)
    }

    // MARK: Several Macs on one entry

    private let linkedReply = Data(#"{"ok":true,"displayName":"Psy","macs":2}"#.utf8)

    func testLinkJoinsTheEntryAndReportsWithoutAName() async throws {
        let c = client(records: { [self.rec(0, words: 10), self.rec(3, words: 20)] })
        transport.replies["/v1/link"] = (200, linkedReply)
        let r = await c.link(code: " k7p2-xq9m ")
        XCTAssertEqual(r, .joined)
        let sent = try XCTUnwrap(transport.bodies(to: "/v1/link").first)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: sent) as? [String: String])
        XCTAssertEqual(obj["code"], "K7P2XQ9M")
        XCTAssertEqual(obj["installId"], c.installId)
        XCTAssertEqual([c.displayName, c.isJoined ? "joined" : nil], ["Psy", "joined"])
        XCTAssertTrue(c.linked)
        XCTAssertEqual(c.macs, 2)

        // This Mac's history goes out right away, without a name: the entry has it.
        let report = try XCTUnwrap(transport.bodies(to: "/v1/report").first)
        XCTAssertEqual(SharingFixtures.keys(report), ["installId", "appVersion", "days", "wpm", "streak", "chip",
                                                      "backfill", "backfillComplete"])
        XCTAssertFalse(c.previewJSON().contains("displayName"))
    }

    func testBadCodesAreRefused() async {
        let c = client()
        for bad in ["", "K7P2", "K7P2-XQ9MM", "O7P2-XQ9M", "I1L0-0000"] {
            guard case .invalid = await c.link(code: bad) else { return XCTFail(bad) }
        }
        XCTAssertTrue(transport.sent.isEmpty, "checked before anything is sent")
        transport.replies["/v1/link"] = (404, Data(#"{"code":"bad_code"}"#.utf8))
        guard case .invalid(let m) = await c.link(code: "K7P2-XQ9M") else { return XCTFail("expected invalid") }
        XCTAssertTrue(m.contains("10 minutes"))
        XCTAssertFalse(c.isJoined)
        XCTAssertNil(c.installId, "no ID kept for a failed link")
    }

    func testALinkedMacTakenOffItsEntryStops() async {
        let c = client(records: { [self.rec(0, words: 10)] })
        transport.replies["/v1/link"] = (200, linkedReply)
        _ = await c.link(code: "K7P2XQ9M")
        clock = clock.addingTimeInterval(600)
        transport.queued["/v1/report"] = [(404, Data(#"{"code":"not_joined"}"#.utf8))]
        defaults.set(false, forKey: LeaderboardClient.Keys.backfillDone)
        await c.reportIfDue()
        XCTAssertFalse(c.isJoined)
        XCTAssertFalse(c.linked)
        XCTAssertEqual(c.macs, 1)
    }

    func testMakingACodeForAnotherMac() async {
        let c = await joined()
        transport.replies["/v1/link/code"] = (200, Data(#"{"code":"K7P2-XQ9M","expiresIn":600}"#.utf8))
        let r = await c.makeLinkCode()
        XCTAssertEqual(r, .code("K7P2-XQ9M", expires: clock.addingTimeInterval(600)))
        transport.replies["/v1/link/code"] = (409, Data(#"{"code":"full"}"#.utf8))
        guard case .failed(let m) = await c.makeLinkCode() else { return XCTFail("expected failure") }
        XCTAssertTrue(m.contains("5 Macs"))
        let notJoined = client()
        guard case .failed = await notJoined.makeLinkCode() else { return XCTFail("not joined") }
    }

    func testAllMyMacsTotalsOnlyWithSeveralMacs() async throws {
        let c = await joined()
        let r = #"{"words":2050,"minutesSaved":41}"#
        let body = { (macs: Int) in
            Data(#"{"macs":\#(macs),"wpm":134,"streak":3,"today":{"words":1000,"minutesSaved":20},"week":\#(r),"month":\#(r),"year":\#(r),"all":\#(r)}"#.utf8)
        }
        transport.replies["/v1/me/totals"] = (200, body(2))
        let loaded = await c.totals()
        let t = try XCTUnwrap(loaded)
        XCTAssertEqual([t.macs, t.today.words, t.year.words, t.wpm], [2, 1000, 2050, 134])
        XCTAssertEqual(c.macs, 2)
        transport.replies["/v1/me/totals"] = (200, body(1))
        let single = await c.totals()
        XCTAssertNil(single)
        XCTAssertEqual(c.macs, 1)
    }

    func testTheEntrysNameFollowsTheServer() async {
        let c = await joined()
        transport.replies["/v1/me"] = (200, Data(#"{"name":"Psy","rank":1,"total":3,"words":10,"wpm":0,"streak":1,"linked":true,"macs":3}"#.utf8))
        await c.load(range: .year, sort: .words)
        XCTAssertEqual(c.displayName, "Psy")
        XCTAssertTrue(c.linked)
        XCTAssertEqual(c.macs, 3)
        XCTAssertTrue(transport.sent.contains { $0.url.query?.hasPrefix("range=year&sort=words") == true })
    }

    // MARK: Ranges, badges, rank summary

    func testRangeSortRules() {
        XCTAssertEqual(LeaderboardRange.allCases, [.today, .week, .month, .year, .all])
        XCTAssertEqual(LeaderboardRange.year.label, "Year to date")
        XCTAssertEqual(LeaderboardRange.year.sorts, [.words, .wpm, .streak, .time])
        XCTAssertEqual(LeaderboardSort.allCases.map(\.shortLabel), ["Words", "Speed", "Streak", "Time saved"])
        XCTAssertEqual(LeaderboardRange.today.sorts, [.words, .time])
        XCTAssertEqual(LeaderboardRange.week.sorts, [.words, .time])
        XCTAssertEqual(LeaderboardRange.month.sorts, [.words, .wpm, .streak, .time])
        XCTAssertEqual(LeaderboardRange.all.sorts, [.words, .wpm, .streak, .time])
    }

    func testTimeSortForEveryRange() async throws {
        let c = await joined()
        transport.replies["/v1/leaderboard"] = (200, Data(#"{"range":"today","sort":"time","total":1,"entries":[{"rank":1,"name":"Night-Owl","words":300,"minutesSaved":95.5,"wpm":150,"streak":2,"chip":null}]}"#.utf8))
        await c.load(range: .today, sort: .time)
        let url = try XCTUnwrap(transport.sent.last { $0.url.path == "/v1/leaderboard" }?.url)
        XCTAssertEqual(url.query, "range=today&sort=time")
        XCTAssertEqual(c.page?.entries.first?.minutesSaved, 95.5)
        XCTAssertEqual(StatFormat.duration(minutes: 95.5), "1 h 36 min")
    }

    func testLoadFallsBackToWordsForShortRanges() async throws {
        let c = await joined()
        await c.load(range: .week, sort: .wpm)
        let url = try XCTUnwrap(transport.sent.first { $0.url.path == "/v1/leaderboard" }?.url)
        XCTAssertEqual(url.query, "range=week&sort=words")
    }

    func testBadges() {
        XCTAssertEqual(LeaderboardClient.badge(topPercent: 1), "Top 1%")
        XCTAssertEqual(LeaderboardClient.badge(topPercent: 7), "Top 10%")
        XCTAssertEqual(LeaderboardClient.badge(topPercent: 50), "Top 50%")
        XCTAssertNil(LeaderboardClient.badge(topPercent: 51))
        XCTAssertNil(LeaderboardClient.badge(topPercent: nil))
    }

    func testRankSummaryIsCachedAndNilWhenNotJoined() async throws {
        let notJoined = client()
        let none = await notJoined.myRankSummary()
        XCTAssertNil(none)
        XCTAssertTrue(transport.sent.isEmpty)

        let c = await joined()
        transport.replies["/v1/me"] = (200, Data(#"{"name":"Night-Owl","rank":1234,"total":5000,"words":10,"wpm":150,"streak":3,"wpmTopPercent":8}"#.utf8))
        let summary = await c.myRankSummary()
        let first = try XCTUnwrap(summary)
        XCTAssertEqual(first.value, "#\(StatFormat.count(1234))")
        XCTAssertEqual(first.label, "Last 7 days · Top 10% speed")
        let calls = transport.sent.count
        _ = await c.myRankSummary()
        XCTAssertEqual(transport.sent.count, calls, "second call within five minutes is cached")
        clock = clock.addingTimeInterval(301)
        _ = await c.myRankSummary()
        XCTAssertEqual(transport.sent.count, calls + 1)
    }

    func testRankSummaryNilOffline() async {
        let c = await joined()
        transport.replies["/v1/me"] = (0, Data())
        let summary = await c.myRankSummary()
        XCTAssertNil(summary)
    }
}
