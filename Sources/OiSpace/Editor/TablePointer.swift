import AppKit
import SwiftUI

/// Native cursor only; mouse and keyboard input still belong to the SwiftUI control.
struct TablePointer: NSViewRepresentable {
    let cursor: NSCursor?
    @Environment(\.isEnabled) private var enabled

    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ region: Region, context: Context) {
        region.cursor = enabled ? cursor : nil
    }

    final class Region: NSView {
        var cursor: NSCursor? {
            didSet { if oldValue !== cursor { window?.invalidateCursorRects(for: self) } }
        }
        var cursorRegion: NSRect { bounds.intersection(visibleRect) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func resetCursorRects() {
            let region = cursorRegion
            if let cursor, !region.isEmpty { addCursorRect(region, cursor: cursor) }
        }
    }
}
