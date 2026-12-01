import SetlistCore
import SwiftUI

extension MixerView {
    /// Cuts at the playhead, as ⌘B does in CapCut: the selected clip when the playhead is on it, else every
    /// clip the playhead crosses. Each becomes two clips that can be moved, trimmed or deleted on their own.
    func split() {
        guard let mix else { return }
        let bar = (scrubbing ?? engine.currentTime) / mix.barLength
        let crosses = { (clip: MixClip) -> Bool in
            let length = clip.length / model.rate(of: clip, in: mix) / mix.barLength
            return clip.at < bar && bar < clip.at + length
        }
        let targets: [MixClip]
        if let id = selectedClip, let selected = clip(id), crosses(selected) {
            targets = [selected]
        } else {
            targets = mix.lanes.flatMap(\.clips).filter(crosses)
        }
        guard !targets.isEmpty else {
            failure = "Put the playhead on a clip to cut it there."
            return
        }
        failure = nil
        let rates = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, model.rate(of: $0, in: mix)) })
        edit { m in
            for target in targets {
                guard let li = m.lanes.firstIndex(where: { $0.clips.contains { $0.id == target.id } }) else { continue }
                m.lanes[li].split(clipID: target.id, atBar: bar, barLength: m.barLength, rate: rates[target.id] ?? 1)
            }
        }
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

    /// Pastes at the playhead: on the selected clip's lane, else the lane it was copied from, else a new one.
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
}
