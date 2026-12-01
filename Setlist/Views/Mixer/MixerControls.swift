import AppKit
import SetlistCore
import SwiftUI

/// Snapping to the bar or beat grid, as Audacity's Snap does. Holding ⌥ frees it for one drag.
struct MixerSnap {
    var isOn = true
    var unit = MixTimeline.SnapUnit.bar

    /// On unless ⌥ is held.
    var isActive: Bool { isOn && !NSEvent.modifierFlags.contains(.option) }

    func bar(_ bar: Double) -> Double {
        MixTimeline.snapped(bar: bar, to: unit, enabled: isActive)
    }
}

extension KeyCombo {
    /// The combo as SwiftUI takes it.
    var shortcut: KeyboardShortcut {
        let named: [String: KeyEquivalent] = ["space": .space, "delete": .delete, "home": .home, "end": .end,
                                              "return": .return, "left": .leftArrow, "right": .rightArrow]
        var flags: EventModifiers = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        return KeyboardShortcut(named[key] ?? KeyEquivalent(Character(key)), modifiers: flags)
    }
}

/// A square toolbar button with an SF Symbol, like Audacity's transport and tool buttons.
struct ToolButton: View {
    let symbol: String
    let help: String
    var tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint ?? .primary)
                .frame(width: 26, height: 22)
        }
        .buttonStyle(.bordered)
        .help(help)
    }
}

/// The mix's tempo: plain digits, taken on Return or when the field is left (40 to 220). Typing is never
/// reformatted under the cursor, which the system's number field does.
struct TempoField: View {
    let bpm: Int?
    var focus: FocusState<Bool>.Binding
    let onCommit: (Int) -> Void
    @State private var text = ""

    var body: some View {
        TextField("BPM", text: $text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .focused(focus)
            .frame(width: 54)
            .onAppear { text = bpm.map(String.init) ?? "" }
            .onChange(of: bpm) { _, new in if !focus.wrappedValue { text = new.map(String.init) ?? "" } }
            .onChange(of: text) { _, new in
                let digits = String(new.filter(\.isNumber).prefix(3))
                if digits != new { text = digits }
            }
            .onSubmit {
                commit()
                focus.wrappedValue = false
            }
            .onChange(of: focus.wrappedValue) { _, focused in if !focused { commit() } }
    }

    private func commit() {
        if let value = Int(text), value > 0 {
            let clamped = min(max(value, 40), 220)
            if clamped != bpm { onCommit(clamped) }
            text = String(clamped)
        } else {
            text = bpm.map(String.init) ?? ""
        }
    }
}

/// The time as Audacity shows it, "00h02m24.00s", on a dark field.
struct TimecodeView: View {
    let seconds: Double

    var body: some View {
        Text(Self.format(seconds))
            .font(.system(size: 17, weight: .medium, design: .monospaced))
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.35)))
    }

    static func format(_ seconds: Double) -> String {
        let s = max(0, seconds)
        return String(format: "%02dh%02dm%05.2fs", Int(s) / 3600, Int(s) / 60 % 60, s.truncatingRemainder(dividingBy: 60))
    }
}

/// A Camelot key list: an option at the top for "no key of its own" (the mix's "As recorded", a clip's
/// "Follow mix"), then the 24 keys, the original one marked "(original)".
struct KeyMenu: View {
    @Binding var selection: String?
    /// What nil is called in the list.
    let noneTitle: String
    /// The key marked "(original)".
    let original: String?
    var width: CGFloat = 210

    var body: some View {
        Picker("Key", selection: $selection) {
            Text(noneTitle).tag(String?.none)
            Divider()
            ForEach(CamelotKey.all, id: \.self) { key in
                Text("\(key)  \(KeyBadge.name(of: key))\(key == original ? "  (original)" : "")").tag(String?.some(key))
            }
        }
        .labelsHidden()
        .frame(width: width)
    }
}

/// A thin horizontal scroll bar, as under Audacity's timeline: the thumb shows the visible part of the
/// content and drags it along.
struct HorizontalScrollBar: View {
    let offset: Double
    let content: Double
    let visible: Double
    let onScroll: (Double) -> Void

    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            let track = geo.size.width
            let thumb = max(30, track * min(1, visible / max(content, 1)))
            let travel = max(1, track - thumb)
            let scrollable = max(1, content - visible)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.06))
                Capsule()
                    .fill(Color.white.opacity(dragStart == nil ? 0.28 : 0.45))
                    .frame(width: thumb)
                    .offset(x: CGFloat(offset / scrollable) * travel)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let start = dragStart ?? offset
                            dragStart = start
                            onScroll(start + Double(value.translation.width / travel) * scrollable)
                        }
                        .onEnded { _ in dragStart = nil })
            }
            .opacity(content > visible + 1 ? 1 : 0)
        }
        .frame(height: 8)
        .padding(.vertical, 2)
    }
}
