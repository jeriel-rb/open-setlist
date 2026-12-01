import Foundation

/// The arithmetic of the mixer's timeline, with no drawing in it: where a moment or a bar is at the
/// current zoom, how far the zoom goes, zooming around the pointer, the ruler's labels, the bar lines,
/// snapping and scrolling.
public struct MixTimeline: Equatable, Sendable {
    /// Points per second on screen.
    public var pointsPerSecond: Double
    /// Seconds in one bar of the mix.
    public var barLength: Double

    public init(pointsPerSecond: Double, barLength: Double) {
        self.pointsPerSecond = pointsPerSecond
        self.barLength = barLength
    }

    public var pointsPerBar: Double { pointsPerSecond * barLength }

    public func x(seconds: Double) -> Double { seconds * pointsPerSecond }
    public func x(bar: Double) -> Double { x(seconds: bar * barLength) }
    public func seconds(x: Double) -> Double { max(0, x / pointsPerSecond) }
    public func bar(x: Double) -> Double { seconds(x: x) / barLength }

    // MARK: Zoom

    /// The zoom that shows the whole mix in `visibleWidth`, with 40 points to spare at the end. Mixes under
    /// 30 s are fitted as if they were 30 s long, so one short clip is not blown up to fill the window.
    public static func fit(duration: Double, visibleWidth: Double) -> Double {
        max(0.1, visibleWidth - 40) / max(duration, 30)
    }

    /// How far the zoom goes: out to a quarter of the fit, in to 1600 points a second (well under a
    /// millisecond a point), close enough to put a clip's edge exactly on a downbeat. Only the visible part
    /// of the timeline is drawn, so a long mix can go as far in as a short one.
    public static func zoomRange(duration: Double, visibleWidth: Double) -> ClosedRange<Double> {
        let fit = fit(duration: duration, visibleWidth: visibleWidth)
        let closest = max(fit, 1600)
        return (fit / 4)...closest
    }

    /// Zooms by `factor`, keeping the moment under `anchor` (points into the visible part, which is
    /// scrolled by `scrollX`) where it is, the way a pinch or ⌘-scroll does in Audacity.
    public func zoomed(by factor: Double, around anchor: Double, scrollX: Double,
                       range: ClosedRange<Double>) -> (timeline: MixTimeline, scrollX: Double) {
        let moment = seconds(x: scrollX + anchor)
        var zoomed = self
        zoomed.pointsPerSecond = min(range.upperBound, max(range.lowerBound, pointsPerSecond * factor))
        return (zoomed, max(0, zoomed.x(seconds: moment) - anchor))
    }

    /// A scroll offset kept within the content.
    public static func clampScroll(_ x: Double, content: Double, visible: Double) -> Double {
        min(max(0, x), max(0, content - visible))
    }

    // MARK: Ruler and grid

    /// The ruler's labels, a round number of seconds at least `minSpacing` points apart, and the ticks
    /// between them, five to a label.
    public func rulerSteps(minSpacing: Double = 70) -> (major: Double, minor: Double) {
        let major = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600].first { $0 * pointsPerSecond >= minSpacing } ?? 1200
        return (major, major / 5)
    }

    /// The bar lines' step, in bars: beats when zoomed far in, then every bar, every 4, 16 or 64 as bars
    /// get narrower, so lines stay at least 16 points apart.
    public func gridStep() -> Double {
        [0.0625, 0.25, 1, 4, 16, 64].first { $0 * pointsPerBar >= 16 } ?? 256
    }

    // MARK: Snapping

    public enum SnapUnit: String, CaseIterable, Identifiable, Sendable {
        case bar = "Bar", beat = "Beat"
        public var id: String { rawValue }
        /// In bars.
        public var size: Double { self == .bar ? 1 : 0.25 }
    }

    /// A bar position on the grid when snapping is on; never before the start.
    public static func snapped(bar: Double, to unit: SnapUnit, enabled: Bool) -> Double {
        guard enabled else { return max(0, bar) }
        return max(0, (bar / unit.size).rounded() * unit.size)
    }

    /// A moment for the playhead: pulled onto the grid line when it is within `reach` points of one, else
    /// left where it is. A click zoomed far in lands where it was made, not a whole bar away.
    public func magnetic(seconds: Double, to unit: SnapUnit, enabled: Bool, reach: Double = 8) -> Double {
        let free = max(0, seconds)
        guard enabled else { return free }
        let line = MixTimeline.snapped(bar: free / barLength, to: unit, enabled: true) * barLength
        return abs(x(seconds: line) - x(seconds: free)) <= reach ? line : free
    }
}

public extension Mix {
    /// Moves the track at `from` so it ends up at `to`, the others closing up around it.
    mutating func moveLane(from: Int, to: Int) {
        guard lanes.indices.contains(from) else { return }
        let lane = lanes.remove(at: from)
        lanes.insert(lane, at: min(max(0, to), lanes.count))
    }

    /// Cuts at a bar, the way ⌘B does in CapCut: every clip the bar falls inside, or only those in `only`.
    /// Each becomes two clips. `rate` is each clip's playback speed in the mix. Returns the clips cut.
    @discardableResult
    mutating func cut(atBar bar: Double, only: Set<UUID>?, rate: (MixClip) -> Double) -> [UUID] {
        var cut: [UUID] = []
        for li in lanes.indices {
            for clip in lanes[li].clips where only?.contains(clip.id) ?? true {
                if lanes[li].split(clipID: clip.id, atBar: bar, barLength: barLength, rate: rate(clip)) { cut.append(clip.id) }
            }
        }
        return cut
    }
}
