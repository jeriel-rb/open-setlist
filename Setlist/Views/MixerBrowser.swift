import SetlistCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A song or stem dragged from the mixer's browser.
    static let setlistMixItem = UTType(exportedAs: "com.roundbytes.setlist.mix-item")
}

extension AppModel.MixItem: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .setlistMixItem)
    }
}

/// The mixer's library: every folder, its songs and their stems, to drag into a lane (or double-click to
/// put on a new lane at the playhead). A search narrows it down.
struct MixerBrowser: View {
    @Environment(AppModel.self) private var model
    /// The mixer's typing focus: its shortcuts stand down while the search is typed in.
    var focus: FocusState<MixerView.MixerField?>.Binding
    /// Double-click: add it at the playhead.
    let onAdd: (AppModel.MixItem) -> Void
    @State private var search = ""
    @State private var openFolders = Set<UUID>()
    @State private var openSongs = Set<UUID>()

    private var words: [String] { search.split(whereSeparator: \.isWhitespace).map(String.init) }

    private func matches(_ track: Track) -> Bool {
        let text = [track.displayName, track.key ?? "", track.bpm.map(String.init) ?? ""].joined(separator: " ")
        return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// Folders with something that can be played, and the songs in them that match the search.
    private var folders: [(job: Job, songs: [Track])] {
        model.jobs.compactMap { job in
            let songs = job.tracks.filter { $0.status == .done && model.file(of: $0, in: job) != nil && matches($0) }
            return songs.isEmpty ? nil : (job, songs)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Find a song", text: $search)
                .textFieldStyle(.roundedBorder)
                .focused(focus, equals: .search)
                .padding(8)
            Divider()
            if folders.isEmpty {
                ContentUnavailableView(search.isEmpty ? "No songs yet" : "No matches",
                                       systemImage: "music.note.list",
                                       description: Text(search.isEmpty ? "Downloaded songs show up here." : "Try fewer words."))
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(folders, id: \.job.id) { folder in
                        DisclosureGroup(isExpanded: binding(folder.job.id, in: $openFolders, default: !words.isEmpty)) {
                            ForEach(folder.songs) { song in songRow(song, in: folder.job) }
                        } label: {
                            Label { Text(folder.job.name).lineLimit(1) } icon: { JobIcon(name: folder.job.displayIcon) }
                                .font(.callout.weight(.medium))
                        }
                    }
                }
                .listStyle(.sidebar)
            }
            Divider()
            Text("Drag a song or stem into a lane.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(8)
        }
    }

    @ViewBuilder
    private func songRow(_ song: Track, in job: Job) -> some View {
        let stems = (song.derived ?? []).filter { $0.status == .done && model.file(of: $0, in: job) != nil }
        let item = AppModel.MixItem(jobID: job.id, trackID: song.id, derivedID: nil)
        if stems.isEmpty {
            row(name: song.displayName, key: song.key, bpm: song.bpm, icon: "music.note", item: item)
        } else {
            DisclosureGroup(isExpanded: binding(song.id, in: $openSongs, default: false)) {
                ForEach(stems) { stem in
                    row(name: stem.kind.displayName, key: stem.key ?? song.key, bpm: stem.bpm ?? song.bpm, icon: stem.kind.icon,
                        item: AppModel.MixItem(jobID: job.id, trackID: song.id, derivedID: stem.id))
                }
            } label: {
                row(name: song.displayName, key: song.key, bpm: song.bpm, icon: "music.note", item: item)
            }
        }
    }

    private func row(name: String, key: String?, bpm: Int?, icon: String, item: AppModel.MixItem) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 16)
            Text(name).lineLimit(1)
            Spacer(minLength: 4)
            if let bpm { Text("\(bpm)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            if let key { KeyBadge(key: key) }
        }
        .contentShape(Rectangle())
        .draggable(item) {
            Label(name, systemImage: icon)
                .padding(6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        }
        .onTapGesture(count: 2) { onAdd(item) }
        .help("Drag into a lane, or double-click to add it at the playhead on a new lane.")
    }

    /// Open or closed; while searching, everything starts open so the matches show.
    private func binding(_ id: UUID, in set: Binding<Set<UUID>>, default open: Bool) -> Binding<Bool> {
        Binding(get: { set.wrappedValue.contains(id) != open },
                set: { isOpen in if isOpen != open { set.wrappedValue.insert(id) } else { set.wrappedValue.remove(id) } })
    }
}
