import SetlistCore
import SwiftUI

/// The first-run welcome: what Setlist does, where its folder goes, hot cues, and rekordbox. Each page
/// leads with a moving illustration; people who used Setlist before only see the new pages.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var index = 0
    @State private var forward = true
    @State private var findCuesForExisting = false
    @State private var connecting = false
    /// Counted once: it reads every song's file.
    @State private var songsWithFiles = 0

    init() {
        #if DEBUG
        // `-onboardingPage N` opens the welcome on page N, for pictures of each page.
        _index = State(initialValue: UserDefaults.standard.integer(forKey: "onboardingPage"))
        #endif
    }

    private var steps: [OnboardingStep] { model.onboardingSteps }
    private var step: OnboardingStep { steps.indices.contains(index) ? steps[index] : .ready }
    private var isLast: Bool { index >= steps.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                page(step)
                    .id(step)
                    .transition(.asymmetric(
                        insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()

            Divider()
            HStack(spacing: 12) {
                if steps.count > 1 { PageDots(count: steps.count, current: index) }
                Spacer()
                if index > 0 {
                    Button("Back") { go(-1) }
                        .controlSize(.large)
                }
                Button(primaryTitle) { isLast ? finish() : go(1) }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 18)
        }
        .frame(width: 760, height: 690)
        .interactiveDismissDisabled()
        .sheet(isPresented: $connecting) { ConnectRekordboxSheet() }
        .onAppear { songsWithFiles = model.songsWithFiles }
    }

    private var primaryTitle: String {
        if isLast { return step == .ready ? "Start Using Setlist" : "Done" }
        return step == .welcome ? "Let's Get Started" : "Continue"
    }

    private func go(_ delta: Int) {
        forward = delta > 0
        withAnimation(.smooth(duration: 0.45)) { index = min(max(0, index + delta), steps.count - 1) }
    }

    private func finish() {
        model.finishOnboarding(findCuesForExisting: findCuesForExisting)
    }

    // MARK: Pages

    @ViewBuilder
    private func page(_ step: OnboardingStep) -> some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 0) {
            switch step {
            case .welcome:
                LoopingVideo(name: "welcome", stillAt: 6.5)
                heading("Turn a tracklist into a folder of songs",
                        "Paste a tracklist, some links, or one YouTube mix. Setlist finds every song and saves it as a numbered MP3, with its tempo, key and hot cues.")
                HStack(spacing: 18) {
                    Text("Works with").foregroundStyle(.secondary)
                    ForEach(["youtube", "soundcloud", "spotify"], id: \.self) { name in
                        Label { Text(name == "youtube" ? "YouTube" : name == "soundcloud" ? "SoundCloud" : "Spotify") } icon: { JobIcon(name: "brand-" + name) }
                    }
                }
                .font(.title3)
                .padding(.top, 14)

            case .folder:
                FolderStage(path: model.outputRoot.tildePath)
                heading("Where should your music go?",
                        "Everything Setlist downloads goes in one folder, with a folder inside it for each download.")
                HStack(spacing: 6) {
                    Text("Your music will be saved in")
                    Button(model.outputRoot.tildePath) { model.chooseOutputFolder() }
                        .buttonStyle(.link)
                        .font(.body.weight(.semibold))
                        .help("Choose another place. Picking Desktop makes Desktop/Setlist.")
                    Text("· click to change").foregroundStyle(.secondary)
                }
                .font(.title3)
                .padding(.top, 14)

            case .hotCues:
                LoopingVideo(name: "hotcues", stillAt: 8.5)
                if model.isExistingUser { newLabel }
                heading("Hot cues, set for you",
                        "Setlist marks where each song changes, like the start, the build-up and the drop, on pads A to H, ready for rekordbox.")
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Add hot cues to every download", isOn: $model.hotCuesByDefault)
                    if model.isExistingUser, songsWithFiles > 0 {
                        Toggle("Also find hot cues for the \(songsWithFiles) songs you already have", isOn: $findCuesForExisting)
                    }
                }
                .toggleStyle(.checkbox)
                .padding(.top, 14)

            case .rekordbox:
                LoopingVideo(name: "rekordbox", stillAt: 9.5)
                    .frame(height: 300)
                    .frame(maxWidth: .infinity)
                heading("Your folders, inside rekordbox",
                        "Connect once and every Setlist folder shows up in rekordbox as a playlist, with its hot cues.")
                HStack(alignment: .top, spacing: 24) {
                    RekordboxSteps()
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 8) {
                        if model.isRekordboxConnected {
                            Label("Connected", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.headline)
                        } else {
                            Button("Connect rekordbox…") { connecting = true }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                            Button("Not Now") { isLast ? finish() : go(1) }
                                .buttonStyle(.link)
                        }
                    }
                }
                .padding(.top, 14)

            case .ready:
                ReadyStage()
                heading("You're all set", "Pick a tab in the sidebar to start. You can see this again from Settings → Advanced.")
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 26)
    }

    private var newLabel: some View {
        Label("New in Setlist", systemImage: "sparkles")
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.top, 18)
            .padding(.bottom, -8)
    }

    private func heading(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 26, weight: .bold))
            Text(body)
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 20)
    }
}

