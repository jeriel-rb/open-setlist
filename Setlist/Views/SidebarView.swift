import SwiftUI
import SetlistCore

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    /// The history row being renamed in place.
    @State private var renamingID: UUID?
    @State private var jobToTrash: Job?

    /// The folder songs are being added to, while Text, Link or YouTube Set is on screen.
    private var addingTarget: UUID? {
        model.isOnNewScreen ? model.addTargetJob?.id : nil
    }

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section("New") {
                Label("Text", systemImage: "text.alignleft")
                    .tag(SidebarItem.text)
                Label("Link", systemImage: "link")
                    .tag(SidebarItem.link)
                Label { Text("YouTube Set") } icon: { JobIcon(name: "brand-youtube") }
                    .tag(SidebarItem.youtubeSet)
                // Opens the mixer window rather than a page here, so it has no tag and never takes the
                // selection: the main window keeps showing what it showed. (The tap gesture would swallow
                // a selecting click, see CLAUDE.md, which is what this row wants.) The line above it sets
                // it apart from the screens that start downloads; a Divider row of its own is a whole row tall.
                Label("Mixer", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 10)
                    .overlay(alignment: .top) { Divider() }
                    .contentShape(Rectangle())
                    .onTapGesture { openWindow(id: MixerView.windowID) }
                    .help("Open the mixer window (⇧⌘M). Drag songs and stems into it from any folder.")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { openWindow(id: MixerView.windowID) }
            }
            Section("History") {
                if model.jobs.isEmpty {
                    Text("No downloads yet")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
                ForEach(model.jobs) { job in
                    HistoryRow(job: job, isRenaming: renamingID == job.id,
                               isAddTarget: addingTarget == job.id) { newName in
                        if let newName { model.requestRename(.job(job, newName)) }
                        renamingID = nil
                    }
                    // While songs are being added somewhere, the other folders step back. They can
                    // still be opened; the songs keep going to the marked one.
                    .opacity(addingTarget != nil && addingTarget != job.id ? 0.45 : 1)
                    .tag(SidebarItem.job(job.id))
                    .contextMenu {
                        Button("Rename") { renamingID = job.id }
                        Menu("Icon") {
                            Picker("Icon", selection: Binding(get: { job.displayIcon }, set: { model.setIcon($0, of: job) })) {
                                ForEach(Job.iconChoices, id: \.self) { name in
                                    Label { Text(JobIcon.label(name)) } icon: { JobIcon(name: name) }.tag(name)
                                }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        }
                        Button("Show in Finder") { model.revealInFinder(job) }
                        if model.addableJobs.contains(where: { $0.id == job.id }), model.addTarget != job.id {
                            Button("Add Songs Here…") { model.addSongs(to: job) }
                        }
                        if !model.isBusy(job), job.tracks.contains(where: { $0.status == .done }) {
                            Button("Rename Files…") { model.renameFilesRequest = job }
                        }
                        Button("Find Hot Cues") { model.findCues(for: nil, in: job) }
                            .disabled(model.isBusy(job) || job.canResumeMix)
                        if model.isRekordboxInstalled {
                            Button("Open in rekordbox") { model.openInRekordbox() }
                        }
                        if !model.derivedQueue.filter({ $0.jobID == job.id }).isEmpty {
                            Button("Stop Waiting Stem Work") { model.cancelDerivedWork(in: job) }
                        }
                        if !model.isRunning(job), job.retryableCount > 0 {
                            Button("Retry \(job.retryableCount) Failed") { model.retry(job) }
                        }
                        Divider()
                        Button("Move to Trash…", role: .destructive) { jobToTrash = job }
                            .disabled(model.isBusy(job))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack {
                    SettingsLink {
                        Label("Settings", systemImage: "gearshape")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .help("Theme, file names, download folder and more (⌘,)")
                    Button {
                        openWindow(id: HelpCommands.windowID)
                    } label: {
                        Label("Help", systemImage: "questionmark.circle")
                            .labelStyle(.iconOnly)
                            .contentShape(Rectangle())
                    }
                    .help("What the screens, marks and tags mean (⌘?)")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .onDeleteCommand {
            if case let .job(id) = model.selection, let job = model.job(id: id), !model.isBusy(job) {
                jobToTrash = job
            }
        }
        .confirmationDialog(
            "Move “\(jobToTrash?.name ?? "")” to the Trash?",
            isPresented: Binding(get: { jobToTrash != nil }, set: { if !$0 { jobToTrash = nil } }),
            presenting: jobToTrash
        ) { job in
            Button("Move to Trash", role: .destructive) { model.moveToTrash(job) }
        } message: { job in
            Text("The folder \(model.directory(of: job)?.tildePath ?? job.name) and the songs in it go to the Trash. You can put them back from there.")
        }
    }
}
