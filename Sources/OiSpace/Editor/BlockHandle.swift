import AppKit
import SwiftUI

/// Separate AppKit hit target: dragging the gutter never starts NSTextView's text selection.
@MainActor final class BlockHandle: NSView {
    weak var editor: BlockTextView?
    var add = false
    private var inside = false
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect], owner: self)
        tracking = area; addTrackingArea(area)
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { pointer.set(); inside = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { inside = false; needsDisplay = true; editor?.refreshGutter(afterLeaving: event) }
    var pointer: NSCursor { add ? .pointingHand : .openHand }
    override func cursorUpdate(with event: NSEvent) {
        if !isHidden, visibleRect.contains(convert(event.locationInWindow, from: nil)) { pointer.set() }
        else { super.cursorUpdate(with: event) }
    }
    override func resetCursorRects() {
        if !isHidden, !visibleRect.isEmpty { addCursorRect(visibleRect, cursor: pointer) }
    }
    override func mouseDown(with event: NSEvent) { editor?.beginGutterAction(add: add, event: event) }
    override func mouseDragged(with event: NSEvent) { if !add { editor?.updateBlockDrag(event) } }
    override func mouseUp(with event: NSEvent) { if !add { editor?.endBlockDrag(event) } }
    override func draw(_ dirtyRect: NSRect) {
        if inside {
            NSColor(Color.picked).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).fill()
        }
        NSColor(Color.sub).set()
        if add {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: bounds.midX - 4, y: bounds.midY)); path.line(to: NSPoint(x: bounds.midX + 4, y: bounds.midY))
            path.move(to: NSPoint(x: bounds.midX, y: bounds.midY - 4)); path.line(to: NSPoint(x: bounds.midX, y: bounds.midY + 4)); path.stroke()
        } else {
            for x in 0..<2 { for y in 0..<3 {
                NSBezierPath(ovalIn: NSRect(x: bounds.midX - 3 + CGFloat(x * 4), y: bounds.midY - 5 + CGFloat(y * 4), width: 2, height: 2)).fill()
            } }
        }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { add ? "在下方插入区块" : "拖动以移动；点击打开区块菜单" }
    override func accessibilityPerformPress() -> Bool { editor?.activateGutter(add: add) ?? false }
}
