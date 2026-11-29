import XCTest
@testable import SetlistCore

final class MixTests: XCTestCase {
    func testMixStartsWithFourLanesAndRoundTrips() throws {
        let mix = Mix(name: "Mix of FISHER", masterTrackID: nil)
        XCTAssertEqual(mix.lanes.map(\.kind), StemKind.allCases)
        XCTAssertEqual(mix.lanes.map(\.gain), [1, 1, 1, 1])
        var job = Job(name: "x", kind: .link, tracks: [])
        job.mixes = [mix]
        let data = try JSONEncoder().encode(job)
        XCTAssertEqual(try JSONDecoder().decode(Job.self, from: data).mixes, [mix])
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(Job.self, from: Data(#"{"id":"6C1A2B3C-0000-4000-8000-000000000001","kind":"link","name":"x","createdAt":"2026-11-19T12:00:00Z","tracks":[]}"#.utf8))
        XCTAssertNil(old.mixes)
    }

    func testRateFoldsOctavesAndIsOneWhenUnknown() {
        XCTAssertEqual(MixPlan.rate(sourceBPM: 128, masterBPM: 125), 125.0 / 128.0, accuracy: 1e-9)
        XCTAssertEqual(MixPlan.rate(sourceBPM: 64, masterBPM: 128), 1)
        XCTAssertEqual(MixPlan.rate(sourceBPM: 250, masterBPM: 125), 1)
        XCTAssertEqual(MixPlan.rate(sourceBPM: nil, masterBPM: 125), 1)
        XCTAssertEqual(MixPlan.rate(sourceBPM: 0, masterBPM: 125), 1)
    }

    func testSemitones() {
        XCTAssertEqual(MixPlan.semitones(sourceKey: "12B", masterKey: "6A"), CamelotKey.semitones(from: "12B", to: "6A"))
        XCTAssertEqual(MixPlan.semitones(sourceKey: nil, masterKey: "6A"), 0)
        XCTAssertEqual(MixPlan.semitones(sourceKey: "6A", masterKey: "6A"), 0)
    }

    func testLaneStartLinesUpFirstBeats() {
        // Master's first beat at 0.156 s; the lane's own first beat is 0.5 s into its file, played at rate 0.5
        // (half speed): 1 s of timeline before its first beat, so the file starts 0.844 s before the master's.
        let start = MixPlan.laneStart(masterFirstBeat: 0.156, laneFirstBeat: 0.5, rate: 0.5, barLength: 1.92, nudgeBars: 0, nudgeMilliseconds: 0)
        XCTAssertEqual(start, 0.156 - 1.0, accuracy: 1e-9)
        XCTAssertEqual(MixPlan.laneStart(masterFirstBeat: 0.156, laneFirstBeat: 0.156, rate: 1, barLength: 1.92, nudgeBars: 0, nudgeMilliseconds: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(MixPlan.laneStart(masterFirstBeat: 0, laneFirstBeat: 0, rate: 1, barLength: 1.92, nudgeBars: 2, nudgeMilliseconds: -20), 3.84 - 0.02, accuracy: 1e-9)
    }

    func testFirstBeatIsTheStartCue() {
        var track = Track(index: 1, query: "A - B")
        XCTAssertEqual(MixPlan.firstBeat(of: track), 0)
        track.cues = [HotCue(slot: 3, name: "Drop", seconds: 76.9, color: .red, mark: .drop(1)),
                      HotCue(slot: 0, name: "Start", seconds: 0.156, color: .green, mark: .start)]
        XCTAssertEqual(MixPlan.firstBeat(of: track), 0.156)
    }
}
