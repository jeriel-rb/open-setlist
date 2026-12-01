import SetlistCore
import SwiftUI

/// The mixer, for the whole library, in a window of its own, laid out like Audacity 4: a toolbar, a time
/// ruler with a playhead you can drag, tracks on the left and their clips on a timeline you can zoom.
/// Songs and stems come in by dragging them from a folder's table in the main window, or with right-click
/// → Add to Mixer, which adds to the mix open here. Everything plays at the mix's tempo and key, on its bar
/// grid. A song clip can be split into stems right here.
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
    /// The playhead while it is being dragged; the engine moves there when the drag ends.
    @State var scrubbing: Double?
    /// A song clip whose stems have to be made before it can be split.
    @State var askSeparate: MixClip?
    /// True while the tempo field is typed in. The editing shortcuts (⌫, ⌘C, ⌘V, Space…) are key
    /// equivalents of the window, so they stand down meanwhile; otherwise a backspace in the field would
    /// delete the selected clip.
    @FocusState var typingTempo: Bool
    /// Points per second of the timeline; nil fits the whole mix in the window.
    @State var zoom: Double?
    @State var snap = MixerSnap()
    /// How wide the timeline's visible part is, for fitting the mix into it.
    @State var timelineWidth: CGFloat = 700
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
                .background(emptyTargeted ? Color.white.opacity(0.06) : .clear)
                .dropDestination(for: AppModel.MixItem.self) { items, _ in
                    for item in items { add(item, toLane: nil, atBar: 0) }
                    return !items.isEmpty
                } isTargeted: { emptyTargeted = $0 }
            }
        }
        .frame(minWidth: 760, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .background(MixerStyle.background)
        // Dark, like Audacity, whatever the rest of the app is set to, on this window only
        // (`preferredColorScheme` would turn every window dark): the views are told so, and the window's
        // own appearance, for its title bar, is set to dark.
        .environment(\.colorScheme, .dark)
        .background(DarkWindow())
        .navigationTitle(mix.map { "Mixer — \($0.name)" } ?? "Mixer")
        .onAppear {
            reload()
            #if DEBUG
            // `-debugSelectClip YES` selects the first clip, for pictures of the clip line.
            if UserDefaults.standard.bool(forKey: "debugSelectClip") { selectedClip = mix?.lanes.first?.clips.first?.id }
            // `-debugSeparate YES` runs Separate Stems on the first song clip without stems, to watch its lanes fill.
            if UserDefaults.standard.bool(forKey: "debugSeparate"), let mix,
               let song = mix.lanes.flatMap(\.clips).first(where: { $0.derivedID == nil && model.separation(for: $0) == .afterExtracting }) {
                model.separate(clipID: song.id, in: mix.id)
            }
            #endif
        }
        .onDisappear { engine.stop() }
        .onChange(of: model.openMixID) { _, _ in
            selectedClip = nil
            zoom = nil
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
            Text("This song has no stems yet. Four stem tracks appear under it now and fill in as the stems are made (a few minutes); then the song is muted.")
        }
    }

    // MARK: Layout

    private func content(_ mix: Mix) -> some View {
        let grid = model.mixGrid(for: mix)
        return VStack(spacing: 0) {
            mixBar(mix)
            Divider()
            toolbar(grid: grid)
            if let id = selectedClip, let clip = clip(id), let source = model.source(of: clip) {
                Divider()
                clipBar(clip, source: source, mix: mix)
            }
            Divider()
            arrangement(mix, grid: grid)
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Drag songs or stems in from a folder · click a waveform to move the playhead · drag a clip's title to move it, its edges to trim · ⌘B cuts at the playhead · right-click a song → Separate Stems")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MixerStyle.panel)
        }
        .background(shortcuts(mix: mix, grid: grid))
    }

    /// Track headers on the left; the ruler and the lanes on the right, scrolling sideways together when
    /// zoomed in, with the playhead over all of them.
    private func arrangement(_ mix: Mix, grid: MixEngine.Grid) -> some View {
        GeometryReader { geo in
            let visible = max(200, geo.size.width - MixerStyle.trackColumn)
            let scale = TimelineScale(pointsPerSecond: pointsPerSecond(visibleWidth: visible, duration: grid.duration),
                                      barLength: mix.barLength)
            let contentWidth = max(visible, scale.x(seconds: grid.duration) + 160)
            let playhead = scrubbing ?? engine.currentTime
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        Text("Tracks")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .frame(width: MixerStyle.trackColumn, height: MixerStyle.rulerHeight, alignment: .leading)
                            .background(MixerStyle.panel)
                        ForEach(Array(mix.lanes.enumerated()), id: \.element.id) { index, lane in
                            trackHeader(lane, color: MixerStyle.color(forLane: index), mix: mix)
                        }
                    }
                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: 0) {
                            TimeRuler(scale: scale, width: contentWidth, playhead: playhead, onSeek: seek)
                            ForEach(Array(mix.lanes.enumerated()), id: \.element.id) { index, lane in
                                TimelineLane(lane: lane, color: MixerStyle.color(forLane: index), mix: mix, scale: scale,
                                             width: contentWidth, snap: snap, peaks: peaks, selected: $selectedClip,
                                             onSeek: seek,
                                             onMove: { id, bar in moveClip(id, inLane: lane.id, toBar: bar) },
                                             onTrim: { id, startBar, endBar in trimClip(id, inLane: lane.id, startBar: startBar, endBar: endBar) },
                                             onDrop: { item, bar in add(item, toLane: lane.id, atBar: bar) },
                                             menu: { clip in AnyView(clipMenu(clip)) })
                                    .overlay(alignment: .bottom) { Rectangle().fill(.black.opacity(0.35)).frame(height: 1) }
                            }
                            NewLaneDrop(isEmpty: mix.lanes.isEmpty, width: contentWidth) { item, x in
                                add(item, toLane: nil, atBar: mix.lanes.isEmpty ? 0 : snap.bar(scale.bar(x: x)))
                            }
                        }
                        .overlay(alignment: .topLeading) {
                            // The playhead, across the ruler and every track.
                            Rectangle()
                                .fill(Color.white)
                                .frame(width: 1.5)
                                .offset(x: scale.x(seconds: playhead))
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
            .onAppear { timelineWidth = visible }
            .onChange(of: visible) { _, width in timelineWidth = width }
        }
    }
}
