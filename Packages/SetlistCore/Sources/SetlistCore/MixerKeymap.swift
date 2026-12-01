import Foundation

/// A key with its modifiers. `key` is one character, or a name: space, delete, home, end, return, left, right.
public struct KeyCombo: Hashable, Sendable {
    public enum Modifier: String, CaseIterable, Sendable { case control, option, shift, command }

    public let key: String
    public let modifiers: Set<Modifier>

    public init(_ key: String, _ modifiers: Set<Modifier> = []) {
        self.key = key
        self.modifiers = modifiers
    }

    /// "⌘B", "⇧Z", "⌫", "Space".
    public var display: String {
        let glyphs: [(Modifier, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let names = ["space": "Space", "delete": "⌫", "home": "Home", "end": "End", "return": "↩", "left": "←", "right": "→"]
        return glyphs.filter { modifiers.contains($0.0) }.map(\.1).joined() + (names[key] ?? key.uppercased())
    }
}

/// What the mixer's keys can do.
public enum MixerAction: String, CaseIterable, Sendable {
    case playPause, cut, trimStart, trimEnd, duplicate, copy, paste, delete, muteClip
    case zoomIn, zoomOut, zoomFit, toStart, toEnd, toggleSnap

    public var title: String {
        switch self {
        case .playPause: "Play / Pause"
        case .cut: "Cut at Playhead"
        case .trimStart: "Trim Start to Playhead"
        case .trimEnd: "Trim End to Playhead"
        case .duplicate: "Duplicate"
        case .copy: "Copy"
        case .paste: "Paste"
        case .delete: "Delete"
        case .muteClip: "Mute Clip"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .zoomFit: "Fit the Mix"
        case .toStart: "To the Start"
        case .toEnd: "To the End"
        case .toggleSnap: "Snap On / Off"
        }
    }
}

/// The mixer's shortcuts, as the editors people already know have them.
public enum MixerKeymap: String, CaseIterable, Identifiable, Sendable {
    case capcut, ableton, audacity, logic

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .capcut: "CapCut"
        case .ableton: "Ableton Live"
        case .audacity: "Audacity"
        case .logic: "Logic Pro"
        }
    }

    /// The combo for an action; nil when that editor has none for it.
    public func combo(for action: MixerAction) -> KeyCombo? {
        // The same everywhere.
        switch action {
        case .playPause: return KeyCombo("space")
        case .copy: return KeyCombo("c", [.command])
        case .paste: return KeyCombo("v", [.command])
        case .delete: return KeyCombo("delete")
        default: break
        }
        switch (self, action) {
        case (.capcut, .cut): return KeyCombo("b", [.command])
        case (.capcut, .trimStart): return KeyCombo("q")
        case (.capcut, .trimEnd): return KeyCombo("w")
        case (.capcut, .duplicate): return KeyCombo("d", [.command])
        case (.capcut, .muteClip): return KeyCombo("v")
        case (.capcut, .zoomIn): return KeyCombo("=", [.command])
        case (.capcut, .zoomOut): return KeyCombo("-", [.command])
        case (.capcut, .zoomFit): return KeyCombo("z", [.shift])
        case (.capcut, .toStart): return KeyCombo("home")
        case (.capcut, .toEnd): return KeyCombo("end")
        case (.capcut, .toggleSnap): return KeyCombo("n")

        case (.ableton, .cut): return KeyCombo("e", [.command])
        case (.ableton, .duplicate): return KeyCombo("d", [.command])
        case (.ableton, .muteClip): return KeyCombo("0")
        case (.ableton, .zoomIn): return KeyCombo("=")
        case (.ableton, .zoomOut): return KeyCombo("-")
        case (.ableton, .zoomFit): return KeyCombo("z")
        case (.ableton, .toStart): return KeyCombo("home")
        case (.ableton, .toEnd): return KeyCombo("end")
        case (.ableton, .toggleSnap): return KeyCombo("4", [.command])

        case (.audacity, .cut): return KeyCombo("i", [.command])
        case (.audacity, .duplicate): return KeyCombo("d", [.command])
        case (.audacity, .zoomIn): return KeyCombo("1", [.command])
        case (.audacity, .zoomOut): return KeyCombo("3", [.command])
        case (.audacity, .zoomFit): return KeyCombo("f", [.command])
        case (.audacity, .toStart): return KeyCombo("home")
        case (.audacity, .toEnd): return KeyCombo("end")

        case (.logic, .cut): return KeyCombo("t", [.command])
        case (.logic, .trimStart): return KeyCombo("[", [.command])
        case (.logic, .trimEnd): return KeyCombo("]", [.command])
        case (.logic, .duplicate): return KeyCombo("r", [.command])
        case (.logic, .muteClip): return KeyCombo("m", [.control])
        case (.logic, .zoomIn): return KeyCombo("right", [.command])
        case (.logic, .zoomOut): return KeyCombo("left", [.command])
        case (.logic, .zoomFit): return KeyCombo("z")
        case (.logic, .toStart): return KeyCombo("return")
        case (.logic, .toggleSnap): return KeyCombo("g", [.command])

        default: return nil
        }
    }
}
