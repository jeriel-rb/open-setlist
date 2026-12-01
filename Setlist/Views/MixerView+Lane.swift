import SetlistCore
import SwiftUI

extension MixerView {
    /// A track's header, Audacity-style but leaner (no pan, no mute/solo buttons): its name, a "…" menu, its
    /// volume, and the song's tempo and key. The track with the selected clip is outlined.
    func trackHeader(_ lane: MixLane, color: Color, mix: Mix) -> some View {
        let isSelected = lane.clips.contains { $0.id == selectedClip }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4, height: 14)
                Text(title(of: lane))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(title(of: lane))
                Spacer(minLength: 0)
                Menu {
                    Button(lane.muted ? "Unmute Track" : "Mute Track") {
                        updateLane(lane.id, undo: false) { $0.muted.toggle() }
                        engine.setGain(lane.gain, muted: !lane.muted, forLane: lane.id)
                    }
                    Divider()
                    Button("Delete Track", role: .destructive) { deleteLane(lane.id) }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            // The track's song: the selected clip's when it is on this track, else the first clip's.
            if let shown = lane.clips.first(where: { $0.id == selectedClip }) ?? lane.clips.first,
               let source = model.source(of: shown) {
                laneSongInfo(shown, source: source, mix: mix)
            } else if lane.waitingFor != nil {
                Text("Stem on its way").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Image(systemName: lane.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.caption)
                    .foregroundStyle(lane.muted ? .orange : .secondary)
                    .frame(width: 16)
                Slider(value: Binding(get: { lane.gain }, set: { value in
                    updateLane(lane.id, undo: false, save: false) { $0.gain = value }
                    engine.setGain(value, muted: lane.muted, forLane: lane.id)
                }), in: 0...1.5) { editing in
                    if !editing, let current = self.mix { model.saveMix(current) }
                }
                .controlSize(.small)
                .tint(color)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: MixerStyle.trackColumn, height: MixerStyle.laneHeight, alignment: .topLeading)
        .background(MixerStyle.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(.black.opacity(0.35)).frame(height: 1) }
        .overlay { if isSelected { Rectangle().strokeBorder(color.opacity(0.8), lineWidth: 1.5) } }
    }

    /// A track's title. Tracks from before titles named their song ("Vocals") show "[Vocals] <song>", from
    /// their first clip, the way new ones are named.
    func title(of lane: MixLane) -> String {
        guard let kind = lane.kind, lane.name == kind.displayName, let first = lane.clips.first,
              let source = model.source(of: first) else { return lane.name }
        return source.name
    }

    /// "126 → 136 BPM  8A → 10A": the song's own tempo and key, and what it plays at when that differs.
    func laneSongInfo(_ clip: MixClip, source: AppModel.ClipSource, mix: Mix) -> some View {
        let playingKey = mix.playingKey(of: clip, sourceKey: source.key)
        let playingBPM = clip.followsTempo ? (mix.bpm ?? source.bpm) : source.bpm
        return HStack(spacing: 4) {
            if let bpm = source.bpm {
                Text(playingBPM == bpm ? "\(bpm) BPM" : "\(bpm)→\(playingBPM ?? bpm) BPM")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let key = source.key {
                KeyBadge(key: key)
                if let playingKey, playingKey != key {
                    Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                    KeyBadge(key: playingKey)
                }
            }
        }
        .lineLimit(1)
        .help("The song's own tempo and key, then what it plays at in the mix.")
    }

    /// A clip's menu, from its title bar's "…" or a right-click.
    @ViewBuilder
    func clipMenu(_ clip: MixClip) -> some View {
        if clip.derivedID == nil {
            if model.isSeparating(clip) {
                Text("Making stems…")
            } else {
                Button("Separate Stems") { separate(clip, confirmed: false) }
            }
            Divider()
        }
        Button("Cut at Playhead") {
            selectedClip = clip.id
            split()
        }
        Button(clip.muted ? "Unmute Clip" : "Mute Clip") { toggleMute(clip.id) }
        Button("Duplicate") {
            selectedClip = clip.id
            duplicate()
        }
        Button("Copy") { clipboard = clip }
        Divider()
        Button("Delete", role: .destructive) {
            selectedClip = clip.id
            deleteSelected()
        }
    }
}
