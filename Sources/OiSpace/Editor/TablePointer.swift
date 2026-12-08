import AppKit
import SwiftUI

/// Native cursor region. Column boundaries also own their drag so cell editors never capture it.
struct TablePointer: NSViewRepresentable {
    let cursor: NSCursor?
    let session: TableInteraction
    var resize: ((CGFloat, Bool) -> Void)? = nil
    @Environment(\.isEnabled) private var enabled

    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ region: Region, context: Context) {
        if region.session !== session {
            region.session?.unregister(region)
            region.session = session
            session.register(region)
        }
        region.cursor = enabled ? cursor : nil
        region.resize = enabled ? resize : nil
        if region.resize == nil { region.endResize() }
    }

    static func dismantleNSView(_ region: Region, coordinator: ()) {
        region.endResize()
        region.session?.unregister(region)
    }

    final class Region: NSView {
        weak var session: TableInteraction?
        var cursor: NSCursor? {
            didSet { if oldValue !== cursor { window?.invalidateCursorRects(for: self) } }
        }
        var resize: ((CGFloat, Bool) -> Void)?
        private var resizeStart: CGFloat?
        var cursorRegion: NSRect { bounds.intersection(visibleRect) }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard resize != nil, !isHiddenOrHasHiddenAncestor,
                  cursorRegion.contains(convert(point, from: superview)) else { return nil }
            return self
        }

        override func mouseDown(with event: NSEvent) {
            guard resize != nil, session?.editor?.hasMarkedText() != true else { return }
            resizeStart = event.locationInWindow.x
            session?.resizingBoundary = self
            if window?.isKeyWindow == true { NSCursor.resizeLeftRight.set() }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let resizeStart else { return }
            if window?.isKeyWindow == true { NSCursor.resizeLeftRight.set() }
            let delta = event.locationInWindow.x - resizeStart
            if abs(delta) >= 2 || lastResizeWasDragging {
                lastResizeWasDragging = true
                resize?(delta, false)
            }
        }

        override func mouseUp(with event: NSEvent) {
            guard let resizeStart else { return }
            let delta = event.locationInWindow.x - resizeStart
            endResize()
            resize?(delta, true)
            if window?.isKeyWindow == true { window?.invalidateCursorRects(for: self) }
        }

        private var lastResizeWasDragging = false
        func endResize() {
            if session?.resizingBoundary === self { session?.resizingBoundary = nil }
            resizeStart = nil
            lastResizeWasDragging = false
        }

        override func resetCursorRects() {
            let region = cursorRegion
            if let cursor, !region.isEmpty { addCursorRect(region, cursor: cursor) }
        }
    }
}
