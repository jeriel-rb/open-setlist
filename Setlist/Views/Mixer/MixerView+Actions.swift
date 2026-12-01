import SetlistCore
import SwiftUI

extension MixerView {
    // MARK: Data

    /// The bar under the playhead, on the grid when Snap is on.
    var playheadBar: Double {
        guard let mix else { return 0 }
        return snap.bar((scrubbing ?? engine.currentTime) / mix.barLength)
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

    /// The key the mix's Key list marks "(original)": the selected clip's song's own key, else that of the
    /// song that gave the mix its key (the first one added).
    var originalKey: String? {
        let shown = selectedClip.flatMap(clip) ?? mix?.lanes.first(where: { !$0.clips.isEmpty })?.clips.first
        return shown.flatMap { model.source(of: $0)?.key }
    }

    // MARK: Edits

    /// Changes the open mix, saves it and registers an undo step. The engine reloads on its own when what
    /// it plays changed (see `engineInputs`). Only the mix changes: the song and stem files never do.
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

    /// Changes one clip, wherever it is, as one undo step.
    func updateClip(_ id: UUID, _ change: (inout MixClip) -> Void) {
        guard let laneID = laneID(of: id) else { return }
        updateLane(laneID) { lane in
            if let i = lane.clips.firstIndex(where: { $0.id == id }) { change(&lane.clips[i]) }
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

    /// Puts a song or stem on a track at a bar, or on a new track under the others when `laneID` is nil. The
    /// first clip of an empty mix sets its tempo and key, as the first clip of a DAW project does.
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
                var lane = MixLane(name: source.name, kind: stem)
                lane.clips = [clip]
                mix.lanes.append(lane)
            }
        }
        selectedClip = clip.id
    }

    func deleteLane(_ id: UUID) {
        edit { $0.lanes.removeAll { $0.id == id } }
    }

    func toggleMute(_ clipID: UUID) {
        updateClip(clipID) { $0.muted.toggle() }
    }

    // MARK: Clips

    /// Cuts at the playhead, as ⌘B does in CapCut: the selected clip when the playhead is on it, else every
    /// clip the playhead crosses. Each becomes two clips that can be moved, trimmed or deleted on their own.
    func cutAtPlayhead() {
        guard let mix else { return }
        let bar = (scrubbing ?? engine.currentTime) / mix.barLength
        let rate = { (clip: MixClip) in model.rate(of: clip, in: mix) }
        var result = mix
        var cut = selectedClip.map { result.cut(atBar: bar, only: [$0], rate: rate) } ?? []
        if cut.isEmpty { cut = result.cut(atBar: bar, only: nil, rate: rate) }
        guard !cut.isEmpty else {
            failure = "Put the playhead on a clip to cut it there."
            return
        }
        failure = nil
        edit { $0 = result }
    }

    func duplicate() {
        guard let id = selectedClip, let laneID = laneID(of: id), let mix, let clip = clip(id) else { return }
        let rate = model.rate(of: clip, in: mix)
        var copy: MixClip?
        updateLane(laneID) { copy = $0.duplicate(clipID: id, barLength: mix.barLength, rate: rate) }
        if let copy { selectedClip = copy.id }
    }

    func copy() {
        guard let id = selectedClip, let clip = clip(id) else { return }
        clipboard = clip
    }

    /// Pastes at the playhead: on the selected clip's track, else the track it was copied from, else a new one.
    func paste() {
        guard let clipboard else { return }
        if let target = selectedClip.flatMap(laneID(of:)) ?? laneID(of: clipboard.id) {
            var pasted: MixClip?
            updateLane(target) { pasted = $0.paste(clipboard, atBar: playheadBar) }
            if let pasted { selectedClip = pasted.id }
        } else if let jobID = clipboard.jobID {
            add(AppModel.MixItem(jobID: jobID, trackID: clipboard.trackID, derivedID: clipboard.derivedID), toLane: nil, atBar: playheadBar)
        }
    }

    func deleteSelected() {
        guard let id = selectedClip, let laneID = laneID(of: id) else { return }
        updateLane(laneID) { $0.clips.removeAll { $0.id == id } }
        selectedClip = nil
    }

    func moveClip(_ id: UUID, inLane laneID: UUID, toBar bar: Double) {
        updateLane(laneID) { lane in
            if let i = lane.clips.firstIndex(where: { $0.id == id }) { lane.clips[i].at = max(0, bar) }
            lane.sortClips()
        }
    }

    func trimClip(_ id: UUID, inLane laneID: UUID, startBar: Double?, endBar: Double?) {
        guard let mix, let clip = clip(id) else { return }
        let rate = model.rate(of: clip, in: mix)
        // The end cannot be dragged past the end of the audio.
        let duration = model.source(of: clip).flatMap { AudioLoader.duration(of: $0.file) }
        updateLane(laneID) {
            $0.trim(clipID: id, startBar: startBar, endBar: endBar, barLength: mix.barLength, rate: rate, sourceDuration: duration)
        }
    }

