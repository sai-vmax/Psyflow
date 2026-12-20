import Foundation
import CryptoKit
import Darwin

/// A download pinned to an exact size and SHA-256.
struct PinnedFile: Hashable {
    let name: String
    let url: URL
    let bytes: Int64
    let sha256: String
}

/// One choice of cleanup model. Bigger models follow the prompt more carefully but load and run slower.
struct ModelTier: Identifiable, Hashable {
    enum Kind: String, CaseIterable { case light, standard, heavy, max }

    let kind: Kind
    let name: String
    let model: String
    let origin: String       // ISO country of the model's maker; Secure mode loads allied origins only
    let summary: String
    let file: PinnedFile
    let memoryGB: Int        // rough resident size with the 4k context LlamaServer uses
    let offeredFromGB: Int   // smallest Mac the tier is listed on
    var id: Kind { kind }

    // Single-file Q4_K_M quants pinned to a repo commit: IBM's own for Granite, bartowski's for Qwen.
    // Sizes and hashes come from the Hugging Face API (lfs.size, lfs.oid).
    static let graniteMicro = ModelTier(
        kind: .light, name: "Light", model: "Granite 4.0 Micro", origin: "US",
        summary: "Fastest. Made for 8 GB Macs.",
        file: PinnedFile(
            name: "granite-4.0-micro-Q4_K_M.gguf",
            url: URL(string: "https://huggingface.co/ibm-granite/granite-4.0-micro-GGUF/resolve/55cded3dcb8ab9f0fdd5373f4e960ffb7fda1c61/granite-4.0-micro-Q4_K_M.gguf")!,
            bytes: 2_099_502_528,
            sha256: "97c417dcc0534b0737c74016fb2af083cb17c3b51eaac621192d23961b7024eb"),
        memoryGB: 3, offeredFromGB: 0)

    /// The tiers outside Secure mode.
    static let standard: [ModelTier] = [
        graniteMicro,
        ModelTier(kind: .standard, name: "Standard", model: "Qwen2.5 7B Instruct", origin: "CN",
                  summary: "Best balance of speed and quality.",
                  file: PinnedFile(
                    name: "Qwen2.5-7B-Instruct-Q4_K_M.gguf",
                    url: URL(string: "https://huggingface.co/bartowski/Qwen2.5-7B-Instruct-GGUF/resolve/8911e8a47f92bac19d6f5c64a2e2095bd2f7d031/Qwen2.5-7B-Instruct-Q4_K_M.gguf")!,
                    bytes: 4_683_074_240,
                    sha256: "65b8fcd92af6b4fefa935c625d1ac27ea29dcb6ee14589c55a8f115ceaaa1423"),
                  memoryGB: 6, offeredFromGB: 0),
        ModelTier(kind: .heavy, name: "Heavy", model: "Qwen2.5 14B Instruct", origin: "CN",
                  summary: "More careful rewrites. Slower.",
                  file: PinnedFile(
                    name: "Qwen2.5-14B-Instruct-Q4_K_M.gguf",
                    url: URL(string: "https://huggingface.co/bartowski/Qwen2.5-14B-Instruct-GGUF/resolve/05244aa5d871c661c80082a15d3bce44714d068d/Qwen2.5-14B-Instruct-Q4_K_M.gguf")!,
                    bytes: 8_988_110_976,
                    sha256: "e47ad95dad6ff848b431053b375adb5d39321290ea2c638682577dafca87c008"),
                  memoryGB: 10, offeredFromGB: 32),
        ModelTier(kind: .max, name: "Max", model: "Qwen2.5 32B Instruct", origin: "CN",
                  summary: "Most careful rewrites. Slowest.",
                  file: PinnedFile(
                    name: "Qwen2.5-32B-Instruct-Q4_K_M.gguf",
                    url: URL(string: "https://huggingface.co/bartowski/Qwen2.5-32B-Instruct-GGUF/resolve/2116cbb385b8ce3a4d28cf3bf1cd2039a55821a6/Qwen2.5-32B-Instruct-Q4_K_M.gguf")!,
                    bytes: 19_851_336_576,
                    sha256: "2e5f6daea180dbc59f65a40641e94d3973b5dbaa32b3c0acf54647fa874e519e"),
                  memoryGB: 21, offeredFromGB: 64),
    ]

