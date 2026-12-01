import AppKit
import SetlistCore
import SwiftUI
import UniformTypeIdentifiers

/// The mixer's look, after Audacity 4's: dark panels, one colour per track for its clips' title bars and
/// waveforms.
enum MixerStyle {
    static let background = Color(red: 0.11, green: 0.12, blue: 0.14)
    static let panel = Color(red: 0.16, green: 0.17, blue: 0.19)
    static let lane = Color(red: 0.13, green: 0.14, blue: 0.16)
    static let separator = Color.black.opacity(0.35)
    static let rulerHeight: CGFloat = 28
    static let laneHeight: CGFloat = 96
    static let titleHeight: CGFloat = 18
    static let trackColumn: CGFloat = 230
    static let scrollBarHeight: CGFloat = 12
    /// Waveform columns a second: 2.5 ms each, so a kick's attack is still sharp at the closest zoom.
    static let columnsPerSecond = 400

    private static let palette: [Color] = [
        Color(red: 0.30, green: 0.82, blue: 0.86),  // teal
        Color(red: 0.42, green: 0.62, blue: 0.97),  // blue
        Color(red: 0.64, green: 0.52, blue: 0.96),  // violet
        Color(red: 0.93, green: 0.47, blue: 0.68),  // pink
        Color(red: 0.96, green: 0.64, blue: 0.33),  // orange
        Color(red: 0.47, green: 0.82, blue: 0.47),  // green
    ]

    /// Each track's colour, picked from its id so it stays with the track when tracks are reordered, and
    /// never the same as the track above it.
    static func colors(for lanes: [MixLane]) -> [UUID: Color] {
        var colors: [UUID: Color] = [:]
        var previous = -1
        for lane in lanes {
            var i = Int(lane.id.uuid.0) % palette.count
            if i == previous { i = (i + 1) % palette.count }
            colors[lane.id] = palette[i]
            previous = i
        }
        return colors
    }
}

extension UTType {
    /// A song or stem dragged from a folder's table into the mixer window.
    static let setlistMixItem = UTType(exportedAs: "com.roundbytes.setlist.mix-item")
}

extension AppModel.MixItem: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .setlistMixItem)
    }
}

/// Makes the window it is in dark, leaving the app's other windows as they are. The views inside also
/// need `.environment(\.colorScheme, .dark)`; `preferredColorScheme` would turn every window dark.
struct DarkWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {
        // SwiftUI may set up the window after the view joins it; set it again once that is done.
        DispatchQueue.main.async { (nsView as? Probe)?.makeWindowDark() }
    }

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            makeWindowDark()
        }

        func makeWindowDark() {
            guard let window, window.appearance?.name != .darkAqua else { return }
            window.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// Stops the scroll view it is in from bouncing past its ends, as Audacity's track list does not.
struct NoScrollBounce: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The scroll view is put together around the content after it joins the window.
            DispatchQueue.main.async { [weak self] in
                guard let scrollView = self?.enclosingScrollView else { return }
                scrollView.verticalScrollElasticity = .none
                scrollView.horizontalScrollElasticity = .none
            }
        }
    }
}
