import AppKit
import SwiftUI

struct SidebarSwipe: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let displacement: (CGFloat) -> Void
    let finished: (Int?) -> Void
    let disabled: () -> Bool

    func makeNSView(context: Context) -> Monitor { Monitor() }
    func updateNSView(_ view: Monitor, context: Context) { view.input = isEnabled ? self : nil }

    final class Monitor: NSView {
        var input: SidebarSwipe?
        private var monitor: Any?
        private var mode = 0 // 0 undecided, 1 horizontal, -1 pass through
        private var delta: CGFloat = 0
        private var vertical: CGFloat = 0
        private var latest: CGFloat = 0
        private var lastTime: TimeInterval = 0
        private var ownsMomentum = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            if newWindow != nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
                    let captured = MainActor.assumeIsolated { self?.filter(event) == true }; return captured ? nil : event
                }
            }
        }
        private func filter(_ event: NSEvent) -> Bool {
            guard event.window === window, let input else { return false }
            if !event.momentumPhase.isEmpty {
                let owned = ownsMomentum
                if event.momentumPhase.contains(.ended) { ownsMomentum = false }
                return owned
            }
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                let inside = bounds.contains(convert(event.locationInWindow, from: nil))
                mode = inside && !input.disabled() && NSEvent.pressedMouseButtons == 0 ? 0 : -1
                delta = 0; vertical = 0; latest = 0; ownsMomentum = false
            }
            guard event.hasPreciseScrollingDeltas, !event.phase.isEmpty, mode >= 0 else { return false }
            if event.phase.contains(.cancelled) || event.phase.contains(.ended) {
                guard mode == 1 else { return false }
                let projected = delta + (event.timestamp - lastTime < 0.13 ? latest * 4 : 0)
                let threshold = min(64, bounds.width * 0.3)
                let commit = !event.phase.contains(.cancelled) && (abs(delta) >= threshold || (abs(delta) > 22 && abs(projected) >= threshold && projected.sign == delta.sign))
                ownsMomentum = true; mode = -1
                input.finished(commit ? (delta < 0 ? 1 : -1) : nil)
                return true
            }
            delta += event.scrollingDeltaX; vertical += event.scrollingDeltaY
            if mode == 0 {
                if abs(delta) > 7, abs(delta) > abs(vertical) * 1.4 { mode = 1 }
                else if abs(vertical) > 6 { mode = -1 }
            }
            guard mode == 1 else { return false }
            latest = event.scrollingDeltaX; lastTime = event.timestamp
            input.displacement(delta)
            return true
        }
    }
}
