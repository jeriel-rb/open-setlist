import XCTest
@testable import SetlistCore

/// The app-wide mixer: free lanes, clips from any folder (whole songs or stems), a tempo and key of its own.
final class LibraryMixTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    func testALaneSavedByTheFourLaneMixerStillLoads() throws {
        let lane = try decode(MixLane.self, #"{"kind":"vocals","gain":0.5,"muted":true,"nudgeBars":1,"nudgeMilliseconds":-20,"clips":[]}"#)
        XCTAssertEqual(lane.kind, .vocals)
        XCTAssertEqual(lane.name, "Vocals")
        XCTAssertEqual(lane.gain, 0.5)
        XCTAssertTrue(lane.muted)
        XCTAssertEqual(lane.nudgeBars, 1)
        // The oldest lanes had no clips at all, only the stem they played.
        let oldest = try decode(MixLane.self, #"{"kind":"bass","trackID":"6C1A2B3C-0000-4000-8000-000000000001","derivedID":"6C1A2B3C-0000-4000-8000-000000000002","gain":1,"muted":false,"nudgeBars":0,"nudgeMilliseconds":0}"#)
        XCTAssertEqual(oldest.clips, [])
        XCTAssertNotNil(oldest.derivedID)
    }

    func testAClipSavedByTheFourLaneMixerStillLoads() throws {
        let clip = try decode(MixClip.self, #"{"id":"6C1A2B3C-0000-4000-8000-000000000003","trackID":"6C1A2B3C-0000-4000-8000-000000000001","derivedID":"6C1A2B3C-0000-4000-8000-000000000002","sourceStart":1,"length":2,"at":3}"#)
        XCTAssertNil(clip.jobID)
        XCTAssertFalse(clip.muted)
        // Clips from before per-clip key and tempo follow the mix.
        XCTAssertNil(clip.key)
        XCTAssertTrue(clip.followsTempo)
        XCTAssertEqual(clip.derivedID?.uuidString, "6C1A2B3C-0000-4000-8000-000000000002")
    }

    func testAClipFollowsTheMixUnlessToldOtherwise() throws {
        let mix = Mix(name: "m", bpm: 136, key: "10A")
        var clip = MixClip(trackID: UUID(), derivedID: nil, sourceStart: 0, length: 60, at: 0)
        // By default: stretched from its 126 BPM to the mix's 136, shifted from 8A to the mix's 10A.
        var m = mix.match(clip, sourceBPM: 126, sourceKey: "8A")
        XCTAssertEqual(m.rate, 136.0 / 126.0, accuracy: 1e-9)
        XCTAssertEqual(m.semitones, CamelotKey.semitones(from: "8A", to: "10A"))
        XCTAssertEqual(mix.playingKey(of: clip, sourceKey: "8A"), "10A")
        // A key of its own: shifted there instead; its original key is no shift at all.
        clip.key = "8A"
        m = mix.match(clip, sourceBPM: 126, sourceKey: "8A")
        XCTAssertEqual(m.semitones, 0)
        XCTAssertEqual(mix.playingKey(of: clip, sourceKey: "8A"), "8A")
        clip.key = "9A"
        XCTAssertEqual(mix.match(clip, sourceBPM: 126, sourceKey: "8A").semitones, CamelotKey.semitones(from: "8A", to: "9A"))
        // Not following the tempo: its own speed (Ableton's Warp off).
        clip.followsTempo = false
        XCTAssertEqual(mix.match(clip, sourceBPM: 126, sourceKey: "8A").rate, 1)
        // A mix with no key yet leaves a clip in its own key unless it has one of its own.
        let keyless = Mix(name: "k", bpm: 128)
        var plain = MixClip(trackID: UUID(), derivedID: nil, sourceStart: 0, length: 60, at: 0)
        XCTAssertEqual(keyless.match(plain, sourceBPM: 128, sourceKey: "8A").semitones, 0)
        plain.key = "9A"
        XCTAssertEqual(keyless.match(plain, sourceBPM: 128, sourceKey: "8A").semitones, CamelotKey.semitones(from: "8A", to: "9A"))
        // Its own key and tempo survive a save.
        let back = try JSONDecoder().decode(MixClip.self, from: JSONEncoder().encode(clip))
        XCTAssertEqual(back.key, "9A")
        XCTAssertFalse(back.followsTempo)
    }

    func testSoloLetsOnlyTheSoloedTracksPlay() throws {
        var mix = Mix(name: "m")
        mix.lanes = ["A", "B", "C"].map { MixLane(name: $0) }
        // Nothing soloed: every track that is not muted plays.
        mix.lanes[2].muted = true
        XCTAssertEqual(mix.lanes.map(mix.isAudible), [true, true, false])
        // Solo B: only B plays; A and C keep their own mute as it was.
        mix.lanes[1].soloed = true
        XCTAssertEqual(mix.lanes.map(mix.isAudible), [false, true, false])
        XCTAssertFalse(mix.lanes[0].muted)
        // Solo C too: a muted track stays quiet even when soloed.
        mix.lanes[2].soloed = true
        XCTAssertEqual(mix.lanes.map(mix.isAudible), [false, true, false])
        mix.lanes[2].muted = false
        XCTAssertEqual(mix.lanes.map(mix.isAudible), [false, true, true])
        // Saved with the mix; lanes from before solo existed are not soloed.
        let back = try JSONDecoder().decode(Mix.self, from: JSONEncoder().encode(mix))
        XCTAssertTrue(back.lanes[1].soloed)
        XCTAssertFalse(try decode(MixLane.self, #"{"kind":"bass","clips":[]}"#).soloed)
    }

    func testFreeLanesAndWholeSongClipsRoundTrip() throws {
        var mix = Mix(name: "Set", bpm: 126, key: "8A")
        XCTAssertEqual(mix.lanes, [])
        var lane = MixLane(name: "Intro")
        var clip = MixClip(jobID: UUID(), trackID: UUID(), derivedID: nil, sourceStart: 0.2, length: 180, at: 0)
        clip.muted = true
        lane.clips = [clip]
        mix.lanes = [lane]
        let back = try JSONDecoder().decode(Mix.self, from: JSONEncoder().encode(mix))
        XCTAssertEqual(back, mix)
        XCTAssertNil(back.lanes[0].kind)
        XCTAssertNil(back.lanes[0].clips[0].derivedID)
    }

    func testBarLengthFollowsTheMixTempo() {
        XCTAssertEqual(Mix(name: "m", bpm: 120).barLength, 2, accuracy: 1e-9)
        // Half-tempo readings count as the tempo a DJ would hear.
        XCTAssertEqual(Mix(name: "m", bpm: 60).barLength, 2, accuracy: 1e-9)
        // No tempo yet: 128.
        XCTAssertEqual(Mix(name: "m").barLength, 4 * 60 / 128, accuracy: 1e-9)
    }

    func testSplittingAClipKeepsWhereItComesFrom() {
        let job = UUID()
        var lane = MixLane(name: "x")
        var clip = MixClip(jobID: job, trackID: UUID(), derivedID: nil, sourceStart: 0, length: 40, at: 0)
        clip.muted = true
        lane.clips = [clip]
        XCTAssertTrue(lane.split(clipID: clip.id, atBar: 4, barLength: 2, rate: 1))
        XCTAssertEqual(lane.clips[1].jobID, job)
        XCTAssertNil(lane.clips[1].derivedID)
        XCTAssertTrue(lane.clips[1].muted)
        XCTAssertNotEqual(lane.clips[0].id, lane.clips[1].id)
    }

    func testSeparatingASongPutsItsStemsOnNewLanesAndMutesTheSong() {
        let job = UUID(), track = UUID(), vocals = UUID(), drums = UUID()
        var mix = Mix(name: "m", bpm: 128)
        var songLane = MixLane(name: "Song")
        let song = MixClip(jobID: job, trackID: track, derivedID: nil, sourceStart: 0.4, length: 120, at: 8)
        songLane.clips = [song]
        mix.lanes = [songLane, MixLane(name: "After")]

        let added = mix.separate(clipID: song.id, into: [(.vocals, vocals), (.drums, drums)], songName: "A - B")
        XCTAssertEqual(added.count, 2)
        XCTAssertEqual(mix.lanes.map(\.name), ["Song", "[Vocals] A - B", "[Drums] A - B", "After"])
        XCTAssertEqual(mix.lanes[1].kind, .vocals)
        let stem = mix.lanes[1].clips[0]
        XCTAssertEqual(stem.jobID, job)
        XCTAssertEqual(stem.trackID, track)
        XCTAssertEqual(stem.derivedID, vocals)
        XCTAssertEqual(stem.sourceStart, 0.4)
        XCTAssertEqual(stem.length, 120)
        XCTAssertEqual(stem.at, 8)
        XCTAssertFalse(stem.muted)
        XCTAssertEqual(mix.lanes[2].clips[0].derivedID, drums)
        XCTAssertTrue(mix.lanes[0].clips[0].muted)
        // A stem clip, or a clip that is not there, cannot be separated.
        XCTAssertEqual(mix.separate(clipID: stem.id, into: [(.bass, UUID())], songName: "A - B"), [])
        XCTAssertEqual(mix.separate(clipID: UUID(), into: [(.bass, UUID())], songName: "A - B"), [])
    }

    func testStemLanesAppearAtOnceAndFillWhenTheStemsAreDone() {
        let job = UUID(), track = UUID()
        var mix = Mix(name: "m", bpm: 128)
        var songLane = MixLane(name: "Song")
        let song = MixClip(jobID: job, trackID: track, derivedID: nil, sourceStart: 0, length: 120, at: 4)
        songLane.clips = [song]
        mix.lanes = [songLane, MixLane(name: "After")]

        // While the stems are made: empty lanes under the song, waiting for it; the song still plays.
        XCTAssertTrue(mix.prepareSeparation(clipID: song.id, kinds: StemKind.allCases, songName: "A - B"))
        XCTAssertEqual(mix.lanes.map(\.name), ["Song", "[Vocals] A - B", "[Drums] A - B", "[Bass] A - B", "[Other] A - B", "After"])
        XCTAssertEqual(mix.lanes[1].waitingFor, song.id)
        XCTAssertEqual(mix.lanes[1].clips, [])
        XCTAssertFalse(mix.lanes[0].clips[0].muted)
        // Asking again adds nothing.
        XCTAssertFalse(mix.prepareSeparation(clipID: song.id, kinds: StemKind.allCases, songName: "A - B"))
        XCTAssertEqual(mix.lanes.count, 6)

        // Done: the waiting lanes get their stems, nothing new is added, and the song goes quiet.
        let ids = StemKind.allCases.map { (kind: $0, derivedID: UUID()) }
        let added = mix.separate(clipID: song.id, into: ids, songName: "A - B")
        XCTAssertEqual(added.count, 4)
        XCTAssertEqual(mix.lanes.count, 6)
        XCTAssertEqual(mix.lanes[2].clips.first?.derivedID, ids[1].derivedID)
        XCTAssertEqual(mix.lanes[2].clips.first?.at, 4)
        XCTAssertNil(mix.lanes[2].waitingFor)
        XCTAssertTrue(mix.lanes[0].clips[0].muted)
    }

    func testAFailedSeparationTakesItsWaitingLanesAway() {
        var mix = Mix(name: "m", bpm: 128)
        var songLane = MixLane(name: "Song")
        let song = MixClip(jobID: UUID(), trackID: UUID(), derivedID: nil, sourceStart: 0, length: 60, at: 0)
        songLane.clips = [song]
        mix.lanes = [songLane]
        mix.prepareSeparation(clipID: song.id, kinds: [.vocals, .drums], songName: "A - B")
        // A lane the user has put something on in the meantime stays.
        mix.lanes[2].clips = [MixClip(jobID: UUID(), trackID: UUID(), derivedID: nil, sourceStart: 0, length: 10, at: 0)]
        mix.cancelSeparation(clipID: song.id)
        XCTAssertEqual(mix.lanes.map(\.name), ["Song", "[Drums] A - B"])
        XCTAssertNil(mix.lanes[1].waitingFor)
    }

    func testCopiesAreTitledWithTheirKindFirst() {
        XCTAssertEqual(DerivedKind.stem(.vocals).titled("One Chance - Knock2"), "[Vocals] One Chance - Knock2")
        XCTAssertEqual(DerivedKind.key(camelot: "8A").titled("One Chance - Knock2"), "[8A] One Chance - Knock2")
    }

    func testAFolderMixMovesToTheLibrary() {
        let folder = UUID()
        var mix = Mix(name: "Mix of A", masterTrackID: UUID())
        var vocals = mix.lane(.vocals)
        vocals.clips = [MixClip(trackID: UUID(), derivedID: UUID(), sourceStart: 0, length: 10, at: 2)]
        mix.setLane(vocals)
        let moved = mix.movedToLibrary(from: folder, masterBPM: 124, masterKey: "5A")
        XCTAssertEqual(moved.bpm, 124)
        XCTAssertEqual(moved.key, "5A")
        XCTAssertNil(moved.masterTrackID)
        // Empty lanes go; the one in use stays, its clips now saying which folder they come from.
        XCTAssertEqual(moved.lanes.map(\.name), ["Vocals"])
        XCTAssertEqual(moved.lanes[0].clips[0].jobID, folder)
        XCTAssertEqual(moved.id, mix.id)
    }

    func testTheLibraryKeepsItsMixesInOneFileThatMovesWithIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mixes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = JobStore(root: root)
        XCTAssertEqual(store.loadMixes(), [])
        let mixes = [Mix(name: "One", bpm: 128, key: "8A"), Mix(name: "Two")]
        try store.saveMixes(mixes)
        XCTAssertEqual(store.loadMixes(), mixes)
        // Not a job folder: loading the jobs does not trip over it.
        XCTAssertEqual(try store.loadAll(), [])
        let newRoot = root.appendingPathComponent("moved")
        _ = try store.moveJobFolders(to: newRoot)
        XCTAssertEqual(JobStore(root: newRoot).loadMixes(), mixes)
    }

    func testMovingIntoALibraryWithMixesKeepsBoth() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("mixes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let old = JobStore(root: base.appendingPathComponent("old")), new = JobStore(root: base.appendingPathComponent("new"))
        let shared = Mix(name: "Both", bpm: 120)
        let ours = [Mix(name: "Ours"), shared], theirs = [Mix(name: "Theirs"), shared]
        try old.saveMixes(ours)
        try new.saveMixes(theirs)
        _ = try old.moveJobFolders(to: new.root)
        // The new place's mixes stay as they are; ours are added after them; one with the same id is not doubled.
        XCTAssertEqual(new.loadMixes(), theirs + [ours[0]])
        XCTAssertEqual(old.loadMixes(), [])
    }

    func testAnUnreadableMixesFileIsKeptAside() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mixes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = JobStore(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let garbage = Data("{ not json".utf8)
        try garbage.write(to: root.appendingPathComponent(JobStore.mixesFileName))
        XCTAssertEqual(store.loadMixes(), [])
        // The next save would write over it; instead it waits beside the library for a fix.
        try store.saveMixes([Mix(name: "New")])
        let aside = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".mixes-unreadable") }
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(aside[0])), garbage)
    }

    func testMixesFolderKind() throws {
        XCTAssertEqual(Job.icon(for: .mixes), "slider.horizontal.3")
        let job = Job(name: "Mixes", kind: .mixes, tracks: [])
        XCTAssertEqual(try JSONDecoder().decode(Job.self, from: JSONEncoder().encode(job)).kind, .mixes)
    }
}
