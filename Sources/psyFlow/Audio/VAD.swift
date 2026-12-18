import Foundation

/// Trims leading and trailing near-silence from 16 kHz mono audio with an adaptive RMS gate, which
/// lowers latency and avoids tokens hallucinated on silence.
enum VAD {
    /// Returns the padded active span, or the original buffer if no speech is found with confidence.
    static func trimSilence(_ samples: [Float], sampleRate: Int = 16_000) -> [Float] {
        let frame = sampleRate / 100                 // 10 ms frames
        guard samples.count > frame * 5 else { return samples }   // <50 ms: nothing to trim

        var energies: [Float] = []
        energies.reserveCapacity(samples.count / frame + 1)
        var i = 0
        while i < samples.count {
            let end = min(i + frame, samples.count)
            var sum: Float = 0
            for j in i..<end { let s = samples[j]; sum += s * s }
            energies.append((sum / Float(end - i)).squareRoot())
            i = end
        }

        guard let peak = energies.max(), peak > 0 else { return samples }
        // Well above the noise floor (10th-percentile energy), with a minimum relative to the peak.
        let sorted = energies.sorted()
        let noiseFloor = sorted[sorted.count / 10]
        let threshold = max(noiseFloor * 3, peak * 0.06)

        guard let firstActive = energies.firstIndex(where: { $0 >= threshold }),
              let lastActive = energies.lastIndex(where: { $0 >= threshold }) else { return samples }

        // Pad 120 ms so soft onsets and offsets aren't clipped.
        let pad = (sampleRate * 12 / 100) / frame
        let startFrame = max(0, firstActive - pad)
        let endFrame = min(energies.count - 1, lastActive + pad)
        let start = startFrame * frame
        let end = min(samples.count, (endFrame + 1) * frame)
        guard end > start else { return samples }

        // Keep the original unless trimming removes a meaningful chunk.
        let trimmed = end - start
        if trimmed >= samples.count * 95 / 100 { return samples }
        return Array(samples[start..<end])
    }
}