    /// The tiers in Secure mode: IBM Granite only. There's no separate Max; a Max pick uses Heavy.
    static let secure: [ModelTier] = [
        graniteMicro,
        ModelTier(kind: .standard, name: "Standard", model: "Granite 4.0 H-Tiny", origin: "US",
                  summary: "Best balance of speed and quality.",
                  file: PinnedFile(
                    name: "granite-4.0-h-tiny-Q4_K_M.gguf",
                    url: URL(string: "https://huggingface.co/ibm-granite/granite-4.0-h-tiny-GGUF/resolve/240a43d5efe7bdcfa4205b0019bb95e4cc6e5315/granite-4.0-h-tiny-Q4_K_M.gguf")!,
                    bytes: 4_230_976_352,
                    sha256: "5a38b08c441ae1adbafb1d2b8a7167e0d48734d83af68b268cefea1eec553dcd"),
                  memoryGB: 5, offeredFromGB: 0),
        ModelTier(kind: .heavy, name: "Heavy", model: "Granite 4.0 H-Small", origin: "US",
                  summary: "Most careful rewrites. Slowest.",
                  file: PinnedFile(
                    name: "granite-4.0-h-small-Q4_K_M.gguf",
                    url: URL(string: "https://huggingface.co/ibm-granite/granite-4.0-h-small-GGUF/resolve/6522095069a86fc3186b8632850e4373dd850cac/granite-4.0-h-small-Q4_K_M.gguf")!,
                    bytes: 19_476_621_984,
                    sha256: "23c6019f2e6fa56eb8872ecf8d9d1e4b2ebf3c087fb5275257ea07602d2a38b6"),
                  memoryGB: 20, offeredFromGB: 32),
    ]

    /// No longer offered, still known by file so installs that have it keep its name and origin.
    static let retired: [ModelTier] = [
        ModelTier(kind: .light, name: "Light", model: "Qwen2.5 3B Instruct", origin: "CN",
                  summary: "Replaced by Granite 4.0 Micro.",
                  file: PinnedFile(
                    name: "Qwen2.5-3B-Instruct-Q4_K_M.gguf",
                    url: URL(string: "https://huggingface.co/bartowski/Qwen2.5-3B-Instruct-GGUF/resolve/f302c64a2269a69fb27b2f9473b362f5bb8e78d8/Qwen2.5-3B-Instruct-Q4_K_M.gguf")!,
                    bytes: 1_929_903_264,
                    sha256: "9c9f56a391a3abbd5b89d0245bf6106081bcc3173119d4229235dd9d23253f94"),
                  memoryGB: 3, offeredFromGB: 0),
    ]

    static func list(secure: Bool) -> [ModelTier] { secure ? Self.secure : standard }

    /// The tiers offered right now: the Secure mode list while it's on.
    static var all: [ModelTier] { list(secure: SecureMode.isOn()) }

    /// Every model Psyflow ships, for looking a file up whichever mode is on.
    static var catalog: [ModelTier] {
        standard + Self.secure.filter { s in !standard.contains { $0.file.name == s.file.name } } + retired
    }

    static func tier(_ kind: Kind, secure: Bool = SecureMode.isOn()) -> ModelTier {
        let tiers = list(secure: secure)
        return tiers.first { $0.kind == kind } ?? tiers.last!
    }

    /// The maker's country for a shipped model file, or nil for a file Psyflow didn't ship.
    static func origin(forFile name: String) -> String? {
        catalog.first { $0.file.name == (name as NSString).lastPathComponent }?.origin
    }

    /// "Qwen2.5 7B Instruct · Standard" for a known file, the bare file name for any other, "Not installed" for nil.
    static func displayName(file: String?) -> String {
        guard let file else { return "Not installed" }
        let name = (file as NSString).lastPathComponent
        if let t = retired.first(where: { $0.file.name == name }) { return t.model }
        if let t = catalog.first(where: { $0.file.name == name }) { return "\(t.model) · \(t.name)" }
        return (name as NSString).deletingPathExtension
    }
}