/// Small dots under the pages, the current one drawn longer.
private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Color.accentColor : Color.secondary.opacity(0.35))
                    .frame(width: i == current ? 22 : 7, height: 7)
            }
        }
        .animation(.smooth(duration: 0.35), value: current)
        .accessibilityElement()
        .accessibilityLabel("Page \(current + 1) of \(count)")
    }
}

/// The folder page's picture: where the Setlist folder is, on the same stage as the clips.
private struct FolderStage: View {
    let path: String
    @State private var appeared = false

    var body: some View {
        StageCard {
            RadialGradient(colors: [Color(red: 0.47, green: 0.35, blue: 1).opacity(0.28), .clear], center: .center, startRadius: 10, endRadius: 320)
            VStack(spacing: 18) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 92))
                    .foregroundStyle(LinearGradient(colors: [Color(red: 0.55, green: 0.51, blue: 1), Color(red: 0.36, green: 0.3, blue: 0.95)],
                                                    startPoint: .top, endPoint: .bottom))
                    .scaleEffect(appeared ? 1 : 0.85)
                    .opacity(appeared ? 1 : 0)
                Text(path)
                    .font(.system(.title3, design: .monospaced).weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(.white.opacity(0.08)))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(24)
        }
        .onAppear { withAnimation(.spring(duration: 0.6, bounce: 0.35).delay(0.15)) { appeared = true } }
    }
}

/// The last page's picture: the three ways to start a download.
private struct ReadyStage: View {
    @State private var appeared = false
    private let tabs: [(String, String, String)] = [
        ("text.alignleft", "Text", "Paste a tracklist"),
        ("link", "Link", "Paste YouTube, SoundCloud or Spotify links, or a whole playlist"),
        ("brand-youtube", "YouTube Set", "Paste one YouTube mix and Setlist names its songs"),
    ]

    var body: some View {
        StageCard {
            HStack(spacing: 14) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { i, tab in
                VStack(alignment: .leading, spacing: 10) {
                    JobIcon(name: tab.0)
                        .font(.system(size: 26, weight: .semibold))
                        .scaleEffect(tab.0.hasPrefix("brand-") ? 1.9 : 1, anchor: .leading)
                        .frame(height: 30, alignment: .leading)
                        .foregroundStyle(Color(red: 0.62, green: 0.58, blue: 1))
                    Text(tab.1).font(.title3.weight(.bold)).foregroundStyle(.white)
                    Text(tab.2).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(18)
                .frame(maxWidth: .infinity, minHeight: 170, maxHeight: 190, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06)))
                .offset(y: appeared ? 0 : 18)
                .opacity(appeared ? 1 : 0)
                .animation(.spring(duration: 0.55, bounce: 0.3).delay(0.1 + Double(i) * 0.08), value: appeared)
            }
            }
            .padding(22)
        }
        .onAppear { appeared = true }
    }
}

/// The dark 16:9 stage the clips play on, for pages whose picture is drawn by the app. It always takes
/// the page's full width, whatever is laid on it.
private struct StageCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Color.stage
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay { ZStack { content } }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.08)))
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }
}
