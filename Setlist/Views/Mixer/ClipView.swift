import AppKit
import SetlistCore
import SwiftUI

/// The part of a clip that is on screen, the way Audacity 4 draws a clip: a title bar in its track's colour
/// (lighter when selected) with a "…" menu, over its waveform. The title bar selects and moves the clip;
/// its edges trim it; the waveform moves the playhead. Only the visible part is drawn, so a long clip at a
/// close zoom costs no more than the window's width.
struct ClipView: View {
    let name: String
    let color: Color
    let selected: Bool
    let muted: Bool
    let columns: [WaveColumn]
    /// The stretch of audio the visible part shows, in seconds of the file.
    let waveFrom: Double
    let waveLength: Double
    /// Whether the clip's real start and end are on screen (only then can they be dragged to trim).
    let showsStart: Bool
    let showsEnd: Bool
    let onSelect: () -> Void
    /// The drag's horizontal distance, and whether it is over.
    let onMove: (CGFloat, Bool) -> Void
    /// Start edge or end, the drag's distance, and whether it is over.
    let onTrim: (Bool, CGFloat, Bool) -> Void
    /// Where in the visible part, and whether the drag is over.
    let onSeek: (CGFloat, Bool) -> Void
    /// The clip's actions, for the title bar's "…".
    let menu: AnyView
    /// The same with their shortcuts shown, for a right-click.
    let contextMenu: AnyView

    private var tint: Color { muted ? Color(white: 0.55) : color }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            ClipWaveform(columns: columns, from: waveFrom, length: waveLength, color: tint)
                .background(tint.opacity(0.14))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { onSeek($0.location.x, false) }
                    .onEnded { onSeek($0.location.x, true) })
        }
        .overlay(alignment: .leading) { if showsStart { trimHandle(start: true) } }
        .overlay(alignment: .trailing) { if showsEnd { trimHandle(start: false) } }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: showsStart ? 4 : 0, bottomLeadingRadius: showsStart ? 4 : 0,
                                          bottomTrailingRadius: showsEnd ? 4 : 0, topTrailingRadius: showsEnd ? 4 : 0))
        .overlay(UnevenRoundedRectangle(topLeadingRadius: showsStart ? 4 : 0, bottomLeadingRadius: showsStart ? 4 : 0,
                                        bottomTrailingRadius: showsEnd ? 4 : 0, topTrailingRadius: showsEnd ? 4 : 0)
            .strokeBorder(selected ? Color.white : tint.opacity(0.5), lineWidth: selected ? 1.5 : 1))
        .contextMenu { contextMenu }
    }

    /// Select, drag to move, "…" for the clip's menu.
    private var titleBar: some View {
        HStack(spacing: 4) {
            if muted { Image(systemName: "speaker.slash.fill").font(.system(size: 9)) }
            Text(name).font(.system(size: 11, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
            if showsEnd {
                Menu { menu } label: { Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)) }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
            }
        }
        .foregroundStyle(Color.black.opacity(0.85))
        .padding(.horizontal, 6)
        .frame(height: MixerStyle.titleHeight)
        .background(tint)
        .overlay(selected ? Color.white.opacity(0.45) : .clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        // Measured in the window, not in this view: the view moves with the drag, and a distance measured in
        // a moving view jumps back and forth every frame (the clip flickers).
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { onMove($0.translation.width, false) }
            .onEnded { onMove($0.translation.width, true) })
        .onHover { inside in if inside { NSCursor.openHand.push() } else { NSCursor.pop() } }
    }

    /// A thin strip at the clip's start or end: drag it to trim.
    private func trimHandle(start: Bool) -> some View {
        Color.clear
            .frame(width: 6)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { onTrim(start, $0.translation.width, false) }
                .onEnded { onTrim(start, $0.translation.width, true) })
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
    }
}

/// A clip's waveform between `from` and `from + length` seconds, one column a point, the way Audacity draws
/// it: the peaks in the track's colour, the average loudness lighter inside them.
struct ClipWaveform: View {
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
            for px in 0..<Int(size.width.rounded(.up)) {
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

/// An empty stem track while Separate Stems makes its stem: what it is doing, and a bar when it is running.
struct StemWaitingView: View {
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
