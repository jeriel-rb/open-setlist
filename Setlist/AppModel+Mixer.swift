import Foundation
import SetlistCore

/// The mixer, for the whole library: lanes of clips from any folder, played at the mix's tempo and key.
extension AppModel {
    /// What a clip plays: its folder, song and file, and that song's (or stem's) tempo and key.
    struct ClipSource {
        let job: Job
        let track: Track
        let derived: DerivedFile?
        let file: URL
        var bpm: Int? { derived?.bpm ?? track.bpm }
        var key: String? { derived?.key ?? track.key }
        /// "One Chance - Knock2", or "[Vocals] One Chance - Knock2" for a stem: what a clip and its lane are called.
        var name: String { derived.map { $0.kind.titled(track.displayName) } ?? track.displayName }
    }

    /// What can be dragged from the browser into a lane: a song, or one of its stems or key copies.
    struct MixItem: Codable, Hashable, Sendable {
        let jobID: UUID
        let trackID: UUID
        let derivedID: UUID?
    }

    // MARK: Mixes

    /// The open mix: the one picked, else the newest. nil when there are none yet.
    var openMix: Mix? {
        mixes.first { $0.id == openMixID } ?? mixes.last
    }

    /// Loads the library's mixes and brings over the mixes that folders kept in their own `job.json`
    /// before the mixer covered every folder. Their clips point back into that folder.
    func loadMixes() {
        var loaded = store.loadMixes()
        var moved = false
        for i in jobs.indices {
            guard let old = jobs[i].mixes, !old.isEmpty else { continue }
            let job = jobs[i]
            for mix in old where !loaded.contains(where: { $0.id == mix.id }) {
                let master = job.tracks.first { $0.id == mix.masterTrackID }
                var withClips = mix
                // The oldest lanes played one stem whole: give them that clip first.
                for li in withClips.lanes.indices where withClips.lanes[li].clips.isEmpty {
                    guard let trackID = withClips.lanes[li].trackID, let derivedID = withClips.lanes[li].derivedID,
                          let clip = wholeClip(MixItem(jobID: job.id, trackID: trackID, derivedID: derivedID), at: 0) else { continue }
                    withClips.lanes[li].clips = [clip]
                    withClips.lanes[li].trackID = nil
                    withClips.lanes[li].derivedID = nil
                }
                loaded.append(withClips.movedToLibrary(from: job.id, masterBPM: master?.bpm, masterKey: master?.key))
            }
            moved = true
        }
        mixes = loaded
        resolveWaitingLanes()
        guard moved else { return }
        // The folders let go of their mixes only once the library file has them.
        do { try store.saveMixes(mixes) } catch {
            errorMessage = error.localizedDescription
            return
        }
        for i in jobs.indices where jobs[i].mixes != nil {
            jobs[i].mixes = nil
            try? store.save(jobs[i])
        }
    }

    func saveMixes() {
        do { try store.saveMixes(mixes) } catch { errorMessage = error.localizedDescription }
    }

    /// Saves a mix and, unless `open` is false, makes it the one the mixer shows. Work that finishes in the
    /// background (a Separate Stems split) saves without opening, so the mixer does not jump to another mix.
    func saveMix(_ mix: Mix, open: Bool = true) {
        if let i = mixes.firstIndex(where: { $0.id == mix.id }) { mixes[i] = mix } else { mixes.append(mix) }
        if open { openMixID = mix.id }
        saveMixes()
    }

    /// A new empty mix, named "Mix 1", "Mix 2"… after the first free number, and opened.
    @discardableResult
    func newMix() -> Mix {
        let used = Set(mixes.map(\.name))
        let name = (1...).lazy.map { "Mix \($0)" }.first { !used.contains($0) } ?? "Mix"
        let mix = Mix(name: name)
        saveMix(mix)
        return mix
    }

    func deleteMix(_ mix: Mix) {
        mixes.removeAll { $0.id == mix.id }
        if openMixID == mix.id { openMixID = mixes.last?.id }
        saveMixes()
    }
}

