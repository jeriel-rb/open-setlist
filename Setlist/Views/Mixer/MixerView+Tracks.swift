import SetlistCore
import SwiftUI

extension MixerView {
    /// A track's header with its actions: mute, move, delete, volume, and dragging it up or down.
    func trackHeader(_ lane: MixLane, index: Int, mix: Mix, color: Color) -> some View {
        let shown = lane.clips.first(where: { $0.id == selectedClip }) ?? lane.clips.first
        let source = shown.flatMap { model.source(of: $0) }
        return TrackHeaderView(
            title: title(of: lane),
            color: color,
            isSelected: lane.clips.contains { $0.id == selectedClip },
            isMuted: lane.muted,
            isSoloed: lane.soloed,
            gain: Binding(get: { lane.gain }, set: { value in
                updateLane(lane.id, undo: false, save: false) { $0.gain = value }
                engine.setGain(value, muted: !mix.isAudible(lane), forLane: lane.id)
            }),
            onGainCommitted: { if let current = self.mix { model.saveMix(current) } },
            onToggleMute: {
                updateLane(lane.id, undo: false) { $0.muted.toggle() }
                applyAudibility()
            },
            onToggleSolo: {
                updateLane(lane.id, undo: false) { $0.soloed.toggle() }
                applyAudibility()
            },
            onMoveUp: index > 0 ? { edit { $0.moveLane(from: index, to: index - 1) } } : nil,
            onMoveDown: index < mix.lanes.count - 1 ? { edit { $0.moveLane(from: index, to: index + 1) } } : nil,
            onDelete: { deleteLane(lane.id) },
            onReorder: { dy, ended in reorderLane(lane.id, dy: dy, ended: ended) }
        ) {
            // The track's song: the selected clip's when it is on this track, else the first clip's.
            if let shown, let source {
                SongTempoKey(bpm: source.bpm, playingBPM: shown.followsTempo ? (mix.bpm ?? source.bpm) : source.bpm,
                             key: source.key, playingKey: mix.playingKey(of: shown, sourceKey: source.key))
            } else if lane.waitingFor != nil {
                Text("Stem on its way").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// After a mute or solo changes: every track's volume in the engine, at once, without restarting.
    func applyAudibility() {
        guard let mix else { return }
        for lane in mix.lanes { engine.setGain(lane.gain, muted: !mix.isAudible(lane), forLane: lane.id) }
    }

    /// A track's title. Tracks from before titles named their song ("Vocals") show "[Vocals] <song>", from
    /// their first clip, the way new ones are named.
    func title(of lane: MixLane) -> String {
        guard let kind = lane.kind, lane.name == kind.displayName, let first = lane.clips.first,
              let source = model.source(of: first) else { return lane.name }
        return source.name
    }

    /// While a track is dragged, it follows the pointer; when it is let go, it moves to the row it is over.
    func reorderLane(_ id: UUID, dy: CGFloat, ended: Bool) {
        guard ended else {
            reorder = LaneDrag(id: id, dy: dy)
            return
        }
        reorder = nil
        guard let mix, let from = mix.lanes.firstIndex(where: { $0.id == id }) else { return }
        let to = from + Int((dy / MixerStyle.laneHeight).rounded())
        if to != from { edit { $0.moveLane(from: from, to: to) } }
    }

    /// A clip's menu, from its title bar's "…" or a right-click. `hints` shows each action's shortcut; only
    /// the right-click menu does, because a "…" menu's shortcuts would be live for every clip at once.
    @ViewBuilder
    func clipMenu(_ clip: MixClip, hints: Bool) -> some View {
        let key = { (action: MixerAction) in hints ? keymap.combo(for: action)?.shortcut : nil }
        let on = { (action: MixerAction) in
            selectedClip = clip.id
            perform(action)
        }
        if clip.derivedID == nil {
            if model.isSeparating(clip) {
                Text("Making stems…")
            } else {
                Button("Separate Stems") { separate(clip, confirmed: false) }
            }
            Divider()
        }
        Button("Cut at Playhead") { on(.cut) }.keyboardShortcut(key(.cut))
        Button("Trim Start to Playhead") { on(.trimStart) }.keyboardShortcut(key(.trimStart))
        Button("Trim End to Playhead") { on(.trimEnd) }.keyboardShortcut(key(.trimEnd))
        Divider()
        Button(clip.muted ? "Unmute Clip" : "Mute Clip") { on(.muteClip) }.keyboardShortcut(key(.muteClip))
        Button("Duplicate") { on(.duplicate) }.keyboardShortcut(key(.duplicate))
        Button("Copy") { on(.copy) }.keyboardShortcut(key(.copy))
        Divider()
        Button("Delete", role: .destructive) { on(.delete) }.keyboardShortcut(key(.delete))
    }
}
