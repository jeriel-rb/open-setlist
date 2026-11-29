import SwiftUI
import SetlistCore

/// Editable list of tracks before a download starts.
struct TrackTableView: View {
    @Binding var tracks: [Track]
    /// Shows the timestamp and match-confidence columns (YouTube Set).
    var detailed: Bool
    /// Which rules the rows are checked against; rows that break one get a warning mark.
    var context: DraftValidation.Context = .text

    private var problems: [Track.ID: String] {
        let found = DraftValidation.problems(in: tracks.map(\.query), context: context)
        return Dictionary(uniqueKeysWithValues: zip(tracks, found).compactMap { track, problem in problem.map { (track.id, $0) } })
    }

    @State private var selection = Set<Track.ID>()

    var body: some View {
        VStack(spacing: 6) {
            if detailed {
                Table($tracks, selection: $selection) {
                    indexColumn
                    TableColumn("Time") { $track in
                        Text(track.start.map(JobStore.timestamp) ?? "")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(64)
                    queryColumn
                    TableColumn("Match") { $track in
                        ConfidenceBadge(confidence: track.confidence, note: track.note)
                    }
                    .width(130)
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
            } else {
                Table($tracks, selection: $selection) {
                    indexColumn
                    queryColumn
                }
                .tableStyle(.inset(alternatesRowBackgrounds: true))
            }

            HStack {
                // ⌘⌫ and Delete remove the selected rows, like the minus button.
                Button("Remove Selected Rows") { removeSelected() }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
                    .disabled(selection.isEmpty)
                ControlGroup {
                    Button {
                        let next = (tracks.map(\.index).max() ?? 0) + 1
                        tracks.append(Track(index: next, query: ""))
                    } label: {
                        Image(systemName: "plus").frame(width: 14, height: 14)
                    }
                    .help("Add a row")
                    Button {
                        removeSelected()
                    } label: {
                        Image(systemName: "minus").frame(width: 14, height: 14)
                    }
                    .disabled(selection.isEmpty)
                    .help("Remove selected rows")
                }
                .fixedSize()
                Spacer()
            }
            .controlSize(.small)
        }
        .onDeleteCommand { removeSelected() }
    }

    private func removeSelected() {
        guard !selection.isEmpty else { return }
        tracks.removeAll { selection.contains($0.id) }
        selection.removeAll()
        for i in tracks.indices { tracks[i].index = i + 1 }
    }

    private var indexColumn: TableColumn<Binding<Track>, Never, Text, Text> {
        TableColumn("#") { (track: Binding<Track>) in
            Text(String(format: "%02d", track.wrappedValue.index))
        }
        .width(32)
    }

    private var queryColumn: TableColumn<Binding<Track>, Never, QueryCell, Text> {
        let problems = problems
        return TableColumn("Artist - Title") { (track: Binding<Track>) in
            QueryCell(track: track, problem: problems[track.wrappedValue.id])
        }
    }
}

private struct QueryCell: View {
    @Binding var track: Track
    /// Why this row will be skipped, when it will be.
    var problem: String?

    var body: some View {
        HStack(spacing: 6) {
            if TrackParser.isURL(track.query), track.songName != nil {
                // A link whose song is known: the name is what the file will be called, and can be corrected.
                TextField("Artist - Title", text: Binding(get: { track.songName ?? "" }, set: { track.songName = $0 }))
                    .textFieldStyle(.plain)
                    .help(track.query)
            } else {
                TextField("Artist - Title", text: $track.query)
                    .textFieldStyle(.plain)
                    .onChange(of: track.query) { _, new in
                        if track.confidence == .low, !new.isEmpty { track.confidence = .high }
                    }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .help(problem + " This line will be skipped.")
            }
        }
    }
}

struct ConfidenceBadge: View {
    let confidence: Confidence
    var note: String?

    var body: some View {
        Text(label)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
            .help(confidence.explanation)
    }

    private var label: String {
        switch confidence {
        case .high: "High"
        case .medium: "Original only"
        case .low: "Not found"
        case .fromText: "Posted tracklist"
        }
    }

    private var color: Color {
        switch confidence {
        case .high: .green
        case .medium: .orange
        case .low: .gray
        case .fromText: .blue
        }
    }
}
