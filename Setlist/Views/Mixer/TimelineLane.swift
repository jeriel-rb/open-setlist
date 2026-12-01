import SetlistCore
import SwiftUI

/// One track's lane, for the visible part of the timeline: the bar grid, its clips, and while Separate
/// Stems makes its stem, the progress. A clip's title bar selects and drags it; its edges trim; a click or
/// drag in a waveform, or in the empty lane, moves the playhead. Songs and stems dropped on it land at the
/// bar under the pointer.
struct TimelineLane: View {
    @Environment(AppModel.self) private var model
    let lane: MixLane
    let color: Color
    let mix: Mix
    let timeline: MixTimeline
    let scrollX: Double
    let width: CGFloat
    let snap: MixerSnap
    let peaks: [String: [WaveColumn]]
    @Binding var selected: UUID?
    /// Seconds, and whether the drag is over.
    let onSeek: (Double, Bool) -> Void
    let onMove: (UUID, Double) -> Void
    let onTrim: (UUID, Double?, Double?) -> Void
    let onDrop: (AppModel.MixItem, Double) -> Void
    /// A clip's menu; true shows the shortcuts (for a right-click).
    let menu: (MixClip, Bool) -> AnyView

    @State private var drag: Drag?
    @State private var dragBar: Double = 0
    @State private var dropTargeted = false

    private enum Edge { case start, end }
    private struct Drag { let id: UUID; let edge: Edge?; let originalAt: Double; let originalEnd: Double }

    var body: some View {
        ZStack(alignment: .topLeading) {
            BarGrid(timeline: timeline, scrollX: scrollX)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        selected = nil
                        onSeek(timeline.seconds(x: Double(value.location.x) + scrollX), false)
                    }
                    .onEnded { onSeek(timeline.seconds(x: Double($0.location.x) + scrollX), true) })
            if lane.clips.isEmpty, let progress = model.stemProgress(of: lane, in: mix) {
                StemWaitingView(text: progress.text, fraction: progress.fraction, color: color)
                    .padding(.leading, 12)
                    .frame(maxHeight: .infinity)
                    .allowsHitTesting(false)
            }
            ForEach(lane.clips) { clip in
                clipView(clip)
            }
        }
        .frame(width: width, height: MixerStyle.laneHeight, alignment: .topLeading)
        .background(MixerStyle.lane)
        .clipped()
        .overlay(alignment: .bottom) { Rectangle().fill(MixerStyle.separator).frame(height: 1) }
        .overlay {
            if dropTargeted { Rectangle().strokeBorder(color, lineWidth: 2) }
        }
        .dropDestination(for: AppModel.MixItem.self) { items, location in
            for item in items { onDrop(item, snap.bar(timeline.bar(x: Double(location.x) + scrollX))) }
            return !items.isEmpty
        } isTargeted: { dropTargeted = $0 }
    }

    @ViewBuilder
    private func clipView(_ clip: MixClip) -> some View {
        let source = model.source(of: clip)
        let rate = source.map { model.match(clip, $0, in: mix).rate } ?? 1
        let lengthBars = clip.length / rate / timeline.barLength
        let d = drag?.id == clip.id ? drag : nil
        let at: Double = d.map { $0.edge == .end ? clip.at : dragBar } ?? clip.at
        let end: Double = d.map { $0.edge == .start ? $0.originalEnd : $0.edge == .end ? dragBar : dragBar + lengthBars }
            ?? (clip.at + lengthBars)
        // The clip in timeline points, and the part of it on screen.
        let clipLeft = timeline.x(bar: at), clipRight = max(clipLeft + 8, timeline.x(bar: end))
        let left = max(clipLeft, scrollX), right = min(clipRight, scrollX + Double(width))
        if right > left {
            let name = source?.name ?? "Missing file"
            // While the start is being dragged the audio does not move under it yet; show it as it was.
            let fullLeft = timeline.x(bar: d?.edge == .start ? clip.at : at)
            let fullWidth = max(1, timeline.x(bar: clip.at + lengthBars) - timeline.x(bar: clip.at))
            ClipView(name: model.isSeparating(clip) ? name + " · making stems…" : name,
                     color: color, selected: selected == clip.id, muted: clip.muted || source == nil,
                     columns: source.flatMap { peaks[$0.file.path] } ?? [],
                     waveFrom: clip.sourceStart + (left - fullLeft) / fullWidth * clip.length,
                     waveLength: (right - left) / fullWidth * clip.length,
                     showsStart: clipLeft >= scrollX, showsEnd: clipRight <= scrollX + Double(width),
                     onSelect: { selected = clip.id },
                     onMove: { translation, ended in
                         begin(clip, edge: nil, lengthBars: lengthBars)
                         dragBar = snap.bar(clip.at + Double(translation) / timeline.pointsPerBar)
                         if ended { finish() }
                     },
                     onTrim: { start, translation, ended in
                         begin(clip, edge: start ? .start : .end, lengthBars: lengthBars)
                         dragBar = snap.bar((start ? clip.at : clip.at + lengthBars) + Double(translation) / timeline.pointsPerBar)
                         if ended { finish() }
                     },
                     onSeek: { x, ended in
                         selected = clip.id
                         onSeek(timeline.seconds(x: left + Double(x)), ended)
                     },
                     menu: menu(clip, false), contextMenu: menu(clip, true))
                .frame(width: CGFloat(right - left), height: MixerStyle.laneHeight - 2)
                // A track that is not heard (muted, or not soloed while another is) is drawn faded.
                .opacity(mix.isAudible(lane) ? 1 : 0.4)
                .offset(x: CGFloat(left - scrollX), y: 1)
                .help(source.map { "\($0.name)\n\($0.job.name)" } ?? "The file of this clip is no longer in its folder.")
        }
    }

    private func begin(_ clip: MixClip, edge: Edge?, lengthBars: Double) {
        guard drag == nil else { return }
        drag = Drag(id: clip.id, edge: edge, originalAt: clip.at, originalEnd: clip.at + lengthBars)
        selected = clip.id
    }

    private func finish() {
        guard let current = drag else { return }
        switch current.edge {
        case nil: onMove(current.id, dragBar)
        case .start: onTrim(current.id, dragBar, nil)
        case .end: onTrim(current.id, nil, dragBar)
        }
        drag = nil
    }
}

