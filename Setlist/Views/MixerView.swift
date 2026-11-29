import SetlistCore
import SwiftUI

/// The mixer: four lanes of stems from one folder, played together on one song's tempo and key.
struct MixerView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let jobID: UUID
    @State private var engine = MixEngine()
    @State private var mix: Mix?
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
        .frame(minWidth: 1040, minHeight: 440)
        .onAppear {
            guard let job else { return }
            mix = model.mix(for: job)
            reload()
        }
        .onDisappear { engine.stop() }
        .onChange(of: job?.tracks) { _, _ in reload(keepPlaying: true) }
        .navigationTitle(job.map { "Mixer — \($0.name)" } ?? "Mixer")
    }

    // MARK: Layout

    private func content(job: Job, mix: Mix) -> some View {
        let master = job.tracks.first { $0.id == mix.masterTrackID }
        return VStack(alignment: .leading, spacing: 16) {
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
                    .disabled(master == nil || !hasLanes(mix, job))
                }
            }

            transport

            VStack(spacing: 10) {
                ForEach(StemKind.allCases, id: \.self) { kind in
                    laneRow(kind, job: job, mix: mix, master: master)
                }
            }

            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            Text("Each lane plays one stem, stretched to the master's tempo and shifted to its key, starting on the master's first beat. Nudge moves a lane by whole bars (or milliseconds) when it sits better elsewhere.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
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
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 18)
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(engine.duration == 0)
            Text(JobStore.timestamp(scrubbing ?? engine.currentTime)).monospacedDigit().foregroundStyle(.secondary)
            Slider(value: Binding(get: { scrubbing ?? engine.currentTime }, set: { scrubbing = $0 }),
                   in: 0...max(engine.duration, 1)) { editing in
                if !editing, let target = scrubbing {
                    engine.seek(to: target)
                    scrubbing = nil
                }
            }
            Text(JobStore.timestamp(engine.duration)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func laneRow(_ kind: StemKind, job: Job, mix: Mix, master: Track?) -> some View {
        let lane = mix.lane(kind)
        let choices = stems(of: kind, in: job)
        let source = job.tracks.first { $0.id == lane.trackID }
        return HStack(spacing: 14) {
            Label(kind.displayName, systemImage: DerivedKind.stem(kind).icon)
                .frame(width: 96, alignment: .leading)
            Picker("Stem", selection: Binding(get: { lane.derivedID }, set: { pick($0, for: kind, choices: choices) })) {
                Text("(none)").tag(UUID?.none)
                ForEach(choices, id: \.derived.id) { choice in
                    Text(choice.track.displayName).tag(UUID?.some(choice.derived.id))
                }
            }
            .labelsHidden()
            .frame(minWidth: 180, maxWidth: .infinity)
            Text(matchText(source: source, master: master))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 170, alignment: .leading)
            Slider(value: Binding(get: { lane.gain }, set: { value in
                update(kind) { $0.gain = value }
                engine.setGain(value, muted: lane.muted, for: kind)
            }), in: 0...1.5)
                .frame(width: 110)
                .disabled(lane.isEmpty)
            Toggle("Mute", isOn: Binding(get: { lane.muted }, set: { muted in
                update(kind) { $0.muted = muted }
                engine.setGain(lane.gain, muted: muted, for: kind)
            }))
                .toggleStyle(.checkbox)
                .disabled(lane.isEmpty)
            Stepper(value: Binding(get: { lane.nudgeBars }, set: { v in update(kind, replan: true) { $0.nudgeBars = v } }), in: -16...16) {
                Text("\(lane.nudgeBars) bar\(abs(lane.nudgeBars) == 1 ? "" : "s")").monospacedDigit().frame(width: 60, alignment: .trailing)
            }
            .disabled(lane.isEmpty)
            Stepper(value: Binding(get: { lane.nudgeMilliseconds }, set: { v in update(kind, replan: true) { $0.nudgeMilliseconds = v } }), in: -500...500, step: 10) {
                Text("\(lane.nudgeMilliseconds) ms").monospacedDigit().frame(width: 60, alignment: .trailing)
            }
            .disabled(lane.isEmpty)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
    }

    // MARK: Data

    private struct StemChoice { let track: Track; let derived: DerivedFile }

    private func stems(of kind: StemKind, in job: Job) -> [StemChoice] {
        job.tracks.flatMap { track in
            (track.derived ?? []).filter { $0.kind == .stem(kind) && $0.status == .done }.map { StemChoice(track: track, derived: $0) }
        }
    }

    private func hasLanes(_ mix: Mix, _ job: Job) -> Bool {
        !model.laneSetups(for: mix, in: job).lanes.isEmpty
    }

    private func matchText(source: Track?, master: Track?) -> String {
        guard let source else { return "" }
        var parts: [String] = []
        if let s = source.bpm, let m = master?.bpm, s != m { parts.append("\(s)→\(m) BPM") } else if let s = source.bpm { parts.append("\(s) BPM") }
        if let s = source.key, let m = master?.key, s != m { parts.append("\(s)→\(m)") } else if let s = source.key { parts.append(s) }
        return parts.joined(separator: " · ")
    }

    // MARK: Changes

    private func update(_ kind: StemKind, replan: Bool = false, _ change: (inout MixLane) -> Void) {
        guard var mix else { return }
        var lane = mix.lane(kind)
        change(&lane)
        mix.setLane(lane)
        self.mix = mix
        model.saveMix(mix, in: jobID)
        if replan { reload(keepPlaying: true) }
    }

    private func pick(_ derivedID: UUID?, for kind: StemKind, choices: [StemChoice]) {
        let choice = choices.first { $0.derived.id == derivedID }
        update(kind, replan: true) { lane in
            lane.trackID = choice?.track.id
            lane.derivedID = choice?.derived.id
        }
        // The first stem picked makes its song the master, when none is set.
        if let choice, mix?.masterTrackID == nil { setMaster(choice.track.id) }
    }

    private func setMaster(_ id: UUID?) {
        guard var mix, let job else { return }
        mix.masterTrackID = id
        if let master = job.tracks.first(where: { $0.id == id }), mix.name.hasPrefix("Mix of ") || mix.name == "Mix" {
            mix.name = "Mix of \(master.displayName)"
        }
        self.mix = mix
        model.saveMix(mix, in: jobID)
        reload(keepPlaying: true)
    }

    private func reload(keepPlaying: Bool = false) {
        guard let job, let mix else { return }
        let wasPlaying = engine.isPlaying
        let at = engine.currentTime
        let (lanes, duration) = model.laneSetups(for: mix, in: job)
        engine.load(lanes, duration: duration)
        if keepPlaying, wasPlaying { engine.play(from: min(at, duration)) }
    }

    private func export(_ mix: Mix, _ job: Job) {
        let name = exportName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        failure = nil
        var named = mix
        named.name = name
        self.mix = named
        model.saveMix(named, in: jobID)
        Task {
            do { try await model.exportMix(named, named: name, in: job) } catch {
                failure = (error as? LocalizedError)?.errorDescription ?? "Could not export: \(error)"
            }
        }
    }
}
