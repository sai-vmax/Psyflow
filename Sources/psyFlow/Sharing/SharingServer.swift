import Foundation

/// Where the opt-in leaderboard and usage stats go. Both are off by default, and nothing is
/// sent anywhere while `baseURL` is empty: the UI shows them as coming soon.
enum SharingServer {
    /// The deployed Worker, e.g. "https://api.<subdomain>.workers.dev".
    static let baseURL = "https://api.psyflow.workers.dev"
    /// The public leaderboard page (docs/leaderboard/index.html once hosted). Empty hides the link.
    static let leaderboardPageURL = "https://sai-vmax.github.io/Psyflow/leaderboard/"

    /// https only, except a local `wrangler dev` server.
    static func url(_ base: String, _ path: String) throws -> URL {
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        guard let url = URL(string: trimmed + path),
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1"].contains(url.host ?? ""))
        else { throw URLError(.badURL) }
        return url
    }
}

protocol SharingTransport {
    func send(method: String, url: URL, body: Data?) async throws -> (status: Int, data: Data)
}

/// Ephemeral session: no cookies, no cache, and a plain user agent without OS details.
/// Each client gets its own instance, so leaderboard and usage requests never share a session.
final class URLSessionTransport: SharingTransport {
    private let session: URLSession

    init() {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 15
        c.httpAdditionalHeaders = ["User-Agent": "Psyflow"]
        session = URLSession(configuration: c)
    }

    func send(method: String, url: URL, body: Data?) async throws -> (status: Int, data: Data) {
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: req)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}

enum SharingJSON {
    /// Sorted, pretty JSON: what's sent is byte-for-byte what the preview shows.
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(value)
    }

    static func string<T: Encodable>(_ value: T) -> String {
        (try? encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

/// yyyy-MM-dd in the given calendar.
enum SharingDay {
    static func string(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(_ s: String, calendar: Calendar) -> Date? {
        let parts = s.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
