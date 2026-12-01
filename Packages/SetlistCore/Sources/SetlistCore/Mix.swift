import Foundation

/// One lane of the mixer: clips of songs or stems from any folder, with the lane's volume and mute.
public struct MixLane: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    /// What the lane is called. Lanes from the four-lane mixer are named after their stem kind.
    public var name: String
    /// The stem kind the lane was made for, when it was: the four-lane mixer's lanes, and the lanes
    /// Separate Stems adds. nil for a lane of your own.
    public var kind: StemKind?
    /// The four-lane mixer's oldest lanes played one stem whole: the song and the stem file.
    public var trackID: UUID?
    public var derivedID: UUID?
    /// 0…1.5; 1 is the audio as it is.
    public var gain: Double = 1
    public var muted = false
    /// Soloed: while any track is, only soloed ones play (see `Mix.isAudible`). Each keeps its own mute.
    public var soloed = false
    /// Whole bars the lane is moved later (or earlier when negative), on top of the first-beat line-up.
    public var nudgeBars = 0
    public var nudgeMilliseconds = 0

    public init(kind: StemKind) {
        self.name = kind.displayName
        self.kind = kind
    }

    public init(name: String, kind: StemKind? = nil) {
        self.name = name
        self.kind = kind
    }

    /// While Separate Stems makes this lane's stem: the song clip it will come from. The lane stays empty
    /// until then and shows how far along the stem is.
    public var waitingFor: UUID?

    enum CodingKeys: String, CodingKey {
        case id, name, kind, trackID, derivedID, gain, muted, soloed, nudgeBars, nudgeMilliseconds, clips, waitingFor
    }

    /// Lanes saved before lanes had ids and names get them here.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(StemKind.self, forKey: .kind)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? kind?.displayName ?? "Lane"
        trackID = try c.decodeIfPresent(UUID.self, forKey: .trackID)
        derivedID = try c.decodeIfPresent(UUID.self, forKey: .derivedID)
        gain = try c.decodeIfPresent(Double.self, forKey: .gain) ?? 1
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        soloed = try c.decodeIfPresent(Bool.self, forKey: .soloed) ?? false
        nudgeBars = try c.decodeIfPresent(Int.self, forKey: .nudgeBars) ?? 0
        nudgeMilliseconds = try c.decodeIfPresent(Int.self, forKey: .nudgeMilliseconds) ?? 0
        clips = try c.decodeIfPresent([MixClip].self, forKey: .clips) ?? []
        waitingFor = try c.decodeIfPresent(UUID.self, forKey: .waitingFor)
    }

    /// The pieces of stems the lane plays, in timeline order. Empty for a mix from before clips existed:
    /// then `trackID`/`derivedID` name one stem played whole (see `clipsOrWhole`).
    public var clips: [MixClip] = []

    public var isEmpty: Bool { clips.isEmpty && (trackID == nil || derivedID == nil) }

    /// The lane's clips, or one clip covering the whole stem for a lane set up before clips existed.
    public func clipsOrWhole(stemLength: Double, barLength: Double) -> [MixClip] {
        if !clips.isEmpty { return clips }
        guard let trackID, let derivedID else { return [] }
        return [MixClip(trackID: trackID, derivedID: derivedID, sourceStart: 0, length: stemLength, at: 0)]
    }

    /// Cuts the clip in two at a timeline bar. False when the bar is not inside the clip.
    @discardableResult
    public mutating func split(clipID: UUID, atBar bar: Double, barLength: Double, rate: Double) -> Bool {
        guard let i = clips.firstIndex(where: { $0.id == clipID }) else { return false }
        let clip = clips[i]
        let timelineLength = clip.length / rate / barLength   // in bars
        let offsetBars = bar - clip.at
        guard offsetBars > 0, offsetBars < timelineLength else { return false }
        let sourceOffset = offsetBars * barLength * rate
        var first = clip
        first.length = sourceOffset
        // The second half is the same audio from further in: same folder, song, stem and mute.
        var second = clip
        second.id = UUID()
        second.sourceStart = clip.sourceStart + sourceOffset
        second.length = clip.length - sourceOffset
        second.at = bar
        clips[i] = first
        clips.insert(second, at: i + 1)
        return true
    }

    /// Puts a copy of the clip right after it. Returns the copy.
    @discardableResult
    public mutating func duplicate(clipID: UUID, barLength: Double, rate: Double) -> MixClip? {
        guard let i = clips.firstIndex(where: { $0.id == clipID }) else { return nil }
        var copy = clips[i]
        copy.id = UUID()
        copy.at = clips[i].at + clips[i].length / rate / barLength
        clips.insert(copy, at: i + 1)
        sortClips()
        return copy
    }

    /// Adds a copy of `clip` at a bar. Returns the copy.
    @discardableResult
    public mutating func paste(_ clip: MixClip, atBar bar: Double) -> MixClip {
        var copy = clip
        copy.id = UUID()
        copy.at = bar
        clips.append(copy)
        sortClips()
        return copy
    }

    /// Moves a clip's start or end to a bar. The start never goes before the stem's own start (the clip
    /// shifts by what is there), and a clip never gets shorter than a bar.
    /// `sourceDuration`, the audio file's length in seconds when known, keeps the end within the audio: a
    /// clip that asks for more than the file has would play silence and draw past its waveform.
    public mutating func trim(clipID: UUID, startBar: Double?, endBar: Double?, barLength: Double, rate: Double,
                              sourceDuration: Double? = nil) {
        guard let i = clips.firstIndex(where: { $0.id == clipID }) else { return }
        var c = clips[i]
        let endBarNow = c.at + c.length / rate / barLength
        if let startBar {
            let wanted = min(max(0, startBar), endBarNow - 1)
            var deltaSource = (wanted - c.at) * barLength * rate
            if deltaSource < -c.sourceStart { deltaSource = -c.sourceStart }
            c.sourceStart += deltaSource
            c.length -= deltaSource
            c.at += deltaSource / rate / barLength
        }
        if let endBar {
            let newEnd = max(c.at + 1, endBar)
            c.length = (newEnd - c.at) * barLength * rate
            if let sourceDuration { c.length = min(c.length, max(0, sourceDuration - c.sourceStart)) }
        }
        clips[i] = c
        sortClips()
    }

    public mutating func sortClips() {
        clips.sort { $0.at < $1.at }
    }
}

