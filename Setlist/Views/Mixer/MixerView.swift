import SetlistCore
import SwiftUI

/// The mixer, for the whole library, in a window of its own, laid out like Audacity 4: a toolbar, a time
/// ruler pinned at the top with a playhead you can drag, track headers on the left, and their lanes filling
/// the window down to the bottom. Pinch or ⌘-scroll zooms around the pointer, a sideways swipe moves along.
/// Songs and stems come in by dragging them from a folder's table in the main window, or with right-click →
/// Add to Mixer, which adds to the mix open here. Edits never touch the files: a clip is only a reference
/// to a stretch of one, until Export renders the mix as a new song.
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
    /// The playhead while it is being dragged; the music moves there when the drag ends.
    @State var scrubbing: Double?
    /// A song clip whose stems have to be made before it can be split.
    @State var askSeparate: MixClip?
    /// True while the tempo field is typed in. The editing shortcuts (⌫, ⌘C, ⌘V, Space…) are key
    /// equivalents of the window, so they stand down meanwhile; otherwise a backspace in the field would
    /// delete the selected clip.
    @FocusState var typingTempo: Bool
    /// Points per second of the timeline; nil fits the whole mix in the window.
    @State var zoom: Double?
    /// How far the timeline is scrolled to the right, in points.
    @State var scrollX: Double = 0
    @State var snap = MixerSnap()
    /// How wide the timeline's visible part is.
    @State var visibleWidth: CGFloat = 700
    /// The track being dragged up or down, and how far.
    @State var reorder: LaneDrag?
    /// Where the playhead was when a drag of its line began.
    @State var playheadDragStart: Double?
    /// Whose shortcuts the mixer uses: CapCut's, Ableton's, Audacity's or Logic's.
    @AppStorage("mixerKeymap") var keymapName = MixerKeymap.capcut.rawValue
    @State private var emptyTargeted = false

    struct LaneDrag { let id: UUID; var dy: CGFloat }

    var mix: Mix? { model.openMix }
    var keymap: MixerKeymap { MixerKeymap(rawValue: keymapName) ?? .capcut }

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
        // Dark, like Audacity, whatever the rest of the app is set to, on this window only: the views are
        // told so, and the window's own appearance (its title bar) is set to dark.
        .environment(\.colorScheme, .dark)
        .background(DarkWindow())
        .navigationTitle(mix.map { "Mixer — \($0.name)" } ?? "Mixer")
        .onAppear {
            reload()
            #if DEBUG
            debugOnAppear()
            #endif
        }
        .onDisappear { engine.stop() }
        // The mix actually shown, not `openMixID`: that goes from nil to the shown mix's id on the first
        // save, which is no change of mix and must not reset the zoom and the selection.
        .onChange(of: model.openMix?.id) { _, _ in
            selectedClip = nil
            zoom = nil
            scrollX = 0
            reload()
        }
        // A text field keeps focus when you click elsewhere; picking a clip ends the typing, so the
        // shortcuts act on the clip again.
        .onChange(of: selectedClip) { _, clip in if clip != nil { typingTempo = false } }
        .onChange(of: mix.map(engineInputs)) { _, _ in reload(keepPlaying: true) }
        .onChange(of: engine.currentTime) { _, time in followPlayhead(time) }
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
            Text("This song has no stems yet. Four stem tracks appear under it now and fill in as the stems are made (a few minutes); then the song is muted. The stem files go into the song's folder.")
        }
    }

    // MARK: Layout

    private func content(_ mix: Mix) -> some View {
        let grid = model.mixGrid(for: mix)
        return VStack(spacing: 0) {
            mixBar(mix)
            Divider()
            toolbar(mix, grid: grid)
            Divider()
            // Always there, so selecting a clip (a drag does) never pushes the timeline down under the pointer.
            Group {
                if let id = selectedClip, let clip = clip(id), let source = model.source(of: clip) {
                    clipBar(clip, source: source, mix: mix)
                } else {
                    Text("Select a clip (click its title) to see its tempo and key, and give it a key of its own.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .background(MixerStyle.panel)
                }
            }
            .frame(height: 62)
            Divider()
            arrangement(mix, grid: grid)
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Drag songs or stems in from a folder · pinch or ⌘-scroll to zoom · click a waveform to move the playhead · drag a clip's title to move it, its edges to trim · \(keymap.combo(for: .cut)?.display ?? "") cuts at the playhead (\(keymap.displayName) shortcuts) · drag a track's name to reorder")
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

    /// The ruler, pinned; the tracks, scrolling up and down, each a header and a lane; the space under them
    /// down to the bottom of the window; the timeline's scroll bar; and the playhead across it all.
    private func arrangement(_ mix: Mix, grid: MixEngine.Grid) -> some View {
        GeometryReader { geo in
            let visible = max(200, geo.size.width - MixerStyle.trackColumn)
            let timeline = timeline(for: mix, duration: grid.duration, visibleWidth: visible)
            let content = contentWidth(timeline, duration: grid.duration)
            let scroll = MixTimeline.clampScroll(scrollX, content: content, visible: Double(visible))
            let playhead = scrubbing ?? engine.currentTime
            let lanesHeight = geo.size.height - MixerStyle.rulerHeight - MixerStyle.scrollBarHeight
            let colors = MixerStyle.colors(for: mix.lanes)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text("Tracks")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .frame(width: MixerStyle.trackColumn, height: MixerStyle.rulerHeight, alignment: .leading)
                        .background(MixerStyle.panel)
                    TimeRuler(timeline: timeline, scrollX: scroll, width: visible, playhead: playhead, onSeek: seek)
                }
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        ForEach(Array(mix.lanes.enumerated()), id: \.element.id) { index, lane in
                            trackRow(lane, index: index, mix: mix, color: colors[lane.id] ?? .gray,
                                     timeline: timeline, scroll: scroll, visible: visible)
                        }
                        HStack(spacing: 0) {
                            MixerStyle.panel.frame(width: MixerStyle.trackColumn)
                            NewTrackArea(timeline: timeline, scrollX: scroll, isEmpty: mix.lanes.isEmpty,
                                         onDrop: { item, bar in add(item, toLane: nil, atBar: mix.lanes.isEmpty ? 0 : snap.bar(bar)) },
                                         onSeek: seek)
                                .frame(width: visible)
                        }
                        .frame(height: max(80, lanesHeight - CGFloat(mix.lanes.count) * MixerStyle.laneHeight))
                    }
                    .background(NoScrollBounce())
                }
                HStack(spacing: 0) {
                    MixerStyle.panel.frame(width: MixerStyle.trackColumn)
                    HorizontalScrollBar(offset: scroll, content: content, visible: Double(visible)) {
                        scrollX = MixTimeline.clampScroll($0, content: content, visible: Double(visible))
                    }
                    .padding(.horizontal, 6)
                    .frame(width: visible)
                }
                .frame(height: MixerStyle.scrollBarHeight)
                .background(MixerStyle.panel)
            }
            .overlay(alignment: .topLeading) {
                // The playhead, across the ruler and every track.
                let x = timeline.x(seconds: playhead) - scroll
                if x >= 0, x <= Double(visible) {
                    PlayheadView(height: geo.size.height - MixerStyle.scrollBarHeight) { dx, ended in
                        let start = playheadDragStart ?? playhead
                        playheadDragStart = ended ? nil : start
                        seek(start + Double(dx) / timeline.pointsPerSecond, ended: ended)
                    }
                    .offset(x: MixerStyle.trackColumn + CGFloat(x) - PlayheadView.grabWidth / 2)
                }
            }
            .background(TimelineGestures(
                onZoom: { factor, x in
                    zoom(by: factor, anchor: max(0, x - MixerStyle.trackColumn), mix: mix, duration: grid.duration)
                },
                onScroll: { dx in
                    scrollX = MixTimeline.clampScroll(scroll + Double(dx), content: content, visible: Double(visible))
                }))
            .onAppear { visibleWidth = visible }
            .onChange(of: visible) { _, width in visibleWidth = width }
        }
    }

    /// One track: its header and its lane, side by side. While the track is dragged up or down it follows
    /// the pointer over the others.
    private func trackRow(_ lane: MixLane, index: Int, mix: Mix, color: Color,
                          timeline: MixTimeline, scroll: Double, visible: CGFloat) -> some View {
        let dragging = reorder?.id == lane.id
        return HStack(spacing: 0) {
            trackHeader(lane, index: index, mix: mix, color: color)
            TimelineLane(lane: lane, color: color, mix: mix, timeline: timeline, scrollX: scroll, width: visible,
                         snap: snap, peaks: peaks, selected: $selectedClip,
                         onSeek: seek,
                         onMove: { id, bar in moveClip(id, inLane: lane.id, toBar: bar) },
                         onTrim: { id, startBar, endBar in trimClip(id, inLane: lane.id, startBar: startBar, endBar: endBar) },
                         onDrop: { item, bar in add(item, toLane: lane.id, atBar: bar) },
                         menu: { clip, hints in AnyView(clipMenu(clip, hints: hints)) })
        }
        .offset(y: dragging ? reorder?.dy ?? 0 : 0)
        .zIndex(dragging ? 1 : 0)
        .shadow(color: .black.opacity(dragging ? 0.5 : 0), radius: 8, y: 2)
    }
}
