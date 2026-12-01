import SetlistCore
import SwiftUI

extension MixerView {
    /// Which mix, its tempo and key, and Export.
    func header(_ mix: Mix) -> some View {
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
                Picker("Key", selection: Binding(get: { mix.key }, set: { key in edit { $0.key = key } })) {
                    Text("As recorded").tag(String?.none)
                    Divider()
                    ForEach(CamelotKey.all, id: \.self) { key in
                        Text("\(key)  \(KeyBadge.name(of: key))\(key == originalKey ? "  (original)" : "")").tag(String?.some(key))
                    }
                }
                .labelsHidden()
                .frame(width: 210)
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
                .disabled(!mix.lanes.contains { lane in !lane.muted && lane.clips.contains { !$0.muted } })
                .help("Render the mix to an MP3 in the Mixes folder.")
            }
        }
    }

    /// The selected clip: its song's own tempo and key, what it plays at in the mix, and a key and tempo of
    /// its own (Ableton's clip Transpose and Warp). Revert plays it as recorded; Follow Mix undoes that.
    func clipBar(_ clip: MixClip, source: AppModel.ClipSource, mix: Mix) -> some View {
        let playingKey = mix.playingKey(of: clip, sourceKey: source.key)
        let playingBPM = clip.followsTempo ? (mix.bpm ?? source.bpm) : source.bpm
        let isOriginal = !clip.followsTempo && (source.key == nil || clip.key == source.key)
        // Two lines, so it fits the mixer's narrowest window: what the song is, then how it plays.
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
            clipControls(clip, source: source, mix: mix, isOriginal: isOriginal)
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.08)))
    }

    /// The selected clip's own tempo and key, and the way back to the song as recorded or to the mix's.
    private func clipControls(_ clip: MixClip, source: AppModel.ClipSource, mix: Mix, isOriginal: Bool) -> some View {
        HStack(spacing: 10) {
            Toggle("Follow mix tempo", isOn: Binding(get: { clip.followsTempo },
                                                     set: { follows in updateClip(clip.id) { $0.followsTempo = follows } }))
                .toggleStyle(.checkbox)
                .fixedSize()
                .help(clip.followsTempo ? "Stretched to the mix's tempo. Off plays it at its own speed."
                                        : "Plays at its own speed. On stretches it to the mix's tempo.")
            HStack(spacing: 4) {
                Text("Key").foregroundStyle(.secondary).fixedSize()
                Picker("Key", selection: Binding(get: { clip.key }, set: { key in updateClip(clip.id) { $0.key = key } })) {
                    Text(mix.key.map { "Follow mix (\($0))" } ?? "Follow mix").tag(String?.none)
                    Divider()
                    ForEach(CamelotKey.all, id: \.self) { key in
                        Text("\(key)  \(KeyBadge.name(of: key))\(key == source.key ? "  (original)" : "")").tag(String?.some(key))
                    }
                }
                .labelsHidden()
                .frame(width: 210)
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

    var transport: some View {
        HStack(spacing: 12) {
            Button {
                togglePlay()
            } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill").frame(width: 18)
            }
            .help("Play or pause (Space)")
            .disabled(!canPlay)
            Text(JobStore.timestamp(scrubbing ?? engine.currentTime)).monospacedDigit().foregroundStyle(.secondary)
            Slider(value: Binding(get: { scrubbing ?? engine.currentTime }, set: { scrubbing = $0 }), in: 0...max(engine.duration, 1)) { editing in
                if !editing, let target = scrubbing {
                    engine.seek(to: target)
                    scrubbing = nil
                }
            }
            Text(JobStore.timestamp(engine.duration)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    /// Below the lanes: drop here to put the song or stem on a lane of its own.
    func newLaneDropZone(mix: Mix, grid: MixEngine.Grid) -> some View {
        NewLaneDrop(isEmpty: mix.lanes.isEmpty) { item, fraction in
            let totalBars = max(16, ceil(grid.duration / grid.barLength))
            add(item, toLane: nil, atBar: mix.lanes.isEmpty ? 0 : (fraction * totalBars).rounded())
        }
    }

    /// The key the mix's Key list marks "(original)": the selected clip's song's own key, else that of the
    /// song that gave the mix its key (the first one added).
    var originalKey: String? {
        let shown = selectedClip.flatMap(clip) ?? mix?.lanes.first(where: { !$0.clips.isEmpty })?.clips.first
        return shown.flatMap { model.source(of: $0)?.key }
    }

    var canPlay: Bool { engine.duration > 0 && mix?.lanes.isEmpty == false }

    /// Play and pause, from the button or Space.
    func togglePlay() {
        if engine.isPlaying { engine.pause() } else {
            player.close()
            engine.play()
        }
    }

    /// Hidden buttons carry the editing shortcuts. They are window-wide key equivalents, so they reach
    /// past a focused text field: each is off while one is typed in (and when it has nothing to act
    /// on), so the key goes to the field and ⌘C copies text there, not the clip.
    func shortcuts(mix: Mix, grid: MixEngine.Grid) -> some View {
        let typingNow = typingTempo
        let noClip = typingNow || selectedClip == nil
        return Group {
            Button("Play") { togglePlay() }.keyboardShortcut(.space, modifiers: []).disabled(typingNow || !canPlay)
            Button("Split") { split() }.keyboardShortcut("e", modifiers: .command).disabled(noClip)
            Button("Duplicate") { duplicate() }.keyboardShortcut("d", modifiers: .command).disabled(noClip)
            Button("Copy") { copy() }.keyboardShortcut("c", modifiers: .command).disabled(noClip)
            Button("Paste") { paste() }.keyboardShortcut("v", modifiers: .command).disabled(typingNow || clipboard == nil)
            Button("Delete") { deleteSelected() }.keyboardShortcut(.delete, modifiers: []).disabled(noClip)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}
