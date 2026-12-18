import Foundation

/// Flags a recording with no usable signal: a muted, disconnected or wrongly selected mic. Speech,
/// even quiet speech, peaks well above both levels.
enum SilenceCheck {
    static let peakThreshold: Float = 0.01
    static let rmsThreshold: Float = 0.002

    static func isSilent(_ samples: [Float]) -> Bool {
        guard !samples.isEmpty else { return true }
        var peak: Float = 0
        var sum: Float = 0
        for s in samples {
            let a = abs(s)
            if a > peak { peak = a }
            sum += s * s
        }
        let rms = (sum / Float(samples.count)).squareRoot()
        return peak < peakThreshold && rms < rmsThreshold
    }
}
