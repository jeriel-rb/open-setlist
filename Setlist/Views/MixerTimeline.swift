import AppKit
import SetlistCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A song or stem dragged from a folder's table into the mixer window.
    static let setlistMixItem = UTType(exportedAs: "com.roundbytes.setlist.mix-item")
}

extension AppModel.MixItem: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .setlistMixItem)
    }
}

/// The mixer's look, after Audacity 4's: dark panels, one colour per track for its clips' title bars and
/// waveforms.
enum MixerStyle {
    static let background = Color(red: 0.11, green: 0.12, blue: 0.14)
    static let panel = Color(red: 0.16, green: 0.17, blue: 0.19)
    static let lane = Color(red: 0.13, green: 0.14, blue: 0.16)
    static let rulerHeight: CGFloat = 28
    static let laneHeight: CGFloat = 96
    static let titleHeight: CGFloat = 18
    static let trackColumn: CGFloat = 230
    /// Waveform columns a second, fine enough for the closest zoom.
    static let columnsPerSecond = 100

    private static let palette: [Color] = [
        Color(red: 0.30, green: 0.82, blue: 0.86),  // teal
        Color(red: 0.42, green: 0.62, blue: 0.97),  // blue
        Color(red: 0.64, green: 0.52, blue: 0.96),  // violet
        Color(red: 0.93, green: 0.47, blue: 0.68),  // pink
        Color(red: 0.96, green: 0.64, blue: 0.33),  // orange
        Color(red: 0.47, green: 0.82, blue: 0.47),  // green
    ]

    static func color(forLane index: Int) -> Color { palette[index % palette.count] }
}

