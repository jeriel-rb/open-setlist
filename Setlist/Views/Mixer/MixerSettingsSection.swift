import SetlistCore
import SwiftUI

/// Settings → Mixer: whose shortcuts the mixer uses, and what each key does there. The mixer's toolbar has
/// the same choice; both read and write one setting.
struct MixerSettingsSection: View {
    @AppStorage("mixerKeymap") private var keymapName = MixerKeymap.capcut.rawValue

    private var keymap: MixerKeymap { MixerKeymap(rawValue: keymapName) ?? .capcut }

    var body: some View {
        Section {
            Picker("Shortcuts like", selection: $keymapName) {
                ForEach(MixerKeymap.allCases) { map in Text(map.displayName).tag(map.rawValue) }
            }
        } header: {
            Text("Keyboard shortcuts")
        } footer: {
            Text("The mixer's keys work the way they do in the editor you pick. Pinch or ⌘-scroll zooms and ⌥ drags off the grid in every preset.")
        }
        Section("\(keymap.displayName) keys") {
            ForEach(MixerAction.allCases, id: \.self) { action in
                LabeledContent(action.title) {
                    if let combo = keymap.combo(for: action) {
                        Text(combo.display).monospaced()
                    } else {
                        Text("no key").foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }
}
