import XCTest
@testable import SetlistCore

final class CueDetectorTests: XCTestCase {
    private let audio = SampleFiles()

    override func tearDown() {
        audio.removeAll()
    }

    private func seconds(_ cues: [HotCue]) -> [Int: Double] {
        Dictionary(uniqueKeysWithValues: cues.map { ($0.slot, $0.seconds) })
    }

    private func assertSeconds(_ cues: [HotCue], _ expected: [Int: Double], file: StaticString = #filePath, line: UInt = #line) {
        let got = seconds(cues)
        XCTAssertEqual(Set(got.keys), Set(expected.keys), "slots", file: file, line: line)
        for (slot, value) in expected {
            XCTAssertEqual(got[slot] ?? -1, value, accuracy: 0.0005, "slot \(slot)", file: file, line: line)
        }
    }

    func testPatternMapsFisherSections() {
        let sections = TrackSections(firstGroove: 8, drops: [40, 104], breakdowns: [80], outro: nil)
        let cues = CuePattern.standard.cues(for: sections, grid: BeatGrid(bpm: 125, firstBeat: 0.174), barCount: 128)
        assertSeconds(cues, [0: 0.174, 1: 15.534, 2: 61.614, 3: 76.974, 4: 153.774, 5: 184.494, 6: 199.854])
        XCTAssertEqual(cues.map(\.slot), [0, 1, 2, 3, 4, 5, 6])
        XCTAssertEqual(cues[3].name, "Drop")
        XCTAssertEqual(cues[3].color, .red)
        XCTAssertEqual(cues[3].mark, .drop(1))
    }

    func testPatternMapsEcstasySections() {
        let sections = TrackSections(firstGroove: 8, drops: [37, 97], breakdowns: [62], outro: 123)
        let cues = CuePattern.standard.cues(for: sections, grid: BeatGrid(bpm: 128, firstBeat: 0.074), barCount: 132)
        assertSeconds(cues, [0: 0.074, 1: 15.074, 2: 54.449, 3: 69.449, 4: 116.324, 5: 166.949, 6: 181.949, 7: 230.699])
    }

    func testNothingAndMissingPadsAreLeftOut() {
        var pattern = CuePattern.standard
        pattern.pads[7].mark = .nothing
        let sections = TrackSections(firstGroove: 8, drops: [40], breakdowns: [], outro: 120)
        let cues = pattern.cues(for: sections, grid: BeatGrid(bpm: 125, firstBeat: 0), barCount: 128)
        XCTAssertEqual(cues.map(\.slot), [0, 1, 2, 3])
    }

    func testDetectsSyntheticTrack() throws {
        let bpm = 126.0, first = 0.250
        let url = try audio.write(seconds: first + 48 * 240 / bpm + 1, sampleRate: 22_050,
                                  SyntheticSong.sample(bpm: bpm, firstBeat: first, bars: 48) { (8..<16).contains($0) || (24..<40).contains($0) })
        let cues = try CueDetector().detect(file: url, pattern: .standard, bpmHint: 126)
        let bar = 240 / bpm
        let got = seconds(cues)
        XCTAssertEqual(Set(got.keys), [0, 1, 2, 3, 7])
        XCTAssertEqual(got[0] ?? -1, first, accuracy: 0.010)
        XCTAssertEqual(got[1] ?? -1, first + 8 * bar, accuracy: 0.010)
        XCTAssertEqual(got[2] ?? -1, first + 16 * bar, accuracy: 0.010)
        XCTAssertEqual(got[3] ?? -1, first + 24 * bar, accuracy: 0.010)
        XCTAssertEqual(got[7] ?? -1, first + 40 * bar, accuracy: 0.010)
    }

    func testSilentAndShortFilesGiveNoCues() throws {
        let silence = try audio.write(seconds: 60, sampleRate: 22_050) { _ in 0 }
        XCTAssertEqual(try CueDetector().detect(file: silence, pattern: .standard, bpmHint: nil), [])
        let tone = try audio.write(seconds: 10, sampleRate: 22_050) { t in Float(0.5 * sin(2 * .pi * 440 * t)) }
        XCTAssertEqual(try CueDetector().detect(file: tone, pattern: .standard, bpmHint: 0), [])
    }