    /// Separate Stems: at once when the song has its stems, else after asking (making them takes minutes).
    func separate(_ clip: MixClip, confirmed: Bool) {
        guard let mix else { return }
        switch model.separation(for: clip) {
        case .now:
            let before = mix
            model.separate(clipID: clip.id, in: mix.id)
            if let after = model.openMix { commit(after, before: before) }
        case .afterExtracting:
            if confirmed { model.separate(clipID: clip.id, in: mix.id) } else { askSeparate = clip }
        case .needsModels:
            // The sheet downloads the stem model and makes the stems; then Separate Stems splits at once.
            if let source = model.source(of: clip) { model.extractRequest = (source.job, [source.track]) }
            failure = "The stem model is downloaded first. When the song's stems are done, choose Separate Stems again."
        case .folderBusy:
            let folder = model.source(of: clip)?.job.name ?? "its folder"
            failure = "“\(folder)” is downloading or finding hot cues. Separate Stems works again when that is done."
        }
    }

    func rename() {
        let name = newMixName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        edit { $0.name = name }
    }

    func export() {
        let name = exportName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let mix else { return }
        failure = nil
        Task {
            do {
                if let folder = try await model.exportMix(mix, named: name) { model.selection = .job(folder.id) }
            } catch {
                failure = (error as? LocalizedError)?.errorDescription ?? "Could not export: \(error)"
            }
        }
    }

    // MARK: Playback

    func reload(keepPlaying: Bool = false) {
        guard let mix else {
            engine.stop()
            return
        }
        let wasPlaying = engine.isPlaying
        let at = engine.currentTime
        engine.load(model.clipSetups(for: mix), grid: model.mixGrid(for: mix))
        if keepPlaying, wasPlaying { engine.play(from: min(at, engine.duration)) }
        for clip in mix.lanes.flatMap(\.clips) { loadPeaks(for: clip) }
    }

    /// Waveforms, read once per file, off the main thread.
    func loadPeaks(for clip: MixClip) {
        guard let file = model.source(of: clip)?.file, peaks[file.path] == nil else { return }
        peaks[file.path] = []
        let path = file.path
        Task.detached(priority: .utility) {
            let found = (try? Waveform.columns(of: file, perSecond: MixerStyle.columnsPerSecond)) ?? []
            await MainActor.run { peaks[path] = found }
        }
    }

    var canPlay: Bool { engine.duration > 0 && mix?.lanes.isEmpty == false }

    /// Play and pause, from the button or Space.
    func togglePlay() {
        if engine.isPlaying { engine.pause() } else {
            player.close()
            engine.play()
        }
    }

    func stop() {
        engine.pause()
        moveTo(0)
    }

    /// Moves the playhead: while dragging it only moves on screen; the music follows when the drag ends.
    /// With Snap on it lands on the grid, as in Audacity.
    func seek(_ seconds: Double, ended: Bool) {
        guard let mix else { return }
        let snapped = snap.bar(seconds / mix.barLength) * mix.barLength
        if ended { moveTo(snapped) } else { scrubbing = snapped }
    }

    func moveTo(_ seconds: Double) {
        engine.seek(to: min(max(0, seconds), max(engine.duration, 0)))
        scrubbing = nil
    }

    // MARK: Zoom and scrolling

    /// The timeline at the current zoom: the zoom picked, kept within its range, else the whole mix fitted.
    func timeline(for mix: Mix, duration: Double, visibleWidth: CGFloat) -> MixTimeline {
        let fit = MixTimeline.fit(duration: duration, visibleWidth: Double(visibleWidth))
        let range = MixTimeline.zoomRange(duration: duration, visibleWidth: Double(visibleWidth))
        return MixTimeline(pointsPerSecond: min(range.upperBound, max(range.lowerBound, zoom ?? fit)), barLength: mix.barLength)
    }

    /// The timeline's full width: the mix, and room after it to drop more.
    func contentWidth(_ timeline: MixTimeline, duration: Double) -> Double {
        timeline.x(seconds: duration) + 200
    }

