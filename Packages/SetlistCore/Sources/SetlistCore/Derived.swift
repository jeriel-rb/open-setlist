import Foundation

/// The four parts a song is split into.
public enum StemKind: String, Codable, CaseIterable, Sendable {
    case vocals, drums, bass, other

    public var displayName: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// What a file made from a song is.
public enum DerivedKind: Codable, Hashable, Sendable {
    case stem(StemKind)
    /// A pitch-shifted copy in another Camelot key.
    case key(camelot: String)

    /// A copy's title, its kind first: "[Vocals] One Chance - Knock2", "[8A] One Chance - Knock2".
    public func titled(_ song: String) -> String {
        switch self {
        case let .stem(kind): "[\(kind.displayName)] \(song)"
        case let .key(camelot): "[\(camelot)] \(song)"
        }
    }

    /// Added to the song's file name: "01 - A - B [Vocals].mp3", "01 - A - B (9A).mp3".
    public var suffix: String {
        switch self {
        case let .stem(kind): " [\(kind.displayName)]"
        case let .key(camelot): " (\(camelot))"
        }
    }

    public var displayName: String {
        switch self {
        case let .stem(kind): kind.displayName
        case let .key(camelot): "Key \(camelot)"
        }
    }
}

public enum DerivedStatus: String, Codable, Sendable {
    case working, done, failed
}

/// A file made from a song: a stem, or a copy in another key. Lives next to the song in its folder.
public struct DerivedFile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: DerivedKind
    /// The file's name inside the folder.
    public var fileName: String
    public var status: DerivedStatus
    public var note: String?
    public var bpm: Int?
    public var key: String?

    public init(kind: DerivedKind, fileName: String, status: DerivedStatus, bpm: Int? = nil, key: String? = nil) {
        self.id = UUID()
        self.kind = kind
        self.fileName = fileName
        self.status = status
        self.bpm = bpm
        self.key = key
    }
}

public extension Track {
    /// The file name a derived file of this song gets, from the song's own file name.
    func derivedFileName(for kind: DerivedKind) -> String {
        let file = URL(fileURLWithPath: outputPath ?? fileStem + ".mp3")
        return file.deletingPathExtension().lastPathComponent + kind.suffix + ".mp3"
    }
}

/// The Camelot wheel: 1A…12B, each number a fifth apart, A minor and B major.
public enum CamelotKey {
    public static let all: [String] = (1...12).flatMap { ["\($0)A", "\($0)B"] }

    /// The key's root as a pitch class (C = 0), or nil for a bad key.
    static func pitchClass(_ key: String) -> Int? {
        guard let letter = key.last, letter == "A" || letter == "B", let n = Int(key.dropLast()), (1...12).contains(n) else { return nil }
        // 8B is C major; each step round the wheel is a fifth. The minor key is the relative minor.
        let major = ((n - 8) * 7 % 12 + 12) % 12
        return letter == "B" ? major : (major + 9) % 12
    }

    /// Semitones to move from one key to another, the shortest way round (−5…+6).
    public static func semitones(from: String, to: String) -> Int? {
        guard let a = pitchClass(from), let b = pitchClass(to) else { return nil }
        let up = ((b - a) % 12 + 12) % 12
        return up > 6 ? up - 12 : up
    }

    /// The key `semitones` away from `key`, in the same mode.
    public static func shifted(_ key: String, by semitones: Int) -> String? {
        guard let letter = key.last, let pc = pitchClass(key) else { return nil }
        let target = ((pc + semitones) % 12 + 12) % 12
        return all.first { $0.last == letter && pitchClass($0) == target }
    }

    /// The keys that mix well with `key`: itself, its neighbours on the wheel, and the other mode.
    public static func compatible(with key: String) -> [String] {
        guard let letter = key.last, let n = Int(key.dropLast()), (1...12).contains(n) else { return [] }
        let down = n == 1 ? 12 : n - 1, up = n == 12 ? 1 : n + 1
        let other: Character = letter == "A" ? "B" : "A"
        return [key, "\(down)\(letter)", "\(up)\(letter)", "\(n)\(other)"]
    }
}
