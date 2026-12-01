import SetlistCore
import SwiftUI

/// A track's header, Audacity-style but leaner (no pan, no mute or solo buttons): a colour mark, the name,
/// a "…" menu, the song's tempo and key, and the volume. Dragging the name or the info line up or down
/// moves the track; the menu has Move Up and Move Down too.
struct TrackHeaderView<Info: View>: View {
    let title: String
    let color: Color
    let isSelected: Bool
    let isMuted: Bool
    @Binding var gain: Double
    /// Called when a volume drag ends, to save it once.
    let onGainCommitted: () -> Void
    let onToggleMute: () -> Void
    /// nil when the track cannot move that way.
    let onMoveUp: (() -> Void)?
    let onMoveDown: (() -> Void)?
    let onDelete: () -> Void
    /// The vertical drag so far, and whether it is over.
    let onReorder: (CGFloat, Bool) -> Void
    @ViewBuilder let info: () -> Info

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4, height: 14)
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(title)
                    Spacer(minLength: 0)
                    Menu {
                        Button(isMuted ? "Unmute Track" : "Mute Track", action: onToggleMute)
                        Divider()
                        Button("Move Up") { onMoveUp?() }.disabled(onMoveUp == nil)
                        Button("Move Down") { onMoveDown?() }.disabled(onMoveDown == nil)
                        Divider()
                        Button("Delete Track", role: .destructive, action: onDelete)
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                info()
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { onReorder($0.translation.height, false) }
                .onEnded { onReorder($0.translation.height, true) })
            .help("Drag up or down to move the track.")

            HStack(spacing: 6) {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.caption)
                    .foregroundStyle(isMuted ? .orange : .secondary)
                    .frame(width: 16)
                Slider(value: $gain, in: 0...1.5) { editing in
                    if !editing { onGainCommitted() }
                }
                .controlSize(.small)
                .tint(color)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: MixerStyle.trackColumn, height: MixerStyle.laneHeight, alignment: .topLeading)
        .background(MixerStyle.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(MixerStyle.separator).frame(height: 1) }
        .overlay { if isSelected { Rectangle().strokeBorder(color.opacity(0.8), lineWidth: 1.5) } }
    }
}

/// "126 → 136 BPM  8A → 10A": a song's own tempo and key, and what it plays at when that differs.
struct SongTempoKey: View {
    let bpm: Int?
    let playingBPM: Int?
    let key: String?
    let playingKey: String?

    var body: some View {
        HStack(spacing: 4) {
            if let bpm {
                Text(playingBPM == bpm || playingBPM == nil ? "\(bpm) BPM" : "\(bpm)→\(playingBPM!) BPM")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let key {
                KeyBadge(key: key)
                if let playingKey, playingKey != key {
                    Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                    KeyBadge(key: playingKey)
                }
            }
        }
        .lineLimit(1)
        .help("The song's own tempo and key, then what it plays at in the mix.")
    }
}
