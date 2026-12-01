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

final class MixClipTests: XCTestCase {
    private func lane(with clips: [MixClip]) -> MixLane {
        var lane = MixLane(kind: .vocals)
        lane.clips = clips
        return lane
    }

    func testOldLaneBecomesOneFullClip() {
        var lane = MixLane(kind: .vocals)
        lane.trackID = UUID(); lane.derivedID = UUID()
        let clips = lane.clipsOrWhole(stemLength: 240, barLength: 2)
        XCTAssertEqual(clips.count, 1)
        XCTAssertEqual(clips[0].trackID, lane.trackID)
        XCTAssertEqual(clips[0].sourceStart, 0)
        XCTAssertEqual(clips[0].length, 240)
        XCTAssertEqual(clips[0].at, 0)
    }

    func testSplitAtBar() {
        let t = UUID(), d = UUID()
        var lane = self.lane(with: [MixClip(trackID: t, derivedID: d, sourceStart: 10, length: 40, at: 4)])
        let id = lane.clips[0].id
        // The clip covers bars 4…24 at 2 s a bar; split at bar 8 → first 8 s, then the rest from source 18 s.
        XCTAssertTrue(lane.split(clipID: id, atBar: 8, barLength: 2, rate: 1))
        XCTAssertEqual(lane.clips.count, 2)
        XCTAssertEqual(lane.clips[0].length, 8)
        XCTAssertEqual(lane.clips[1].sourceStart, 18)
        XCTAssertEqual(lane.clips[1].length, 32)
        XCTAssertEqual(lane.clips[1].at, 8)
        // Outside the clip: nothing happens.
        XCTAssertFalse(lane.split(clipID: id, atBar: 30, barLength: 2, rate: 1))
        XCTAssertEqual(lane.clips.count, 2)
    }

    func testSplitAccountsForRate() {
        // At rate 0.5 the stem plays half speed: 8 bars of timeline (16 s) cover 8 s of source.
        var lane = self.lane(with: [MixClip(trackID: UUID(), derivedID: UUID(), sourceStart: 0, length: 40, at: 0)])
        XCTAssertTrue(lane.split(clipID: lane.clips[0].id, atBar: 8, barLength: 2, rate: 0.5))
        XCTAssertEqual(lane.clips[0].length, 8)
        XCTAssertEqual(lane.clips[1].sourceStart, 8)
    }

    func testDuplicateGoesRightAfter() {
        var lane = self.lane(with: [MixClip(trackID: UUID(), derivedID: UUID(), sourceStart: 0, length: 16, at: 4)])
        let copy = lane.duplicate(clipID: lane.clips[0].id, barLength: 2, rate: 1)
        XCTAssertNotNil(copy)
        XCTAssertEqual(lane.clips.count, 2)
        XCTAssertEqual(lane.clips[1].at, 12)   // 16 s at 2 s a bar = 8 bars after bar 4
        XCTAssertNotEqual(lane.clips[1].id, lane.clips[0].id)
    }

    func testPasteAtBarAndTimelineOrder() {
        var lane = self.lane(with: [MixClip(trackID: UUID(), derivedID: UUID(), sourceStart: 0, length: 16, at: 20)])
        let pasted = lane.paste(MixClip(trackID: UUID(), derivedID: UUID(), sourceStart: 5, length: 4, at: 99), atBar: 2)
        XCTAssertEqual(lane.clips.map(\.at), [2, 20])
        XCTAssertEqual(pasted.sourceStart, 5)
        XCTAssertNotEqual(pasted.id, lane.clips[1].id)
    }

