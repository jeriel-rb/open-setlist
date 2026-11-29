import Foundation

/// One lane of the mixer: a stem of one kind from one song in the folder, with how it is played.
public struct MixLane: Codable, Equatable, Sendable {
    public var kind: StemKind
    /// The song the stem belongs to, and the stem file itself. Both nil: the lane is empty.
    public var trackID: UUID?
    public var derivedID: UUID?
    /// 0…1.5; 1 is the stem as it is.
    public var gain: Double = 1
    public var muted = false
    /// Whole bars the lane is moved later (or earlier when negative), on top of the first-beat line-up.
    public var nudgeBars = 0
    public var nudgeMilliseconds = 0

    public init(kind: StemKind) {
        self.kind = kind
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
        var second = MixClip(trackID: clip.trackID, derivedID: clip.derivedID, sourceStart: clip.sourceStart + sourceOffset,
                             length: clip.length - sourceOffset, at: bar)
        second.id = UUID()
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
    public mutating func trim(clipID: UUID, startBar: Double?, endBar: Double?, barLength: Double, rate: Double) {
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
        }
        clips[i] = c
        sortClips()
    }

    public mutating func sortClips() {
        clips.sort { $0.at < $1.at }
    }
}

/// A stretch of one stem placed on the mix's timeline.
public struct MixClip: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var trackID: UUID
    public var derivedID: UUID
    /// Seconds into the stem the clip starts, and how many seconds of stem it plays.
    public var sourceStart: Double
    public var length: Double
    /// The timeline bar the clip starts on.
    public var at: Double

    public init(trackID: UUID, derivedID: UUID, sourceStart: Double, length: Double, at: Double) {
        self.id = UUID()
        self.trackID = trackID
        self.derivedID = derivedID
        self.sourceStart = sourceStart
        self.length = length
        self.at = at
    }
}

/// A mix a folder remembers: which stems play together, which song sets the tempo and key.
public struct Mix: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var masterTrackID: UUID?
    /// Always the four kinds, in `StemKind.allCases` order.
    public var lanes: [MixLane]

    public init(name: String, masterTrackID: UUID?) {
        self.id = UUID()
        self.name = name
        self.masterTrackID = masterTrackID
        self.lanes = StemKind.allCases.map(MixLane.init)
    }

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
