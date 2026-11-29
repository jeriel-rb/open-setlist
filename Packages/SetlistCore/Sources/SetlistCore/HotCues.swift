import Foundation

/// The place in a song a hot cue pad marks.
public enum CueMark: Codable, Hashable, Sendable {
    /// The first beat.
    case start
    /// Where the beat first fully comes in.
    case firstGroove
    /// The nth drop, counted from 1.
    case drop(Int)
    /// The nth breakdown, counted from 1.
    case breakdown(Int)
    /// `bars` bars before the nth drop.
    case beforeDrop(Int, bars: Int)
    /// The quieter stretch the song ends on.
    case outro
    /// The pad is left empty.
    case nothing
}

/// A hot cue colour as rekordbox stores it.
public struct CueColor: Codable, Hashable, Sendable {
    public let red: Int
    public let green: Int
    public let blue: Int

    public init(red: Int, green: Int, blue: Int) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let green = CueColor(red: 40, green: 226, blue: 20)
    public static let blue = CueColor(red: 48, green: 90, blue: 255)
    public static let orange = CueColor(red: 255, green: 140, blue: 0)
    public static let red = CueColor(red: 230, green: 40, blue: 40)
    public static let purple = CueColor(red: 170, green: 60, blue: 255)
    public static let cyan = CueColor(red: 0, green: 200, blue: 220)
    public static let yellow = CueColor(red: 230, green: 210, blue: 0)
    public static let pink = CueColor(red: 230, green: 70, blue: 200)

    public static let palette: [CueColor] = [.green, .blue, .orange, .red, .purple, .cyan, .yellow, .pink]
}

/// What one pad (A–H) marks, and how it is labelled.
public struct CuePad: Codable, Equatable, Sendable {
    public var mark: CueMark
    public var name: String
    public var color: CueColor

    public init(mark: CueMark, name: String, color: CueColor) {
        self.mark = mark
        self.name = name
        self.color = color
    }
}

/// The eight pads A–H, in order.
public struct CuePattern: Codable, Equatable, Sendable {
    public var pads: [CuePad]

    public init(pads: [CuePad]) {
        self.pads = pads
    }

    public static let standard = CuePattern(pads: [
        CuePad(mark: .start, name: "Start", color: .green),
        CuePad(mark: .firstGroove, name: "Verse/groove", color: .blue),
        CuePad(mark: .beforeDrop(1, bars: 8), name: "Build-up", color: .orange),
        CuePad(mark: .drop(1), name: "Drop", color: .red),
        CuePad(mark: .breakdown(1), name: "Breakdown", color: .purple),
        CuePad(mark: .beforeDrop(2, bars: 8), name: "Build-up 2", color: .orange),
        CuePad(mark: .drop(2), name: "Drop 2", color: .red),
        CuePad(mark: .outro, name: "Outro", color: .cyan),
    ])
}

/// A hot cue found in a song: pad `slot` (0 = A) at `seconds` from the start of the file.
public struct HotCue: Codable, Equatable, Sendable {
    public var slot: Int
    public var name: String
    public var seconds: Double
    public var color: CueColor
    public var mark: CueMark

    public init(slot: Int, name: String, seconds: Double, color: CueColor, mark: CueMark) {
        self.slot = slot
        self.name = name
        self.seconds = seconds
        self.color = color
        self.mark = mark
    }
}

extension CuePattern {
    /// The pads' cues for a song with these sections, on this grid. A pad whose place the song does not
    /// have (no second drop, say), or that falls outside the song's `barCount` bars, is left out.
    public func cues(for sections: TrackSections, grid: BeatGrid, barCount: Int) -> [HotCue] {
        func element(_ list: [Int], _ n: Int) -> Int? { n >= 1 && n <= list.count ? list[n - 1] : nil }
        return pads.enumerated().compactMap { slot, pad -> HotCue? in
            let bar: Int?
            switch pad.mark {
            case .start: bar = 0
            case .firstGroove: bar = sections.firstGroove
            case let .drop(n): bar = element(sections.drops, n)
            case let .breakdown(n): bar = element(sections.breakdowns, n)
            case let .beforeDrop(n, bars): bar = element(sections.drops, n).map { $0 - bars }
            case .outro: bar = sections.outro
            case .nothing: bar = nil
            }
            guard let bar, bar >= 0, bar < barCount else { return nil }
            return HotCue(slot: slot, name: pad.name, seconds: grid.time(ofBar: bar), color: pad.color, mark: pad.mark)
        }
    }
}
