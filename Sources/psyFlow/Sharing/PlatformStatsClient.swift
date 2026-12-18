import Foundation

/// Totals across everyone who shares anonymous usage stats, from GET /v1/platform.
struct PlatformStats: Decodable, Equatable {
    var ready: Bool
    var wordsToday: Int?
    var wordsThisWeek: Int?
    var wordsAllTime: Int?
    var minutesSavedToday: Double?
    var minutesSavedThisWeek: Double?
    var minutesSavedAllTime: Double?
    var averageWpm: Int?
    var tokensAllTime: Int?
    var cloudCostSavedUSDAllTime: Double?
    var subscriptionSavedUSDAllTime: Double?
    var peopleActive30d: Int?
}

/// Loads the "Across Psyflow" totals. No ID is sent; it's the same public data the web page shows.
@MainActor
final class PlatformStatsClient: ObservableObject {
    static let shared = PlatformStatsClient()

    @Published private(set) var stats: PlatformStats?

    let baseURL: String
    var isAvailable: Bool { !baseURL.isEmpty }

    private let transport: SharingTransport
    private let now: () -> Date
    private var loadedAt: Date?

    init(baseURL: String = SharingServer.baseURL, transport: SharingTransport = URLSessionTransport(),
         now: @escaping () -> Date = Date.init) {
        self.baseURL = baseURL
        self.transport = transport
        self.now = now
    }

    /// Refreshes at most every five minutes (the server caches that long anyway).
    /// Leaves `stats` nil when the server is unset, unreachable, or doesn't have enough people yet.
    func load() async {
        guard isAvailable else { return }
        if let at = loadedAt, now().timeIntervalSince(at) < 300 { return }
        do {
            let (status, data) = try await transport.send(method: "GET", url: SharingServer.url(baseURL, "/v1/platform"), body: nil)
            guard (200..<300).contains(status) else { return }
            let s = try JSONDecoder().decode(PlatformStats.self, from: data)
            stats = s.ready ? s : nil
            loadedAt = now()
        } catch {
            // Keep whatever was shown before.
        }
    }

    /// "27% faster than average", "12% slower than average" or "About average".
    nonisolated static func comparison(mine: Int, average: Int) -> String {
        guard average > 0 else { return "" }
        let diff = Int((Double(mine - average) / Double(average) * 100).rounded())
        if abs(diff) < 3 { return "About average" }
        return diff > 0 ? "\(diff)% faster than average" : "\(-diff)% slower than average"
    }
}
