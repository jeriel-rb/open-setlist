import SetlistCore
import SwiftUI

extension CuePattern {
    /// "A Start · B Verse/groove · …", leaving out pads set to nothing.
    var preview: String {
        pads.enumerated().compactMap { slot, pad in
            pad.mark == .nothing ? nil : "\(CuePattern.letter(slot)) \(pad.name)"
        }
        .joined(separator: " · ")
    }

    static func letter(_ slot: Int) -> String {
        String(UnicodeScalar(UInt8(65 + slot)))
    }
}

extension CueColor {
    var swiftUI: Color { Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255) }

    var label: String {
        switch self {
        case .green: "Green"
        case .blue: "Blue"
        case .orange: "Orange"
        case .red: "Red"
        case .purple: "Purple"
        case .cyan: "Cyan"
        case .yellow: "Yellow"
        case .pink: "Pink"
        default: "Custom"
        }
    }
}

extension CueMark {
    /// Every place a pad can mark, in the order the menu lists them.
    static let choices: [CueMark] = [
        .start, .firstGroove, .drop(1), .drop(2), .drop(3), .breakdown(1), .breakdown(2),
        .beforeDrop(1, bars: 8), .beforeDrop(2, bars: 8), .beforeDrop(3, bars: 8),
        .beforeDrop(1, bars: 16), .beforeDrop(2, bars: 16), .beforeDrop(3, bars: 16),
        .outro, .nothing,
    ]

    var label: String {
        switch self {
        case .start: "Start (first beat)"
        case .firstGroove: "First groove"
        case let .drop(n): "Drop \(n)"
        case let .breakdown(n): "Breakdown \(n)"
        case let .beforeDrop(n, bars): "\(bars) bars before drop \(n)"
        case .outro: "Outro"
        case .nothing: "Nothing"
        }
    }
}

/// Settings → Hot cues: whether downloads get cues, and what the pads mark.
struct HotCueSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var editing = false

    var body: some View {
        @Bindable var model = model
        Section("Hot cues") {
            Toggle(isOn: $model.hotCuesByDefault) {
                Text("Add hot cues to every download")
                Text("Pads A–H go where the song changes, ready for rekordbox. Untick Hot cues on the download bar to skip them for one download.")
            }
            LabeledContent("Pads") {
                HStack {
                    Text(model.cuePattern.preview)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .foregroundStyle(.secondary)
                    Button("Edit Pattern…") { editing = true }
                }
            }
        }
        .sheet(isPresented: $editing) {
            CuePatternEditor(pattern: $model.cuePattern)
        }
    }
}

/// What each of the eight pads marks, its name and its colour.
struct CuePatternEditor: View {
    @Binding var pattern: CuePattern
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hot Cue Pattern").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Pad").foregroundStyle(.secondary)
                    Text("Marks").foregroundStyle(.secondary)
                    Text("Name").foregroundStyle(.secondary)
                    Text("Colour").foregroundStyle(.secondary)
                }
                ForEach(pattern.pads.indices, id: \.self) { slot in
                    GridRow {
                        Text(CuePattern.letter(slot))
                            .font(.body.weight(.semibold).monospaced())
                            .frame(width: 22, height: 22)
                            .background(pattern.pads[slot].color.swiftUI.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                            .foregroundStyle(.white)
                        Picker("Marks", selection: $pattern.pads[slot].mark) {
                            ForEach(CueMark.choices, id: \.self) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 190)
                        TextField("Name", text: $pattern.pads[slot].name)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 140)
                        Picker("Colour", selection: $pattern.pads[slot].color) {
                            ForEach(CueColor.palette, id: \.self) { color in
                                Label { Text(color.label) } icon: {
                                    Image(systemName: "circle.fill").foregroundStyle(color.swiftUI)
                                }
                                .tag(color)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 110)
                    }
                }
            }
            Text("Changing the pattern does not change cues already made. Right-click songs → Find Hot Cues to redo them.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Button("Reset to Default") { pattern = .standard }
                    .disabled(pattern == .standard)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}