/// Makes the window it is in dark, leaving the app's other windows as they are.
struct DarkWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {
        // SwiftUI may set up the window after the view joins it; set it again once that is done.
        DispatchQueue.main.async { (nsView as? Probe)?.makeWindowDark() }
    }

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            makeWindowDark()
        }

        func makeWindowDark() {
            guard let window, window.appearance?.name != .darkAqua else { return }
            window.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Where things are on the timeline: points per second, and the mix's bar length.
struct TimelineScale {
    let pointsPerSecond: Double
    let barLength: Double

    func x(seconds: Double) -> CGFloat { CGFloat(seconds * pointsPerSecond) }
    func x(bar: Double) -> CGFloat { x(seconds: bar * barLength) }
    func seconds(x: CGFloat) -> Double { max(0, Double(x) / pointsPerSecond) }
    func bar(x: CGFloat) -> Double { seconds(x: x) / barLength }
}

/// Snapping to the bar or beat grid, as Audacity's Snap does. Holding ⌥ frees it for one drag.
struct MixerSnap {
    enum Unit: String, CaseIterable, Identifiable {
        case bar = "Bar", beat = "Beat"
        var id: String { rawValue }
        /// In bars.
        var size: Double { self == .bar ? 1 : 0.25 }
    }

    var isOn = true
    var unit = Unit.bar

    func bar(_ bar: Double) -> Double {
        guard isOn, !NSEvent.modifierFlags.contains(.option) else { return max(0, bar) }
        return max(0, (bar / unit.size).rounded() * unit.size)
    }
}

/// The time ruler over the lanes: minutes and seconds, ticks, and the playhead's handle. A click or drag
/// anywhere on it moves the playhead.
struct TimeRuler: View {
    let scale: TimelineScale
    let width: CGFloat
    let playhead: Double
    /// Seconds, and whether the drag is over.
    let onSeek: (Double, Bool) -> Void

    var body: some View {
        Canvas { context, size in
            // Labels at least ~70 points apart, at a round number of seconds.
            let step = [1.0, 2, 5, 10, 15, 30, 60, 120, 300].first { $0 * scale.pointsPerSecond >= 70 } ?? 600
            let minor = step / 5
            var t = 0.0
            while scale.x(seconds: t) <= size.width {
                let x = scale.x(seconds: t)
                let isMajor = t.truncatingRemainder(dividingBy: step) < minor / 2
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: size.height))
                tick.addLine(to: CGPoint(x: x, y: size.height - (isMajor ? 10 : 5)))
                context.stroke(tick, with: .color(.white.opacity(isMajor ? 0.45 : 0.2)), lineWidth: 1)
                if isMajor {
                    let label = Text(Self.label(t)).font(.system(size: 11, weight: t.truncatingRemainder(dividingBy: 60) == 0 ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(0.75))
                    context.draw(label, at: CGPoint(x: x + 3, y: 9), anchor: .leading)
                }
                t += minor
            }
        }
        .overlay(alignment: .topLeading) {
            // The playhead's handle.
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 11))
                .foregroundStyle(.white)
                .offset(x: scale.x(seconds: playhead) - 5.5, y: MixerStyle.rulerHeight - 13)
                .allowsHitTesting(false)
        }
        .frame(width: width, height: MixerStyle.rulerHeight)
        .background(MixerStyle.panel)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { onSeek(scale.seconds(x: $0.location.x), false) }
            .onEnded { onSeek(scale.seconds(x: $0.location.x), true) })
        .help("Click or drag to move the playhead.")
    }

    /// "0:15", "1:00", "12:30".
    static func label(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// One track's timeline: the bar grid, its clips, and, while Separate Stems makes its stem, the progress.
/// A clip's title bar selects it and drags it; its edges trim; a click or drag in its waveform, or in the
/// empty lane, moves the playhead.
struct TimelineLane: View {
    @Environment(AppModel.self) private var model
    let lane: MixLane
    let color: Color
    let mix: Mix
    let scale: TimelineScale
    let width: CGFloat
    let snap: MixerSnap
    let peaks: [String: [WaveColumn]]
    @Binding var selected: UUID?
    let onSeek: (Double, Bool) -> Void
    let onMove: (UUID, Double) -> Void
    let onTrim: (UUID, Double?, Double?) -> Void
    let onDrop: (AppModel.MixItem, Double) -> Void
    let menu: (MixClip) -> AnyView

    @State private var drag: Drag?
    @State private var dragBar: Double = 0
    @State private var dropTargeted = false

    private enum Edge { case leading, trailing }
    private struct Drag { let id: UUID; let edge: Edge?; let originalAt: Double; let originalEnd: Double }

    var body: some View {
        ZStack(alignment: .topLeading) {
            BarGrid(scale: scale)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        selected = nil
                        onSeek(scale.seconds(x: value.location.x), false)
                    }
                    .onEnded { onSeek(scale.seconds(x: $0.location.x), true) })
            if lane.clips.isEmpty, let progress = model.stemProgress(of: lane, in: mix) {
                StemWaiting(text: progress.text, fraction: progress.fraction, color: color)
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
        .overlay {
            if dropTargeted { Rectangle().strokeBorder(color, lineWidth: 2) }
        }
        .dropDestination(for: AppModel.MixItem.self) { items, location in
            for item in items { onDrop(item, snap.bar(scale.bar(x: location.x))) }
            return !items.isEmpty
        } isTargeted: { dropTargeted = $0 }
    }

    private func clipView(_ clip: MixClip) -> some View {
        let source = model.source(of: clip)
        let rate = source.map { model.match(clip, $0, in: mix).rate } ?? 1
        let lengthBars = clip.length / rate / scale.barLength
        let d = drag?.id == clip.id ? drag : nil
        let at: Double = d.map { $0.edge == .trailing ? clip.at : dragBar } ?? clip.at
        let end: Double = d.map { $0.edge == .leading ? $0.originalEnd : $0.edge == .trailing ? dragBar : dragBar + lengthBars }
            ?? (clip.at + lengthBars)
        let w = max(8, scale.x(bar: end) - scale.x(bar: at))
        let name = source?.name ?? "Missing file"
        let pointsPerBar = scale.pointsPerSecond * scale.barLength
        return ClipView(name: model.isSeparating(clip) ? name + " · making stems…" : name,
                        color: color, selected: selected == clip.id, muted: clip.muted || source == nil,
                        columns: source.flatMap { peaks[$0.file.path] } ?? [],
                        from: clip.sourceStart, length: clip.length,
                        onSelect: { selected = clip.id },
                        onMove: { translation, ended in
                            begin(clip, edge: nil, lengthBars: lengthBars)
                            dragBar = snap.bar(clip.at + Double(translation) / pointsPerBar)
                            if ended { finish() }
                        },
                        onTrim: { leading, translation, ended in
                            begin(clip, edge: leading ? .leading : .trailing, lengthBars: lengthBars)
                            let original = leading ? clip.at : clip.at + lengthBars
                            dragBar = snap.bar(original + Double(translation) / pointsPerBar)
                            if ended { finish() }
                        },
                        onSeek: { x, ended in
                            selected = clip.id
                            onSeek(scale.seconds(x: scale.x(bar: clip.at) + x), ended)
                        },
                        menu: menu(clip))
            .frame(width: w, height: MixerStyle.laneHeight - 2)
            .offset(x: scale.x(bar: at), y: 1)
            .help(source.map { "\($0.name)\n\($0.job.name)" } ?? "The file of this clip is no longer in its folder.")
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
        case .leading: onTrim(current.id, dragBar, nil)
        case .trailing: onTrim(current.id, nil, dragBar)
        }
        drag = nil
    }
}

