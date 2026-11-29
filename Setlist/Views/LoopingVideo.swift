import AVFoundation
import SwiftUI

/// The dark stage the onboarding clips are rendered on, so native panels next to them match.
extension Color {
    static let stage = Color(red: 21 / 255, green: 18 / 255, blue: 46 / 255)
}

/// A short, silent clip from the app bundle that plays on a loop, like a moving illustration.
/// With Reduce Motion on it shows one still frame (`stillAt` seconds in) instead.
struct LoopingVideo: View {
    /// The clip's name in the bundle, without `.mp4`.
    let name: String
    /// The moment shown when motion is reduced: pick one where the clip has made its point.
    var stillAt: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PlayerLayerView(url: Bundle.main.url(forResource: name, withExtension: "mp4"), still: reduceMotion ? stillAt : nil)
            .aspectRatio(16 / 9, contentMode: .fit)
            .background(Color.stage)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.08)))
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
            .accessibilityHidden(true)
    }
}

private struct PlayerLayerView: NSViewRepresentable {
    let url: URL?
    let still: Double?

    func makeNSView(context: Context) -> LoopingPlayerView {
        LoopingPlayerView(url: url, still: still)
    }

    func updateNSView(_ view: LoopingPlayerView, context: Context) {
        view.show(still: still)
    }

    static func dismantleNSView(_ view: LoopingPlayerView, coordinator: ()) {
        view.stop()
    }
}

final class LoopingPlayerView: NSView {
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    init(url: URL?, still: Double?) {
        super.init(frame: .zero)
        let playerLayer = AVPlayerLayer(player: player)
        playerLayer.videoGravity = .resizeAspect
        layer = playerLayer
        wantsLayer = true
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        if let url {
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        }
        show(still: still)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Plays on a loop, or holds the frame at `still` seconds.
    func show(still: Double?) {
        if let still {
            player.pause()
            player.seek(to: CMTime(seconds: still, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        } else if player.rate == 0 {
            player.play()
        }
    }

    func stop() {
        player.pause()
        looper?.disableLooping()
        looper = nil
    }
}

// MARK: - Importing into rekordbox

/// The three things to do in rekordbox, in order. Shared by the welcome, the guide and Settings.
struct RekordboxSteps: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            step(1, "Connect rekordbox, once (Settings → rekordbox).", done: model.isRekordboxConnected)
            step(2, "Click **<>** (rekordbox xml) in rekordbox's sidebar.")
            step(3, "Press **refresh** to see your newest downloads.")
            step(4, "Right-click a folder → **Import Playlist**. Or drag songs onto your own playlists.")
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey, done: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                    .frame(width: 24, height: 24)
            } else {
                Text("\(number)")
                    .font(.callout.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.accentColor))
            }
            Text(text)
                .foregroundStyle(done ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Show me how": the import clip and its steps, with a way to open rekordbox.
struct RekordboxGuideSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var connecting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Import into rekordbox").font(.title2.weight(.bold))
            LoopingVideo(name: "rekordbox", stillAt: 9.5)
            RekordboxSteps()
            if !model.isRekordboxConnected {
                Label("Connect rekordbox first, so it can see your Setlist folders.", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            }
            HStack {
                if model.isRekordboxConnected {
                    Button("Open rekordbox") { model.openRekordbox() }
                        .disabled(!model.isRekordboxInstalled)
                } else if model.isRekordboxInstalled {
                    Button("Connect rekordbox…") { connecting = true }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 600)
        .sheet(isPresented: $connecting) { ConnectRekordboxSheet() }
    }
}
