import Accelerate
import Foundation

/// Where the beats of a song fall: a tempo precise enough to stay on the beat for the whole song, and the
/// time of its first beat with sound. Bar 0 starts at `firstBeat`; a bar is four beats.
public struct BeatGrid: Equatable, Sendable {
    public let bpm: Double
    public let firstBeat: Double

    public init(bpm: Double, firstBeat: Double) {
        self.bpm = bpm
        self.firstBeat = firstBeat
    }

    public var barLength: Double { 240 / bpm }

    public func time(ofBar bar: Int) -> Double {
        firstBeat + Double(bar) * barLength
    }

    /// Brings a tempo measured at half or double speed into 85–170 BPM.
    static func fold(_ bpm: Double) -> Double {
        var tempo = bpm
        while tempo < 85 { tempo *= 2 }
        while tempo > 170 { tempo /= 2 }
        return tempo
    }

    /// Below this, sound counts as bass (the kick and the bass line).
    static let bassCutoff: Double = 120
    /// Envelope frames are this far apart.
    static let hopSeconds: Double = 0.002
    /// Each envelope frame measures this much audio, centred on its time.
    static let windowSeconds: Double = 0.010

    /// Finds the grid near `bpmHint` (folded into 85–170) from the bass onsets of `samples`.
    /// Returns nil for silence or a hint that is not a tempo.
    static func estimate(samples: [Float], sampleRate: Double, bpmHint: Double) -> BeatGrid? {
        guard bpmHint > 0, samples.count > Int(sampleRate) else { return nil }
        let hint = fold(bpmHint)
        let fps = 1 / hopSeconds
        let low = lowPass(samples, sampleRate: sampleRate)
        let bassRMS = frameRMS(low, sampleRate: sampleRate)
        let onsets = rises(bassRMS)
        guard onsets.contains(where: { $0 > 0 }) else { return nil }
        let smooth = boxSmooth(onsets, radius: 2)
        let frameCount = Double(onsets.count)

        /// Sum of the envelope on the beats of one tempo and phase, interpolated between frames.
        func score(_ envelope: [Float], bpm: Double, phase: Double) -> Float {
            let beat = 60 / bpm
            var total: Float = 0
            var t = phase
            while t * fps < frameCount - 1 {
                let x = t * fps
                let i = Int(x)
                let f = Float(x - Double(i))
                total += envelope[i] * (1 - f) + envelope[i + 1] * f
                t += beat
            }
            return total
        }

        // Search 1.5 BPM either side of the hint; when the best tempo sits near the edge, the hint was further
        // off, so search again around it (up to twice).
        var best = (score: -Float.infinity, bpm: hint, phase: 0.0)
        var centre = hint
        for _ in 0..<3 {
            best.score = -.infinity
            for tempo in stride(from: centre - 1.5, through: centre + 1.5, by: 0.05) {
                for phase in stride(from: 0, to: 60 / tempo, by: 0.004) {
                    let s = score(smooth, bpm: tempo, phase: phase)
                    if s > best.score { best = (s, tempo, phase) }
                }
            }
            guard abs(best.bpm - centre) >= 1.25 else { break }
            centre = best.bpm
        }
        // A real beat lines up far better at one phase than at the others; noise and drones do not.
        let phaseScores = stride(from: 0, to: 60 / best.bpm, by: 0.004).map { score(smooth, bpm: best.bpm, phase: $0) }.sorted()
        let median = phaseScores[phaseScores.count / 2]
        guard best.score > 0, median == 0 || best.score / median >= minimumBeatStrength else { return nil }
        let coarse = best
        best.score = -.infinity
        // A 0.005 BPM error drifts about 10 ms by the end of a 4-minute song; longer songs get a finer step.
        let seconds = Double(samples.count) / sampleRate
        let fineStep = 0.005 * min(1, 240 / max(seconds, 1))
        for tempo in stride(from: coarse.bpm - 0.06, through: coarse.bpm + 0.06, by: fineStep) {
            for phase in stride(from: coarse.phase - 0.006, through: coarse.phase + 0.006, by: 0.0005) where phase >= 0 {
                let s = score(onsets, bpm: tempo, phase: phase)
                if s > best.score { best = (s, tempo, phase) }
            }
        }

        // The bass says which beat it is, but a kick's low end builds up after its attack. Move the phase
        // back to where the sound above the bass starts, looking no further than 80 ms (well short of
        // an off-beat hi-hat).
        var high = [Float](repeating: 0, count: samples.count)
        vDSP_vsub(low, 1, samples, 1, &high, 1, vDSP_Length(samples.count))
        let attacks = rises(frameRMS(high, sampleRate: sampleRate))
        if attacks.contains(where: { $0 > 0 }) {
            let bassPhase = best.phase
            var sharpest = (score: -Float.infinity, phase: bassPhase)
            for phase in stride(from: bassPhase - 0.080, through: bassPhase + 0.010, by: 0.0005) where phase >= 0 {
                let s = score(attacks, bpm: best.bpm, phase: phase)
                if s > sharpest.score { sharpest = (s, phase) }
            }
            best.phase = sharpest.phase
        }

        // The first beat is the first grid beat at (or a quarter beat before) the first sound.
        let full = frameRMS(samples, sampleRate: sampleRate)
        guard let loudest = full.max(), loudest > 0 else { return nil }
        let threshold = loudest * powf(10, -40 / 20)
        guard let firstFrame = full.firstIndex(where: { $0 >= threshold }) else { return nil }
        let firstSound = Double(firstFrame) / fps
        let beat = 60 / best.bpm
        let phase = best.phase.truncatingRemainder(dividingBy: beat)
        let k = max(0, Int(ceil((firstSound - phase) / beat - 0.25)))
        let firstBeat = phase + Double(k) * beat
        // Bars start on the beat where the song's big changes happen, which is not always the first beat
        // with sound (a spoken intro, hiss or a riser can come first).
        let shift = downbeatShift(bass: bassRMS, firstBeat: firstBeat, beat: beat, duration: Double(samples.count) / sampleRate)
        return BeatGrid(bpm: (best.bpm * 1000).rounded() / 1000, firstBeat: firstBeat + Double(shift) * beat)
    }