/// A stretch of a song, or of one of its stems or key copies, placed on the mix's timeline.
public struct MixClip: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The folder the song is in. nil for clips saved by a folder's own mixer, where it was that folder.
    public var jobID: UUID?
    public var trackID: UUID
    /// The stem or key copy the clip plays; nil plays the song itself.
    public var derivedID: UUID?
    /// Seconds into the audio the clip starts, and how many seconds of it it plays.
    public var sourceStart: Double
    public var length: Double
    /// The timeline bar the clip starts on.
    public var at: Double
    /// A muted clip stays on the timeline silent, the way Separate Stems leaves the song it split.
    public var muted = false
    /// The Camelot key this clip plays in, like a clip's Transpose in Ableton. nil follows the mix's key;
    /// the song's own key plays it unshifted.
    public var key: String?
    /// True: stretched to the mix's tempo (Ableton's Warp). False: played at its own speed.
    public var followsTempo = true

    public init(jobID: UUID? = nil, trackID: UUID, derivedID: UUID?, sourceStart: Double, length: Double, at: Double) {
        self.id = UUID()
        self.jobID = jobID
        self.trackID = trackID
        self.derivedID = derivedID
        self.sourceStart = sourceStart
        self.length = length
        self.at = at
    }

    enum CodingKeys: String, CodingKey { case id, jobID, trackID, derivedID, sourceStart, length, at, muted, key, followsTempo }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        jobID = try c.decodeIfPresent(UUID.self, forKey: .jobID)
        trackID = try c.decode(UUID.self, forKey: .trackID)
        derivedID = try c.decodeIfPresent(UUID.self, forKey: .derivedID)
        sourceStart = try c.decode(Double.self, forKey: .sourceStart)
        length = try c.decode(Double.self, forKey: .length)
        at = try c.decode(Double.self, forKey: .at)
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        key = try c.decodeIfPresent(String.self, forKey: .key)
        followsTempo = try c.decodeIfPresent(Bool.self, forKey: .followsTempo) ?? true
    }
}

public extension Mix {
    /// How a clip plays in this mix: the speed that takes its tempo to the mix's (1 when it keeps its own
    /// speed, or a tempo is not known) and the semitones that take its key to its own pick, else the mix's.
    func match(_ clip: MixClip, sourceBPM: Int?, sourceKey: String?) -> (rate: Double, semitones: Int) {
        (clip.followsTempo ? MixPlan.rate(sourceBPM: sourceBPM, masterBPM: bpm) : 1,
         MixPlan.semitones(sourceKey: sourceKey, masterKey: clip.key ?? key))
    }