/// The llama.cpp build the app downloads when no `llama-server` is installed.
enum LlamaEngine {
    /// b13368 is the build attached to llama.cpp release v1.2.0. The tarball holds a single
    /// `llama-b13368/` folder with every tool, the dylibs they load through `@loader_path`, and
    /// LICENSE. Metal shaders are embedded in the library.
    static let tag = "b13368"
    static let archive = PinnedFile(
        name: "llama-b13368-bin-macos-arm64.tar.gz",
        url: URL(string: "https://github.com/ggml-org/llama.cpp/releases/download/b13368/llama-b13368-bin-macos-arm64.tar.gz")!,
        bytes: 17_629_551,
        sha256: "615d610946ca893197d29d6fe4fced29db4a65aafc06c6883617902cdf8b066c")
}

enum ModelSetupError: LocalizedError {
    case notEnoughSpace(needed: Int64, free: Int64)
    case checksumMismatch(String)
    case unexpectedSize(String)
    case http(Int)
    case engineMissing
    case engineDoesNotRun(String)

    var errorDescription: String? {
        let gb = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        switch self {
        case let .notEnoughSpace(needed, free):
            return "Not enough disk space. This needs \(gb(needed)) and \(gb(free)) is free."
        case .checksumMismatch(let name):
            return "\(name) didn't match its checksum and was discarded. Try again."
        case .unexpectedSize(let name):
            return "The server sent a different file than expected for \(name)."
        case .http(let code):
            return "The download failed with HTTP \(code)."
        case .engineMissing:
            return "The llama.cpp archive didn't contain llama-server."
        case .engineDoesNotRun(let detail):
            return "llama-server didn't run after install: \(detail)"
        }
    }
}

/// Downloads and tracks the llama.cpp engine and the cleanup models, and remembers which model
/// the user picked.
///
/// Files live under `<support>/engines`: `llama/` for the engine, `models/` for GGUFs and
/// `downloads/` for partial files. A partial file stays on cancel or quit, and the next attempt
/// continues from it with a Range request. Nothing lands in `models/` until its SHA-256 matches.
///
/// The picked tier only takes effect once its file is on disk, and an `llmModelPath` override beats
/// it. Installs that predate this class keep loading the model they already have.
final class ModelManager: ObservableObject {
    static let shared = ModelManager()
    static let selectionKey = "llmModelTier"

    enum Status: Equatable {
        case notDownloaded(partial: Double)   // fraction kept from an interrupted download, 0 if none
        case downloading(Double)
        case verifying
        case ready
    }

    struct Job: Equatable {
        let kind: ModelTier.Kind
        var done: Int64
        let total: Int64
        var verifying = false
        var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
    }

    @Published private(set) var job: Job?
    @Published private(set) var lastError: String?
    @Published private(set) var revision = 0   // bumped when files or the selection change

    /// Called on the main thread when the model the cleanup stage should load may have changed.
    var onActiveModelChange: (() -> Void)?

    let ramGB: Int
    private let supportDir: URL
    private let defaults: UserDefaults
    private var task: Task<Void, Never>?

    init(supportDir: URL = ModeStore.supportDir, defaults: UserDefaults = .standard,
         physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        self.supportDir = supportDir
        self.defaults = defaults
        self.ramGB = Self.ramGB(physicalMemory: physicalMemory)
    }

    var modelsDir: URL { supportDir.appendingPathComponent("engines/models", isDirectory: true) }
    var engineDir: URL { supportDir.appendingPathComponent("engines/llama", isDirectory: true) }
    private var downloadsDir: URL { supportDir.appendingPathComponent("engines/downloads", isDirectory: true) }

    // MARK: - Tiers

    static func ramGB(physicalMemory: UInt64) -> Int {
        Int((Double(physicalMemory) / 1_073_741_824).rounded())
    }

    static func recommended(ramGB: Int) -> ModelTier.Kind { ramGB < 16 ? .light : .standard }

