import SetlistCore
import SwiftUI

/// The mixer: four lanes of clips cut from the folder's stems, played together on one song's tempo and key.
struct MixerView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.undoManager) private var undoManager
    let jobID: UUID
    @State private var engine = MixEngine()
    @State private var mix: Mix?
    @State private var selectedClip: UUID?
    @State private var clipboard: (kind: StemKind, clip: MixClip)?
    @State private var peaks: [UUID: [Float]] = [:]
    @State private var exporting = false
    @State private var exportName = ""
    @State private var failure: String?
    @State private var scrubbing: Double?

    private var job: Job? { model.job(id: jobID) }

    var body: some View {
        Group {
            if let job, let mix {
                content(job: job, mix: mix)
            } else {
                ContentUnavailableView("This folder is gone", systemImage: "questionmark.folder")
            }
        }
        .frame(minWidth: 1040, minHeight: 680)
        .onAppear {
            guard let job else { return }
            mix = model.mix(for: job)
            reload()
        }
        .onDisappear { engine.stop() }
        .onChange(of: job.map(mixInputs)) { _, _ in reload(keepPlaying: true) }
        .navigationTitle(job.map { "Mixer — \($0.name)" } ?? "Mixer")
    }

    // MARK: Layout

    private func content(job: Job, mix: Mix) -> some View {
        let master = job.tracks.first { $0.id == mix.masterTrackID }
        let grid = model.mixGrid(for: mix, in: job)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Text("Master").foregroundStyle(.secondary)
                Picker("Master", selection: Binding(get: { mix.masterTrackID }, set: { setMaster($0) })) {
                    Text("Pick a song").tag(UUID?.none)
                    ForEach(job.tracks.filter { $0.status == .done && $0.bpm != nil }) { track in
                        Text(track.displayName).tag(UUID?.some(track.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 360)
                if let master {
                    Text("\(master.bpm.map { "\($0) BPM" } ?? "")  \(master.key ?? "")")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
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
                    .disabled(master == nil || mix.lanes.allSatisfy(\.clips.isEmpty))
                }
            }

            transport

            VStack(spacing: 8) {
                ForEach(StemKind.allCases, id: \.self) { kind in
                    laneRow(kind, job: job, mix: mix, grid: grid)
                }
            }

            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            Text("Add a stem to a lane: it starts at the playhead, on the master's bar grid, stretched to its tempo and shifted to its key. Click a clip to select it, drag to move it, drag its edges to trim. ⌘E splits at the playhead, ⌘D duplicates, ⌘C and ⌘V copy and paste at the playhead, ⌫ deletes, ⌘Z undoes. Hold ⌥ to drag off the grid.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .background(shortcuts(grid: grid))
        .alert("Export the mix", isPresented: $exporting) {
            TextField("Name", text: $exportName)
            Button("Export") { export(mix, job) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A new MP3 with this name is added to the folder, with BPM, key and hot cues.")
        }
    }

    private var transport: some View {
        HStack(spacing: 12) {
            Button {
                if engine.isPlaying { engine.pause() } else {
                    player.close()
                    engine.play()
                }
            } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill").frame(width: 18)
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(engine.duration == 0)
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

    private func laneRow(_ kind: StemKind, job: Job, mix: Mix, grid: MixEngine.Grid) -> some View {
        let lane = mix.lane(kind)
        let choices = stems(of: kind, in: job)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Label(kind.displayName, systemImage: DerivedKind.stem(kind).icon)
                    .font(.headline)
                Menu("Add stem") {
                    ForEach(choices, id: \.derived.id) { choice in
                        Button(choice.track.displayName) { add(choice, to: kind) }
                    }
                }
                .fixedSize()
                .disabled(choices.isEmpty || mix.masterTrackID == nil)
                HStack(spacing: 8) {
                    Slider(value: Binding(get: { lane.gain }, set: { value in
                        update(kind, undo: false, save: false) { $0.gain = value }
                        engine.setGain(value, muted: lane.muted, for: kind)
                    }), in: 0...1.5) { editing in
                        if !editing, let current = self.mix { model.saveMix(current, in: jobID) }
                    }
                    .frame(width: 90)
                    Toggle("Mute", isOn: Binding(get: { lane.muted }, set: { muted in
                        update(kind, undo: false) { $0.muted = muted }
                        engine.setGain(lane.gain, muted: muted, for: kind)
                    }))
                    .toggleStyle(.checkbox)
                }
                .disabled(lane.clips.isEmpty)
            }
            .frame(width: 190, alignment: .leading)

            TimelineLane(lane: lane, job: job, mix: mix, grid: grid, peaks: peaks, selected: $selectedClip,
                         playhead: scrubbing ?? engine.currentTime,
                         onSeek: { engine.seek(to: $0) },
                         onMove: { id, bar in moveClip(id, in: kind, toBar: bar) },
                         onTrim: { id, startBar, endBar in trimClip(id, in: kind, startBar: startBar, endBar: endBar, grid: grid) })
                .frame(height: 76)
                .frame(maxWidth: .infinity)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
    }

    /// Hidden buttons carry the editing shortcuts.
    private func shortcuts(grid: MixEngine.Grid) -> some View {
        Group {
            Button("Split") { split(grid: grid) }.keyboardShortcut("e", modifiers: .command)
            Button("Duplicate") { duplicate(grid: grid) }.keyboardShortcut("d", modifiers: .command)
            Button("Copy") { copy() }.keyboardShortcut("c", modifiers: .command)
            Button("Paste") { paste() }.keyboardShortcut("v", modifiers: .command)
            Button("Delete") { deleteSelected() }.keyboardShortcut(.delete, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: Data

    struct StemChoice { let track: Track; let derived: DerivedFile }

    private func stems(of kind: StemKind, in job: Job) -> [StemChoice] {
        job.tracks.flatMap { track in
            (track.derived ?? []).filter { $0.kind == .stem(kind) && $0.status == .done }.map { StemChoice(track: track, derived: $0) }
        }
    }

    /// The bar under the playhead, to the nearest bar.
    private var playheadBar: Double {
        guard let job, let mix else { return 0 }
        let grid = model.mixGrid(for: mix, in: job)
        return max(0, ((engine.currentTime - grid.masterFirstBeat) / grid.barLength).rounded())
    }

    /// What the engine depends on: the stems the mix plays and the master's grid. Progress notes, hot
    /// cues of other songs and downloads elsewhere in the folder do not count.
    private func mixInputs(_ job: Job) -> [String] {
        guard let mix else { return [] }
        var keys: [String] = []
        if let master = job.tracks.first(where: { $0.id == mix.masterTrackID }) {
            keys.append("master \(master.id) \(master.bpm ?? 0) \(master.key ?? "") \(MixPlan.firstBeat(of: master)) \(master.duration ?? 0)")
        }
        for lane in mix.lanes {
            for clip in lane.clips {
                let track = job.tracks.first { $0.id == clip.trackID }
                let derived = track?.derived?.first { $0.id == clip.derivedID }
                keys.append("\(clip.derivedID) \(derived?.status.rawValue ?? "gone") \(derived?.fileName ?? "") \(track?.bpm ?? 0) \(track?.key ?? "") \(track.map(MixPlan.firstBeat) ?? 0)")
            }
        }
        return keys
    }

    private func laneKind(of clipID: UUID) -> StemKind? {
        mix?.lanes.first { $0.clips.contains { $0.id == clipID } }?.kind
    }

    // MARK: Edits

    /// Changes one lane, saves, reloads the engine and registers an undo step.
    private func update(_ kind: StemKind, undo: Bool = true, replan: Bool = false, save: Bool = true, _ change: (inout MixLane) -> Void) {
        guard var mix else { return }
        let before = mix
        var lane = mix.lane(kind)
        change(&lane)
        mix.setLane(lane)
        commit(mix, before: undo ? before : nil, replan: replan, save: save)
    }

    private func commit(_ mix: Mix, before: Mix?, replan: Bool, save: Bool = true) {
        self.mix = mix
        if save { model.saveMix(mix, in: jobID) }
        if let before {
            undoManager?.registerUndo(withTarget: model) { [self] _ in
                Task { @MainActor in commit(before, before: mix, replan: true) }
            }
            undoManager?.setActionName("Edit Mix")
        }
        if replan { reload(keepPlaying: true) }
    }

    private func add(_ choice: StemChoice, to kind: StemKind) {
        guard let job, var clip = model.wholeClip(track: choice.track, derived: choice.derived, in: job) else { return }
        clip.at = playheadBar
        update(kind, replan: true) { $0.clips.append(clip); $0.sortClips() }
        selectedClip = clip.id
        loadPeaks(for: choice.derived, in: job)
    }

    private func split(grid: MixEngine.Grid) {
        guard let id = selectedClip, let kind = laneKind(of: id), let job, let mix,
              let clip = mix.lane(kind).clips.first(where: { $0.id == id }),
              let track = job.tracks.first(where: { $0.id == clip.trackID }) else { return }
        let rate = model.mixMatch(for: track, mix: mix, in: job).rate
        let bar = ((engine.currentTime - grid.masterFirstBeat) / grid.barLength).rounded()
        update(kind, replan: true) { $0.split(clipID: id, atBar: bar, barLength: grid.barLength, rate: rate) }
    }

    private func duplicate(grid: MixEngine.Grid) {
        guard let id = selectedClip, let kind = laneKind(of: id), let job, let mix,
              let clip = mix.lane(kind).clips.first(where: { $0.id == id }),
              let track = job.tracks.first(where: { $0.id == clip.trackID }) else { return }
        let rate = model.mixMatch(for: track, mix: mix, in: job).rate
        var copy: MixClip?
        update(kind, replan: true) { copy = $0.duplicate(clipID: id, barLength: grid.barLength, rate: rate) }
        if let copy { selectedClip = copy.id }
    }

    private func copy() {
        guard let id = selectedClip, let kind = laneKind(of: id), let clip = mix?.lane(kind).clips.first(where: { $0.id == id }) else { return }
        clipboard = (kind, clip)
    }

    private func paste() {
        guard let clipboard else { return }
        var pasted: MixClip?
        update(clipboard.kind, replan: true) { pasted = $0.paste(clipboard.clip, atBar: playheadBar) }
        if let pasted { selectedClip = pasted.id }
    }

    private func deleteSelected() {
        guard let id = selectedClip, let kind = laneKind(of: id) else { return }
        update(kind, replan: true) { $0.clips.removeAll { $0.id == id } }
        selectedClip = nil
    }

    private func moveClip(_ id: UUID, in kind: StemKind, toBar bar: Double) {
        update(kind, replan: true) { lane in
            if let i = lane.clips.firstIndex(where: { $0.id == id }) { lane.clips[i].at = max(0, bar) }
            lane.sortClips()
        }
    }

    private func trimClip(_ id: UUID, in kind: StemKind, startBar: Double?, endBar: Double?, grid: MixEngine.Grid) {
        guard let job, let mix, let clip = mix.lane(kind).clips.first(where: { $0.id == id }),
              let track = job.tracks.first(where: { $0.id == clip.trackID }) else { return }
        let rate = model.mixMatch(for: track, mix: mix, in: job).rate
        update(kind, replan: true) { $0.trim(clipID: id, startBar: startBar, endBar: endBar, barLength: grid.barLength, rate: rate) }
    }

    private func setMaster(_ id: UUID?) {
        guard var mix, let job else { return }
        let before = mix
        mix.masterTrackID = id
        if let master = job.tracks.first(where: { $0.id == id }), mix.name.hasPrefix("Mix of ") || mix.name == "Mix" {
            mix.name = "Mix of \(master.displayName)"
        }
        commit(mix, before: before, replan: true)
    }

    private func reload(keepPlaying: Bool = false) {
        guard let job, let mix else { return }
        let wasPlaying = engine.isPlaying
        let at = engine.currentTime
        engine.load(model.clipSetups(for: mix, in: job), grid: model.mixGrid(for: mix, in: job))
        if keepPlaying, wasPlaying { engine.play(from: min(at, engine.duration)) }
        for lane in mix.lanes {
            for clip in lane.clips where peaks[clip.derivedID] == nil {
                if let track = job.tracks.first(where: { $0.id == clip.trackID }), let derived = track.derived?.first(where: { $0.id == clip.derivedID }) {
                    loadPeaks(for: derived, in: job)
                }
            }
        }
    }

    private func loadPeaks(for derived: DerivedFile, in job: Job) {
        guard peaks[derived.id] == nil, let file = model.file(of: derived, in: job) else { return }
        peaks[derived.id] = []
        let id = derived.id
        Task.detached(priority: .utility) {
            let found = (try? AudioLoader.peaks(of: file, perSecond: 20)) ?? []
            await MainActor.run { peaks[id] = found }
        }
    }

    private func export(_ mix: Mix, _ job: Job) {
        let name = exportName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        failure = nil
        var named = mix
        named.name = name
        commit(named, before: nil, replan: false)
        Task {
            do { try await model.exportMix(named, named: name, in: job) } catch {
                failure = (error as? LocalizedError)?.errorDescription ?? "Could not export: \(error)"
            }
        }
    }
}

/// One lane's timeline: bar lines, clips with their waveforms, the playhead. A click selects a clip or
/// moves the playhead; a drag moves a clip or trims its edges; everything snaps to bars unless ⌥ is held.
private struct TimelineLane: View {
    let lane: MixLane
    let job: Job
    let mix: Mix
    let grid: MixEngine.Grid
    let peaks: [UUID: [Float]]
    @Binding var selected: UUID?
    let playhead: Double
    let onSeek: (Double) -> Void
    let onMove: (UUID, Double) -> Void
    let onTrim: (UUID, Double?, Double?) -> Void

    @State private var drag: Drag?
    @State private var dragBar: Double = 0

    private enum Edge { case leading, trailing }
    private struct Drag { let id: UUID; let edge: Edge?; let originalAt: Double; let originalEnd: Double }

    private var totalBars: Double { max(8, ceil((grid.duration - grid.masterFirstBeat) / grid.barLength)) }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let perBar = width / totalBars
            ZStack(alignment: .leading) {
                BarLines(totalBars: totalBars, perBar: perBar)
                ForEach(lane.clips) { clip in
                    clipView(clip, perBar: perBar)
                }
                let x = max(0, (playhead - grid.masterFirstBeat) / grid.barLength) * perBar
                Rectangle().fill(Color.accentColor).frame(width: 2).offset(x: min(x, width - 2))
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                selected = nil
                onSeek(grid.masterFirstBeat + (location.x / perBar) * grid.barLength)
            }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.15)))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func rate(of clip: MixClip) -> Double {
        guard let track = job.tracks.first(where: { $0.id == clip.trackID }) else { return 1 }
        let master = job.tracks.first { $0.id == mix.masterTrackID }
        return MixPlan.rate(sourceBPM: track.bpm, masterBPM: master?.bpm)
    }

    private func clipView(_ clip: MixClip, perBar: CGFloat) -> some View {
        let track = job.tracks.first { $0.id == clip.trackID }
        let lengthBars = clip.length / rate(of: clip) / grid.barLength
        let d = drag?.id == clip.id ? drag : nil
        let at: Double = d.map { $0.edge == .trailing ? clip.at : dragBar } ?? clip.at
        let end: Double = d.map { $0.edge == .leading ? $0.originalEnd : $0.edge == .trailing ? dragBar : dragBar + lengthBars } ?? (clip.at + lengthBars)
        let w = max(6, (end - at) * perBar)
        let isSelected = selected == clip.id
        return ClipBody(name: track?.displayName ?? "", key: track?.key, selected: isSelected,
                        waveform: WaveformShape(peaks: peaks[clip.derivedID] ?? [], from: clip.sourceStart, length: clip.length, perSecond: 20))
            .frame(width: w)
            .offset(x: at * perBar)
            .contentShape(Rectangle())
            .onTapGesture { selected = clip.id }
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if drag == nil {
                        let localX = value.startLocation.x - clip.at * perBar
                        let edge: Edge? = localX < 8 ? .leading : localX > (lengthBars * perBar) - 8 ? .trailing : nil
                        drag = Drag(id: clip.id, edge: edge, originalAt: clip.at, originalEnd: clip.at + lengthBars)
                        selected = clip.id
                    }
                    guard let current = drag else { return }
                    let deltaBars = value.translation.width / perBar
                    var bar = (current.edge == .trailing ? current.originalEnd : current.originalAt) + deltaBars
                    if !NSEvent.modifierFlags.contains(.option) { bar = bar.rounded() }
                    dragBar = max(0, bar)
                }
                .onEnded { _ in
                    guard let current = drag else { return }
                    switch current.edge {
                    case nil: onMove(current.id, dragBar)
                    case .leading: onTrim(current.id, dragBar, nil)
                    case .trailing: onTrim(current.id, nil, dragBar)
                    }
                    drag = nil
                })
    }
}

/// Bar lines every 4 bars, stronger every 16.
private struct BarLines: View {
    let totalBars: Double
    let perBar: CGFloat

    var body: some View {
        Canvas { context, size in
            var bar = 0.0
            while bar <= totalBars {
                let x = bar * perBar
                let strong = bar.truncatingRemainder(dividingBy: 16) == 0
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(path, with: .color(.primary.opacity(strong ? 0.18 : 0.08)), lineWidth: 1)
                bar += 4
            }
        }
    }
}

/// A clip's block: its song's key colour, waveform and name.
private struct ClipBody: View {
    let name: String
    let key: String?
    let selected: Bool
    let waveform: WaveformShape

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5)
                .fill(CamelotColor.color(for: key ?? "1A").opacity(selected ? 0.55 : 0.35))
            waveform
                .fill(.white.opacity(0.75))
                .padding(.vertical, 4)
            Text(name)
                .font(.caption2)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.top, 3)
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(selected ? Color.accentColor : .white.opacity(0.25), lineWidth: selected ? 2 : 1)
        }
    }
}

/// A clip's waveform: the stem's peaks between `from` and `from + length` seconds, as a bar chart.
private struct WaveformShape: Shape {
    let peaks: [Float]
    let from: Double
    let length: Double
    let perSecond: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let first = Int(from * Double(perSecond)), count = Int(length * Double(perSecond))
        guard count > 0, !peaks.isEmpty else { return path }
        let columns = max(1, Int(rect.width / 2))
        let mid = rect.midY
        for c in 0..<columns {
            let i0 = first + c * count / columns, i1 = max(i0 + 1, first + (c + 1) * count / columns)
            var peak: Float = 0
            for i in max(0, i0)..<min(i1, peaks.count) { peak = max(peak, peaks[i]) }
            let h = CGFloat(peak) * rect.height / 2
            path.addRect(CGRect(x: rect.minX + CGFloat(c) * 2, y: mid - h, width: 1.5, height: max(1, 2 * h)))
        }
        return path
    }
}
