import Foundation

/// Dev tool: `psyFlow --cleanup-eval <model.gguf> <cases.jsonl> <out.jsonl>`. Runs each case through
/// the real AI cleanup passes on its own llama-server (port 8299, never the app's 8231), so cleanup
/// models can be compared on identical input. Each case is
/// `{"id", "pass": "flow" | "tone", "input", "examples"?, "vocabulary"?}`; each result line is
/// `{"id", "pass", "output", "seconds", "fallback"}`, where a fallback means the pass returned
/// nothing (a guard rejected the reply, or the server failed) and the instant text would be used.
enum CleanupEval {
    private struct Case: Decodable {
        let id: String
        let pass: String
        let input: String
        let examples: [String]?
        let vocabulary: [String]?
    }

    static func runAndExit(model: String, casesPath: String, outPath: String, port: Int = 8299) -> Never {
        guard let binary = LlamaServer.defaultBinary() else { print("no llama-server installed"); exit(1) }
        let cases: [Case]
        do {
            cases = try String(contentsOfFile: casesPath, encoding: .utf8)
                .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { try JSONDecoder().decode(Case.self, from: Data($0.utf8)) }
        } catch { print("bad cases file: \(error)"); exit(2) }

        let server = LlamaServer(binary: binary, model: URL(fileURLWithPath: model), port: port)
        let llm = LlamaCppCleanup(server: server)
        var lines: [String] = []
        var done = false
        Task {
            _ = await server.chat(system: "Reply with OK.", user: "OK", maxTokens: 4)   // load the model
            for c in cases {
                let start = Date()
                // The instant stage runs first in the app; spoken cancellations are handled there.
                let input = SelfCorrection.applyCancellations(BasicCleanup().removeDisfluencies(c.input))
                let out: String?
                switch c.pass {
                case "tone": out = await llm.styleClean(input, examples: c.examples ?? [], vocabulary: c.vocabulary ?? [])
                default:     out = input.isEmpty ? "" : await llm.flowClean(input, vocabulary: c.vocabulary ?? [])
                }
                let row: [String: Any] = ["id": c.id, "pass": c.pass, "output": out ?? input,
                                          "seconds": Date().timeIntervalSince(start), "fallback": out == nil]
                if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]),
                   let line = String(data: data, encoding: .utf8) { lines.append(line) }
                print("\(c.id): \(String(format: "%.2f", Date().timeIntervalSince(start)))s\(out == nil ? " (fallback)" : "")")
            }
            done = true
        }
        while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        server.shutdown()
        try? (lines.joined(separator: "\n") + "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
        print("wrote \(lines.count) results to \(outPath)")
        exit(0)
    }
}
