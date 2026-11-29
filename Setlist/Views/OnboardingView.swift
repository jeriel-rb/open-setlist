import SetlistCore
import SwiftUI

/// The first-run welcome: where the Setlist folder goes, whether downloads get hot cues, and whether
/// rekordbox shows the folders. People who used Setlist before only see the new pages.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var index = 0
    @State private var findCuesForExisting = false
    @State private var connecting = false

    private var steps: [OnboardingStep] { model.onboardingSteps }
    private var isLast: Bool { index >= steps.count - 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if steps.indices.contains(index) {
                page(steps[index])
                    .frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
            }
            HStack {
                if steps.count > 1 {
                    Text("\(index + 1) of \(steps.count)").foregroundStyle(.secondary)
                }
                Spacer()
                if index > 0 {
                    Button("Back") { index -= 1 }
                }
                Button(isLast ? "Start" : "Next") {
                    if isLast {
                        model.finishOnboarding(findCuesForExisting: findCuesForExisting)
                    } else {
                        index += 1
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .interactiveDismissDisabled()
        .sheet(isPresented: $connecting) { ConnectRekordboxSheet() }
    }

    @ViewBuilder
    private func page(_ step: OnboardingStep) -> some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 12) {
            switch step {
            case .welcome:
                Text("Welcome to Setlist").font(.title2.bold())
                Text("Paste a tracklist, links or a YouTube mix and get a folder of numbered MP3s.")
                Text("A few choices first. You can change all of them later in Settings.")
                    .foregroundStyle(.secondary)

            case .folder:
                Text("Your Setlist folder").font(.title2.bold())
                Text("Everything Setlist downloads goes in one folder, with a folder inside it for each download.")
                Label(model.outputRoot.tildePath, systemImage: "folder")
                    .font(.body.monospaced())
                Button("Choose Another Place…") { model.chooseOutputFolder() }
                Text("Picking Desktop makes Desktop/Setlist.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

            case .hotCues:
                Text("Hot cues").font(.title2.bold())
                Text("Setlist can set pads A–H where each song changes, ready for rekordbox.")
                Toggle("Add hot cues to every download", isOn: $model.hotCuesByDefault)
                Text(model.cuePattern.preview)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if model.isExistingUser, model.songsWithFiles > 0 {
                    Toggle("Also find hot cues for the \(model.songsWithFiles) songs you already have", isOn: $findCuesForExisting)
                }
                Text("Change this anytime in Settings.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

            case .rekordbox:
                Text("rekordbox").font(.title2.bold())
                Text("Show your Setlist folders in rekordbox? Each folder becomes a playlist there, with its hot cues, under rekordbox xml (the <> icon).")
                if model.isRekordboxConnected {
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    HStack {
                        Button("Connect…") { connecting = true }
                        Button("Not Now") {
                            if isLast {
                                model.finishOnboarding(findCuesForExisting: findCuesForExisting)
                            } else {
                                index += 1
                            }
                        }
                    }
                    Text("You can connect later in Settings.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

            case .ready:
                Text("Ready").font(.title2.bold())
                Label { Text("**Text**: paste a tracklist") } icon: { Image(systemName: "text.alignleft") }
                Label { Text("**Link**: paste YouTube, SoundCloud or Spotify links") } icon: { Image(systemName: "link") }
                Label { Text("**YouTube Set**: paste one mix and Setlist names its songs") } icon: { Image(systemName: "play.rectangle") }
            }
        }
    }
}
