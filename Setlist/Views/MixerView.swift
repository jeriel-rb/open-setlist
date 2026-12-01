import SetlistCore
import SwiftUI

/// The mixer, for the whole library: a browser of every folder's songs and stems on the left, lanes of
/// clips on the right. Everything plays at the mix's tempo and key, on its bar grid, like a DAW's
/// arrangement. A song clip can be split into stems right here.
struct MixerView: View {
    @Environment(AppModel.self) var model
    @Environment(Player.self) var player
    @Environment(\.undoManager) var undoManager
    @State var engine = MixEngine()
    @State var selectedClip: UUID?
    @State var clipboard: MixClip?
    @State var peaks: [String: [Float]] = [:]
    @State var exporting = false
    @State var exportName = ""
    @State var renamingMix = false
    @State var newMixName = ""
    @State var failure: String?
    @State var scrubbing: Double?
    /// A song clip whose stems have to be made before it can be split.
    @State var askSeparate: MixClip?
    /// The text field being typed in. The editing shortcuts (⌫, ⌘C, ⌘V, Space…) are window-wide, so they
    /// stand down while it is set; otherwise a backspace in the search would delete the selected clip.
    @FocusState var typing: MixerField?

    enum MixerField { case search, bpm }

    var mix: Mix? { model.openMix }

    var body: some View {
        HSplitView {
            MixerBrowser(focus: $typing) { item in add(item, toLane: nil, atBar: playheadBar) }
                // Kept narrow: with the sidebar and the lanes' header this sets the window's minimum
                // (ContentView's 1260 for the mixer).
                .frame(minWidth: 220, idealWidth: 260, maxWidth: 300)
            Group {
                if let mix {
                    content(mix)
                } else {
                    ContentUnavailableView {
                        Label("No mix yet", systemImage: "slider.horizontal.3")
                    } description: {
                        Text("Drag songs or stems from any folder onto the timeline. Each is stretched to the mix's tempo and shifted to its key.")
                    } actions: {
                        Button("New Mix") { model.newMix() }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .frame(minWidth: 560, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Mixer")
        .onAppear { reload() }
        .onDisappear { engine.stop() }
        .onChange(of: model.openMixID) { _, _ in
            selectedClip = nil
            reload()
        }
        // A text field keeps focus when you click elsewhere; picking a clip ends the typing, so the
        // shortcuts act on the clip again.
        .onChange(of: selectedClip) { _, clip in if clip != nil { typing = nil } }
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
            // No `fixedSize` here: in a split view's detail it makes the detail ask for a huge height
            // (see CLAUDE.md). The priority gives the text its lines before the lanes take the rest.
            Text("Drag songs or stems from the left into a lane, or onto the empty row to start a new one. Drag a clip to move it, its edges to trim. Right-click a song clip → Separate Stems. ⌘E splits at the playhead, ⌘D duplicates, ⌘C/⌘V copy and paste, ⌫ deletes, ⌘Z undoes. Hold ⌥ to drag off the grid.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .layoutPriority(1)
        }
        .padding(16)
        .background(shortcuts(mix: mix, grid: grid))
    }
}