/// The bar lines of the visible part: beats when zoomed far in, every bar, or every few bars as they get
/// narrow (see `MixTimeline.gridStep`). Every fourth bar is stronger.
struct BarGrid: View {
    let timeline: MixTimeline
    let scrollX: Double

    var body: some View {
        Canvas { context, size in
            let step = timeline.gridStep()
            var bar = (timeline.bar(x: scrollX) / step).rounded(.down) * step
            while timeline.x(bar: bar) - scrollX <= Double(size.width) {
                let x = CGFloat(timeline.x(bar: bar) - scrollX)
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height))
                let strong = abs(bar / 4 - (bar / 4).rounded()) < 1e-6
                context.stroke(line, with: .color(.white.opacity(strong ? 0.09 : 0.04)), lineWidth: 1)
                bar += step
            }
        }
    }
}

/// The space under the last track, down to the bottom of the window, as in Audacity: the grid goes on,
/// and a song or stem dropped here lands on a new track at the bar under the pointer.
struct NewTrackArea: View {
    let timeline: MixTimeline
    let scrollX: Double
    let isEmpty: Bool
    /// The item, and the bar it was dropped at.
    let onDrop: (AppModel.MixItem, Double) -> Void
    let onSeek: (Double, Bool) -> Void
    @State private var targeted = false

    var body: some View {
        ZStack {
            BarGrid(timeline: timeline, scrollX: scrollX).opacity(0.6)
            Label(isEmpty ? "Drag songs or stems here from a folder in the main window" : "Drop here for a new track",
                  systemImage: "plus.rectangle.on.rectangle")
                .foregroundStyle(Color.white.opacity(targeted ? 0.9 : 0.35))
                .allowsHitTesting(false)
        }
        .background(targeted ? Color.white.opacity(0.05) : MixerStyle.background)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { onSeek(timeline.seconds(x: Double($0.location.x) + scrollX), false) }
            .onEnded { onSeek(timeline.seconds(x: Double($0.location.x) + scrollX), true) })
        .dropDestination(for: AppModel.MixItem.self) { items, location in
            for item in items { onDrop(item, timeline.bar(x: Double(location.x) + scrollX)) }
            return !items.isEmpty
        } isTargeted: { targeted = $0 }
    }
}
