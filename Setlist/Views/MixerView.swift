import SetlistCore
import SwiftUI

/// The mixer, for the whole library, in a window of its own: lanes of clips, each a song or stem from any
/// folder. Songs and stems come in by dragging them from a folder's table in the main window, or with
/// right-click → Add to Mixer, which adds to the mix open here. Everything plays at the mix's tempo and
/// key, on its bar grid, like a DAW's arrangement. A song clip can be split into stems right here.
struct MixerView: View {
    static let windowID = "mixer"

    @Environment(AppModel.self) var model
    @Environment(Player.self) var player
    @Environment(\.undoManager) var undoManager
    @State var engine = MixEngine()
    @State var selectedClip: UUID?
    @State var clipboard: MixClip?
    @State var peaks: [String: [WaveColumn]] = [:]
    @State var exporting = false
    @State var exportName = ""
    @State var renamingMix = false
    @State var newMixName = ""
    @State var failure: String?
    @State var scrubbing: Double?
    /// A song clip whose stems have to be made before it can be split.
    @State var askSeparate: MixClip?
    /// True while the tempo field is typed in. The editing shortcuts (⌫, ⌘C, ⌘V, Space…) are key
    /// equivalents of the window, so they stand down meanwhile; otherwise a backspace in the field would
    /// delete the selected clip.
    @FocusState var typingTempo: Bool
    @State private var emptyTargeted = false

    var mix: Mix? { model.openMix }

    var body: some View {
        Group {
            if let mix {
                content(mix)
            } else {
                // Dropping a song here starts the first mix.
                ContentUnavailableView {
                    Label("No mix yet", systemImage: "slider.horizontal.3")
                } description: {
                    Text("Drag songs or stems here from a folder in the main window, or right-click them there → Add to Mixer. Each is stretched to the mix's tempo and shifted to its key.")
                } actions: {
                    Button("New Mix") { model.newMix() }.buttonStyle(.borderedProminent)
                }
                .background(emptyTargeted ? Color.accentColor.opacity(0.08) : .clear)
                .dropDestination(for: AppModel.MixItem.self) { items, _ in
                    for item in items { add(item, toLane: nil, atBar: 0) }
                    return !items.isEmpty
                } isTargeted: { emptyTargeted = $0 }
            }
        }
        // The lanes' header (mix, tempo, key, Export) needs about this much; the window cannot go narrower.
        .frame(minWidth: 760, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .navigationTitle(mix.map { "Mixer — \($0.name)" } ?? "Mixer")
        .onAppear {
            reload()
            #if DEBUG
            // `-debugSelectClip YES` selects the first clip, for pictures of the clip line.
            if UserDefaults.standard.bool(forKey: "debugSelectClip") { selectedClip = mix?.lanes.first?.clips.first?.id }
            #endif
        }
        .onDisappear { engine.stop() }
        .onChange(of: model.openMixID) { _, _ in
            selectedClip = nil
            reload()
        }
        // A text field keeps focus when you click elsewhere; picking a clip ends the typing, so the
        // shortcuts act on the clip again.
        .onChange(of: selectedClip) { _, clip in if clip != nil { typingTempo = false } }
        .onChange(of: mix.map(engineInputs)) { _, _ in reload(keepPlaying: true) }
        .alert("Export the mix", isPresented: $exporting) {
            TextField("Name", text: $exportName)
            Button("Export") { export() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A new MP3 with this name goes into the Mixes folder, with BPM, key and hot cues.")
        }
        .alert("Rename Mix", isPresented: $renamingMix) {
            TextField("Name", text: $newMixName)
            Button("Rename") { rename() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Separate Stems", isPresented: Binding(get: { askSeparate != nil }, set: { if !$0 { askSeparate = nil } }),
               presenting: askSeparate) { clip in
            Button("Make Stems") { separate(clip, confirmed: true) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This song has no stems yet. They are made in the background (a few minutes, see its folder), then the song is split onto four new lanes and muted.")
        }
    }

    // MARK: Layout

    private func content(_ mix: Mix) -> some View {
        let grid = model.mixGrid(for: mix)
        return VStack(alignment: .leading, spacing: 12) {
            header(mix)
            // Like Ableton's clip view, in one line: the selected clip's own tempo and key.
            if let id = selectedClip, let clip = clip(id), let source = model.source(of: clip) {
                clipBar(clip, source: source, mix: mix)
            }
            transport
            ScrollView(.vertical) {
                VStack(spacing: 8) {
                    ForEach(mix.lanes) { lane in
                        laneRow(lane, mix: mix, grid: grid)
                    }
                    newLaneDropZone(mix: mix, grid: grid)
                }
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            // No `fixedSize` here (see CLAUDE.md); the priority gives the text its lines before the lanes
            // take the rest.
            Text("Drag songs or stems here from a folder in the main window: into a lane, or onto the empty row for a lane of their own. Drag a clip to move it, its edges to trim. Right-click a song clip → Separate Stems. ⌘E splits at the playhead, ⌘D duplicates, ⌘C/⌘V copy and paste, ⌫ deletes, ⌘Z undoes. Hold ⌥ to drag off the grid.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .layoutPriority(1)
        }
        .padding(16)
        .background(shortcuts(mix: mix, grid: grid))
    }
}
