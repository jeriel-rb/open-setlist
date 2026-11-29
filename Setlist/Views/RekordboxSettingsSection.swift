import AppKit
import SetlistCore
import SwiftUI

/// Settings → rekordbox: whether rekordbox shows Setlist's folders, and how to import them.
struct RekordboxSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var connecting = false

    private var status: String {
        if model.isRekordboxConnected { return "Connected" }
        return model.isRekordboxInstalled ? "Not connected" : "rekordbox is not installed"
    }

    var body: some View {
        Section("rekordbox") {
            LabeledContent("Status") {
                HStack {
                    if model.isRekordboxConnected {
                        Label(status, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .fontWeight(.medium)
                    } else {
                        Label(status, systemImage: model.isRekordboxInstalled ? "circle.dashed" : "xmark.circle")
                            .foregroundStyle(.secondary)
                    }
                    if model.isRekordboxConnected {
                        Button("Show File in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([model.rekordboxXMLURL])
                        }
                    } else if model.isRekordboxInstalled {
                        Button("Connect…") { connecting = true }
                    }
                }
            }
            Text("Every Setlist folder shows up as a playlist, with its hot cues, under rekordbox xml (the <> icon) in rekordbox's sidebar. Press refresh there to see new downloads, then right-click a folder → Import Playlist, or drag songs onto your own playlists.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .sheet(isPresented: $connecting) { ConnectRekordboxSheet() }
        .onAppear { model.refreshRekordboxStatus() }
    }
}

/// Points rekordbox at Setlist's library file, once rekordbox has been quit.
struct ConnectRekordboxSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var rekordboxRunning = false
    @State private var failure: String?
    @State private var connected = false

    static let manualSteps = "To do it by hand in rekordbox: Preferences → Advanced → Database → rekordbox xml → Imported Library → Browse, and pick rekordbox.xml in your Setlist folder. Then Preferences → View → Layout → tick rekordbox xml."

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Show Setlist in rekordbox").font(.headline)
            Text("Setlist keeps a rekordbox library file in your Setlist folder, with every folder as a playlist and every song's hot cues. Connecting changes two of rekordbox's settings so it shows that file. A backup of rekordbox's settings is kept next to them.")
                .fixedSize(horizontal: false, vertical: true)
            if connected {
                Label("Connected. In rekordbox, click the <> icon in the sidebar, press refresh, then right-click a folder → Import Playlist.",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let failure {
                VStack(alignment: .leading, spacing: 6) {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(Self.manualSteps).font(.callout).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else if rekordboxRunning {
                Label("Quit rekordbox to continue (⌘Q in rekordbox). Its settings can only be changed while it is closed.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(connected ? "Done" : "Cancel") { dismiss() }
                if !connected {
                    Button("Connect") { connect() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(rekordboxRunning)
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { rekordboxRunning = model.isRekordboxRunning }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            rekordboxRunning = model.isRekordboxRunning
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            rekordboxRunning = model.isRekordboxRunning
        }
    }

    private func connect() {
        switch model.connectRekordbox() {
        case .connected: connected = true
        case .rekordboxRunning: rekordboxRunning = true
        case let .failed(message): failure = message
        }
    }
}
