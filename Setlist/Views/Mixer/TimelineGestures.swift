import AppKit
import SwiftUI

/// Trackpad and mouse wheel over the timeline, the way Audacity takes them: a pinch or ⌘-scroll zooms
/// around the pointer; a sideways swipe or ⇧-scroll moves along the timeline. Up and down scrolling is
/// left to the track list. Put it behind the timeline; it never takes clicks.
struct TimelineGestures: NSViewRepresentable {
    /// Zoom factor, and the pointer's x in this view.
    let onZoom: (Double, CGFloat) -> Void
    /// Points to move the timeline to the right.
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> Catcher {
        let view = Catcher()
        view.onZoom = onZoom
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: Catcher, context: Context) {
        view.onZoom = onZoom
        view.onScroll = onScroll
    }

    static func dismantleNSView(_ view: Catcher, coordinator: ()) {
        view.stop()
    }

    final class Catcher: NSView {
        var onZoom: (Double, CGFloat) -> Void = { _, _ in }
        var onScroll: (CGFloat) -> Void = { _ in }
        private var monitor: Any?

        /// Never the target of a click: the clips and the ruler on top get them.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            // Scroll and pinch events go to the view under the pointer; a monitor sees them first, so
            // they can be taken here before the track list's scroll view does.
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window else { return event }
            // A trackpad or mouse event carries its window and a position in it. One with no window (sent by
            // another program) carries a position on the screen instead.
            let inWindow: NSPoint
            if let eventWindow = event.window {
                guard eventWindow === window else { return event }
                inWindow = event.locationInWindow
            } else {
                inWindow = window.convertPoint(fromScreen: event.locationInWindow)
            }
            let point = convert(inWindow, from: nil)
            guard bounds.contains(point) else { return event }
            switch event.type {
            case .magnify:
                onZoom(1 + event.magnification, point.x)
                return nil
            case .scrollWheel:
                let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
                // A trackpad reports many small steps; a mouse wheel few big ones.
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
                if event.modifierFlags.contains(.command) {
                    onZoom(exp(Double(dy * scale) * 0.01), point.x)
                    return nil
                }
                if event.modifierFlags.contains(.shift) {
                    onScroll(-(dx != 0 ? dx : dy) * scale)
                    return nil
                }
                if abs(dx) > abs(dy) {
                    onScroll(-dx * scale)
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }
}
