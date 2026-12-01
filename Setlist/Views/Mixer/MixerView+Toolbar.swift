import SetlistCore
import SwiftUI

extension MixerView {
    /// Which mix, its tempo and key, and Export.
    func mixBar(_ mix: Mix) -> some View {
        HStack(spacing: 12) {
            Picker("Mix", selection: Binding(get: { model.openMix?.id }, set: { model.openMixID = $0 })) {
                ForEach(model.mixes) { m in Text(m.name).tag(UUID?.some(m.id)) }
            }
            .labelsHidden()
            .frame(maxWidth: 220)
            Menu {
                Button("New Mix") { model.newMix() }
                Button("Rename…") {
                    newMixName = mix.name
                    renamingMix = true
                }
                Divider()
                Button("Delete Mix", role: .destructive) { model.deleteMix(mix) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Divider().frame(height: 18)

            // The mix's own tempo and key: every clip is stretched and shifted to these.
            HStack(spacing: 4) {
                // Labels keep their width; the mix picker is the one that gives way when it is narrow.
                Text("Tempo").foregroundStyle(.secondary).fixedSize(horizontal: true, vertical: false)
                TextField("BPM", value: Binding(get: { mix.bpm }, set: { bpm in edit { $0.bpm = bpm.map { min(max($0, 40), 220) } } }),
                          format: .number)
                    .textFieldStyle(.roundedBorder)
                    .focused($typingTempo)
                    .frame(width: 54)
                    .help("Every clip plays at this tempo. Set from the first song dropped in.")
            }
            HStack(spacing: 4) {
                Text("Key").foregroundStyle(.secondary).fixedSize(horizontal: true, vertical: false)
                KeyMenu(selection: Binding(get: { mix.key }, set: { key in edit { $0.key = key } }),
                        noneTitle: "As recorded", original: originalKey)
                    .help("Every clip is shifted to this key. “As recorded” plays each in its own key.")
            }
            Spacer()
            if model.isExportingMix {
                ProgressView().controlSize(.small)
                Text("Exporting…").foregroundStyle(.secondary)
            } else {
                Button("Export…") {
                    exportName = mix.name
                    exporting = true
                }
                .disabled(!mix.lanes.contains { lane in mix.isAudible(lane) && lane.clips.contains { !$0.muted } })
                .help("Render what you hear to a new MP3 in the Mixes folder (muted tracks, and with solo on the tracks not soloed, are left out). The songs and stems it uses stay as they are.")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(MixerStyle.panel)
    }

    /// Audacity's toolbar: play, stop, to the start and the end, the time, snapping and zoom.
    func toolbar(_ mix: Mix, grid: MixEngine.Grid) -> some View {
        HStack(spacing: 6) {
            ToolButton(symbol: engine.isPlaying ? "pause.fill" : "play.fill", help: "Play or pause\(hint(.playPause))",
                       tint: engine.isPlaying ? nil : .green) { togglePlay() }
                .disabled(!canPlay)
            ToolButton(symbol: "stop.fill", help: "Stop and go back to the start") { stop() }
            ToolButton(symbol: "backward.end.fill", help: "To the start (Home)") { moveTo(0) }
            ToolButton(symbol: "forward.end.fill", help: "To the end (End)") { moveTo(grid.duration) }

            TimecodeView(seconds: scrubbing ?? engine.currentTime).padding(.leading, 8)

            Divider().frame(height: 18).padding(.horizontal, 6)

            Toggle("Snap", isOn: $snap.isOn)
                .toggleStyle(.checkbox)
                .help("Clips, trims and the playhead land on the grid. Hold ⌥ to drag freely.")
            Picker("Snap to", selection: $snap.unit) {
                ForEach(MixTimeline.SnapUnit.allCases) { unit in Text(unit.rawValue).tag(unit) }
            }
            .labelsHidden()
            .frame(width: 80)
            .disabled(!snap.isOn)

            Divider().frame(height: 18).padding(.horizontal, 6)

            ToolButton(symbol: "plus.magnifyingglass", help: "Zoom in\(hint(.zoomIn)), pinch or ⌘-scroll") { zoomFromToolbar(1.5, mix: mix, duration: grid.duration) }
            ToolButton(symbol: "minus.magnifyingglass", help: "Zoom out\(hint(.zoomOut))") { zoomFromToolbar(1 / 1.5, mix: mix, duration: grid.duration) }
            ToolButton(symbol: "arrow.left.and.right", help: "Fit the whole mix\(hint(.zoomFit))") { fitMix() }

            Divider().frame(height: 18).padding(.horizontal, 6)

            ToolButton(symbol: "scissors", help: "Cut at the playhead\(hint(.cut))") { cutAtPlayhead() }
            Spacer()
            Picker("Shortcuts", selection: $keymapName) {
                ForEach(MixerKeymap.allCases) { map in Text("\(map.displayName) shortcuts").tag(map.rawValue) }
            }
            .labelsHidden()
            .fixedSize()
            .help(MixerAction.allCases.compactMap { action in keymap.combo(for: action).map { "\(action.title): \($0.display)" } }.joined(separator: "\n"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(MixerStyle.panel)
    }

    /// " (⌘B)" for an action in the chosen preset; nothing when it has no key there.
    func hint(_ action: MixerAction) -> String {
        keymap.combo(for: action).map { " (\($0.display))" } ?? ""
    }

    /// The selected clip: its song's own tempo and key, what it plays at in the mix, and a key and tempo of
    /// its own (Ableton's clip Transpose and Warp). Revert plays it as recorded; Follow Mix undoes that.
    func clipBar(_ clip: MixClip, source: AppModel.ClipSource, mix: Mix) -> some View {
        let playingKey = mix.playingKey(of: clip, sourceKey: source.key)
        let playingBPM = clip.followsTempo ? (mix.bpm ?? source.bpm) : source.bpm
        let isOriginal = !clip.followsTempo && (source.key == nil || clip.key == source.key)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: source.derived.map { $0.kind.icon } ?? "music.note").foregroundStyle(.secondary)
                Text(source.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text("Original").foregroundStyle(.secondary)
                    Text(source.bpm.map { "\($0) BPM" } ?? "BPM unknown").monospacedDigit()
                    if let key = source.key { KeyBadge(key: key) }
                }
                .fixedSize()
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    Text("Plays at").foregroundStyle(.secondary)
                    Text(playingBPM.map { "\($0) BPM" } ?? "—").monospacedDigit()
                    if let playingKey { KeyBadge(key: playingKey) }
                }
                .fixedSize()
            }
            HStack(spacing: 10) {
                Toggle("Follow mix tempo", isOn: Binding(get: { clip.followsTempo },
                                                         set: { follows in updateClip(clip.id) { $0.followsTempo = follows } }))
                    .toggleStyle(.checkbox)
                    .fixedSize()
                    .help(clip.followsTempo ? "Stretched to the mix's tempo. Off plays it at its own speed."
                                            : "Plays at its own speed. On stretches it to the mix's tempo.")
                HStack(spacing: 4) {
                    Text("Key").foregroundStyle(.secondary).fixedSize()
                    KeyMenu(selection: Binding(get: { clip.key }, set: { key in updateClip(clip.id) { $0.key = key } }),
                            noneTitle: mix.key.map { "Follow mix (\($0))" } ?? "Follow mix", original: source.key)
                }
                if isOriginal {
                    Button("Follow Mix") { updateClip(clip.id) { $0.key = nil; $0.followsTempo = true } }
                        .fixedSize()
                        .help("Stretch it to the mix's tempo and shift it to the mix's key again.")
                } else {
                    Button("Revert to Original") { updateClip(clip.id) { $0.key = source.key; $0.followsTempo = false } }
                        .fixedSize()
                        .help("Play it as recorded: its own tempo and key.")
                }
                Spacer(minLength: 0)
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(MixerStyle.panel)
    }
}
