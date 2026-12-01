import SwiftUI

@main
struct SetlistApp: App {
    @State private var model = AppModel()
    @State private var player = Player()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .environment(player)
                #if DEBUG
                .onAppear { WindowSnapshotter.shared.startIfAsked() }
                #endif
        }
        .windowToolbarStyle(.unified)
        .commands { HelpCommands(model: model) }

        // One mixer for the whole library, in a window of its own (Window → Mixer, ⇧⌘M). Songs and stems
        // are dragged in from a folder's table, or added with right-click → Add to Mixer.
        Window("Mixer", id: MixerView.windowID) {
            MixerView()
                .environment(model)
                .environment(player)
        }
        .defaultSize(width: 1000, height: 620)
        .keyboardShortcut("m", modifiers: [.command, .shift])

        Window("Setlist Help", id: HelpCommands.windowID) {
            HelpView()
        }
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

/// Help → Setlist Help (⌘?) opens the app's own help window instead of the empty system one.
struct HelpCommands: Commands {
    static let windowID = "help"
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Setlist Help") { openWindow(id: Self.windowID) }
                .keyboardShortcut("?", modifiers: .command)
            Button("How to Import into rekordbox") { model.showRekordboxGuide = true }
            Button("Show Welcome Again") { model.showWelcomeAgain() }
        }
    }
}