    func testSoundBeforeTheMusicDoesNotShiftTheBars() throws {
        let bpm = 126.0, music = 3.0, bar = 240 / bpm
        var seed: UInt64 = 42
        let song = SyntheticSong.sample(bpm: bpm, firstBeat: music, bars: 48) { (8..<16).contains($0) || (24..<40).contains($0) }
        let url = try audio.write(seconds: music + 48 * bar + 1, sampleRate: 22_050) { t in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let hiss = t >= 0.4 ? Float(Double(seed >> 33) / Double(1 << 31) - 0.5) * 0.06 : 0
            return song(t) + hiss
        }
        let got = seconds(try CueDetector().detect(file: url, pattern: .standard, bpmHint: 126))
        XCTAssertEqual(got[1] ?? -1, music + 8 * bar, accuracy: 0.010)
        XCTAssertEqual(got[2] ?? -1, music + 16 * bar, accuracy: 0.010)
        XCTAssertEqual(got[3] ?? -1, music + 24 * bar, accuracy: 0.010)
        XCTAssertEqual(got[7] ?? -1, music + 40 * bar, accuracy: 0.010)
        let start = try XCTUnwrap(got[0])
        XCTAssertLessThanOrEqual(start, music + 0.010)
        let barsBefore = (music - start) / bar
        XCTAssertEqual(barsBefore, barsBefore.rounded(), accuracy: 0.01, "Start must fall on a bar line of the music")
    }

    func testBeatlessAudioGivesNoCues() throws {
        var seed: UInt64 = 7
        let url = try audio.write(seconds: 60, sampleRate: 22_050) { t in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let noise = Float(Double(seed >> 33) / Double(1 << 31) - 0.5)
            let swell = Float(0.5 + 0.5 * sin(2 * .pi * 0.1 * t))
            return noise * 0.3 * swell + Float(0.3 * sin(2 * .pi * 55 * t))
        }
        XCTAssertEqual(try CueDetector().detect(file: url, pattern: .standard, bpmHint: 120), [])
    }

    func testLongFilesAreSkipped() throws {
        let url = try audio.write(seconds: 30, sampleRate: 22_050, SyntheticSong.sample(bpm: 126, firstBeat: 0.25, bars: 15) { _ in true })
        XCTAssertFalse(try CueDetector().detect(file: url, pattern: .standard, bpmHint: 126).isEmpty)
        XCTAssertEqual(try CueDetector(maxSeconds: 20).detect(file: url, pattern: .standard, bpmHint: 126), [])
    }

    /// Runs on the two songs measured while designing this, when `SETLIST_CUE_REFERENCE_DIR` names the
    /// folder holding them. Cue bars must match the ones found then; the first-beat times are printed next
    /// to the ffmpeg-based ones (0.174 and 0.074), which shows how far the decoders disagree.
    func testReferenceFilesLive() throws {
        guard let dir = ProcessInfo.processInfo.environment["SETLIST_CUE_REFERENCE_DIR"] else {
            throw XCTSkip("Set SETLIST_CUE_REFERENCE_DIR to the folder with the reference songs.")
        }
        let cases: [(file: String, bpm: Double, spikeFirstBeat: Double, bars: [Int: Int])] = [
            ("FISHER - Losing It (Setlist test).mp3", 125, 0.174, [0: 0, 1: 8, 2: 32, 3: 40, 4: 80, 5: 96, 6: 104]),
            ("POLTERGST - Ecstasy (Setlist test).mp3", 128, 0.074, [0: 0, 1: 8, 2: 29, 3: 37, 4: 62, 5: 89, 6: 97, 7: 123]),
        ]
        for c in cases {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(c.file)
            let cues = try CueDetector().detect(file: url, pattern: .standard, bpmHint: nil)
            let got = seconds(cues)
            let start = try XCTUnwrap(got[0], c.file)
            let bars = got.mapValues { Int((($0 - start) / (240 / c.bpm)).rounded()) }
            XCTAssertEqual(bars, c.bars, c.file)
            print("REFERENCE \(c.file): first beat \(String(format: "%.3f", start)) s, spike \(c.spikeFirstBeat) s, difference \(String(format: "%+.3f", start - c.spikeFirstBeat)) s")
        }
    }
}
