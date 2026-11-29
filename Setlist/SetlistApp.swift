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

        // One mixer window per folder, keyed by the folder's id.
        WindowGroup("Mixer", id: "mixer", for: UUID.self) { $jobID in
            if let jobID {
                MixerView(jobID: jobID)
                    .environment(model)
                    .environment(player)
            }
        }
        .windowResizability(.contentMinSize)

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
