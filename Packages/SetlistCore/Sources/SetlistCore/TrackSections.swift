import Foundation

/// How loud a bar's bass is compared with the rest of the song.
public enum EnergyLevel: Int, Comparable, Sendable {
    /// The bass is mostly out.
    case low
    /// The bass is in, below the song's top.
    case groove
    /// The song's top level.
    case peak

    public static func < (a: EnergyLevel, b: EnergyLevel) -> Bool { a.rawValue < b.rawValue }
}

/// Where a song's parts start, as bar numbers counted from its first beat. The rules follow the usual
/// shape of club music: intro → drop 1 → breakdown → drop 2 → outro.
public struct TrackSections: Equatable, Sendable {
    /// The first bar at peak, where the beat fully comes in.
    public var firstGroove: Int?
    /// At most three drops, in order.
    public var drops: [Int]
    /// At most two breakdowns; breakdown k comes after drop k.
    public var breakdowns: [Int]
    /// The quieter stretch the song ends on, when it lasts 8 bars or more.
    public var outro: Int?

    public init(firstGroove: Int?, drops: [Int], breakdowns: [Int], outro: Int?) {
        self.firstGroove = firstGroove
        self.drops = drops
        self.breakdowns = breakdowns
        self.outro = outro
    }

    /// A bar is peak within this many dB of the song's loud bars (their 95th percentile).
    static let peakRange: Float = 4
    /// A bar is groove within this many dB; anything quieter is low.
    static let grooveRange: Float = 18

    /// Each bar's level. A run of one or two bars quieter than the bars on both sides (a fill, or the gap
    /// just before a drop or an outro) takes the level of the bars before it.
    public static func levels(bass: [Float]) -> [EnergyLevel] {
        guard !bass.isEmpty else { return [] }
        let sorted = bass.sorted()
        let position = 0.95 * Float(sorted.count - 1)
        let lower = Int(position), upper = min(lower + 1, sorted.count - 1)
        let reference = sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Float(lower))
        var levels: [EnergyLevel] = bass.map {
            $0 >= reference - peakRange ? .peak : $0 >= reference - grooveRange ? .groove : .low
        }

        var runs: [(start: Int, end: Int, level: EnergyLevel)] = []
        var i = 0
        while i < levels.count {
            var j = i
            while j < levels.count, levels[j] == levels[i] { j += 1 }
            runs.append((i, j, levels[i]))
            i = j
        }
        for k in runs.indices.dropFirst().dropLast() {
            let run = runs[k]
            if run.end - run.start <= 2, run.level < runs[k - 1].level, run.level < runs[k + 1].level {
                for bar in run.start..<run.end { levels[bar] = runs[k - 1].level }
            }
        }
        return levels
    }

    /// The sections of a song from the bass level of each of its bars.
    public static func detect(bass: [Float]) -> TrackSections {
        let levels = levels(bass: bass)
        let count = levels.count
        var result = TrackSections(firstGroove: nil, drops: [], breakdowns: [], outro: nil)
        guard let groove = levels.firstIndex(of: .peak) else { return result }
        result.firstGroove = groove

        // Every stretch below peak after the first groove, as half-open bar ranges.
        var stretches: [Range<Int>] = []
        var bar = groove
        while bar < count {
            guard levels[bar] < .peak else { bar += 1; continue }
            var end = bar
            while end < count, levels[end] < .peak { end += 1 }
            stretches.append(bar..<end)
            bar = end
        }
        func firstPeak(from start: Int) -> Int? { (start..<count).first { levels[$0] == .peak } }

        if let last = stretches.last, last.upperBound == count, last.count >= 8 { result.outro = last.lowerBound }
        let inner = stretches.filter { $0.upperBound < count }

        guard let firstEnd = inner.first(where: { $0.count >= 3 }), let drop1 = firstPeak(from: firstEnd.upperBound) else {
            return result
        }
        result.drops = [drop1]
        while result.drops.count < 3 {
            let candidates = inner.filter { $0.lowerBound > result.drops.last! && $0.count >= 8 }
            guard let breakdown = candidates.max(by: { $0.count < $1.count }) else { break }
            if result.breakdowns.count < 2 { result.breakdowns.append(breakdown.lowerBound) }
            guard let next = firstPeak(from: breakdown.upperBound) else { break }
            result.drops.append(next)
        }
        return result
    }
}
