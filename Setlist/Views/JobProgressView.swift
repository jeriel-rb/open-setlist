import SwiftUI
import SetlistCore

struct JobProgressView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openWindow) private var openWindow
    let job: Job
    @State private var selectedTracks = Set<TrackRow.ID>()
    /// Songs whose stems and copies are folded away. They start open.
    @State private var collapsed = Set<UUID>()
    /// The song being renamed from the right-click menu, and the name being typed for it.
    @State private var renaming: Track?
    @State private var newTrackName = ""
    /// Command-F: what is typed in the search field, and whether the field has the cursor.
    @State private var searchText = ""
    @State private var searching = false
    /// Set by an arrow key, so the row it moves to is played when a song is already playing.
    @State private var movedByArrow = false
    /// Click a column header to sort by it; click again to reverse.
    @State private var sortOrder = [KeyPathComparator(\TrackRow.index)]
    @State private var title = ""
    @State private var titleHovered = false
    @FocusState private var titleFocused: Bool

    private var done: Int { job.tracks.filter { $0.status == .done }.count }
    private var finished: Int { job.tracks.filter { !$0.status.isActive }.count }
    private var failed: Int { job.tracks.filter { $0.status == .failed }.count }
    private var cancelled: Int { job.tracks.filter { $0.status == .cancelled }.count }
    private var running: Bool { model.isRunning(job) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Job name", text: $title)
                        .textFieldStyle(.plain)
                        .font(.title2.weight(.semibold))
                        .focused($titleFocused)
                        .onSubmit { titleFocused = false }
                        .onExitCommand {
                            title = job.name
                            titleFocused = false
                        }
                        .onChange(of: titleFocused) { _, focused in if !focused { commitTitle() } }
                        .padding(.horizontal, Self.titleInset)
                        .padding(.vertical, 3)
                        .background(titleFocused ? Color(nsColor: .textBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            // The outline is what tells you the title is a field: faint on hover, accent while editing.
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(titleFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                                              lineWidth: titleFocused ? 2 : 1)
                                .opacity(titleFocused || titleHovered ? 1 : 0)
                        }
                        .onHover { titleHovered = $0 }
                        // Pull the field left so its text stays in line with everything below it.
                        .padding(.leading, -Self.titleInset)
                        .help("Click to rename. The folder is renamed too. Return saves, Esc cancels.")
                    HStack(spacing: 6) {
                        Text(summary)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let dir = model.directory(of: job) {
                            Text("·").foregroundStyle(.secondary)
                            Button {
                                model.revealInFinder(job)
                            } label: {
                                Label("Show in Finder", systemImage: "folder")
                            }
                            .buttonStyle(.link)
                            .help(dir.tildePath)
                        }
                    }
                }
                Spacer()
                if running {
                    Button(role: .destructive) {
                        model.cancel(job)
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .help("Stop downloading. Finished files are kept.")
                } else if job.canResumeMix {
                    Button {
                        model.retry(job)
                    } label: {
                        Label("Resume", systemImage: "play.fill")
                    }
                    .help("Continue identifying the mix from where it stopped.")
                } else if job.retryableCount > 0 {
                    Button {
                        model.retry(job)
                    } label: {
                        Label("Retry \(job.retryableCount)", systemImage: "arrow.clockwise")
                    }
                    .help("Download the failed and cancelled tracks again.")
                }
                if !model.isBusy(job), model.addableJobs.contains(where: { $0.id == job.id }) {
                    Button {
                        model.addSongs(to: job)
                    } label: {
                        Label("Add Songs…", systemImage: "plus")
                    }
                    .help("Paste more links and download them into this folder.")
                }
                if !model.isBusy(job), job.tracks.contains(where: { $0.status == .done }) {
                    if model.isRekordboxInstalled {
                        Button {
                            model.openInRekordbox()
                        } label: {
                            Label("Open in rekordbox", systemImage: "arrow.up.forward.app")
                        }
                        .help(model.isRekordboxConnected
                              ? "Open rekordbox and see how to import this folder with its hot cues."
                              : "Connect rekordbox first, so it can see your Setlist folders.")
                    }
                }
            }

            if let mix = job.mix, mix.phase != .finished || mix.message != nil {
                MixStatusView(mix: mix, running: running)
            }

            // Only while something is happening; a finished job has nothing left to show progress for.
            if running {
                ProgressView(value: Double(finished), total: Double(max(job.tracks.count, 1)))
            }

            if let trashed = model.lastTrashed, trashed.jobID == job.id {
                HStack(spacing: 10) {
                    Image(systemName: "trash").foregroundStyle(.secondary)
                    Text(trashed.summary)
                    Spacer()
                    Button("Undo") { model.restore(trashed) }
                        .controlSize(.small)
                        .help("Put them back (⌘Z). The files come out of the Trash.")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                .transition(.opacity)
            }

            Table(of: TrackRow.self, selection: $selectedTracks, sortOrder: $sortOrder) {
                TableColumn("", value: \.statusRank) { row in
                    // Every row keeps the chevron's space, so all rows line up as in Finder's list view.
                    HStack(spacing: 6) {
                        if row.derived == nil, row.track.derived?.isEmpty == false {
                            DisclosureChevron(isOpen: !collapsed.contains(row.track.id)) { toggleCopies(of: row.track) }
                        } else {
                            Color.clear.frame(width: DisclosureChevron.width, height: 1)
                        }
                        StatusIcon(status: row.status)
                    }
                }
                .width(44)
                TableColumn("#", value: \.index) { row in
                    Text(row.number).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(40)
                // Only a mix has times. Hidden, not zero wide: a zero-wide column still leaves an empty gap.
                // (A column inside `if` needs macOS 14.4.)
                TableColumn("Time", value: \.startOrLast) { row in
                    if row.derived == nil {
                        Text(row.track.start.map(JobStore.timestamp) ?? "").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .width(64)
                .defaultVisibility(job.kind == .youtubeSet ? .visible : .hidden)
                TableColumn("Track", value: \.displayName) { row in
                    // The model is handed over, not read from the environment, which is not always there yet
                    // when AppKit builds a row ("No Observable object of type AppModel found", a crash).
                    TrackNameCell(row: row, job: job, model: model)
                }
                TableColumn("BPM", value: \.bpmOrLast) { row in
                    Text(row.bpmText).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(44)
                TableColumn("Key", value: \.camelotRank) { row in
                    if let key = row.key {
                        KeyBadge(key: key).help(row.derived == nil ? (row.track.keyName ?? key) : KeyBadge.name(of: key))
                    }
                }
                .width(48)
                TableColumn("Cues", value: \.cueCount) { row in
                    if row.derived == nil { CuesCell(track: row.track, findsCues: job.findsCues ?? false) }
                }
                .width(52)
                TableColumn("Match", value: \.confidenceRank) { row in
                    if row.derived == nil { ConfidenceBadge(confidence: row.track.confidence, note: row.track.note) }
                }
                .width(130)
                TableColumn("Source", value: \.sourceLabel) { row in
                    if row.derived == nil, let address = row.track.knownSource, let url = URL(string: address) {
                        Link(row.track.sourceLabel, destination: url)
                            .help("Open \(address)")
                    }
                }
                .width(84)
            } rows: {
                // A downloaded song or a finished stem can be dragged into the mixer window.
                ForEach(rows) { row in
                    TableRow(row).itemProvider { mixProvider(for: row) }
                }
            }
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            // Double-click (the primary action) previews a downloaded song in the mini player.
            .contextMenu(forSelectionType: TrackRow.ID.self) { ids in
                let picked = allRows.filter { ids.contains($0.id) }
                let songs = picked.filter { $0.derived == nil }.map(\.track)
                let copies = picked.filter { $0.derived != nil }
                let files = picked.compactMap { file(of: $0) }
                let withFiles = songs.filter { model.file(of: $0, in: job) != nil }
                if picked.count == 1, let row = picked.first {
                    if !files.isEmpty { Button("Play") { play(row) } }
                    if let track = songs.first {
                        Button("Rename…") {
                            newTrackName = track.displayName
                            renaming = track
                        }
                        .disabled(!model.canEditTracks(of: job))
                    }
                }
                if !files.isEmpty {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(files) }
                }
                if !files.isEmpty {
                    // Songs and stems alike: each goes on a lane of its own in the open mix.
                    Button(files.count == 1 ? "Add to Mixer" : "Add \(files.count) to Mixer") { addToMixer(picked) }
                }
                if !withFiles.isEmpty {
                    Button("Find Hot Cues") { model.findCues(for: Set(withFiles.map(\.id)), in: job) }
                        .disabled(!model.canEditTracks(of: job))
                    Divider()
                    Button("Extract Stems…") { model.extractRequest = (job, withFiles) }
                        .disabled(!model.canEditTracks(of: job))
                    if withFiles.count == 1, let track = withFiles.first {
                        Button("Change Key…") { model.keyRequest = (job, track) }
                            .disabled(!model.canEditTracks(of: job) || track.key == nil)
                            .help(track.key == nil ? "The song's key is not known yet." : "")
                    }
                }
                if !picked.isEmpty {
                    Divider()
                    Button(deleteTitle(songs: songs.count, copies: copies.count), role: .destructive) {
                        model.delete(songs: songs, copies: Set(copies.compactMap(\.derived?.id)), from: job, undoManager: undoManager)
                        selectedTracks.subtract(ids)
                    }
                    .disabled(!model.canEditTracks(of: job))
                }
            } primaryAction: { ids in
                if let row = allRows.first(where: { ids.contains($0.id) }) { play(row) }
            }

            // Space plays the selected song, or pauses and resumes it when it is the one playing.
            .onKeyPress(.space) {
                guard let row = selectedRow else { return .ignored }
                if let file = file(of: row), file == player.fileURL {
                    player.toggle()
                } else {
                    play(row)
                }
                return .handled
            }
            // The arrows move the selection as usual; while a song plays, the row they land on plays next.
            .onKeyPress(keys: [.upArrow, .downArrow]) { _ in
                movedByArrow = true
                // At the top or bottom row nothing moves; forget the key so a later click does not play.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { movedByArrow = false }
                return .ignored
            }
            // Left and right jump through the playing song by 8 bars, one phrase, so each press lands on the
            // next section (intro, build-up, drop). With Shift it is 1 bar, for lining up exactly.
            // With nothing playing they fold and unfold the selected song's stems, as in Finder.
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                guard let playing = player.fileURL else { return foldWithArrow(open: press.key == .rightArrow) }
                let track = allRows.first { file(of: $0) == playing }?.track ?? selectedRow?.track
                let length = (track ?? Track(index: 0, query: "")).seconds(forBars: press.modifiers.contains(.shift) ? 1 : 8)
                let target = player.currentTime + (press.key == .rightArrow ? length : -length)
                player.seek(to: min(target, max(0, player.duration - 1)))
                return .handled
            }
            .onChange(of: selectedTracks) { _, _ in
                guard movedByArrow else { return }
                movedByArrow = false
                if player.isPlaying, let row = selectedRow, file(of: row) != nil { play(row) }
            }
        }
        .padding(20)
        // A text field keeps focus when you click bare window background, so end the edit here.
        .contentShape(Rectangle())
        .onTapGesture { titleFocused = false }
        .navigationTitle(job.name)
        .searchable(text: $searchText, isPresented: $searching, prompt: "Find a song")
        // A song the search hides is no longer selected, so Space and Delete only act on what is on screen.
        .onChange(of: searchText) { _, _ in selectedTracks.formIntersection(shownTracks.map(\.id)) }
        // Command-F puts the cursor in the search field, as in other Mac apps.
        .background {
            Button("Find") { searching = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            // ⌘⌫ moves the selected songs and copies to the macOS Trash, as in Finder; ⌘Z puts them back.
            // A shortcut, not `onKeyPress`: a key pressed with ⌘ goes to the window's shortcuts and never
            // reaches the table. Off while a text field is being typed in, where ⌘⌫ deletes to the line start.
            Button("Move to Trash") { deleteSelected() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(selectedTracks.isEmpty || titleFocused || searching || renaming != nil || !model.canEditTracks(of: job))
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .alert("Rename Song", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { track in
            TextField("Artist - Title", text: $newTrackName)
            Button("Rename") { model.requestRename(.track(track, job, newTrackName)) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Write it as Artist - Title. The file is renamed to match.")
        }
        .onAppear { title = job.name }
        .onChange(of: job.name) { _, new in if !titleFocused { title = new } }
    }

    private static let titleInset: CGFloat = 6

    /// The songs that match what is typed in the search field: every word must be in the song's name,
    /// its BPM, key or source, in any order, ignoring capitals and accents. All songs when it is empty.
    private var shownTracks: [Track] {
        let words = searchText.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return job.tracks }
        return job.tracks.filter { track in
            let text = [track.displayName, track.bpm.map(String.init) ?? "", track.key ?? "", track.sourceLabel].joined(separator: " ")
            return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    /// The songs shown, sorted as the table asks, each followed by its stems and key copies unless it is folded.
    /// Songs are sorted first, so a copy always stays right under its song.
    private var rows: [TrackRow] {
        shownTracks.map { TrackRow(track: $0, derived: nil) }
            .sorted(using: sortOrder)
            .flatMap { song in
                let copies = collapsed.contains(song.track.id) ? [] : (song.track.derived ?? [])
                return [song] + copies.map { TrackRow(track: song.track, derived: $0) }
            }
    }

    /// Folds or unfolds a song's stems and copies. A copy that folds away is no longer selected, so
    /// ⌘⌫ never deletes something that is not on screen.
    private func toggleCopies(of track: Track) {
        if collapsed.remove(track.id) == nil {
            collapsed.insert(track.id)
            selectedTracks.subtract((track.derived ?? []).map(\.id))
        }
    }

    /// Left and right arrows with nothing playing: fold or unfold the selected song. Left on a copy goes to its song.
    private func foldWithArrow(open: Bool) -> KeyPress.Result {
        guard let row = selectedRow else { return .ignored }
        if let _ = row.derived {
            guard !open else { return .ignored }
            selectedTracks = [row.track.id]
            return .handled
        }
        guard row.track.derived?.isEmpty == false, collapsed.contains(row.track.id) == open else { return .ignored }
        toggleCopies(of: row.track)
        return .handled
    }

    /// Puts the songs and stems on lanes of their own in the mix open in the mixer window (a new one when
    /// there is none), one after another from bar 0, and brings the mixer window forward.
    private func addToMixer(_ rows: [TrackRow]) {
        var mix = model.openMix ?? model.newMix()
        // Each song starts where the one before it ends; the song and its stems share that start, so they
        // line up. The rows come in table order: a song, then its stems.
        var bar = 0.0
        var song: UUID?
        var songBars = 0.0
        for row in rows {
            if row.track.id != song {
                bar += songBars
                song = row.track.id
                songBars = 0
            }
            let item = AppModel.MixItem(jobID: job.id, trackID: row.track.id, derivedID: row.derived?.id)
            guard let source = model.source(of: item), let clip = model.wholeClip(item, at: bar) else { continue }
            if mix.lanes.allSatisfy(\.clips.isEmpty), mix.bpm == nil {
                mix.bpm = source.bpm
                mix.key = source.key
            }
            var stem: StemKind?
            if case let .stem(kind) = source.derived?.kind { stem = kind }
            var lane = MixLane(name: source.derived?.kind.displayName ?? source.track.displayName, kind: stem)
            lane.clips = [clip]
            mix.lanes.append(lane)
            songBars = max(songBars, (clip.length / model.rate(of: clip, in: mix) / mix.barLength).rounded())
        }
        model.saveMix(mix)
        openWindow(id: MixerView.windowID)
    }

    /// What a row carries when dragged into the mixer: nothing for a song or stem without its file yet.
    private func mixProvider(for row: TrackRow) -> NSItemProvider? {
        let item = AppModel.MixItem(jobID: job.id, trackID: row.track.id, derivedID: row.derived?.id)
        guard model.source(of: item) != nil else { return nil }
        let provider = NSItemProvider()
        provider.register(item)
        return provider
    }

    private func deleteSelected() {
        guard model.canEditTracks(of: job) else { return }
        let picked = allRows.filter { selectedTracks.contains($0.id) }
        guard !picked.isEmpty else { return }
        model.delete(songs: picked.filter { $0.derived == nil }.map(\.track), copies: Set(picked.compactMap(\.derived?.id)),
                     from: job, undoManager: undoManager)
        selectedTracks.removeAll()
    }

    /// Every row, songs and their copies.
    private var allRows: [TrackRow] { rows }

    /// The one selected row, when exactly one is selected.
    private var selectedRow: TrackRow? {
        guard selectedTracks.count == 1, let id = selectedTracks.first else { return nil }
        return allRows.first { $0.id == id }
    }

    private func file(of row: TrackRow) -> URL? {
        if let derived = row.derived { return model.file(of: derived, in: job) }
        return model.file(of: row.track, in: job)
    }

    /// The menu says where the files go, like Finder's: the macOS Trash, from where ⌘Z brings them back.
    private func deleteTitle(songs: Int, copies: Int) -> String {
        switch (songs, copies) {
        case (1, 0), (0, 1): "Move to Trash"
        case (_, 0): "Move \(songs) Songs to Trash"
        case (0, _): "Move \(copies) Stems to Trash"
        default: "Move \(songs + copies) Items to Trash"
        }
    }

    private func play(_ row: TrackRow) {
        guard let file = file(of: row) else {
            if row.track.status == .done { model.errorMessage = "The file for “\(row.displayName)” is no longer in the job folder." }
            return
        }
        do {
            try player.play(file, title: file.deletingPathExtension().lastPathComponent)
        } catch {
            model.errorMessage = "Could not play “\(row.displayName)”: \(error.localizedDescription)"
        }
    }

    /// Saves the typed title. An empty one is not a name, so the old one comes back.
    private func commitTitle() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != job.name { model.requestRename(.job(job, trimmed)) }
        // The store may have adjusted the name, or refused it.
        title = model.job(id: job.id)?.name ?? job.name
    }

    private var summary: String {
        var parts = ["\(done) of \(job.tracks.count) downloaded"]
        if failed > 0 { parts.append("\(failed) failed") }
        if cancelled > 0 { parts.append("\(cancelled) cancelled") }
        return parts.joined(separator: " · ")
    }
}

/// Pick a new name format for the files one job has already downloaded.
struct RenameFilesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let job: Job
    @State private var format = FileNameFormat.standard

    private var fileCount: Int { job.tracks.filter { $0.status == .done }.count }
    private var current: FileNameFormat { job.fileNameFormat ?? .standard }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                FileNameSettings(format: $format, title: "Rename the files in “\(job.name)”",
                                 note: "Only this folder changes; other jobs and new downloads keep the format from Settings.")
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(fileCount == 1 ? "Rename 1 File" : "Rename \(fileCount) Files") {
                    model.requestRename(.files(job, format))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(format == current)
            }
            .padding(16)
        }
        .frame(width: 500)
        .onAppear { format = current }
    }
}

/// What is happening to the mix itself: its audio download, how far Shazam has listened, and why it stopped.
struct MixStatusView: View {
    let mix: MixState
    let running: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: mix.phase == .downloadingAudio ? "arrow.down.circle" : "waveform")
                    .foregroundStyle(.secondary)
                Text(headline)
                Spacer()
                Text(detail)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            if mix.phase != .finished {
                if let progress, progress > 0 || !running {
                    ProgressView(value: progress)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
            }
            if let message = mix.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .lineLimit(4)
                    .textSelection(.enabled)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private var progress: Double? {
        switch mix.phase {
        case .downloadingAudio: mix.audioProgress
        case .identifying: mix.identifyProgress
        case .finished: 1
        }
    }

    private var headline: String {
        switch mix.phase {
        case .downloadingAudio:
            running ? "Downloading the mix audio" : "Mix audio not downloaded yet"
        case .identifying:
            running ? "Listening to \(MixState.fileName) with Shazam" : "Paused. \(MixState.fileName) is saved in the job folder"
        case .finished:
            "Finished listening to the mix"
        }
    }

    private var detail: String {
        switch mix.phase {
        case .downloadingAudio:
            return mix.audioProgress.map { "\(Int($0 * 100))%" } ?? ""
        case .identifying, .finished:
            guard let duration = mix.duration, let progress = mix.identifyProgress else { return "" }
            return "\(JobStore.timestamp(duration * progress)) of \(JobStore.timestamp(duration))"
        }
    }
}

/// A line of the songs table: a song, or one of its stems or key copies right under it.
struct TrackRow: Identifiable {
    let track: Track
    let derived: DerivedFile?

    var id: UUID { derived?.id ?? track.id }
    var displayName: String { derived.map { track.displayName + $0.kind.suffix } ?? track.displayName }
    /// "19" for a song; "19.V", "19.D", "19.B", "19.O" for its stems and "19.K" for a key copy.
    var number: String {
        let song = String(format: "%02d", track.index)
        return derived.map { song + "." + $0.kind.letter } ?? song
    }
    /// A copy's state in the same marks a song uses: working, done or failed.
    var status: TrackStatus {
        guard let derived else { return track.status }
        switch derived.status {
        case .working: return .analyzing
        case .done: return .done
        case .failed: return .failed
        }
    }
    var bpm: Int? { derived.map { $0.bpm ?? track.bpm } ?? track.bpm }
    var bpmText: String { bpm.map { String($0) } ?? "" }
    var key: String? { derived.map { $0.key ?? track.key } ?? track.key }
    // Sort keys: a copy sorts with its song.
    var statusRank: String { track.statusRank }
    var index: Int { track.index }
    var startOrLast: Double { track.startOrLast }
    var bpmOrLast: Int { track.bpmOrLast }
    var camelotRank: Int { track.camelotRank }
    var cueCount: Int { track.cueCount }
    var confidenceRank: String { track.confidence.rawValue }
    var sourceLabel: String { track.sourceLabel }
}

extension DerivedKind {
    var icon: String {
        switch self {
        case .stem(.vocals): "music.mic"
        case .stem(.drums): "circle.grid.cross"
        case .stem(.bass): "waveform.path"
        case .stem(.other): "pianokeys"
        case .key: "tuningfork"
        }
    }

    /// What making it is called while it runs: "Extracting" for a stem, "Changing key" for a key copy.
    var workingName: String {
        switch self {
        case .stem: "Extracting"
        case .key: "Changing key"
        }
    }

    /// The letter after the song's number in the # column.
    var letter: String {
        switch self {
        case let .stem(kind): String(kind.displayName.prefix(1))
        case .key: "K"
        }
    }
}

/// The Track column: the song's name and what is happening to it, or a copy's kind and state.
private struct TrackNameCell: View {
    let row: TrackRow
    let job: Job
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let derived = row.derived {
                // Named like its file, "Artist - Title [Vocals]", so it reads as a song of its own.
                Text(row.displayName).lineLimit(1)
                if derived.status == .working {
                    // "30%" while it is made; nothing yet while it waits for the work queued before it.
                    ActivityLine(text: derived.note.map { "\(derived.kind.workingName) \($0)" }
                                 ?? (model.currentDerived?.trackID == row.track.id ? "Starting" : "Waiting"))
                } else if let note = derived.note, !note.isEmpty {
                    Text(note).font(.caption).foregroundStyle(derived.status == .failed ? .red : .secondary).lineLimit(1)
                } else if derived.status == .done, model.file(of: derived, in: job) == nil {
                    Text("The file is no longer in the folder.").font(.caption).foregroundStyle(.orange).lineLimit(1)
                }
            } else {
                let track = row.track
                Text(track.displayName).lineLimit(1)
                if let activity = track.activity, track.status.isActive || model.isBusy(job) {
                    ActivityLine(text: activity)
                } else if track.status == .done, model.file(of: track, in: job) == nil {
                    Text("The file is no longer in the folder (deleted, moved or renamed outside the app).")
                        .font(.caption).foregroundStyle(.orange).lineLimit(1)
                } else if let note = track.note, !note.isEmpty {
                    Text(note).font(.caption).foregroundStyle(track.status == .failed ? .red : .secondary).lineLimit(1)
                }
            }
        }
    }
}

/// What a row is doing, under its name. When the text ends in a percentage ("Downloading 45%",
/// "Extracting stems · Vocals 30%") it gets a bar showing how far along it is; otherwise a spinner.
struct ActivityLine: View {
    let text: String

    /// "Downloading 45%" → ("Downloading", 0.45); "Finding hot cues" → ("Finding hot cues", nil).
    static func split(_ text: String) -> (label: String, fraction: Double?) {
        guard text.hasSuffix("%") else { return (text, nil) }
        // The number is the last word ("45%"), or the whole text ("30%").
        let space = text.lastIndex(of: " ")
        let number = text[(space.map { text.index(after: $0) } ?? text.startIndex)...].dropLast()
        guard let percent = Double(number) else { return (text, nil) }
        let label = space.map { String(text[..<$0]) } ?? ""
        return (label, min(max(percent / 100, 0), 1))
    }

    var body: some View {
        let parts = Self.split(text)
        HStack(spacing: 6) {
            if let fraction = parts.fraction {
                if !parts.label.isEmpty { Text(parts.label).lineLimit(1) }
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .frame(width: 90)
                Text("\(Int((fraction * 100).rounded()))%").monospacedDigit()
            } else {
                ProgressView().controlSize(.mini)
                Text(parts.label + "…").lineLimit(1)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// The chevron that folds a song's stems and copies, like the one in Finder's list view.
private struct DisclosureChevron: View {
    static let width: CGFloat = 12
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .frame(width: Self.width, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isOpen ? "Hide the stems and copies" : "Show the stems and copies")
        .accessibilityLabel(isOpen ? "Collapse" : "Expand")
    }
}

/// Values the table sorts by. Tracks that have no value yet sort after those that do.
extension Track {
    var statusRank: String { status.rawValue }
    var cueCount: Int { cues?.count ?? 0 }
    /// The site a song was downloaded from, by name. Empty when it is not known.
    var sourceLabel: String {
        guard let knownSource, let host = URL(string: knownSource)?.host?.lowercased() else { return "" }
        if host.hasSuffix("youtube.com") || host.hasSuffix("youtu.be") { return "YouTube" }
        if host.hasSuffix("soundcloud.com") { return "SoundCloud" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
    var startOrLast: Double { start ?? .greatestFiniteMagnitude }
    var bpmOrLast: Int { bpm ?? .max }
    /// Camelot codes in wheel order: 1A, 1B, 2A … 12B.
    var camelotRank: Int {
        guard let key, let number = Int(key.prefix { $0.isNumber }) else { return .max }
        return number * 2 + (key.hasSuffix("B") ? 1 : 0)
    }
}

struct StatusIcon: View {
    let status: TrackStatus

    var body: some View {
        switch status {
        case .pending: Image(systemName: "clock").foregroundStyle(.secondary)
        case .searching: Image(systemName: "magnifyingglass").foregroundStyle(.blue)
        case .downloading: Image(systemName: "arrow.down.circle").foregroundStyle(.blue)
        case .analyzing: Image(systemName: "waveform").foregroundStyle(.purple)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .skipped: Image(systemName: "minus.circle").foregroundStyle(.secondary)
        case .cancelled: Image(systemName: "slash.circle").foregroundStyle(.secondary)
        }
    }
}

/// Camelot wheel hues: 1 is red-pink, going round to 12.
enum CamelotColor {
    static func color(for camelot: String) -> Color {
        let digits = camelot.prefix { $0.isNumber }
        guard let n = Int(digits), (1...12).contains(n) else { return .gray }
        return Color(hue: Double(n - 1) / 12, saturation: 0.75, brightness: 0.9)
    }
}

/// The Cues column: a spinner while cues are being found, then how many there are.
private struct CuesCell: View {
    let track: Track
    /// Whether the job's downloads find cues, so a song being analysed shows a spinner here.
    let findsCues: Bool

    var body: some View {
        if track.activity == AppModel.findingCuesActivity || (track.status == .analyzing && findsCues) {
            ProgressView().controlSize(.mini)
        } else if let cues = track.cues, !cues.isEmpty {
            Label("\(cues.count)", systemImage: "diamond.fill")
                .labelStyle(.titleAndIcon)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .help(cues.sorted { $0.slot < $1.slot }
                    .map { "\(CuePattern.letter($0.slot))  \($0.name)  \(JobStore.timestamp($0.seconds))" }
                    .joined(separator: "\n"))
        }
    }
}
