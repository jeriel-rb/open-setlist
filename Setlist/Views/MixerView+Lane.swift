import SetlistCore
import SwiftUI

extension MixerView {
    func laneRow(_ lane: MixLane, mix: Mix, grid: MixEngine.Grid) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: lane.kind.map { DerivedKind.stem($0).icon } ?? "music.note")
                        .foregroundStyle(.secondary)
                    Text(lane.name).font(.headline).lineLimit(1)
                    Spacer(minLength: 0)
                    Menu {
                        Button("Delete Lane", role: .destructive) { deleteLane(lane.id) }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                HStack(spacing: 8) {
                    Slider(value: Binding(get: { lane.gain }, set: { value in
                        updateLane(lane.id, undo: false, save: false) { $0.gain = value }
                        engine.setGain(value, muted: lane.muted, forLane: lane.id)
                    }), in: 0...1.5) { editing in
                        if !editing, let current = self.mix { model.saveMix(current) }
                    }
                    .frame(width: 90)
                    Toggle("Mute", isOn: Binding(get: { lane.muted }, set: { muted in
                        updateLane(lane.id, undo: false) { $0.muted = muted }
                        engine.setGain(lane.gain, muted: muted, forLane: lane.id)
                    }))
                    .toggleStyle(.checkbox)
                }
            }
            .frame(width: 180, alignment: .leading)

            TimelineLane(lane: lane, mix: mix, grid: grid, peaks: peaks, selected: $selectedClip,
                         playhead: scrubbing ?? engine.currentTime,
                         onSeek: { engine.seek(to: $0) },
                         onMove: { id, bar in moveClip(id, inLane: lane.id, toBar: bar) },
                         onTrim: { id, startBar, endBar in trimClip(id, inLane: lane.id, startBar: startBar, endBar: endBar) },
                         onDrop: { item, bar in add(item, toLane: lane.id, atBar: bar) },
                         menu: { clip in AnyView(clipMenu(clip)) })
                .frame(height: 72)
                .frame(maxWidth: .infinity)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
    }

    /// A clip's right-click menu.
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
