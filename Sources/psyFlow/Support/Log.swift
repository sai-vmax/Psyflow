import Foundation

/// Logs to NSLog and to ~/Library/Application Support/psyFlow/psyflow.log.
///
/// The .app and bare debug builds share the file, so each line carries the PID. The file rotates
/// to `psyflow.log.1` past `maxBytes`.
enum Log {
    static let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("psyFlow", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("psyflow.log")
    }()

    static let maxBytes = 2_000_000

    private static let pid = ProcessInfo.processInfo.processIdentifier

    private static let df: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f
    }()
    private static let queue = DispatchQueue(label: "com.psyflow.log")

    private static func write(_ level: String, _ msg: String) {
        // Pass the message as a `%@` argument, never as the format string: `msg` can contain `%`
        // (e.g. percent-encoded URLs), which NSLog would read as format directives and crash.
        NSLog("%@", "[Psyflow] \(msg)")
        let line = "\(df.string(from: Date())) [\(pid)] [\(level)] \(msg)\n"
        queue.async {
            rotate(fileURL, maxBytes: maxBytes)   // safe here: the queue is serial
            guard let data = line.data(using: .utf8) else { return }
            if let fh = try? FileHandle(forWritingTo: fileURL) {
                fh.seekToEndOfFile(); fh.write(data); try? fh.close()
            } else {
                try? data.write(to: fileURL)
            }
        }
    }

    /// Moves `url` to `url.1`, replacing any old backup, once it exceeds `maxBytes`. The next write
    /// creates a fresh file. Returns true if it rotated.
    @discardableResult
    static func rotate(_ url: URL, maxBytes: Int) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.intValue, size > maxBytes else { return false }
        let rotated = url.appendingPathExtension("1")
        try? FileManager.default.removeItem(at: rotated)
        do { try FileManager.default.moveItem(at: url, to: rotated); return true }
        catch { return false }
    }

    static func info(_ msg: String)  { write("INFO", msg) }

    /// Waits for queued lines to reach the file. Call before the process exits.
    static func flush() { queue.sync {} }
    static func warn(_ msg: String)  { write("WARN", msg) }
    static func error(_ msg: String) { write("ERROR", msg) }
}