/// A clip, the way Audacity 4 draws one: a title bar in its track's colour (lighter when selected) with a
/// "…" menu, over its waveform. The title bar selects and moves the clip; the edges trim it; the waveform
/// moves the playhead.
private struct ClipView: View {
    let name: String
    let color: Color
    let selected: Bool
    let muted: Bool
    let columns: [WaveColumn]
    let from: Double
    let length: Double
    let onSelect: () -> Void
    /// The drag's horizontal distance, and whether it is over.
    let onMove: (CGFloat, Bool) -> Void
    /// Leading edge or not, the drag's distance, and whether it is over.
    let onTrim: (Bool, CGFloat, Bool) -> Void
    /// Where in the clip, and whether the drag is over.
    let onSeek: (CGFloat, Bool) -> Void
    let menu: AnyView

    private var tint: Color { muted ? Color(white: 0.55) : color }

    var body: some View {
        VStack(spacing: 0) {
            // Title bar: select, drag to move, "…" for the clip's menu.
            HStack(spacing: 4) {
                if muted { Image(systemName: "speaker.slash.fill").font(.system(size: 9)) }
                Text(name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                Menu { menu } label: { Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)) }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
            .foregroundStyle(Color.black.opacity(0.85))
            .padding(.horizontal, 6)
            .frame(height: MixerStyle.titleHeight)
            .background(tint)
            .overlay(selected ? Color.white.opacity(0.45) : .clear)
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { onMove($0.translation.width, false) }
                .onEnded { onMove($0.translation.width, true) })
            .onHover { inside in if inside { NSCursor.openHand.push() } else { NSCursor.pop() } }

            // Waveform: a click or drag puts the playhead there.
            ClipWaveform(columns: columns, from: from, length: length, color: tint)
                .background(tint.opacity(0.14))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { onSeek($0.location.x, false) }
                    .onEnded { onSeek($0.location.x, true) })
        }
        .overlay(alignment: .leading) { trimHandle(leading: true) }
        .overlay(alignment: .trailing) { trimHandle(leading: false) }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(selected ? Color.white : tint.opacity(0.5), lineWidth: selected ? 1.5 : 1))
        .contextMenu { menu }
    }

    /// A thin strip at each end: drag it to trim.
    private func trimHandle(leading: Bool) -> some View {
        Color.clear
            .frame(width: 6)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { onTrim(leading, $0.translation.width, false) }
                .onEnded { onTrim(leading, $0.translation.width, true) })
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
    }
}

