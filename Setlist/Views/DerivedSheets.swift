import SetlistCore
import SwiftUI

/// Which stems to make from the chosen songs, with what quality, fetching the models first if needed.
struct ExtractStemsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let job: Job
    let tracks: [Track]
    /// Vocals, drums and bass to start with; Other (everything else) is ticked when it is wanted.
    @State private var chosen: Set<StemKind> = Set(StemKind.allCases).subtracting([.other])
    @State private var downloading = false
    @State private var work: Task<Void, Never>?
    @State private var failure: String?

    private var missingBytes: Int { model.stemModels.missing(for: model.stemQuality).reduce(0) { $0 + $1.bytes } }
    private var minutesPerSong: Int { model.stemQuality == .best ? 10 : 3 }

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 16) {
            Text(tracks.count == 1 ? "Extract stems from “\(tracks[0].displayName)”" : "Extract stems from \(tracks.count) songs")
                .font(.headline)
            HStack(spacing: 18) {
                ForEach(StemKind.allCases, id: \.self) { kind in
                    Toggle(kind.displayName, isOn: Binding(
                        get: { chosen.contains(kind) },
                        set: { if $0 { chosen.insert(kind) } else { chosen.remove(kind) } }))
                }
            }
            .toggleStyle(.checkbox)
            Picker("Quality", selection: $model.stemQuality) {
                Text("Best (fine-tuned, about 10 minutes a song)").tag(StemQuality.best)
                Text("Fast (about 3 minutes a song)").tag(StemQuality.fast)
            }
            .pickerStyle(.radioGroup)
            Text("Each stem is saved next to the song as an MP3 and shown under it. Songs are done one at a time, in the background; about \(minutesPerSong * max(tracks.count, 1)) minutes for these.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let download = model.modelDownload {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: download.fraction)
                    Text("Downloading \(download.name)… \(Int(download.fraction * 100))%")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else if missingBytes > 0 {
                Label("The \(model.stemQuality == .best ? "fine-tuned models" : "model") (\(missingBytes / 1_000_000) MB) will be downloaded first, once.", systemImage: "arrow.down.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") {
                    work?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(downloading ? "Downloading…" : "Extract") { start() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(chosen.isEmpty || downloading)
            }
        }
        .padding(22)
        .frame(width: 520)
        .onDisappear { work?.cancel() }
    }

    private func start() {
        failure = nil
        downloading = true
        work = Task {
            do {
                try await model.downloadModels(for: model.stemQuality)
                guard !Task.isCancelled else { return }
                model.extractStems(StemKind.allCases.filter { chosen.contains($0) }, from: tracks, in: job)
                dismiss()
            } catch is CancellationError {
            } catch {
                failure = (error as? LocalizedError)?.errorDescription ?? "The model could not be downloaded: \(error)"
            }
            downloading = false
        }
    }
}

/// Which key to make a copy of the song in.
struct ChangeKeySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let job: Job
    let track: Track
    @State private var target: String = ""

    private var current: String { track.key ?? "" }
    private var compatible: [String] { CamelotKey.compatible(with: current).filter { $0 != current } }
    private var others: [String] { CamelotKey.all.filter { $0 != current && !compatible.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Change the key of “\(track.displayName)”").font(.headline)
            HStack(spacing: 6) {
                Text("It is in")
                KeyBadge(key: current)
                Text("· a copy is made in the key you pick, at the same tempo.")
            }
            .foregroundStyle(.secondary)
            Picker("New key", selection: $target) {
                Section("Mixes well with \(current)") {
                    ForEach(compatible, id: \.self) { key in keyRow(key) }
                }
                Section("Every other key") {
                    ForEach(others, id: \.self) { key in keyRow(key) }
                }
            }
            .frame(width: 300)
            if let semitones = CamelotKey.semitones(from: current, to: target) {
                Text(semitones == 0 ? "" : "\(abs(semitones)) semitone\(abs(semitones) == 1 ? "" : "s") \(semitones > 0 ? "up" : "down"). Big moves start to sound unnatural; 1 or 2 is safe.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Make Copy") {
                    model.changeKey(of: track, in: job, to: target)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(target.isEmpty || target == current)
            }
        }
        .padding(22)
        .frame(width: 480)
        .onAppear { target = compatible.first ?? "" }
    }

    private func keyRow(_ key: String) -> some View {
        Text("\(key)  ·  \(KeyBadge.name(of: key))").tag(key)
    }
}

/// A Camelot key in its colour.
struct KeyBadge: View {
    let key: String

    var body: some View {
        Text(key)
            .font(.caption.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(CamelotColor.color(for: key).opacity(0.22), in: Capsule())
    }

    /// "8A" → "A minor".
    static func name(of key: String) -> String {
        guard let letter = key.last, let n = Int(key.dropLast()) else { return key }
        let names = ["C", "D♭", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
        let major = ((n - 8) * 7 % 12 + 12) % 12
        return letter == "B" ? names[major] + " major" : names[(major + 9) % 12] + " minor"
    }
}

/// Settings → Stems.
struct StemSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var onDisk = 0

    var body: some View {
        @Bindable var model = model
        Section("Stems") {
            Picker("Quality", selection: $model.stemQuality) {
                Text("Best (fine-tuned, about 10 minutes a song)").tag(StemQuality.best)
                Text("Fast (about 3 minutes a song)").tag(StemQuality.fast)
            }
            .pickerStyle(.radioGroup)
            LabeledContent {
                HStack {
                    Text(onDisk == 0 ? "None downloaded" : "\(onDisk / 1_000_000) MB")
                    if onDisk > 0 {
                        Button("Remove") {
                            model.stemModels.removeAll()
                            onDisk = model.stemModels.bytesOnDisk
                        }
                        .disabled(model.modelDownload != nil || model.currentDerived != nil)
                    }
                }
            } label: {
                Text("Models")
                Text("Downloaded the first time you extract stems, into Setlist's own folder. Right-click songs → Extract Stems…")
            }
        }
        .onAppear { onDisk = model.stemModels.bytesOnDisk }
    }
}
