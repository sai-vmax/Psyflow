import XCTest
@testable import psyFlow

final class ModelManagerTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("psyflow_models_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "psyflow.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    private var modelsDir: URL { root.appendingPathComponent("engines/models", isDirectory: true) }

    private func touch(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    private func gb(_ n: UInt64) -> UInt64 { n * 1_073_741_824 }

    // MARK: Tiers

    func testRecommendedTierByRAM() {
        let expected: [(Int, ModelTier.Kind)] = [
            (8, .light), (16, .standard), (24, .standard), (36, .standard),
            (64, .standard), (96, .standard), (128, .standard),
        ]
        for (ram, kind) in expected {
            XCTAssertEqual(ModelManager.recommended(ramGB: ram), kind, "\(ram) GB")
        }
    }

    func testOfferedTiersByRAM() {
        let expected: [(Int, [ModelTier.Kind])] = [
            (8, [.light, .standard]),
            (16, [.light, .standard]),
            (24, [.light, .standard]),
            (36, [.light, .standard, .heavy]),
            (64, [.light, .standard, .heavy, .max]),
            (96, [.light, .standard, .heavy, .max]),
            (128, [.light, .standard, .heavy, .max]),
        ]
        for (ram, kinds) in expected {
            XCTAssertEqual(ModelManager.offered(ramGB: ram).map(\.kind), kinds, "\(ram) GB")
        }
    }

    func testRAMRoundsToMarketingSize() {
        XCTAssertEqual(ModelManager.ramGB(physicalMemory: gb(16)), 16)
        XCTAssertEqual(ModelManager.ramGB(physicalMemory: gb(36)), 36)
        let m = ModelManager(supportDir: root, defaults: defaults, physicalMemory: gb(8))
        XCTAssertEqual(m.recommendedTier.kind, .light)
    }

    func testLightIsGraniteMicroAndSecureModeIsGraniteOnly() {
        XCTAssertEqual(ModelTier.tier(.light, secure: false).file.name, "granite-4.0-micro-Q4_K_M.gguf")
        XCTAssertEqual(ModelTier.tier(.standard, secure: false).model, "Qwen2.5 7B Instruct", "no downgrade")
        XCTAssertEqual(ModelTier.tier(.max, secure: false).model, "Qwen2.5 32B Instruct")
        for tier in ModelTier.secure {
            XCTAssertTrue(tier.model.hasPrefix("Granite"), tier.model)
            XCTAssertTrue(SecureMode.allows(origin: tier.origin), tier.model)
            XCTAssertTrue(tier.file.url.absoluteString.hasPrefix("https://huggingface.co/ibm-granite/"), tier.model)
        }
        XCTAssertEqual(ModelTier.tier(.standard, secure: true).model, "Granite 4.0 H-Tiny")
        XCTAssertEqual(ModelTier.tier(.max, secure: true).model, "Granite 4.0 H-Small", "a Max pick uses Heavy")
        XCTAssertEqual(ModelManager.offered(ramGB: 16, secure: true).map(\.kind), [.light, .standard])
        XCTAssertEqual(ModelManager.offered(ramGB: 36, secure: true).map(\.kind), [.light, .standard, .heavy])
        XCTAssertEqual(ModelManager.offered(ramGB: 128, secure: true).map(\.kind), [.light, .standard, .heavy])
    }

    func testManagerFollowsItsOwnSecureSetting() throws {
        let m = ModelManager(supportDir: root, defaults: defaults, physicalMemory: gb(16))
        XCTAssertEqual(m.recommendedTier.model, "Qwen2.5 7B Instruct")
        defaults.set(true, forKey: SecureMode.key)
        XCTAssertEqual(m.recommendedTier.model, "Granite 4.0 H-Tiny")
        XCTAssertEqual(m.modelURL(.standard).lastPathComponent, "granite-4.0-h-tiny-Q4_K_M.gguf")
    }

    func testRetiredQwen3BKeepsWorkingOutsideSecureMode() throws {
        // Someone who picked Light before it became Granite: their Qwen 3B is still found and named.
        let qwen3B = "Qwen2.5-3B-Instruct-Q4_K_M.gguf"
        try touch(modelsDir.appendingPathComponent(qwen3B))
        let light = ModelTier.tier(.light, secure: false).file.name
        XCTAssertEqual(LlamaServer.resolveModel(override: nil, selectedFile: light, modelsDir: modelsDir, secure: false)?
            .lastPathComponent, qwen3B)
        XCTAssertEqual(ModelTier.displayName(file: qwen3B), "Qwen2.5 3B Instruct")
        XCTAssertEqual(ModelTier.origin(forFile: qwen3B), "CN")
    }

    func testSecureModeFallbackSkipsBlockedModels() throws {
        try touch(modelsDir.appendingPathComponent("Qwen2.5-7B-Instruct-Q4_K_M.gguf"))
        try touch(modelsDir.appendingPathComponent("granite-4.0-micro-Q4_K_M.gguf"))
        let tiny = ModelTier.tier(.standard, secure: true).file.name   // picked but not downloaded
        XCTAssertEqual(LlamaServer.resolveModel(override: nil, selectedFile: tiny, modelsDir: modelsDir, secure: true)?
            .lastPathComponent, "granite-4.0-micro-Q4_K_M.gguf")
        XCTAssertEqual(LlamaServer.resolveModel(override: nil, selectedFile: tiny, modelsDir: modelsDir, secure: false)?
            .lastPathComponent, "Qwen2.5-7B-Instruct-Q4_K_M.gguf", "outside Secure mode Qwen still comes first")
        try FileManager.default.removeItem(at: modelsDir.appendingPathComponent("granite-4.0-micro-Q4_K_M.gguf"))
        XCTAssertNil(LlamaServer.resolveModel(override: nil, selectedFile: tiny, modelsDir: modelsDir, secure: true))
    }

    func testPinnedFilesLookSane() {
        for tier in ModelTier.catalog {
            XCTAssertEqual(tier.file.sha256.count, 64)
            XCTAssertEqual(tier.file.url.lastPathComponent, tier.file.name)
            XCTAssertTrue(tier.file.name.hasSuffix("-Q4_K_M.gguf"))
        }
        XCTAssertEqual(LlamaEngine.archive.sha256.count, 64)
        XCTAssertTrue(LlamaEngine.archive.url.absoluteString.contains(LlamaEngine.tag))
    }

    // MARK: Checksums

    func testSHA256MatchAndMismatch() throws {
        let file = root.appendingPathComponent("abc.bin")
        try Data("abc".utf8).write(to: file)
        let abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        XCTAssertEqual(try ModelManager.sha256(of: file), abc)
        XCTAssertTrue(try ModelManager.verify(file, sha256: abc.uppercased()))
        XCTAssertFalse(try ModelManager.verify(file, sha256: String(repeating: "0", count: 64)))
    }

    func testSHA256SpansChunks() throws {
        // Larger than one 8 MB read, so the streaming path is exercised.
        let file = root.appendingPathComponent("big.bin")
        try Data(repeating: 0x61, count: 9 << 20).write(to: file)
        XCTAssertEqual(try ModelManager.sha256(of: file),
                       "23ff721b5953999b01acf7b12c7e80f3ee453299b2f0b34b13b116977daef908")
    }

    // MARK: Resolution

    func testOverrideBeatsSelectedTier() throws {
        let override = root.appendingPathComponent("custom/my-model.gguf")
        try touch(override)
        let standard = ModelTier.tier(.standard).file.name
        try touch(modelsDir.appendingPathComponent(standard))
        let url = LlamaServer.resolveModel(override: override.path, selectedFile: standard, modelsDir: modelsDir)
        XCTAssertEqual(url?.path, override.path)
    }

    func testMissingOverrideFallsThrough() throws {
        let standard = ModelTier.tier(.standard).file.name
        try touch(modelsDir.appendingPathComponent(standard))
        let url = LlamaServer.resolveModel(override: root.appendingPathComponent("gone.gguf").path,
                                           selectedFile: standard, modelsDir: modelsDir)
        XCTAssertEqual(url?.lastPathComponent, standard)
    }

    func testExistingModelWinsWhenSelectionNotDownloaded() throws {
        try touch(modelsDir.appendingPathComponent("qwen2.5-7b-instruct-q4_k_m.gguf"))
        let url = LlamaServer.resolveModel(override: nil, selectedFile: ModelTier.tier(.heavy).file.name,
                                           modelsDir: modelsDir)
        XCTAssertEqual(url?.lastPathComponent, "qwen2.5-7b-instruct-q4_k_m.gguf")
    }

    func testDownloadedSelectionIsUsed() throws {
        try touch(modelsDir.appendingPathComponent("aaa-other.gguf"))
        let heavy = ModelTier.tier(.heavy).file.name
        try touch(modelsDir.appendingPathComponent(heavy))
        XCTAssertEqual(LlamaServer.resolveModel(override: nil, selectedFile: heavy, modelsDir: modelsDir)?
            .lastPathComponent, heavy)
    }

    func testNoModelResolvesToNil() {
        XCTAssertNil(LlamaServer.resolveModel(override: nil, selectedFile: nil, modelsDir: modelsDir))
    }

    // MARK: Manager state

    func testExistingInstallNeedsNoDownload() throws {
        let m = ModelManager(supportDir: root, defaults: defaults, physicalMemory: gb(16))
        try touch(modelsDir.appendingPathComponent("my-old-model.gguf"))
        XCTAssertNil(m.selected)
        XCTAssertEqual(m.activeModel?.lastPathComponent, "my-old-model.gguf")
        XCTAssertFalse(m.isActive(.standard))
    }

    func testSelectRequiresDownloadedFile() throws {
        let m = ModelManager(supportDir: root, defaults: defaults, physicalMemory: gb(16))
        var changes = 0
        m.onActiveModelChange = { changes += 1 }

        m.select(.light)
        XCTAssertNil(m.selected)
        XCTAssertEqual(m.status(of: .light), .notDownloaded(partial: 0))

        try touch(m.modelURL(.light))
        XCTAssertEqual(m.status(of: .light), .ready)
        m.select(.light)
        XCTAssertEqual(m.selected, .light)
        XCTAssertEqual(ModelManager.selectedTier(in: defaults)?.kind, .light)
        XCTAssertTrue(m.isActive(.light))
        XCTAssertEqual(changes, 1)
    }

    func testPickingATierAlwaysTakesEffect() throws {
        let m = ModelManager(supportDir: root, defaults: defaults, physicalMemory: gb(16))
        let custom = m.modelsDir.appendingPathComponent("custom.gguf")
        try touch(custom)
        defaults.set("custom.gguf", forKey: ModelManager.customFileKey)
        XCTAssertEqual(m.activeModel?.lastPathComponent, "custom.gguf")
        try touch(m.modelURL(.standard))
        m.select(.standard)
        XCTAssertTrue(m.isActive(.standard))
        XCTAssertNil(defaults.string(forKey: ModelManager.customFileKey))
    }

    func testDeleteRefusesActiveModel() throws {
        let m = ModelManager(supportDir: root, defaults: defaults, physicalMemory: gb(32))
        try touch(m.modelURL(.light))
        try touch(m.modelURL(.heavy))
        m.select(.heavy)
        m.delete(.heavy)
        XCTAssertEqual(m.status(of: .heavy), .ready)
        m.delete(.light)
        XCTAssertEqual(m.status(of: .light), .notDownloaded(partial: 0))
        XCTAssertEqual(m.selected, .heavy)
    }

    func testDownloadSizeCountsEngineWhenMissing() throws {
        let m = ModelManager(supportDir: root, defaults: defaults, physicalMemory: gb(16))
        let model = ModelTier.tier(.standard).file.bytes
        if LlamaServer.bundledBinary() == nil {
            XCTAssertFalse(m.engineInstalled)
            XCTAssertEqual(m.downloadSize(for: .standard), model + LlamaEngine.archive.bytes)
        }
        let server = m.engineDir.appendingPathComponent("llama-server")
        try touch(server)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: server.path)
        XCTAssertTrue(m.engineInstalled)
        XCTAssertEqual(m.downloadSize(for: .standard), model)
        try touch(m.modelURL(.standard))
        XCTAssertEqual(m.downloadSize(for: .standard), 0)
    }
}