    static func offered(ramGB: Int, secure: Bool = SecureMode.isOn()) -> [ModelTier] {
        ModelTier.list(secure: secure).filter { ramGB >= $0.offeredFromGB }
    }

    private var secure: Bool { SecureMode.isOn(in: defaults) }
    /// `kind` in the list for the current mode.
    func tier(_ kind: ModelTier.Kind) -> ModelTier { ModelTier.tier(kind, secure: secure) }

    var recommendedTier: ModelTier { tier(Self.recommended(ramGB: ramGB)) }
    var offeredTiers: [ModelTier] { Self.offered(ramGB: ramGB, secure: secure) }

    // MARK: - Selection

    static func selectedTier(in defaults: UserDefaults = .standard) -> ModelTier? {
        defaults.string(forKey: selectionKey).flatMap(ModelTier.Kind.init(rawValue:))
            .map { ModelTier.tier($0, secure: SecureMode.isOn(in: defaults)) }
    }

    /// The picked size, as stored. In Secure mode a Max pick resolves to Heavy's file.
    var selected: ModelTier.Kind? { defaults.string(forKey: Self.selectionKey).flatMap(ModelTier.Kind.init(rawValue:)) }

    /// Older builds pointed at a model with the `llmModelPath` setting. Adopt it once so nothing has to
    /// be cleared by hand: link the file into the models folder, select it (as its tier when the file
    /// name matches one), and drop the setting. Safe to call repeatedly.
    static func adoptLegacyModelPath(defaults: UserDefaults = .standard, modelsDir: URL) {
        guard let path = defaults.string(forKey: LlamaServer.modelOverrideKey) else { return }
        defer { defaults.removeObject(forKey: LlamaServer.modelOverrideKey) }
        let source = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let name = source.lastPathComponent
        let fm = FileManager.default
        try? fm.createDirectory(at: modelsDir, withIntermediateDirectories: true)
        let dest = modelsDir.appendingPathComponent(name)
        if source.deletingLastPathComponent().standardizedFileURL != modelsDir.standardizedFileURL,
           !fm.fileExists(atPath: dest.path) {
            try? fm.createSymbolicLink(at: dest, withDestinationURL: source)
        }
        if let tier = (ModelTier.standard + ModelTier.secure).first(where: { $0.file.name == name }) {
            defaults.set(tier.kind.rawValue, forKey: selectionKey)
        } else {
            defaults.set(name, forKey: customFileKey)
            defaults.removeObject(forKey: selectionKey)
        }
    }

    /// A model the person brought themselves (adopted from the old setting), by file name in models/.
    static let customFileKey = "llmModelCustomFile"
    var customFile: String? {
        defaults.string(forKey: Self.customFileKey).flatMap { name in
            FileManager.default.fileExists(atPath: modelsDir.appendingPathComponent(name).path) ? name : nil
        }
    }

    /// The model the cleanup stage loads, resolved the same way `LlamaServer.defaultModel()` does.
    var activeModel: URL? {
        LlamaServer.resolveModel(override: nil,
                                 selectedFile: selected.map { tier($0).file.name } ?? customFile,
                                 modelsDir: modelsDir)
    }


