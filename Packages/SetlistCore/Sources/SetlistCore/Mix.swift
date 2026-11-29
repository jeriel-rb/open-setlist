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

    public var isEmpty: Bool { trackID == nil || derivedID == nil }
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