final class LegacyModelPathTests: XCTestCase {
    private func temp() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-\(UUID())")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func testKnownModelBecomesItsTierAndSettingIsDropped() throws {
        let root = temp(), models = root.appendingPathComponent("models")
        let d = UserDefaults(suiteName: "legacy-\(UUID())")!
        let file = root.appendingPathComponent(ModelTier.tier(.standard).file.name)
        FileManager.default.createFile(atPath: file.path, contents: Data("x".utf8))
        d.set(file.path, forKey: LlamaServer.modelOverrideKey)

        ModelManager.adoptLegacyModelPath(defaults: d, modelsDir: models)

        XCTAssertNil(d.string(forKey: LlamaServer.modelOverrideKey))
        XCTAssertEqual(d.string(forKey: ModelManager.selectionKey), ModelTier.Kind.standard.rawValue)
        XCTAssertTrue(FileManager.default.fileExists(atPath: models.appendingPathComponent(file.lastPathComponent).path))
    }

    func testOtherModelIsKeptAsCustom() {
        let root = temp(), models = root.appendingPathComponent("models")
        let d = UserDefaults(suiteName: "legacy-\(UUID())")!
        let file = root.appendingPathComponent("my-model.gguf")
        FileManager.default.createFile(atPath: file.path, contents: Data("x".utf8))
        d.set(file.path, forKey: LlamaServer.modelOverrideKey)

        ModelManager.adoptLegacyModelPath(defaults: d, modelsDir: models)

        XCTAssertNil(d.string(forKey: LlamaServer.modelOverrideKey))
        XCTAssertEqual(d.string(forKey: ModelManager.customFileKey), "my-model.gguf")
        XCTAssertEqual(LlamaServer.resolveModel(override: nil, selectedFile: "my-model.gguf", modelsDir: models)?
                        .lastPathComponent, "my-model.gguf")
    }

    func testMissingFileJustClearsTheSetting() {
        let d = UserDefaults(suiteName: "legacy-\(UUID())")!
        d.set("/nonexistent/model.gguf", forKey: LlamaServer.modelOverrideKey)
        ModelManager.adoptLegacyModelPath(defaults: d, modelsDir: temp())
        XCTAssertNil(d.string(forKey: LlamaServer.modelOverrideKey))
    }
}