    func testClipSchedule() {
        // Timeline bar 4 at 2 s a bar = 8 s; master first beat 0.5; the stem plays at rate 0.5 (half speed).
        let clip = MixClip(trackID: UUID(), derivedID: UUID(), sourceStart: 10, length: 20, at: 4)
        let s = MixPlan.clipSchedule(clip, barLength: 2, masterFirstBeat: 0.5, rate: 0.5, sampleRate: 100)
        XCTAssertEqual(s.timelineStart, 8.5, accuracy: 1e-9)
        XCTAssertEqual(s.startFrame, 1000)
        XCTAssertEqual(s.frameCount, 2000)
        // Playing from timeline 12.5 s: 4 s into the clip's timeline = 2 s of source at half speed.
        let later = MixPlan.clipSchedule(clip, barLength: 2, masterFirstBeat: 0.5, rate: 0.5, sampleRate: 100, from: 12.5)
        XCTAssertEqual(later.timelineStart, 12.5, accuracy: 1e-9)
        XCTAssertEqual(later.startFrame, 1200)
        XCTAssertEqual(later.frameCount, 1800)
        // Already over at timeline 60 s: nothing to play.
        XCTAssertEqual(MixPlan.clipSchedule(clip, barLength: 2, masterFirstBeat: 0.5, rate: 0.5, sampleRate: 100, from: 60).frameCount, 0)
    }

    func testTrimClampsToTheStemAndKeepsTheBeat() {
        // A whole-stem clip whose source starts at its first beat (0.5 s), at rate 1, 2 s a bar.
        var lane = self.lane(with: [MixClip(trackID: UUID(), derivedID: UUID(), sourceStart: 0.5, length: 40, at: 4)])
        let id = lane.clips[0].id
        // Dragging the left edge one bar earlier would need 2 s of stem before the first beat; only 0.5 s exists,
        // so the clip moves by that quarter bar and no further: what plays at bar 4 is still the first beat.
        lane.trim(clipID: id, startBar: 3, endBar: nil, barLength: 2, rate: 1)
        XCTAssertEqual(lane.clips[0].sourceStart, 0, accuracy: 1e-9)
        XCTAssertEqual(lane.clips[0].at, 3.75, accuracy: 1e-9)
        XCTAssertEqual(lane.clips[0].length, 40.5, accuracy: 1e-9)
        // Trimming the start later drops stem; trimming the end shortens it; never under one bar.
        lane.trim(clipID: id, startBar: 5.75, endBar: nil, barLength: 2, rate: 1)
        XCTAssertEqual(lane.clips[0].sourceStart, 4, accuracy: 1e-9)
        XCTAssertEqual(lane.clips[0].length, 36.5, accuracy: 1e-9)
        lane.trim(clipID: id, startBar: nil, endBar: 9.75, barLength: 2, rate: 1)
        XCTAssertEqual(lane.clips[0].length, 8, accuracy: 1e-9)
        lane.trim(clipID: id, startBar: nil, endBar: 5.75, barLength: 2, rate: 1)
        XCTAssertEqual(lane.clips[0].length, 2, accuracy: 1e-9)
    }

    func testTrimNeverRunsPastTheEndOfTheAudio() {
        // 40.5 s of stem from 0.5 s in: the audio ends at 41 s. At rate 2, a bar (2 s) plays 4 s of it.
        var lane = self.lane(with: [MixClip(trackID: UUID(), derivedID: UUID(), sourceStart: 0.5, length: 20, at: 0)])
        let id = lane.clips[0].id
        // Dragging the end out to bar 100 asks for 400 s of audio; only 40.5 s are left after the start.
        lane.trim(clipID: id, startBar: nil, endBar: 100, barLength: 2, rate: 2, sourceDuration: 41)
        XCTAssertEqual(lane.clips[0].length, 40.5, accuracy: 1e-9)
        // Without a known duration the end is free, as before.
        lane.trim(clipID: id, startBar: nil, endBar: 20, barLength: 2, rate: 2)
        XCTAssertEqual(lane.clips[0].length, 80, accuracy: 1e-9)
    }

    func testClipsRoundTrip() throws {
        var mix = Mix(name: "m", masterTrackID: nil)
        var lane = mix.lane(.drums)
        lane.clips = [MixClip(trackID: UUID(), derivedID: UUID(), sourceStart: 1, length: 2, at: 3)]
        mix.setLane(lane)
        let back = try JSONDecoder().decode(Mix.self, from: JSONEncoder().encode(mix))
        XCTAssertEqual(back, mix)
    }
}