    /// Whether a track is heard, as in any DAW: not muted, and soloed whenever some track is.
    func isAudible(_ lane: MixLane) -> Bool {
        !lane.muted && (lane.soloed || !lanes.contains(where: \.soloed))
    }

    /// The key a clip is heard in: its own pick, else the mix's, else the song's own.
    func playingKey(of clip: MixClip, sourceKey: String?) -> String? {
        clip.key ?? key ?? sourceKey
    }
}

/// A mix: lanes of clips from any folder, played together at one tempo and in one key.
public struct Mix: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// The song a folder's own mixer took its tempo and key from. Library mixes have `bpm` and `key` instead.
    public var masterTrackID: UUID?
    public var lanes: [MixLane]
    /// The tempo every clip is stretched to, and the Camelot key every clip is shifted to. A clip whose
    /// tempo or key is not known plays as it is, and so does every clip while these are nil.
    public var bpm: Int?
    public var key: String?

    /// A folder mixer's mix: the four stem lanes, timed by a master song.
    public init(name: String, masterTrackID: UUID?) {
        self.id = UUID()
        self.name = name
        self.masterTrackID = masterTrackID
        self.lanes = StemKind.allCases.map(MixLane.init)
    }

    /// A library mix: no lanes until something is dropped in.
    public init(name: String, bpm: Int? = nil, key: String? = nil) {
        self.id = UUID()
        self.name = name
        self.lanes = []
        self.bpm = bpm
        self.key = key
    }

    /// Seconds in one bar of four beats at the mix's tempo (128 when it has none), half- and
    /// double-tempo readings folded into the usual range first.
    public var barLength: Double {
        4 * 60 / BeatGrid.fold(Double(bpm.flatMap { $0 > 0 ? $0 : nil } ?? 128))
    }

    /// Puts an empty lane for each stem right under the song's lane, named "[Vocals] <song>", waiting for
    /// the stems to be made; the song keeps playing meanwhile. False when the clip is not a song clip, or
    /// lanes are already waiting for it.
    @discardableResult
    public mutating func prepareSeparation(clipID: UUID, kinds: [StemKind], songName: String) -> Bool {
        guard let li = lanes.firstIndex(where: { $0.clips.contains { $0.id == clipID && $0.derivedID == nil } }),
              !lanes.contains(where: { $0.waitingFor == clipID }) else { return false }
        for (offset, kind) in kinds.enumerated() {
            var lane = MixLane(name: DerivedKind.stem(kind).titled(songName), kind: kind)
            lane.waitingFor = clipID
            lanes.insert(lane, at: li + 1 + offset)
        }
        return true
    }

    /// Splits a whole-song clip into stems at the same place, covering the same stretch, and mutes the song
    /// so nothing plays twice. Lanes waiting for this clip get their stem; a stem without one gets a new
    /// lane under the song's. Returns the new clips; none when the clip is not there or is already a stem.
    @discardableResult
    public mutating func separate(clipID: UUID, into stems: [(kind: StemKind, derivedID: UUID)], songName: String) -> [MixClip] {
        guard let li = lanes.firstIndex(where: { $0.clips.contains { $0.id == clipID } }),
              let ci = lanes[li].clips.firstIndex(where: { $0.id == clipID }),
              lanes[li].clips[ci].derivedID == nil, !stems.isEmpty else { return [] }
        let song = lanes[li].clips[ci]
        lanes[li].clips[ci].muted = true
        var added: [MixClip] = []
        var insertAt = li + 1
        for stem in stems {
            var clip = song
            clip.id = UUID()
            clip.derivedID = stem.derivedID
            clip.muted = false
            if let w = lanes.firstIndex(where: { $0.waitingFor == clipID && $0.kind == stem.kind }) {
                lanes[w].clips = [clip]
                lanes[w].waitingFor = nil
                insertAt = max(insertAt, w + 1)
            } else {
                var lane = MixLane(name: DerivedKind.stem(stem.kind).titled(songName), kind: stem.kind)
                lane.clips = [clip]
                lanes.insert(lane, at: insertAt)
                insertAt += 1
            }
            added.append(clip)
        }
        // A waiting lane whose stem did not come stops waiting.
        cancelSeparation(clipID: clipID)
        return added
    }

    /// Takes away the empty lanes waiting for this clip's stems (they were not made). A lane that has had
    /// something put on it meanwhile stays, as an ordinary lane.
    public mutating func cancelSeparation(clipID: UUID) {
        lanes.removeAll { $0.waitingFor == clipID && $0.clips.isEmpty }
        for i in lanes.indices where lanes[i].waitingFor == clipID { lanes[i].waitingFor = nil }
    }

    /// A folder mixer's mix, made into a library mix: the master's tempo and key become the mix's own,
    /// empty lanes are dropped and every clip remembers the folder it came from. Run it after the
    /// oldest lanes have been given clips.
    public func movedToLibrary(from jobID: UUID, masterBPM: Int?, masterKey: String?) -> Mix {
        var mix = self
        mix.bpm = masterBPM
        mix.key = masterKey
        mix.masterTrackID = nil
        mix.lanes = lanes.filter { !$0.clips.isEmpty }.map { lane in
            var lane = lane
            for i in lane.clips.indices where lane.clips[i].jobID == nil { lane.clips[i].jobID = jobID }
            return lane
        }
        return mix
    }

    /// The lane of a stem kind, in a folder mixer's mix.
    public func lane(_ kind: StemKind) -> MixLane {
        lanes.first { $0.kind == kind } ?? MixLane(kind: kind)
    }

    public mutating func setLane(_ lane: MixLane) {
        if let i = lanes.firstIndex(where: { $0.kind == lane.kind }) { lanes[i] = lane } else { lanes.append(lane) }
    }
}

