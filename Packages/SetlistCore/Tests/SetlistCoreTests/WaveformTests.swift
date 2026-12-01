import XCTest
@testable import SetlistCore

/// The mixer's coloured waveform, like rekordbox's RGB view: bass red, mids green, highs blue.
final class WaveformTests: XCTestCase {
    private func sine(_ hz: Double, seconds: Double = 1, sampleRate: Double = 16000, amplitude: Float = 0.8) -> [Float] {
        (0..<Int(seconds * sampleRate)).map { amplitude * Float(sin(2 * .pi * hz * Double($0) / sampleRate)) }
    }

    /// The middle column, away from the filters' start.
    private func middle(_ samples: [Float]) -> WaveColumn {
        let columns = Waveform.columns(samples: samples, sampleRate: 16000, perSecond: 20)
        XCTAssertEqual(columns.count, 20)
        return columns[10]
    }

    func testABassToneIsMostlyLow() {
        let c = middle(sine(60))
        XCTAssertGreaterThan(c.low, 2 * c.mid)
        XCTAssertGreaterThan(c.low, 4 * c.high)
        XCTAssertEqual(c.peak, 0.8, accuracy: 0.01)
        // The average loudness, drawn lighter inside the peaks the way Audacity does: a sine's is peak / √2.
        XCTAssertEqual(c.rms, Float(0.8 / 2.0.squareRoot()), accuracy: 0.01)
    }

    func testAMidToneIsMostlyMid() {
        let c = middle(sine(700))
        XCTAssertGreaterThan(c.mid, 2 * c.low)
        XCTAssertGreaterThan(c.mid, 1.5 * c.high)
    }

    func testAHighToneIsMostlyHigh() {
        let c = middle(sine(6000))
        XCTAssertGreaterThan(c.high, 4 * c.low)
        XCTAssertGreaterThan(c.high, 2 * c.mid)
    }

    func testSilenceAndShortInput() {
        XCTAssertEqual(Waveform.columns(samples: [Float](repeating: 0, count: 1600), sampleRate: 16000, perSecond: 20),
                       [WaveColumn](repeating: WaveColumn(peak: 0, rms: 0, low: 0, mid: 0, high: 0), count: 2))
        // Less than one column: nothing to draw.
        XCTAssertEqual(Waveform.columns(samples: [0.5, -0.5], sampleRate: 16000, perSecond: 20), [])
    }
}
