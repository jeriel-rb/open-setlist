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

/// One lane's timeline: bar lines, clips with their waveforms, the playhead. A click selects a clip or
/// moves the playhead; a drag moves a clip or trims its edges, snapping to bars unless ⌥ is held. Songs
/// and stems dropped from the browser land at the bar under the pointer.
struct TimelineLane: View {
    @Environment(AppModel.self) private var model
    let lane: MixLane
    let mix: Mix
    let grid: MixEngine.Grid
    /// Waveforms by file path.
    let peaks: [String: [WaveColumn]]
    @Binding var selected: UUID?
    let playhead: Double
    let onSeek: (Double) -> Void
    let onMove: (UUID, Double) -> Void
    let onTrim: (UUID, Double?, Double?) -> Void
    let onDrop: (AppModel.MixItem, Double) -> Void
    let menu: (MixClip) -> AnyView

    @State private var drag: Drag?
    @State private var dragBar: Double = 0
    @State private var dropTargeted = false

    private enum Edge { case leading, trailing }
    private struct Drag { let id: UUID; let edge: Edge?; let originalAt: Double; let originalEnd: Double }

    private var totalBars: Double { max(16, ceil(grid.duration / grid.barLength)) }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let perBar = width / totalBars
            ZStack(alignment: .leading) {
                BarLines(totalBars: totalBars, perBar: perBar)
                ForEach(lane.clips) { clip in
                    clipView(clip, perBar: perBar)
                }
                let x = max(0, playhead / grid.barLength) * perBar
                Rectangle().fill(Color.accentColor).frame(width: 2).offset(x: min(x, width - 2)).allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                selected = nil
                onSeek((location.x / perBar) * grid.barLength)
            }
            .dropDestination(for: AppModel.MixItem.self) { items, location in
                for item in items { onDrop(item, max(0, (location.x / perBar).rounded())) }
                return !items.isEmpty
            } isTargeted: { dropTargeted = $0 }
        }
        .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.15)))
        .overlay {
            if dropTargeted { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func clipView(_ clip: MixClip, perBar: CGFloat) -> some View {
        let source = model.source(of: clip)
        let rate = source.map { model.match(clip, $0, in: mix).rate } ?? 1
        let lengthBars = clip.length / rate / grid.barLength
        let d = drag?.id == clip.id ? drag : nil
        let at: Double = d.map { $0.edge == .trailing ? clip.at : dragBar } ?? clip.at
        let end: Double = d.map { $0.edge == .leading ? $0.originalEnd : $0.edge == .trailing ? dragBar : dragBar + lengthBars } ?? (clip.at + lengthBars)
        let w = max(6, (end - at) * perBar)
        let name = source?.name ?? "Missing file"
        return ClipBody(name: model.isSeparating(clip) ? name + " · making stems…" : name,
                        key: source?.key, selected: selected == clip.id, muted: clip.muted || source == nil,
                        waveform: ClipWaveform(columns: source.flatMap { peaks[$0.file.path] } ?? [], from: clip.sourceStart,
                                               length: clip.length, perSecond: 20, muted: clip.muted || source == nil))
            .frame(width: w)
            .offset(x: at * perBar)
            .contentShape(Rectangle())
            .onTapGesture { selected = clip.id }
            .contextMenu { menu(clip) }
            .help(source.map { "\($0.name)\n\($0.job.name)" } ?? "The file of this clip is no longer in its folder.")
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if drag == nil {
                        let localX = value.startLocation.x - clip.at * perBar
                        let edge: Edge? = localX < 8 ? .leading : localX > (lengthBars * perBar) - 8 ? .trailing : nil
                        drag = Drag(id: clip.id, edge: edge, originalAt: clip.at, originalEnd: clip.at + lengthBars)
                        selected = clip.id
                    }
                    guard let current = drag else { return }
                    let deltaBars = value.translation.width / perBar
                    var bar = (current.edge == .trailing ? current.originalEnd : current.originalAt) + deltaBars
                    if !NSEvent.modifierFlags.contains(.option) { bar = bar.rounded() }
                    dragBar = max(0, bar)
                }
                .onEnded { _ in
                    guard let current = drag else { return }
                    switch current.edge {
                    case nil: onMove(current.id, dragBar)
                    case .leading: onTrim(current.id, dragBar, nil)
                    case .trailing: onTrim(current.id, nil, dragBar)
                    }
                    drag = nil
                })
    }
}


/// The row under the lanes: drop a song or stem here for a lane of its own.
struct NewLaneDrop: View {
    let isEmpty: Bool
    /// The item, and where across the row it was dropped (0…1 of the timeline).
    let onDrop: (AppModel.MixItem, Double) -> Void
    @State private var targeted = false