    /// Zooms around a point in the visible timeline, keeping the moment under it in place.
    func zoom(by factor: Double, anchor: CGFloat, mix: Mix, duration: Double) {
        let current = timeline(for: mix, duration: duration, visibleWidth: visibleWidth)
        let content = contentWidth(current, duration: duration)
        let scroll = MixTimeline.clampScroll(scrollX, content: content, visible: Double(visibleWidth))
        let range = MixTimeline.zoomRange(duration: duration, visibleWidth: Double(visibleWidth))
        let zoomed = current.zoomed(by: factor, around: Double(anchor), scrollX: scroll, range: range)
        zoom = zoomed.timeline.pointsPerSecond
        scrollX = MixTimeline.clampScroll(zoomed.scrollX, content: contentWidth(zoomed.timeline, duration: duration),
                                          visible: Double(visibleWidth))
    }

    /// The zoom buttons and ⌘+/⌘−: around the playhead when it is on screen, else the middle.
    func zoomFromToolbar(_ factor: Double, mix: Mix, duration: Double) {
        let current = timeline(for: mix, duration: duration, visibleWidth: visibleWidth)
        let x = current.x(seconds: engine.currentTime) - scrollX
        let anchor = x >= 0 && x <= Double(visibleWidth) ? CGFloat(x) : visibleWidth / 2
        zoom(by: factor, anchor: anchor, mix: mix, duration: duration)
    }

    func fitMix() {
        zoom = nil
        scrollX = 0
    }

    /// While playing, the timeline turns the page when the playhead reaches the right edge, as Audacity's does.
    func followPlayhead(_ time: Double) {
        guard engine.isPlaying, scrubbing == nil, let mix else { return }
        let grid = model.mixGrid(for: mix)
        let current = timeline(for: mix, duration: grid.duration, visibleWidth: visibleWidth)
        let x = current.x(seconds: time)
        guard x > scrollX + Double(visibleWidth) - 20 || x < scrollX else { return }
        scrollX = MixTimeline.clampScroll(x - 40, content: contentWidth(current, duration: grid.duration), visible: Double(visibleWidth))
    }

    // MARK: Shortcuts

    /// Hidden buttons carry the editing shortcuts. They are window-wide key equivalents, so they reach
    /// past a focused text field: each is off while one is typed in (and when it has nothing to act
    /// on), so the key goes to the field and ⌘C copies text there, not the clip.
    func shortcuts(mix: Mix, grid: MixEngine.Grid) -> some View {
        let typingNow = typingTempo
        let noClip = typingNow || selectedClip == nil
        return Group {
            Button("Play") { togglePlay() }.keyboardShortcut(.space, modifiers: []).disabled(typingNow || !canPlay)
            // ⌘B as in CapCut, ⌘I as in Audacity: cut at the playhead.
            Button("Cut") { cutAtPlayhead() }.keyboardShortcut("b", modifiers: .command).disabled(typingNow)
            Button("Cut ") { cutAtPlayhead() }.keyboardShortcut("i", modifiers: .command).disabled(typingNow)
            Button("Duplicate") { duplicate() }.keyboardShortcut("d", modifiers: .command).disabled(noClip)
            Button("Copy") { copy() }.keyboardShortcut("c", modifiers: .command).disabled(noClip)
            Button("Paste") { paste() }.keyboardShortcut("v", modifiers: .command).disabled(typingNow || clipboard == nil)
            Button("Delete") { deleteSelected() }.keyboardShortcut(.delete, modifiers: []).disabled(noClip)
            Button("Zoom In") { zoomFromToolbar(1.5, mix: mix, duration: grid.duration) }.keyboardShortcut("=", modifiers: .command)
            Button("Zoom Out") { zoomFromToolbar(1 / 1.5, mix: mix, duration: grid.duration) }.keyboardShortcut("-", modifiers: .command)
            Button("Fit") { fitMix() }.keyboardShortcut("0", modifiers: .command)
            Button("Start") { moveTo(0) }.keyboardShortcut(.home, modifiers: []).disabled(typingNow)
            Button("End") { moveTo(grid.duration) }.keyboardShortcut(.end, modifiers: []).disabled(typingNow)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    #if DEBUG
    /// Launch arguments for pictures and checks without a mouse: `-debugSelectClip YES` selects the first
    /// clip, `-debugSeparate YES` runs Separate Stems on the first song clip without stems, `-debugZoom 40`
    /// sets the zoom in points a second and `-debugScroll 300` scrolls the timeline that far.
    func debugOnAppear() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "debugSelectClip") { selectedClip = mix?.lanes.first?.clips.first?.id }
        if defaults.bool(forKey: "debugSeparate"), let mix,
           let song = mix.lanes.flatMap(\.clips).first(where: { $0.derivedID == nil && model.separation(for: $0) == .afterExtracting }) {
            model.separate(clipID: song.id, in: mix.id)
        }
        if defaults.double(forKey: "debugZoom") > 0 { zoom = defaults.double(forKey: "debugZoom") }
        if defaults.double(forKey: "debugScroll") > 0 { scrollX = defaults.double(forKey: "debugScroll") }
    }
    #endif
}
