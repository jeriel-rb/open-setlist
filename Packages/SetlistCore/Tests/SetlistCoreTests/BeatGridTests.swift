import XCTest
@testable import SetlistCore

/// Synthetic songs for beat and section tests: a 60 Hz kick on every beat of chosen bars, and a short
/// 3 kHz tick on every beat of every bar (so the song "has sound" from its first beat).
enum SyntheticSong {
    /// `subDelay` delays the kick's 60 Hz body behind a broadband click on the beat, the way a real kick's
    /// low end builds up after its attack.
    static func sample(bpm: Double, firstBeat: Double, bars: Int, subDelay: Double = 0,
                       kickBars: @escaping (Int) -> Bool) -> (Double) -> Float {
        let beat = 60 / bpm
        return { t in
            let since = t - firstBeat
            guard since >= 0, since < Double(bars * 4) * beat else { return 0 }
            let index = Int(since / beat)
            let phase = since - Double(index) * beat
            var value = 0.0
            if phase < 0.01 { value += 0.05 * sin(2 * .pi * 3000 * phase) }
            if kickBars(index / 4) {
                if subDelay > 0, phase < 0.004 { value += 0.5 * sin(2 * .pi * 2500 * phase) }
                let body = phase - subDelay
                if body >= 0, body < 0.08 { value += 0.8 * sin(2 * .pi * 60 * body) * (1 - body / 0.08) }
            }
            return Float(value)
        }
    }
}

final class BeatGridTests: XCTestCase {
    private let audio = SampleFiles()

    override func tearDown() {
        audio.removeAll()
    }

    private func load(bpm: Double, firstBeat: Double, bars: Int, subDelay: Double = 0,
                      kickBars: @escaping (Int) -> Bool = { _ in true }) throws -> [Float] {
        let seconds = firstBeat + Double(bars) * 240 / bpm + 1
        let url = try audio.write(seconds: seconds, sampleRate: 22_050,
                                  SyntheticSong.sample(bpm: bpm, firstBeat: firstBeat, bars: bars, subDelay: subDelay, kickBars: kickBars))
        return try AudioLoader.mono(url, sampleRate: 11_025, maxSeconds: nil)
    }

    func testRecoversFractionalTempoAndPhase() throws {
        let samples = try load(bpm: 124.5, firstBeat: 0.300, bars: 64)
        let grid = try XCTUnwrap(BeatGrid.estimate(samples: samples, sampleRate: 11_025, bpmHint: 124))
        XCTAssertEqual(grid.bpm, 124.5, accuracy: 0.02)
        XCTAssertEqual(grid.firstBeat, 0.300, accuracy: 0.010)
    }

    func testGridStaysOnBeatAtTheEnd() throws {
        let samples = try load(bpm: 124.5, firstBeat: 0.300, bars: 64)
        let grid = try XCTUnwrap(BeatGrid.estimate(samples: samples, sampleRate: 11_025, bpmHint: 124))
        XCTAssertEqual(grid.time(ofBar: 63), 0.300 + 63 * 240 / 124.5, accuracy: 0.010)
    }

    func testFollowsTheKicksAttackNotItsSubBass() throws {
        let samples = try load(bpm: 128, firstBeat: 0.300, bars: 32, subDelay: 0.035)
        let grid = try XCTUnwrap(BeatGrid.estimate(samples: samples, sampleRate: 11_025, bpmHint: 128))
        XCTAssertEqual(grid.firstBeat, 0.300, accuracy: 0.008)
    }

    func testHintTwoBPMOffStillFindsTheTempo() throws {
        let samples = try load(bpm: 124.5, firstBeat: 0.300, bars: 32)
        let grid = try XCTUnwrap(BeatGrid.estimate(samples: samples, sampleRate: 11_025, bpmHint: 127))
        XCTAssertEqual(grid.bpm, 124.5, accuracy: 0.02)
    }

    func testFoldsHalfTimeHint() throws {
        let samples = try load(bpm: 128, firstBeat: 0.200, bars: 32)
        let grid = try XCTUnwrap(BeatGrid.estimate(samples: samples, sampleRate: 11_025, bpmHint: 64))
        XCTAssertEqual(grid.bpm, 128, accuracy: 0.02)
    }

    func testBassLevelsPerBar() throws {
        let samples = try load(bpm: 128, firstBeat: 0.300, bars: 16) { $0 >= 8 }
        let levels = BeatGrid.bassLevels(samples: samples, sampleRate: 11_025, grid: BeatGrid(bpm: 128, firstBeat: 0.300))
        XCTAssertEqual(levels.count, 16)
        let quietest = try XCTUnwrap(levels[8...].min())
        let loudest = try XCTUnwrap(levels[..<8].max())
        XCTAssertGreaterThanOrEqual(quietest - loudest, 20)
        XCTAssertTrue(levels.allSatisfy { $0 >= -100 })
    }
}