extension AppModel {
    // MARK: Clips

    /// The folder, song and file a clip plays, when they are all still there.
    func source(of clip: MixClip) -> ClipSource? {
        guard let jobID = clip.jobID else { return nil }
        return source(of: MixItem(jobID: jobID, trackID: clip.trackID, derivedID: clip.derivedID))
    }

    func source(of item: MixItem) -> ClipSource? {
        guard let job = job(id: item.jobID), let track = job.tracks.first(where: { $0.id == item.trackID }) else { return nil }
        if let derivedID = item.derivedID {
            guard let derived = track.derived?.first(where: { $0.id == derivedID }), derived.status == .done,
                  let file = file(of: derived, in: job) else { return nil }
            return ClipSource(job: job, track: track, derived: derived, file: file)
        }
        guard track.status == .done, let file = file(of: track, in: job) else { return nil }
        return ClipSource(job: job, track: track, derived: nil, file: file)
    }

    /// A clip of the whole song or stem, from the song's first beat, at a bar.
    func wholeClip(_ item: MixItem, at bar: Double) -> MixClip? {
        guard let source = source(of: item), let length = AudioLoader.duration(of: source.file) else { return nil }
        let first = MixPlan.firstBeat(of: source.track)
        return MixClip(jobID: item.jobID, trackID: item.trackID, derivedID: item.derivedID,
                       sourceStart: first, length: max(0, length - first), at: bar)
    }

    /// How a clip plays in the mix: stretched to the mix's tempo unless it keeps its own, shifted to its
    /// own key when it has one, else to the mix's.
    func match(_ clip: MixClip, _ source: ClipSource, in mix: Mix) -> (rate: Double, semitones: Int) {
        mix.match(clip, sourceBPM: source.bpm, sourceKey: source.key)
    }

    /// The rate a clip plays at in the mix; 1 when its file is gone.
    func rate(of clip: MixClip, in mix: Mix) -> Double {
        source(of: clip).map { match(clip, $0, in: mix).rate } ?? 1
    }

    /// The timeline: bar length, and how long the mix lasts (its last clip's end, at least 16 bars).
    func mixGrid(for mix: Mix) -> MixEngine.Grid {
        var end = 16.0
        for lane in mix.lanes {
            for clip in lane.clips {
                end = max(end, clip.at + clip.length / rate(of: clip, in: mix) / mix.barLength + Double(lane.nudgeBars))
            }
        }
        return .init(barLength: mix.barLength, masterFirstBeat: 0, duration: end * mix.barLength)
    }

    /// The clips the engine can play. A clip whose file is gone is left out.
    func clipSetups(for mix: Mix) -> [MixEngine.ClipSetup] {
        mix.lanes.flatMap { lane -> [MixEngine.ClipSetup] in
            let offset = Double(lane.nudgeBars) * mix.barLength + Double(lane.nudgeMilliseconds) / 1000
            return lane.clips.compactMap { clip in
                guard let source = source(of: clip) else { return nil }
                let m = match(clip, source, in: mix)
                return .init(laneID: lane.id, clip: clip, file: source.file, rate: m.rate, semitones: m.semitones,
                             gain: lane.gain, muted: !mix.isAudible(lane), clipMuted: clip.muted, offset: offset)
            }
        }
    }
}


extension AppModel {
    // MARK: Separate Stems

    /// The four stems of a song, when they have all been made.
    func finishedStems(of track: Track) -> [(kind: StemKind, derivedID: UUID)]? {
        let stems = StemKind.allCases.compactMap { kind in
            track.derived?.first { $0.kind == .stem(kind) && $0.status == .done }.map { (kind: kind, derivedID: $0.id) }
        }
        return stems.count == StemKind.allCases.count ? stems : nil
    }

    /// What Separate Stems does for a song clip: split it now, make the stems first, fetch the model first,
    /// or wait: the song's folder is downloading or finding cues (see `isSettled`).
    enum Separation { case now, afterExtracting, needsModels, folderBusy }

