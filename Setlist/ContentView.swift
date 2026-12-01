import SwiftUI
import SetlistCore

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            switch model.selection {
            case .text, .none:
                PasteListView()
            case .link:
                LinkView()
            case .youtubeSet:
                YouTubeSetView()
            case .mixer:
                MixerView()
            case let .job(id):
                if let job = model.job(id: id) {
                    // One view per job, so a half-typed title never carries over to the next job you open.
                    JobProgressView(job: job)
                        .id(job.id)
                } else {
                    ContentUnavailableView("Job not found", systemImage: "questionmark.folder")
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if player.isVisible { MiniPlayerView() }
        }
        // The mixer needs the sidebar (~220), its browser (up to 300) and the lanes' header (~710) side by
        // side. The window's minimum is this number, not what the content needs: below it the content clips.
        .frame(minWidth: model.selection == .mixer ? 1260 : 820, minHeight: 520)
        .onAppear {
            model.applyAppearance()
            #if DEBUG
            // `-debugOpenMixer YES` opens the mixer, for pictures.
            if UserDefaults.standard.bool(forKey: "debugOpenMixer") { model.selection = .mixer }
            #endif
        }
        // Coming back from Finder: pick up folders that were renamed, moved or deleted meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.reloadJobs()
        }
        .sheet(isPresented: Binding(get: { model.extractRequest != nil }, set: { if !$0 { model.extractRequest = nil } })) {
            if let request = model.extractRequest {
                ExtractStemsSheet(job: request.job, tracks: request.tracks).environment(model)
            }
        }
        .sheet(isPresented: Binding(get: { model.keyRequest != nil }, set: { if !$0 { model.keyRequest = nil } })) {
            if let request = model.keyRequest {
                ChangeKeySheet(job: request.job, track: request.track).environment(model)
            }
        }
        .sheet(item: $model.renameFilesRequest) { job in
            RenameFilesSheet(job: job)
                .environment(model)
        }
        .sheet(isPresented: $model.showRekordboxGuide) {
            RekordboxGuideSheet()
                .environment(model)
        }
        .sheet(isPresented: $model.showConnectRekordbox) {
            ConnectRekordboxSheet()
                .environment(model)
        }
        .sheet(isPresented: $model.showOnboarding) {
            OnboardingView()
                .environment(model)
        }
        .confirmationDialog("Rename while rekordbox is connected?", isPresented: Binding(
            get: { model.pendingRename != nil },
            set: { if !$0 { model.cancelPendingRename() } }
        ), titleVisibility: .visible) {
            Button("Rename") { model.confirmPendingRename() }
            Button("Cancel", role: .cancel) { model.cancelPendingRename() }
        } message: {
            Text("Songs from this folder that you already imported into rekordbox will show as missing there. Use rekordbox's Relocate to find them.")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}
