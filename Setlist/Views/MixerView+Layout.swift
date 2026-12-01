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
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(MixerStyle.panel)
    }

    /// Audacity's toolbar: play, stop, to the start and the end, the time, snapping and zoom.
    func toolbar(grid: MixEngine.Grid) -> some View {
        HStack(spacing: 6) {
            toolButton(engine.isPlaying ? "pause.fill" : "play.fill", help: "Play or pause (Space)",
                       tint: engine.isPlaying ? nil : .green) { togglePlay() }
                .disabled(!canPlay)
            toolButton("stop.fill", help: "Stop and go back to the start") { stop() }
            toolButton("backward.end.fill", help: "To the start (Home)") { moveTo(0) }
            toolButton("forward.end.fill", help: "To the end (End)") { moveTo(grid.duration) }

            Text(Self.timecode(scrubbing ?? engine.currentTime))
                .font(.system(size: 17, weight: .medium, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.35)))
                .padding(.leading, 8)

            Divider().frame(height: 18).padding(.horizontal, 6)

            Toggle("Snap", isOn: $snap.isOn)
                .toggleStyle(.checkbox)
                .help("Clips, trims and the playhead land on the grid. Hold ⌥ to drag freely.")
            Picker("Snap to", selection: $snap.unit) {
                ForEach(MixerSnap.Unit.allCases) { unit in Text(unit.rawValue).tag(unit) }
            }
            .labelsHidden()
            .frame(width: 80)
            .disabled(!snap.isOn)

            Divider().frame(height: 18).padding(.horizontal, 6)

            toolButton("plus.magnifyingglass", help: "Zoom in (⌘+)") { zoomBy(1.5, duration: grid.duration) }
            toolButton("minus.magnifyingglass", help: "Zoom out (⌘−)") { zoomBy(1 / 1.5, duration: grid.duration) }
            toolButton("arrow.left.and.right", help: "Fit the whole mix (⌘0)") { zoom = nil }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(MixerStyle.panel)
    }

    private func toolButton(_ symbol: String, help: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint ?? .primary)
                .frame(width: 26, height: 22)
        }
        .buttonStyle(.bordered)
        .help(help)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(MixerStyle.panel)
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

    // MARK: Playhead and zoom

    /// "00h02m24.00s", the way Audacity shows the time.
    static func timecode(_ seconds: Double) -> String {
        let s = max(0, seconds)
        return String(format: "%02dh%02dm%05.2fs", Int(s) / 3600, Int(s) / 60 % 60, s.truncatingRemainder(dividingBy: 60))
    }

    /// Points per second: the zoom picked, else whatever fits the whole mix into the visible width.
    func pointsPerSecond(visibleWidth: CGFloat, duration: Double) -> Double {
        let fit = Double(visibleWidth - 40) / max(duration, 30)
        return min(maxPointsPerSecond(duration: duration), max(0.5, zoom ?? fit))
    }

    /// The closest zoom: 200 points a second, or less on a long mix so the timeline stays drawable.
    private func maxPointsPerSecond(duration: Double) -> Double {
        min(200, 20_000 / max(duration, 1))
    }

    func zoomBy(_ factor: Double, duration: Double) {
        let current = pointsPerSecond(visibleWidth: timelineWidth, duration: duration)
        zoom = min(maxPointsPerSecond(duration: duration), max(0.5, current * factor))
    }

    /// Moves the playhead: while dragging it only moves on screen; the music follows when the drag ends.
    /// With Snap on it lands on the grid, as in Audacity.
    func seek(_ seconds: Double, ended: Bool) {
        guard let mix else { return }
        let snapped = snap.bar(seconds / mix.barLength) * mix.barLength
        if ended {
            moveTo(snapped)
        } else {
            scrubbing = snapped
        }
    }

    func moveTo(_ seconds: Double) {
        let target = min(max(0, seconds), max(engine.duration, 0))
        engine.seek(to: target)
        scrubbing = nil
    }

    func stop() {
        engine.pause()
        moveTo(0)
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
            // ⌘B as in CapCut, ⌘I as in Audacity: cut at the playhead.
            Button("Split") { split() }.keyboardShortcut("b", modifiers: .command).disabled(typingNow)
            Button("Split ") { split() }.keyboardShortcut("i", modifiers: .command).disabled(typingNow)
            Button("Duplicate") { duplicate() }.keyboardShortcut("d", modifiers: .command).disabled(noClip)
            Button("Copy") { copy() }.keyboardShortcut("c", modifiers: .command).disabled(noClip)
            Button("Paste") { paste() }.keyboardShortcut("v", modifiers: .command).disabled(typingNow || clipboard == nil)
            Button("Delete") { deleteSelected() }.keyboardShortcut(.delete, modifiers: []).disabled(noClip)
            Button("Zoom In") { zoomBy(1.5, duration: grid.duration) }.keyboardShortcut("=", modifiers: .command)
            Button("Zoom Out") { zoomBy(1 / 1.5, duration: grid.duration) }.keyboardShortcut("-", modifiers: .command)
            Button("Fit") { zoom = nil }.keyboardShortcut("0", modifiers: .command)
            Button("Start") { moveTo(0) }.keyboardShortcut(.home, modifiers: []).disabled(typingNow)
            Button("End") { moveTo(grid.duration) }.keyboardShortcut(.end, modifiers: []).disabled(typingNow)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}
