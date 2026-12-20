import Foundation

/// Runs a local llama.cpp `llama-server` subprocess for LLM cleanup. It stays warm between
/// dictations, since loading the model is the slow part, and shuts down after an idle period.
/// Requests go to `/v1/chat/completions`, so the server applies the GGUF's own chat template.
///
/// A server left over from a previous run is adopted and its PID recorded, so it can still be killed.
final class LlamaServer {
    private(set) var modelURL: URL
    let binaryURL: URL
    private let port: Int
    private var process: Process?
    private var managedPID: pid_t?       // child process, or an adopted leftover on `port`
    private var retiringPID: pid_t?      // server stopped by switchModel, possibly still exiting
    private var launching = false

    var idleUnloadAfter: TimeInterval = 10 * 60
    private var idleItem: DispatchWorkItem?

    init(binary: URL, model: URL, port: Int = 8231) {
        self.binaryURL = binary; self.modelURL = model; self.port = port
    }

    // MARK: - Completion

    /// Runs a system and user chat completion. Returns the reply text, or nil on failure.
    func chat(system: String, user: String, maxTokens: Int = 512, temperature: Double = 0.3) async -> String? {
        guard await ensureRunning() else { return nil }
        scheduleIdleUnload()

        let url = URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!
        let body: [String: Any] = [
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
            "temperature": temperature, "max_tokens": maxTokens, "stream": false,
        ]
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var req = URLRequest(url: url); req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = payload; req.timeoutInterval = 60

        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: req) }
        catch { Log.warn("llama chat request failed (server crashed?): \(error.localizedDescription)"); return nil }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            Log.warn("llama chat HTTP \(http.statusCode): \(String(data: data, encoding: .utf8)?.prefix(200) ?? "")")
            return nil
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let content = msg["content"] as? String else {
            Log.warn("llama chat: unexpected response shape")
            return nil
        }
        if let finish = choices.first?["finish_reason"] as? String, finish == "length" {
            Log.warn("llama output truncated at max_tokens=\(maxTokens) — increasing the limit may help")
        }
        return Self.unwrap(content.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Small models sometimes echo the triple quotes or code fence the transcript was wrapped in,
    /// or put the whole reply in quotes. Strips one such wrapper around the entire reply.
    static func unwrap(_ reply: String) -> String {
        var r = reply
        for fence in ["\"\"\"", "```"] where r.hasPrefix(fence) && r.hasSuffix(fence) && r.count >= fence.count * 2 {
            r = String(r.dropFirst(fence.count).dropLast(fence.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for (open, close) in [("\"", "\""), ("“", "”")] where r.count >= 2 && r.hasPrefix(open) && r.hasSuffix(close) {
            let inner = r.dropFirst().dropLast()
            if !inner.contains(open) && !inner.contains(close) { r = String(inner) }
        }
        return r
    }

    // MARK: - Lifecycle

    /// Starts the server (or keeps it alive) in the background, so the model loads while the
    /// person is still talking instead of after they let go.
    func prewarm() {
        Task { if await self.ensureRunning() { self.scheduleIdleUnload() } }
    }

    /// Points the server at another model. A running server is stopped and started again with it;
    /// otherwise the next request starts it.
    func switchModel(to url: URL) {
        guard url.standardizedFileURL != modelURL.standardizedFileURL else { return }
        let wasRunning = process?.isRunning == true || managedPID != nil
        retiringPID = managedPID ?? process?.processIdentifier
        shutdown()
        modelURL = url
        Log.info("llama-server model set to \(url.lastPathComponent)")
        if wasRunning {
            Task { if await self.ensureRunning() { self.scheduleIdleUnload() } }
        }
    }

    /// Reuses the running child, adopts a healthy leftover server, or launches a new one.
    private func ensureRunning() async -> Bool {
        // Don't adopt a server that is still shutting down with the previous model.
        if let pid = retiringPID {
            for _ in 0..<12 where kill(pid, 0) == 0 { try? await Task.sleep(nanoseconds: 250_000_000) }
            retiringPID = nil
        }
        if process?.isRunning == true, await probeHealthy(attempts: 2) { return true }
        if await probeHealthy(attempts: 1) {                 // leftover, e.g. after a crash
            if managedPID == nil { managedPID = Self.pidOnPort(port) }
            return true
        }
        if launching { return await probeHealthy(attempts: 80) }   // another call is starting it
        launching = true
        defer { launching = false }

        let p = Process()
        p.executableURL = binaryURL
        p.arguments = ["-m", modelURL.path, "--port", "\(port)", "-c", "4096", "-ngl", "99", "--no-webui"]
        let logURL = binaryURL.deletingLastPathComponent().appendingPathComponent("server.log")
        Log.rotate(logURL, maxBytes: Log.maxBytes)   // keeps one .1 backup
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        if let fh = try? FileHandle(forWritingTo: logURL) {
            fh.seekToEndOfFile()   // append across launches
            p.standardOutput = fh; p.standardError = fh
        }
        do { try p.run() } catch { Log.error("llama-server launch failed: \(error.localizedDescription)"); return false }
        process = p
        managedPID = p.processIdentifier

        let ok = await probeHealthy(attempts: 80)            // first model load can take a few seconds
        Log.info(ok ? "llama-server warm on :\(port) (\(modelURL.lastPathComponent))" : "llama-server failed health check")
        return ok
    }

    /// Polls /health up to `attempts` times, 0.5 s apart, with a 1 s timeout per request.
    private func probeHealthy(attempts: Int) async -> Bool {
        let url = URL(string: "http://127.0.0.1:\(port)/health")!
        var req = URLRequest(url: url); req.timeoutInterval = 1
        for _ in 0..<attempts {
            if let (d, _) = try? await URLSession.shared.data(for: req),
               let s = String(data: d, encoding: .utf8), s.contains("\"ok\"") { return true }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }

    /// Sends SIGTERM to the managed server and SIGKILL two seconds later, so an ignored shutdown
    /// can't leave an orphan holding memory and the port.
    func shutdown() {
        let child = process
        var pid = managedPID ?? child?.processIdentifier
        if pid == getpid() { pid = nil }   // never signal ourselves
        process = nil; managedPID = nil
        child?.terminate()
        if let pid, pid > 0 {
            kill(pid, SIGTERM)
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { kill(pid, SIGKILL) }   // no-op if already gone
        }
    }

    private func scheduleIdleUnload() {
        DispatchQueue.main.async {
            self.idleItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.shutdown(); Log.info("llama-server unloaded (idle); freed model memory")
            }
            self.idleItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + self.idleUnloadAfter, execute: item)
        }
    }

    /// PID of the server listening on a TCP port, via lsof. Only the listener counts: a plain
    /// `-i tcp:PORT` also lists clients, including this app while it has a connection open.
    private static func pidOnPort(_ port: Int) -> pid_t? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-ti", "tcp:\(port)", "-sTCP:LISTEN"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return out.split(separator: "\n").compactMap { pid_t($0.trimmingCharacters(in: .whitespaces)) }
            .first { $0 != getpid() }
    }

    // MARK: - Discovery

    static let modelOverrideKey = "llmModelPath"

    /// The support-folder engine (where ModelManager installs it), else one bundled with the app.
    static func defaultBinary() -> URL? {
        let support = ModeStore.supportDir.appendingPathComponent("engines/llama/llama-server")
        if FileManager.default.isExecutableFile(atPath: support.path) { return support }
        return bundledBinary()
    }

    static func bundledBinary() -> URL? {
        guard let bundled = Bundle.main.resourceURL?.appendingPathComponent("engines/llama/llama-server"),
              FileManager.default.isExecutableFile(atPath: bundled.path) else { return nil }
        return bundled
    }

    static func defaultModel() -> URL? {
        let dir = ModeStore.supportDir.appendingPathComponent("engines/models")
        ModelManager.adoptLegacyModelPath(modelsDir: dir)
        return resolveModel(override: nil,
                            selectedFile: ModelManager.selectedTier()?.file.name
                                ?? UserDefaults.standard.string(forKey: ModelManager.customFileKey),
                            modelsDir: dir)
    }

    /// The `llmModelPath` override if it exists, then the tier picked in Settings if downloaded, then
    /// any .gguf in the models folder.
    static func resolveModel(override: String?, selectedFile: String?, modelsDir dir: URL,
                             secure: Bool = SecureMode.isOn()) -> URL? {
        if let override, FileManager.default.fileExists(atPath: override) { return URL(fileURLWithPath: override) }
        if let selectedFile {
            let url = dir.appendingPathComponent(selectedFile)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        // Any .gguf in the models folder that may load (Secure mode skips the rest); Qwen first
        // when several are present.
        let ggufs = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasSuffix(".gguf") && (!secure || SecureMode.allows(origin: ModelTier.origin(forFile: $0))) }.sorted()
        let candidates = (ggufs.filter { $0.lowercased().hasPrefix("qwen") } + ggufs)
            .map { dir.appendingPathComponent($0).path }
        return candidates.first { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }
}
