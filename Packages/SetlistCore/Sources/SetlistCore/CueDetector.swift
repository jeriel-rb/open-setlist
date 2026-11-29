import Foundation

/// Finds a song's hot cues on the Mac: its beat grid, the level of each bar, the sections those give,
/// and the pads of a `CuePattern` placed on them.
public struct CueDetector: Sendable {
    /// A clip shorter than this has no sections worth cueing.
    static let minimumBars = 8

    /// Longer files (whole mixes) are not cued.
    public let maxSeconds: Double

    public init(maxSeconds: Double = 20 * 60) {
        self.maxSeconds = maxSeconds
    }

    /// The song's cues; empty when it has no usable beat. `bpmHint` is the tempo already measured, if any;
    /// without one the tempo is measured here. Throws only when the file cannot be read.
    public func detect(file: URL, pattern: CuePattern, bpmHint: Int?) throws -> [HotCue] {
        let rate = AudioAnalyzer.analysisRate
        if let length = AudioLoader.duration(of: file), length > maxSeconds { return [] }
        let samples = try AudioLoader.mono(file, sampleRate: rate, maxSeconds: nil)
        var hint = Double(bpmHint ?? 0)
        if hint <= 0, samples.count > Int(rate * 2) { hint = Double(AudioAnalyzer.estimateTempo(samples)) }
        guard hint > 0, let grid = BeatGrid.estimate(samples: samples, sampleRate: rate, bpmHint: hint) else { return [] }
        let bass = BeatGrid.bassLevels(low: BeatGrid.lowPass(samples, sampleRate: rate), sampleRate: rate, grid: grid)
        guard bass.count >= Self.minimumBars else { return [] }
        return pattern.cues(for: TrackSections.detect(bass: bass), grid: grid, barCount: bass.count)
    }
}
