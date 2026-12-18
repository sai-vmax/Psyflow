import Foundation

struct TranscriptionResult {
    var text: String
    var processingTime: Double
}

protocol Transcriber {
    /// Whether this backend is loaded/ready.
    var isReady: Bool { get }
    /// Transcribe 16 kHz mono Float32 samples.
    func transcribe(samples: [Float], mode: Mode) async throws -> TranscriptionResult
}

/// Placeholder used until the real engine has loaded, so the pipeline runs without a model.
final class StubTranscriber: Transcriber {
    var isReady: Bool { true }
    func transcribe(samples: [Float], mode: Mode) async throws -> TranscriptionResult {
        let seconds = Double(samples.count) / 16_000.0
        let text = "[Psyflow stub] captured \(String(format: "%.1f", seconds))s of audio. " +
                   "Speech engine not loaded yet."
        return TranscriptionResult(text: text, processingTime: 0)
    }
}
