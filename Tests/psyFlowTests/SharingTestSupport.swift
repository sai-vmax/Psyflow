import Foundation
@testable import psyFlow

/// Records requests instead of sending them. Replies can be set per path.
final class FakeSharingTransport: SharingTransport {
    var sent: [(method: String, url: URL, body: Data?)] = []
    var status = 200
    var reply = Data("{}".utf8)
    var replies: [String: (Int, Data)] = [:]
    /// One-off replies per path, used before `replies`.
    var queued: [String: [(Int, Data)]] = [:]

    func send(method: String, url: URL, body: Data?) async throws -> (status: Int, data: Data) {
        sent.append((method, url, body))
        if var q = queued[url.path], !q.isEmpty {
            let r = q.removeFirst()
            queued[url.path] = q
            return r
        }
        if let r = replies[url.path] { return r }
        return (status, reply)
    }

    func bodies(to path: String) -> [Data] {
        sent.filter { $0.url.path == path }.compactMap(\.body)
    }
}

enum SharingFixtures {
    static var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// 2026-12-18 15:00 UTC.
    static let now = Date(timeIntervalSince1970: 1_797_606_000)

    static func record(daysAgo: Int, hour: Int = 10, words: Int, audio: Double = 30,
                       text: String = "secret words", from now: Date = now) -> DictationRecord {
        let day = utc.date(byAdding: .day, value: -daysAgo, to: utc.startOfDay(for: now))!
        return DictationRecord(timestamp: day.addingTimeInterval(Double(hour) * 3600),
                               appBundleID: "com.example.Mail", appName: "Mail", modeKey: "email",
                               words: words, characters: words * 5, audioSeconds: audio, processingSeconds: 0.4,
                               text: text, audioPath: "recordings/x.wav", snippet: false)
    }

    static func keys(_ data: Data) -> Set<String> {
        Set(((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?.keys.map { $0 } ?? [])
    }
}