    func separation(for clip: MixClip) -> Separation {
        guard let source = source(of: clip) else { return .needsModels }
        if finishedStems(of: source.track) != nil { return .now }
        guard isSettled(source.job) else { return .folderBusy }
        return stemModels.missing(for: stemQuality).isEmpty ? .afterExtracting : .needsModels
    }

    /// Splits a song clip into stems on new lanes, the song's clip muted. Stems the song already has are
    /// used at once; otherwise they are made first, in the background like Extract Stems, and the clip is
    /// split when they are done.
    func separate(clipID: UUID, in mixID: UUID) {
        guard var mix = mixes.first(where: { $0.id == mixID }),
              let clip = mix.lanes.flatMap(\.clips).first(where: { $0.id == clipID }), clip.derivedID == nil,
              let source = source(of: clip) else { return }
        if let stems = finishedStems(of: source.track) {
            mix.separate(clipID: clipID, into: stems, songName: source.track.displayName)
            saveMix(mix)
            return
        }
        guard isSettled(source.job) else { return }
        pendingSeparations[source.track.id] = (mixID, clipID)
        // The stem lanes appear at once, each showing its stem's progress; the song plays on meanwhile.
        mix.prepareSeparation(clipID: clipID, kinds: StemKind.allCases, songName: source.track.displayName)
        saveMix(mix)
        extractStems(StemKind.allCases, from: [source.track], in: source.job)
    }

    /// How far along a waiting stem lane's stem is: "Waiting" until its turn, then a percentage, or
    /// "Failed". nil for a lane that is not waiting.
    func stemProgress(of lane: MixLane, in mix: Mix) -> (text: String, fraction: Double?)? {
        guard let clipID = lane.waitingFor, let kind = lane.kind,
              let song = mix.lanes.flatMap(\.clips).first(where: { $0.id == clipID }),
              let jobID = song.jobID, let track = job(id: jobID)?.tracks.first(where: { $0.id == song.trackID }) else { return nil }
        // A stem made before stays "done" until its new run starts, so only working and failed say more.
        switch track.derived?.first(where: { $0.kind == .stem(kind) })?.status {
        case .working:
            let note = track.derived?.first(where: { $0.kind == .stem(kind) })?.note
            return ("Extracting", note.flatMap { Double($0.dropLast()) }.map { $0 / 100 } ?? 0)
        case .failed: return ("The stem was not made", nil)
        default: return ("Waiting", nil)
        }
    }

    /// Stem lanes left waiting by a run the app did not live to finish: filled when the stems got made,
    /// else taken away. Runs when the mixes are loaded.
    func resolveWaitingLanes() {
        for m in mixes.indices {
            var mix = mixes[m]
            for clipID in Set(mix.lanes.compactMap(\.waitingFor)) {
                guard let song = mix.lanes.flatMap(\.clips).first(where: { $0.id == clipID }),
                      pendingSeparations[song.trackID]?.clipID != clipID else { continue }
                if let source = source(of: song), let stems = finishedStems(of: source.track) {
                    mix.separate(clipID: clipID, into: stems, songName: source.track.displayName)
                } else {
                    mix.cancelSeparation(clipID: clipID)
                }
            }
            if mix != mixes[m] {
                mixes[m] = mix
                saveMixes()
            }
        }
    }

    /// True while the song of this clip has its stems made for Separate Stems.
    func isSeparating(_ clip: MixClip) -> Bool {
        pendingSeparations[clip.trackID]?.clipID == clip.id
    }

    /// Called when a stems task for a song is over: splits the clip waiting for it once all four stems are
    /// there. While more stem work for the song is still queued (a Vocals-only task can run first), it
    /// keeps waiting; when none is left and the stems did not all come out, it gives up.
    func finishPendingSeparation(of trackID: UUID, in jobID: UUID) {
        guard let pending = pendingSeparations[trackID] else { return }
        guard let track = job(id: jobID)?.tracks.first(where: { $0.id == trackID }),
              let stems = finishedStems(of: track) else {
            let moreToCome = derivedQueue.contains { task in
                guard task.trackID == trackID, case .stems = task.work else { return false }
                return true
            }
            if !moreToCome { giveUpSeparation(of: trackID) }
            return
        }
        pendingSeparations[trackID] = nil
        guard var mix = mixes.first(where: { $0.id == pending.mixID }) else { return }
        mix.separate(clipID: pending.clipID, into: stems, songName: track.displayName)
        saveMix(mix, open: false)
    }