/// A clip's waveform between `from` and `from + length` seconds, one column a point, the way Audacity draws
/// it: the peaks in the track's colour, the average loudness lighter inside them.
private struct ClipWaveform: View {
    let columns: [WaveColumn]
    let from: Double
    let length: Double
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard length > 0, !columns.isEmpty, size.width > 0 else { return }
            let perSecond = Double(MixerStyle.columnsPerSecond)
            let mid = size.height / 2
            let half = size.height / 2 - 2
            var peaks = Path(), averages = Path()
            for px in 0..<Int(size.width) {
                let t0 = from + Double(px) / Double(size.width) * length
                let t1 = from + Double(px + 1) / Double(size.width) * length
                let first = Int(t0 * perSecond)
                let lower = max(0, first), upper = min(columns.count, max(first + 1, Int(t1 * perSecond)))
                // Past the end of the audio (a clip saved longer than its file) there is nothing to draw.
                guard lower < upper else { break }
                var peak: Float = 0, squares: Float = 0
                for i in lower..<upper {
                    peak = max(peak, columns[i].peak)
                    squares += columns[i].rms * columns[i].rms
                }
                let rms = (squares / Float(upper - lower)).squareRoot()
                let p = max(0.5, CGFloat(peak) * half), r = CGFloat(rms) * half
                peaks.addRect(CGRect(x: CGFloat(px), y: mid - p, width: 1, height: 2 * p))
                if r > 0.5 { averages.addRect(CGRect(x: CGFloat(px), y: mid - r, width: 1, height: 2 * r)) }
            }
            context.fill(peaks, with: .color(color))
            context.fill(averages, with: .color(.white.opacity(0.4)))
        }
    }
}

/// An empty stem lane while Separate Stems makes its stem: what it is doing, and a bar when it is running.
private struct StemWaiting: View {
    let text: String
    let fraction: Double?
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            if let fraction {
                Text(text)
                ProgressView(value: fraction).progressViewStyle(.linear).tint(color).frame(width: 160)
                Text("\(Int((fraction * 100).rounded()))%").monospacedDigit()
            } else {
                ProgressView().controlSize(.small)
                Text(text + "…")
            }
        }
        .font(.callout)
        .foregroundStyle(.white.opacity(0.7))
    }
}

/// Faint lines on every bar, stronger every fourth; only every fourth when bars are close together.
private struct BarGrid: View {
    let scale: TimelineScale

    var body: some View {
        Canvas { context, size in
            let barWidth = scale.x(bar: 1)
            guard barWidth > 0 else { return }
            let every = barWidth < 8 ? 4.0 : 1.0
            var bar = 0.0
            while scale.x(bar: bar) <= size.width {
                let x = scale.x(bar: bar)
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height))
                let strong = bar.truncatingRemainder(dividingBy: 4) == 0
                context.stroke(line, with: .color(.white.opacity(strong ? 0.09 : 0.04)), lineWidth: 1)
                bar += every
            }
        }
    }
}

/// The row under the tracks: drop a song or stem here for a track of its own.
struct NewLaneDrop: View {
    let isEmpty: Bool
    let width: CGFloat
    /// The item, and the timeline x it was dropped at.
    let onDrop: (AppModel.MixItem, CGFloat) -> Void
    @State private var targeted = false

    var body: some View {
        Label(isEmpty ? "Drag a song or stem here from a folder to start" : "Drop here for a new track",
              systemImage: "plus.rectangle.on.rectangle")
            .foregroundStyle(targeted ? Color.white : Color.white.opacity(0.45))
            .frame(width: width, height: isEmpty ? 140 : 56)
            .background(targeted ? Color.white.opacity(0.06) : .clear)
            .overlay(Rectangle().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .foregroundStyle(Color.white.opacity(targeted ? 0.6 : 0.2)))
            .contentShape(Rectangle())
            .dropDestination(for: AppModel.MixItem.self) { items, location in
                for item in items { onDrop(item, location.x) }
                return !items.isEmpty
            } isTargeted: { targeted = $0 }
    }
}
