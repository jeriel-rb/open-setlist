import SetlistCore
import SwiftUI

/// The time ruler over the lanes, for the visible part of the timeline: minutes and seconds, ticks, and the
/// playhead's handle. A click or drag anywhere on it moves the playhead.
struct TimeRuler: View {
    let timeline: MixTimeline
    /// How far the timeline is scrolled, and how much of it shows.
    let scrollX: Double
    let width: CGFloat
    let playhead: Double
    /// Seconds, and whether the drag is over.
    let onSeek: (Double, Bool) -> Void

    var body: some View {
        Canvas { context, size in
            let steps = timeline.rulerSteps()
            var t = (timeline.seconds(x: scrollX) / steps.minor).rounded(.down) * steps.minor
            while timeline.x(seconds: t) - scrollX <= Double(size.width) {
                let x = CGFloat(timeline.x(seconds: t) - scrollX)
                let isMajor = abs(t / steps.major - (t / steps.major).rounded()) < 1e-6
                var tick = Path()
                tick.move(to: CGPoint(x: x, y: size.height))
                tick.addLine(to: CGPoint(x: x, y: size.height - (isMajor ? 10 : 5)))
                context.stroke(tick, with: .color(.white.opacity(isMajor ? 0.45 : 0.2)), lineWidth: 1)
                if isMajor {
                    let minute = abs(t / 60 - (t / 60).rounded()) < 1e-6
                    let label = Text(Self.label(t, tenths: steps.major < 1))
                        .font(.system(size: 11, weight: minute ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(0.75))
                    context.draw(label, at: CGPoint(x: x + 3, y: 9), anchor: .leading)
                }
                t += steps.minor
            }
        }
        .overlay(alignment: .topLeading) {
            let x = timeline.x(seconds: playhead) - scrollX
            if x >= -6, x <= Double(width) + 6 {
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .offset(x: CGFloat(x) - 5.5, y: MixerStyle.rulerHeight - 13)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: MixerStyle.rulerHeight)
        .background(MixerStyle.panel)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { onSeek(timeline.seconds(x: Double($0.location.x) + scrollX), false) }
            .onEnded { onSeek(timeline.seconds(x: Double($0.location.x) + scrollX), true) })
        .help("Click or drag to move the playhead.")
    }

    /// "0:15", "1:00", "12:30"; with tenths when zoomed far in, "0:01.5".
    static func label(_ seconds: Double, tenths: Bool = false) -> String {
        guard tenths else {
            let s = Int(seconds.rounded())
            return String(format: "%d:%02d", s / 60, s % 60)
        }
        let t = Int((seconds * 10).rounded())
        return String(format: "%d:%02d.%d", t / 600, t / 10 % 60, t % 10)
    }
}
