import Accelerate
import Foundation

/// One column of a coloured waveform: the loudest sample, and the loudest of its bass, mids and highs.
/// Drawn the way rekordbox's RGB view is: height from `peak`, colour from the bands (bass red, mids
/// green, highs blue), so a drop full of kick and bass shows red and a vocal break green.
public struct WaveColumn: Equatable, Sendable {
    public let peak: Float
    /// The column's average loudness (root mean square), drawn lighter inside the peaks as Audacity does.
    public let rms: Float
    public let low: Float
    public let mid: Float
    public let high: Float

    public init(peak: Float, rms: Float, low: Float, mid: Float, high: Float) {
        self.peak = peak
        self.rms = rms
        self.low = low
        self.mid = mid
        self.high = high
    }
}

public enum Waveform {
    /// Where the bands meet: below `lowEdge` is bass, above `highEdge` highs, mids between.
    public static let lowEdge = 200.0
    public static let highEdge = 2000.0

    /// `perSecond` columns a second of mono `samples`. Each band has its own filter, two second-order
    /// sections per edge (24 dB an octave), so a tone lands in its band rather than leaking into the next.
    /// The filtering and the peaks run in Accelerate: a 3-minute song takes a fraction of a second even in
    /// a Debug build, where the same loops in Swift took about 10 s.
    public static func columns(samples: [Float], sampleRate: Double, perSecond: Int) -> [WaveColumn] {
        let bin = max(1, Int(sampleRate) / max(perSecond, 1))
        let count = samples.count / bin
        guard count > 0 else { return [] }
        let low = filter(samples, [.lowPass(lowEdge, sampleRate), .lowPass(lowEdge, sampleRate)])
        let mid = filter(samples, [.highPass(lowEdge, sampleRate), .highPass(lowEdge, sampleRate),
                                   .lowPass(highEdge, sampleRate), .lowPass(highEdge, sampleRate)])
        let high = filter(samples, [.highPass(highEdge, sampleRate), .highPass(highEdge, sampleRate)])
        return (0..<count).map { c in
            let range = (c * bin)..<((c + 1) * bin)
            return WaveColumn(peak: min(1, peak(samples, range)), rms: min(1, rms(samples, range)), low: min(1, peak(low, range)),
                              mid: min(1, peak(mid, range)), high: min(1, peak(high, range)))
        }
    }

    /// `samples` through the sections, one after another.
    private static func filter(_ samples: [Float], _ sections: [Biquad]) -> [Float] {
        guard var biquad = vDSP.Biquad(coefficients: sections.flatMap(\.coefficients), channelCount: 1,
                                       sectionCount: vDSP_Length(sections.count), ofType: Float.self) else { return samples }
        return biquad.apply(input: samples)
    }

    private static func rms(_ samples: [Float], _ range: Range<Int>) -> Float {
        samples.withUnsafeBufferPointer { vDSP.rootMeanSquare(UnsafeBufferPointer(rebasing: $0[range])) }
    }

    /// The loudest sample in `range`, either way from zero.
    private static func peak(_ samples: [Float], _ range: Range<Int>) -> Float {
        samples.withUnsafeBufferPointer { vDSP.maximumMagnitude(UnsafeBufferPointer(rebasing: $0[range])) }
    }

    /// The columns of an audio file, read as mono at 16 kHz (sound up to 8 kHz, hi-hats included).
    public static func columns(of url: URL, perSecond: Int) throws -> [WaveColumn] {
        let rate = 16000.0
        return columns(samples: try AudioLoader.mono(url, sampleRate: rate, maxSeconds: nil), sampleRate: rate, perSecond: perSecond)
    }
}

/// A second-order filter section's coefficients (the Audio EQ Cookbook's, Q 0.707), in vDSP's order.
private struct Biquad {
    let coefficients: [Double]

    static func lowPass(_ frequency: Double, _ sampleRate: Double) -> Biquad {
        let (cosw, alpha) = shape(frequency, sampleRate)
        return normalised(b0: (1 - cosw) / 2, b1: 1 - cosw, b2: (1 - cosw) / 2, cosw: cosw, alpha: alpha)
    }

    static func highPass(_ frequency: Double, _ sampleRate: Double) -> Biquad {
        let (cosw, alpha) = shape(frequency, sampleRate)
        return normalised(b0: (1 + cosw) / 2, b1: -(1 + cosw), b2: (1 + cosw) / 2, cosw: cosw, alpha: alpha)
    }

    private static func shape(_ frequency: Double, _ sampleRate: Double) -> (cosw: Double, alpha: Double) {
        let w = 2 * Double.pi * frequency / sampleRate
        return (cos(w), sin(w) / (2 * 0.7071))
    }

    /// vDSP's order: b0, b1, b2, a1, a2, all divided by a0.
    private static func normalised(b0: Double, b1: Double, b2: Double, cosw: Double, alpha: Double) -> Biquad {
        let a0 = 1 + alpha
        return Biquad(coefficients: [b0 / a0, b1 / a0, b2 / a0, -2 * cosw / a0, (1 - alpha) / a0])
    }
}