    /// The lanes' timelines start after their 180 pt controls, 12 pt spacing and 10 pt padding.
    private static let timelineStart: CGFloat = 202

    var body: some View {
        GeometryReader { geo in
            Label(isEmpty ? "Drag a song or stem here to start" : "Drop here for a new lane", systemImage: "plus.rectangle.on.rectangle")
                .foregroundStyle(targeted ? Color.accentColor : .secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.5)))
                .contentShape(Rectangle())
                .dropDestination(for: AppModel.MixItem.self) { items, location in
                    let timeline = max(1, geo.size.width - Self.timelineStart - 10)
                    let fraction = min(1, max(0, (location.x - Self.timelineStart) / timeline))
                    for item in items { onDrop(item, fraction) }
                    return !items.isEmpty
                } isTargeted: { targeted = $0 }
        }
        .frame(height: isEmpty ? 140 : 56)
    }
}

/// Bar lines every 4 bars, stronger every 16.
private struct BarLines: View {
    let totalBars: Double
    let perBar: CGFloat

    var body: some View {
        Canvas { context, size in
            var bar = 0.0
            while bar <= totalBars {
                let x = bar * perBar
                let strong = bar.truncatingRemainder(dividingBy: 16) == 0
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(path, with: .color(.primary.opacity(strong ? 0.18 : 0.08)), lineWidth: 1)
                bar += 4
            }
        }
        .allowsHitTesting(false)
    }
}

/// A clip's block: the song's name on a strip of its key's colour, over its waveform in colour on dark, the
/// way rekordbox shows a track. A muted clip, or one whose file is gone, is grey.
private struct ClipBody: View {
    let name: String
    let key: String?
    let selected: Bool
    let muted: Bool
    let waveform: ClipWaveform

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5)
                .fill(Color(white: selected ? 0.16 : 0.1))
            waveform
                .padding(.top, 16)
                .padding(.bottom, 3)
                .opacity(muted ? 0.35 : 1)
            HStack(spacing: 4) {
                if muted { Image(systemName: "speaker.slash.fill") }
                Text(name).lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 15, alignment: .leading)
            .background((muted ? Color.gray : CamelotColor.color(for: key ?? "1A")).opacity(0.75))
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(selected ? Color.accentColor : .white.opacity(0.2), lineWidth: selected ? 2 : 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

/// A clip's waveform between `from` and `from + length` seconds, one bar per two points, coloured like
/// rekordbox's RGB view: bass red, mids green, highs blue. A kick-and-bass drop reads red, a vocal green,
/// hi-hats blue. Muted clips are drawn grey.
private struct ClipWaveform: View {
    let columns: [WaveColumn]
    let from: Double
    let length: Double
    let perSecond: Int
    let muted: Bool

    var body: some View {
        Canvas { context, size in
            let first = Int(from * Double(perSecond)), count = Int(length * Double(perSecond))
            guard count > 0, !columns.isEmpty else { return }
            let bars = max(1, Int(size.width / 2))
            let mid = size.height / 2
            for b in 0..<bars {
                let i0 = first + b * count / bars, i1 = max(i0 + 1, first + (b + 1) * count / bars)
                // Past the end of the audio there is nothing to draw (a clip saved longer than its file).
                let lower = max(0, i0), upper = min(i1, columns.count)
                guard lower < upper else { break }
                var peak: Float = 0, low: Float = 0, midBand: Float = 0, high: Float = 0
                for i in lower..<upper {
                    let c = columns[i]
                    peak = max(peak, c.peak); low = max(low, c.low); midBand = max(midBand, c.mid); high = max(high, c.high)
                }
                let h = CGFloat(peak) * size.height / 2
                let rect = CGRect(x: CGFloat(b) * 2, y: mid - h, width: 1.6, height: max(1, 2 * h))
                context.fill(Path(rect), with: .color(muted ? Color(white: 0.6) : Self.color(low: low, mid: midBand, high: high)))
            }
        }
    }

    /// Bass red, mids green, highs blue. Each band is cubed before they are mixed, so the strongest one sets
    /// the colour clearly (a drop with some mids in it is still red, not orange); the brightest channel is
    /// full, so quiet parts keep their colour.
    static func color(low: Float, mid: Float, high: Float) -> Color {
        let r = Double(low * low * low), g = Double(mid * mid * mid), b = Double(high * high * high)
        let top = max(r, g, b)
        guard top > 0 else { return Color(white: 0.5) }
        return Color(red: r / top, green: g / top, blue: b / top)
    }
}