    /// How much better the best phase must line up than the median one for there to be a beat at all.
    static let minimumBeatStrength: Float = 1.5

    /// The beat (0–3) after `firstBeat` on which bars should start: the one where the bass level changes
    /// most from the beat before, summed over the song. 0 unless one clearly stands out.
    static func downbeatShift(bass: [Float], firstBeat: Double, beat: Double, duration: Double) -> Int {
        let fps = 1 / hopSeconds
        var levels: [Float] = []
        var t = firstBeat
        while t + beat <= duration {
            let from = max(0, Int(t * fps)), to = min(bass.count, Int((t + beat) * fps))
            let mean = to > from ? bass[from..<to].reduce(0, +) / Float(to - from) : 0
            levels.append(max(-100, 20 * log10f(max(mean, 1e-12))))
            t += beat
        }
        guard levels.count >= 16 else { return 0 }
        var steps = [Float](repeating: 0, count: 4)
        for i in 1..<levels.count { steps[i % 4] += abs(levels[i] - levels[i - 1]) }
        guard let best = steps.indices.max(by: { steps[$0] < steps[$1] }), best != 0 else { return 0 }
        // Only move off the first beat when the other clearly wins: a flat song has no such beat.
        return steps[best] >= 1.5 * steps[0] && steps[best] - steps[0] >= 6 ? best : 0
    }

    /// Mean bass level in dB of each full bar from the first beat, floored at −100 dB.
    static func bassLevels(samples: [Float], sampleRate: Double, grid: BeatGrid) -> [Float] {
        bassLevels(low: lowPass(samples, sampleRate: sampleRate), sampleRate: sampleRate, grid: grid)
    }

    /// The same from a signal already low-passed with `lowPass`, so one pass serves both the grid and the levels.
    static func bassLevels(low: [Float], sampleRate: Double, grid: BeatGrid) -> [Float] {
        let bass = frameRMS(low, sampleRate: sampleRate)
        let fps = 1 / hopSeconds
        let duration = Double(low.count) / sampleRate
        var levels: [Float] = []
        var bar = 0
        while grid.time(ofBar: bar + 1) <= duration {
            let from = max(0, Int(grid.time(ofBar: bar) * fps))
            let to = min(bass.count, Int(grid.time(ofBar: bar + 1) * fps))
            let mean = to > from ? bass[from..<to].reduce(0, +) / Float(to - from) : 0
            levels.append(max(-100, 20 * log10f(max(mean, 1e-12))))
            bar += 1
        }
        return levels
    }

    // MARK: Signal helpers

    /// Two second-order Butterworth low-passes at `bassCutoff`, run forwards and backwards so the result
    /// is not delayed.
    static func lowPass(_ samples: [Float], sampleRate: Double) -> [Float] {
        let w0 = 2 * Double.pi * bassCutoff / sampleRate
        let alpha = sin(w0) / (2 * 0.70710678)
        let a0 = 1 + alpha
        let b0 = (1 - cos(w0)) / 2 / a0, b1 = (1 - cos(w0)) / a0, b2 = b0
        let a1 = -2 * cos(w0) / a0, a2 = (1 - alpha) / a0
        let coefficients = [b0, b1, b2, a1, a2, b0, b1, b2, a1, a2]
        guard let setup = vDSP_biquad_CreateSetup(coefficients, 2) else { return samples }
        defer { vDSP_biquad_DestroySetup(setup) }

        func run(_ input: [Float]) -> [Float] {
            var delay = [Float](repeating: 0, count: 2 * 2 + 2)
            var output = [Float](repeating: 0, count: input.count)
            vDSP_biquad(setup, &delay, input, 1, &output, 1, vDSP_Length(input.count))
            return output
        }
        return run(run(samples).reversed()).reversed()
    }

    /// RMS of `windowSeconds` of audio centred on every frame, one frame every `hopSeconds`.
    static func frameRMS(_ signal: [Float], sampleRate: Double) -> [Float] {
        var squares = [Float](repeating: 0, count: signal.count)
        vDSP_vsq(signal, 1, &squares, 1, vDSP_Length(signal.count))
        var prefix = [Double](repeating: 0, count: signal.count + 1)
        for i in 0..<signal.count { prefix[i + 1] = prefix[i] + Double(squares[i]) }
        let hop = sampleRate * hopSeconds
        let half = Int(sampleRate * windowSeconds / 2)
        let count = Int(Double(signal.count) / hop)
        var rms = [Float](repeating: 0, count: count)
        for frame in 0..<count {
            let centre = Int(Double(frame) * hop)
            let from = max(0, centre - half), to = min(signal.count, centre + half)
            guard to > from else { continue }
            rms[frame] = Float(((prefix[to] - prefix[from]) / Double(to - from)).squareRoot())
        }
        return rms
    }

    /// How much each frame rose over the one before; falls count as zero.
    private static func rises(_ values: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: values.count)
        for i in values.indices.dropFirst() { out[i] = max(0, values[i] - values[i - 1]) }
        return out
    }

    private static func boxSmooth(_ values: [Float], radius: Int) -> [Float] {
        var out = [Float](repeating: 0, count: values.count)
        for i in values.indices {
            let from = max(0, i - radius), to = min(values.count - 1, i + radius)
            out[i] = values[from...to].reduce(0, +)
        }
        return out
    }
}
