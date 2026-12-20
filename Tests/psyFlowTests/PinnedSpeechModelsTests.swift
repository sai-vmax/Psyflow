import XCTest
@testable import psyFlow

final class PinnedSpeechModelsTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("pinned-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// Writes `text` at `path` and returns its pin.
    private func file(_ path: String, _ text: String) throws -> PinnedModelFile {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return PinnedModelFile(path: path, size: Int64(text.utf8.count), sha256: try ModelManager.sha256(of: url))
    }

    private func repo(_ files: [PinnedModelFile]) -> PinnedModelRepo {
        PinnedModelRepo(repo: "example/model", revision: String(repeating: "a", count: 40), folder: "", files: files)
    }

    func testPinnedListsAreCompleteAndWellFormed() {
        for r in [PinnedSpeechModels.cohere, PinnedSpeechModels.parakeet] {
            XCTAssertFalse(r.files.isEmpty, r.repo)
            XCTAssertNotNil(r.revision.range(of: "^[0-9a-f]{40}$", options: .regularExpression), r.repo)
            XCTAssertEqual(Set(r.files.map(\.path)).count, r.files.count, "duplicate paths in \(r.repo)")
            for f in r.files {
                XCTAssertNotNil(f.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression), f.path)
                XCTAssertGreaterThan(f.size, 0, f.path)
            }
        }
        // The files the app loads are all pinned.
        let cohere = Set(PinnedSpeechModels.cohere.files.map(\.path))
        for name in ["cohere_encoder_v3.mlmodelc/weights/weight.bin",
                     "cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin", "vocab.json"] {
            XCTAssertTrue(cohere.contains(name), name)
        }
        XCTAssertTrue(PinnedSpeechModels.parakeet.files.contains { $0.path == "Encoder.mlmodelc/weights/weight.bin" })
    }

    func testURLsPointAtThePinnedCommit() {
        let r = PinnedSpeechModels.cohere
        let url = r.url(for: r.files[0]).absoluteString
        XCTAssertTrue(url.hasPrefix("https://huggingface.co/\(r.repo)/resolve/\(r.revision)/q8/"), url)
    }

    func testMissingGoesBySize() throws {
        let a = try file("a.json", "hello")
        let b = try file("sub/b.bin", "world!")
        let r = repo([a, b, PinnedModelFile(path: "c.bin", size: 3, sha256: String(repeating: "0", count: 64))])
        XCTAssertEqual(PinnedSpeechModels.missing(r, in: dir).map(\.path), ["c.bin"])

        try Data("hello there".utf8).write(to: dir.appendingPathComponent("a.json"))
        XCTAssertEqual(PinnedSpeechModels.missing(r, in: dir).map(\.path), ["a.json", "c.bin"], "wrong size counts as missing")
    }

    func testVerifyRejectsAWrongChecksum() throws {
        let good = try file("m.bin", "model bytes")
        XCTAssertTrue(try PinnedSpeechModels.verify(dir.appendingPathComponent("m.bin"), good))
        let wrong = PinnedModelFile(path: "m.bin", size: good.size, sha256: String(repeating: "f", count: 64))
        XCTAssertFalse(try PinnedSpeechModels.verify(dir.appendingPathComponent("m.bin"), wrong))
        let wrongSize = PinnedModelFile(path: "m.bin", size: good.size + 1, sha256: good.sha256)
        XCTAssertFalse(try PinnedSpeechModels.verify(dir.appendingPathComponent("m.bin"), wrongSize))
    }

    func testDamagedFindsSameSizeCorruption() async throws {
        let a = try file("a.bin", "abcdef")
        let b = try file("b.bin", "ghijkl")
        let r = repo([a, b])
        XCTAssertTrue(PinnedSpeechModels.damaged(r, in: dir).isEmpty)
        let repaired = try await PinnedSpeechModels.repair(r, in: dir)
        XCTAssertFalse(repaired, "nothing to fix, nothing fetched")

        try Data("ghijkX".utf8).write(to: dir.appendingPathComponent("b.bin"))   // same size
        XCTAssertTrue(PinnedSpeechModels.missing(r, in: dir).isEmpty, "size alone can't tell")
        XCTAssertEqual(PinnedSpeechModels.damaged(r, in: dir).map(\.path), ["b.bin"])
    }
}
