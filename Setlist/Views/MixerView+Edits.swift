import SetlistCore
import SwiftUI

extension MixerView {
    // MARK: Data

    /// The bar under the playhead, to the nearest bar.
    var playheadBar: Double {
        guard let mix else { return 0 }
        return max(0, (engine.currentTime / mix.barLength).rounded())
    }

    /// What the engine depends on: the clips, their files and how each is matched to the mix. Lane volume
    /// and mute are not in it; they change without a reload.
    func engineInputs(_ mix: Mix) -> [String] {
        var keys = ["\(mix.id) \(mix.bpm ?? 0) \(mix.key ?? "")"]
        for lane in mix.lanes {
            keys.append("lane \(lane.id) \(lane.nudgeBars) \(lane.nudgeMilliseconds)")
            for clip in lane.clips {
                let source = model.source(of: clip)
                keys.append("\(clip.id) \(clip.at) \(clip.sourceStart) \(clip.length) \(clip.muted) \(clip.key ?? "") \(clip.followsTempo) \(source?.file.path ?? "gone") \(source?.bpm ?? 0) \(source?.key ?? "")")
            }
        }
        return keys
    }

    /// The lane a clip is on.
    func laneID(of clipID: UUID) -> UUID? {
        mix?.lanes.first { $0.clips.contains { $0.id == clipID } }?.id
    }

    func clip(_ id: UUID) -> MixClip? {
        mix?.lanes.flatMap(\.clips).first { $0.id == id }
    }

    // MARK: Edits

    /// Changes the open mix, saves it and registers an undo step. The engine reloads on its own when what
    /// it plays changed (see `engineInputs`).
    func edit(undo: Bool = true, save: Bool = true, _ change: (inout Mix) -> Void) {
        guard var mix else { return }
        let before = mix
        change(&mix)
        guard mix != before else { return }
        commit(mix, before: undo ? before : nil, save: save)
    }

    func updateLane(_ id: UUID, undo: Bool = true, save: Bool = true, _ change: (inout MixLane) -> Void) {
        edit(undo: undo, save: save) { mix in
            if let i = mix.lanes.firstIndex(where: { $0.id == id }) { change(&mix.lanes[i]) }
        }
    }

    func commit(_ mix: Mix, before: Mix?, save: Bool = true) {
        if save {
            model.saveMix(mix)
        } else if let i = model.mixes.firstIndex(where: { $0.id == mix.id }) {
            model.mixes[i] = mix
        }
        if let before { Self.registerUndo(undoManager, model: model, back: before, forward: mix) }
    }

    /// ⌘Z puts the mix back to `back`; while undoing, the same call registers ⇧⌘Z to go `forward` again.
    /// The undo manager is the target, so the step finds it again without holding on to the view.
    static func registerUndo(_ undoManager: UndoManager?, model: AppModel, back: Mix, forward: Mix) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: undoManager) { manager in
            MainActor.assumeIsolated {
                model.saveMix(back)
                registerUndo(manager, model: model, back: forward, forward: back)
            }
        }
        undoManager.setActionName("Edit Mix")
    }

    /// Puts a song or stem on a lane at a bar, or on a new lane when `laneID` is nil. The first clip of an
    /// empty mix sets its tempo and key, as the first clip of a DAW project does.
    func add(_ item: AppModel.MixItem, toLane laneID: UUID?, atBar bar: Double) {
        if model.openMix == nil { model.newMix() }
        guard let source = model.source(of: item), let clip = model.wholeClip(item, at: max(0, bar)) else {
            failure = "That file is no longer in its folder."
            return
        }
        failure = nil
        edit { mix in
            if mix.lanes.allSatisfy(\.clips.isEmpty), mix.bpm == nil {
                mix.bpm = source.bpm
                mix.key = source.key
            }
            if let laneID, let i = mix.lanes.firstIndex(where: { $0.id == laneID }) {
                mix.lanes[i].clips.append(clip)
                mix.lanes[i].sortClips()
            } else {
                var stem: StemKind?
                if case let .stem(kind) = source.derived?.kind { stem = kind }
                var lane = MixLane(name: source.derived?.kind.displayName ?? source.track.displayName, kind: stem)
                lane.clips = [clip]
                mix.lanes.append(lane)
            }
        }
        selectedClip = clip.id
    }

    /// Changes one clip, wherever it is, as one undo step.
    func updateClip(_ id: UUID, _ change: (inout MixClip) -> Void) {
        guard let laneID = laneID(of: id) else { return }
        updateLane(laneID) { lane in
            if let i = lane.clips.firstIndex(where: { $0.id == id }) { change(&lane.clips[i]) }
        }
    }

    func deleteLane(_ id: UUID) {
        edit { $0.lanes.removeAll { $0.id == id } }
    }

    func toggleMute(_ clipID: UUID) {
        guard let laneID = laneID(of: clipID) else { return }
        updateLane(laneID) { lane in
            if let i = lane.clips.firstIndex(where: { $0.id == clipID }) { lane.clips[i].muted.toggle() }
        }
    }
}