/// How each lane has to be played so it sits on the master: the maths, with no audio in it.
public enum MixPlan {
    /// Playback speed that turns the stem's tempo into the master's; octave errors in either (64 for 128)
    /// are folded away first. 1 when a tempo is not known.
    public static func rate(sourceBPM: Int?, masterBPM: Int?) -> Double {
        guard let source = sourceBPM, let master = masterBPM, source > 0, master > 0 else { return 1 }
        return BeatGrid.fold(Double(master)) / BeatGrid.fold(Double(source))
    }

    /// Semitones to shift the stem so its key becomes the master's; 0 when a key is not known.
    public static func semitones(sourceKey: String?, masterKey: String?) -> Int {
        guard let source = sourceKey, let master = masterKey else { return 0 }
        return CamelotKey.semitones(from: source, to: master) ?? 0
    }

    /// When the lane's file starts on the mix's timeline (the master's time), so that its first beat lands
    /// on the master's. Negative means the file starts that far before the mix does: play it from partway in.
    public static func laneStart(masterFirstBeat: Double, laneFirstBeat: Double, rate: Double, barLength: Double,
                                 nudgeBars: Int, nudgeMilliseconds: Int) -> Double {
        masterFirstBeat - laneFirstBeat / rate + Double(nudgeBars) * barLength + Double(nudgeMilliseconds) / 1000
    }

    /// A song's first beat: its Start cue, when it has cues.
    public static func firstBeat(of track: Track) -> Double {
        track.cues?.first { $0.slot == 0 }?.seconds ?? 0
    }
}

public extension MixPlan {
    /// Where and what a clip plays: the stem frames and the timeline second they start at.
    struct ClipSchedule: Equatable, Sendable {
        public let timelineStart: Double
        public let startFrame: Int64
        public let frameCount: Int64
    }

    /// The clip's schedule, when playback starts at timeline `from` (0 for a render). A clip that is
    /// already over by `from` gets `frameCount` 0.
    static func clipSchedule(_ clip: MixClip, barLength: Double, masterFirstBeat: Double, rate: Double, sampleRate: Double,
                             from: Double = 0) -> ClipSchedule {
        let start = masterFirstBeat + clip.at * barLength
        let timelineLength = clip.length / rate
        let skipTimeline = max(0, from - start)
        let skipSource = skipTimeline * rate
        let remaining = max(0, clip.length - skipSource)
        return ClipSchedule(timelineStart: max(start, from),
                            startFrame: Int64(((clip.sourceStart + skipSource) * sampleRate).rounded()),
                            frameCount: skipTimeline >= timelineLength ? 0 : Int64((remaining * sampleRate).rounded()))
    }
}