    var engineInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: engineDir.appendingPathComponent("llama-server").path)
            || LlamaServer.bundledBinary() != nil
    }

    var isReady: Bool { engineInstalled && activeModel != nil }

    func isActive(_ kind: ModelTier.Kind) -> Bool {
        activeModel?.standardizedFileURL == modelURL(kind).standardizedFileURL
    }

    /// Uses a downloaded tier. A running server restarts with it.
    func select(_ kind: ModelTier.Kind) {
        guard status(of: kind) == .ready else { return }
        defaults.set(kind.rawValue, forKey: Self.selectionKey)
        defaults.removeObject(forKey: Self.customFileKey)
        revision += 1
        onActiveModelChange?()
    }

    // MARK: - Status

    func modelURL(_ kind: ModelTier.Kind) -> URL { modelsDir.appendingPathComponent(tier(kind).file.name) }

    func status(of kind: ModelTier.Kind) -> Status {
        if let job, job.kind == kind { return job.verifying ? .verifying : .downloading(job.fraction) }
        if FileManager.default.fileExists(atPath: modelURL(kind).path) { return .ready }
        let file = tier(kind).file
        return .notDownloaded(partial: Double(partialBytes(file)) / Double(file.bytes))
    }

    /// Bytes still to fetch before `kind` works, counting the engine when it isn't installed.
    func downloadSize(for kind: ModelTier.Kind) -> Int64 {
        var n: Int64 = 0
        if !engineInstalled { n += LlamaEngine.archive.bytes - partialBytes(LlamaEngine.archive) }
        if status(of: kind) != .ready {
            let file = tier(kind).file
            n += file.bytes - partialBytes(file)
        }
        return n
    }

    private func partialURL(_ file: PinnedFile) -> URL { downloadsDir.appendingPathComponent(file.name + ".part") }

    private func partialBytes(_ file: PinnedFile) -> Int64 {
        Self.fileSize(partialURL(file)) ?? 0
    }

    static func fileSize(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    // MARK: - Download

    /// Fetches the engine if needed, then the model, then selects it. One download runs at a time.
    func download(_ kind: ModelTier.Kind) {
        guard task == nil else { return }
        let tier = tier(kind)
        let needEngine = !engineInstalled
        let needModel = status(of: kind) != .ready
        guard needEngine || needModel else { select(kind); return }

        lastError = nil
        let remaining = downloadSize(for: kind)
        let engineBytes = needEngine ? LlamaEngine.archive.bytes : 0
        job = Job(kind: kind, done: 0, total: engineBytes + (needModel ? tier.file.bytes : 0))
        UsageCounters.shared.count(.downloadStarted)
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try self.checkFreeSpace(remaining: remaining, engine: needEngine)
                if needEngine {
                    let archive = try await self.fetch(LlamaEngine.archive, offset: 0)
                    try await Self.offMain { try self.installEngine(from: archive) }
                }
                if needModel {
                    let part = try await self.fetch(tier.file, offset: engineBytes)
                    try FileManager.default.createDirectory(at: self.modelsDir, withIntermediateDirectories: true)
                    try FileManager.default.moveItem(at: part, to: self.modelURL(kind))
                    Log.info("model ready: \(tier.file.name)")
                }
                UsageCounters.shared.count(.downloadCompleted)
                self.finish(error: nil, select: kind)
            } catch is CancellationError {
                Log.info("model download cancelled: \(tier.file.name)")
                UsageCounters.shared.count(.downloadCancelled)
                self.finish(error: nil, select: nil)
            } catch {
                Log.warn("model setup failed: \(error.localizedDescription)")
                UsageCounters.shared.count(.downloadFailed); UsageCounters.shared.count(.modelDownloadError)
                self.finish(error: error.localizedDescription, select: nil)
            }
        }
    }

    /// Stops the current download. The partial file is kept so the next attempt resumes.
    func cancel() { task?.cancel() }

    /// Removes a downloaded model and any partial file. The model in use can't be deleted.
    func delete(_ kind: ModelTier.Kind) {
        guard job?.kind != kind, !isActive(kind) else { return }
        let file = tier(kind).file
        try? FileManager.default.removeItem(at: modelURL(kind))
        try? FileManager.default.removeItem(at: partialURL(file))
        if selected == kind { defaults.removeObject(forKey: Self.selectionKey) }
        Log.info("deleted model \(file.name)")
        revision += 1
    }

    private func finish(error: String?, select kind: ModelTier.Kind?) {
        DispatchQueue.main.async {
            self.task = nil
            self.job = nil
            self.lastError = error
            self.revision += 1
            if let kind { self.select(kind) }
        }
    }

    private func checkFreeSpace(remaining: Int64, engine: Bool) throws {
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        let values = try? downloadsDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage else { return }
        // Headroom for the unpacked engine and for the rest of the system.
        let needed = remaining + (engine ? 200_000_000 : 0) + 500_000_000
        if free < needed { throw ModelSetupError.notEnoughSpace(needed: needed, free: free) }
    }

    /// Downloads `file` into its partial file and checks it. Returns the partial file's URL.
    /// `offset` is where this file's bytes start in the job's progress.
    private func fetch(_ file: PinnedFile, offset: Int64) async throws -> URL {
        let part = partialURL(file)
        let fetcher = RangeFetcher(file: file, destination: part) { [weak self] onDisk in
            DispatchQueue.main.async { self?.job?.done = offset + onDisk }
        }
        try await withTaskCancellationHandler {
            try await fetcher.run()
        } onCancel: {
            fetcher.cancel()
        }
        guard Self.fileSize(part) == file.bytes else {
            try? FileManager.default.removeItem(at: part)
            throw ModelSetupError.unexpectedSize(file.name)
        }
        DispatchQueue.main.async { self.job?.verifying = true }
        let ok = try await Self.offMain { try Self.verify(part, sha256: file.sha256) }
        DispatchQueue.main.async { self.job?.verifying = false }
        guard ok else {
            try? FileManager.default.removeItem(at: part)
            throw ModelSetupError.checksumMismatch(file.name)
        }
        return part
    }

    // MARK: - Engine install

    /// Unpacks the release archive, copies `llama-server` and the libraries beside it into a staging
    /// folder, checks that it runs, then moves it into `engines/llama`. Doesn't rely on the archive's
    /// folder name; `llama-server` is found wherever it sits.
    private func installEngine(from archive: URL) throws {
        let fm = FileManager.default
        let work = downloadsDir.appendingPathComponent("llama-extract", isDirectory: true)
        let staging = supportDir.appendingPathComponent("engines/llama.staging", isDirectory: true)
        for dir in [work, staging] {
            try? fm.removeItem(at: dir)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        defer { try? fm.removeItem(at: work); try? fm.removeItem(at: staging) }

        let untar = try Self.run("/usr/bin/tar", ["-xzf", archive.path, "-C", work.path])
        guard untar.status == 0 else { throw ModelSetupError.engineDoesNotRun("tar: \(untar.output)") }
        guard let server = Self.findFile(named: "llama-server", in: work) else { throw ModelSetupError.engineMissing }

        let source = server.deletingLastPathComponent()
        for name in try fm.contentsOfDirectory(atPath: source.path)
        where name == "llama-server" || name.hasSuffix(".dylib") || name.hasSuffix(".metallib") || name.hasPrefix("LICENSE") {
            try fm.copyItem(at: source.appendingPathComponent(name), to: staging.appendingPathComponent(name))
        }
        Self.clearQuarantine(in: staging)

        let check = try Self.run(staging.appendingPathComponent("llama-server").path, ["--version"], timeout: 20)
        guard check.status == 0 else {
            throw ModelSetupError.engineDoesNotRun("exit \(check.status): \(check.output.prefix(300))")
        }

        try fm.createDirectory(at: engineDir, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: staging.path) {
            let dest = engineDir.appendingPathComponent(name)
            if (try? fm.attributesOfItem(atPath: dest.path)) != nil {   // also catches dangling symlinks
                try fm.removeItem(at: dest)
            }
            try fm.moveItem(at: staging.appendingPathComponent(name), to: dest)
        }
        try? fm.removeItem(at: archive)
        let version = check.output.split(separator: "\n").first { $0.contains("version") } ?? ""
        Log.info("installed llama.cpp \(LlamaEngine.tag) (\(version.trimmingCharacters(in: .whitespaces)))")
    }

    static func findFile(named name: String, in dir: URL) -> URL? {
        let items = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = items?.nextObject() as? URL {
            if url.lastPathComponent == name,
               (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { return url }
        }
        return nil
    }

    private static func clearQuarantine(in dir: URL) {
        var urls = [dir]
        let items = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)
        while let url = items?.nextObject() as? URL { urls.append(url) }
        for url in urls { removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW) }
    }

    /// Runs a tool and returns its exit status and combined output. Killed after `timeout`.
    private static func run(_ path: String, _ args: [String], timeout: TimeInterval = 120) throws -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        try p.run()
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    // MARK: - Checksums

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try autoreleasepool { try handle.read(upToCount: 8 << 20) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func verify(_ url: URL, sha256 expected: String) throws -> Bool {
        try sha256(of: url) == expected.lowercased()
    }

    /// Runs blocking work (hashing gigabytes, unpacking) off the main thread and the task pool.
    private static func offMain<T>(_ body: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async { cont.resume(with: Result { try body() }) }
        }
    }
}