    /// Stops waiting for a song's stems: its waiting lanes go.
    func giveUpSeparation(of trackID: UUID) {
        guard let pending = pendingSeparations.removeValue(forKey: trackID),
              var mix = mixes.first(where: { $0.id == pending.mixID }) else { return }
        mix.cancelSeparation(clipID: pending.clipID)
        saveMix(mix, open: false)
    }

    // MARK: Export

    /// The folder exports go into, made on the first export.
    func mixesFolder() -> Job? {
        if let existing = jobs.first(where: { $0.kind == .mixes }) { return existing }
        var job = Job(name: "Mixes", kind: .mixes, tracks: [])
        job.fileNameFormat = fileNameFormat
        job.findsCues = true
        do {
            _ = try store.directory(for: &job)
            try store.save(job)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
        jobs.insert(job, at: 0)
        return job
    }
}


extension AppModel {
    /// Renders the mix to a new MP3 in the Mixes folder, listed there as a song and analysed like a
    /// download. Returns the folder.
    @discardableResult
    func exportMix(_ mix: Mix, named name: String) async throws -> Job? {
        let setups = clipSetups(for: mix)
        guard setups.contains(where: { !$0.muted && !$0.clipMuted }) else {
            throw KeyShifter.Error.render("the mix has nothing to play")
        }
        let grid = mixGrid(for: mix)
        guard let folder = mixesFolder(), let dir = directory(of: folder) else { return nil }
        isExportingMix = true
        defer { isExportingMix = false }
        let wav = dir.appendingPathComponent(".mix-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        try await Task.detached(priority: .userInitiated) { try MixEngine.render(setups, grid: grid, to: wav) }.value
        guard var current = self.job(id: folder.id) else { return nil }
        let index = (current.tracks.map(\.index).max() ?? 0) + 1
        var track = Track(index: index, query: name)
        track.status = .done
        let format = current.fileNameFormat ?? .standard
        var output = dir.appendingPathComponent(format.fileName(index: index, text: name)).appendingPathExtension("mp3")
        // Never over a song that is there (a numberless name format, or an export with the same name twice).
        var attempt = 2
        while FileManager.default.fileExists(atPath: output.path) {
            output = dir.appendingPathComponent(format.fileName(index: index, text: "\(name) \(attempt)")).appendingPathExtension("mp3")
            attempt += 1
        }
        var tags = ["title": name]
        if let bpm = mix.bpm { tags["TBPM"] = String(bpm) }
        try await FFmpeg(runner: runner, locator: locator).encodeMP3(input: wav, output: output, tags: tags)
        track.outputPath = output.path
        track.duration = AudioLoader.duration(of: output)
        current.tracks.append(track)
        try store.save(current)
        replace(current)
        syncRekordbox()
        // BPM, key and hot cues, the way a download gets them.
        let pattern = cuePattern
        let exported = output
        let analysed = await Task.detached(priority: .utility) { () -> TrackAnalysis? in
            guard var analysis = try? AudioAnalyzer().analyze(file: exported) else { return nil }
            analysis.cues = (try? CueDetector().detect(file: exported, pattern: pattern, bpmHint: analysis.bpm)) ?? []
            return analysis
        }.value
        if let analysed {
            try? await FFmpeg(runner: runner, locator: locator).writeTags(file: output, bpm: analysed.bpm, key: analysed.id3Key)
            updateTrack(track.id, in: folder.id) { t in
                t.bpm = analysed.bpm
                t.key = analysed.camelot
                t.keyName = analysed.keyName
                t.cues = analysed.cues
            }
            saveJob(folder.id)
            syncRekordbox()
        }
        return self.job(id: folder.id)
    }
}