// Published state is only changed on the main queue; download work holds no other shared state.
extension ModelManager: @unchecked Sendable {}

/// Streams a URL into a file, continuing from whatever the file already holds. Reports the bytes
/// on disk as it goes.
private final class RangeFetcher: NSObject, URLSessionDataDelegate {
    private let file: PinnedFile
    private let destination: URL
    private let onProgress: (Int64) -> Void

    private let lock = NSLock()
    private var session: URLSession?
    private var cancelled = false

    // Touched only on the session's serial delegate queue after start.
    private var handle: FileHandle?
    private var offset: Int64 = 0
    private var onDisk: Int64 = 0
    private var failure: Error?
    private var lastReport = Date.distantPast
    private var continuation: CheckedContinuation<Void, Error>?

    init(file: PinnedFile, destination: URL, onProgress: @escaping (Int64) -> Void) {
        self.file = file; self.destination = destination; self.onProgress = onProgress
    }

    func run() async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: destination.path) { fm.createFile(atPath: destination.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: destination)
        offset = Int64(try handle.seekToEnd())
        if offset > file.bytes {
            try handle.truncate(atOffset: 0)
            offset = 0
        }
        onDisk = offset
        onProgress(onDisk)
        if offset == file.bytes { try handle.close(); return }
        self.handle = handle

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            lock.lock()
            if cancelled {
                lock.unlock()
                try? handle.close()
                cont.resume(throwing: CancellationError())
                return
            }
            continuation = cont
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 60
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
            self.session = session
            lock.unlock()
            session.dataTask(with: request(for: file.url)).resume()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let s = session
        lock.unlock()
        s?.invalidateAndCancel()
    }

    private func request(for url: URL) -> URLRequest {
        var req = URLRequest(url: url)
        if offset > 0 { req.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        return req
    }

    // Hugging Face redirects to a CDN; carry the Range header across.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        var next = request
        if offset > 0 { next.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        completionHandler(next)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else { completionHandler(.allow); return }
        switch http.statusCode {
        case 206:
            // Content-Range: bytes <start>-<end>/<total>
            let range = http.value(forHTTPHeaderField: "Content-Range") ?? ""
            if let total = range.split(separator: "/").last.flatMap({ Int64($0) }), total != file.bytes {
                failure = ModelSetupError.unexpectedSize(file.name)
                completionHandler(.cancel); return
            }
        case 200:
            if http.expectedContentLength > 0, http.expectedContentLength != file.bytes {
                failure = ModelSetupError.unexpectedSize(file.name)
                completionHandler(.cancel); return
            }
            // Full body despite the Range request: start the file over.
            do { try handle?.truncate(atOffset: 0) } catch { failure = error; completionHandler(.cancel); return }
            onDisk = 0
        default:
            if http.statusCode == 416 { try? handle?.truncate(atOffset: 0) }   // stale partial; next try starts clean
            failure = ModelSetupError.http(http.statusCode)
            completionHandler(.cancel); return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try handle?.write(contentsOf: data) } catch {
            failure = error
            dataTask.cancel()
            return
        }
        onDisk += Int64(data.count)
        let now = Date()
        if now.timeIntervalSince(lastReport) > 0.2 {
            lastReport = now
            onProgress(onDisk)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.synchronize()
        try? handle?.close()
        handle = nil
        onProgress(onDisk)
        session.finishTasksAndInvalidate()

        lock.lock()
        let cont = continuation
        continuation = nil
        let wasCancelled = cancelled
        lock.unlock()

        if let failure {
            cont?.resume(throwing: failure)
        } else if wasCancelled || (error as? URLError)?.code == .cancelled {
            cont?.resume(throwing: CancellationError())
        } else if let error {
            cont?.resume(throwing: error)
        } else {
            cont?.resume()
        }
    }
}
