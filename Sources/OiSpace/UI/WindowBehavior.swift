import AppKit
import SwiftUI

extension View {
    /// Opens the window with nothing focused: no focus ring and no text
    /// cursor until the person clicks or presses Tab. Use it on every window
    /// and sheet, except one whose only job is typing (a search or quick-add
    /// panel focuses its field on purpose).
    func noInitialFocus() -> some View {
        background(WindowHook())
    }

    /// Sizes a Form, List, or ScrollView to its content, up to `max` points.
    /// A Settings page or sheet then grows to fit, and scrolls only when its
    /// content is taller than `max`.
    func fitsContent(max: CGFloat = 640) -> some View {
        modifier(FitsContent(max: max))
    }
}

private struct FitsContent: ViewModifier {
    var max: CGFloat
    @State private var height: CGFloat?

    func body(content: Content) -> some View {
        content
            // Only the content's own height: the insets change as the window
            // resizes, which would start a resize loop.
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height.rounded(.up)
            } action: { _, new in
                if abs(new - (height ?? 0)) >= 1 { height = new }
            }
            .frame(height: height.map { min($0, max) })
            .scrollBounceBehavior(.basedOnSize)
    }
}

/// A zero-size view that reaches the NSWindow it sits in.
private struct WindowHook: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe {
        Probe()
    }

    func updateNSView(_ probe: Probe, context: Context) {}

    final class Probe: NSView {
        private var reopened = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            NotificationCenter.default.removeObserver(self)
            clear(window)
            // A closed window keeps its views. Clear again when it opens next time.
            NotificationCenter.default.addObserver(self, selector: #selector(willClose),
                                                   name: NSWindow.willCloseNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(didBecomeKey),
                                                   name: NSWindow.didBecomeKeyNotification, object: window)
        }

        @objc private func willClose(_ note: Notification) {
            reopened = true
        }

        @objc private func didBecomeKey(_ note: Notification) {
            guard reopened, let window else { return }
            reopened = false
            clear(window)
        }

        /// AppKit picks a first control right after the window shows. Clear it after that.
        private func clear(_ window: NSWindow) {
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
        }
    }
}

/// SwiftUI removes its own halo; native text-field cells can still draw an AppKit ring.
struct NativeFocusAppearance: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.suppress() }

    final class Probe: NSView {
        private var scheduled = false
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); suppress() }
        override func layout() { super.layout(); suppress() }

        func suppress() {
            guard window != nil, !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                scheduled = false
                guard let window, let root = window.contentView else { return }
                var pending = [root]
                while let view = pending.popLast() {
                    if let control = view as? NSControl {
                        if control.focusRingType != .none { control.focusRingType = .none }
                        if let cell = control.cell, cell.focusRingType != .none { cell.focusRingType = .none }
                    } else if let text = view as? NSTextView, text.focusRingType != .none {
                        text.focusRingType = .none
                    }
                    pending.append(contentsOf: view.subviews)
                }
                if let fieldEditor = window.firstResponder as? NSTextView, fieldEditor.isFieldEditor {
                    fieldEditor.focusRingType = .none
                }
            }
        }
    }
}

/// Reserve only the space actually used by this window's macOS title-bar controls.
struct WindowControlsInset: NSViewRepresentable {
    @Binding var value: CGFloat

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        view.setInset = { inset in if value != inset { value = inset } }
        view.measure()
    }

    final class Probe: NSView {
        var setInset: ((CGFloat) -> Void)?
        private var queued = false
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); measure() }
        override func layout() { super.layout(); measure() }
        func measure() {
            guard window != nil, !queued else { return }
            queued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                queued = false
                guard let window, let root = window.contentView else { return }
                let edge = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                    .compactMap { window.standardWindowButton($0) }
                    .filter { !$0.isHiddenOrHasHiddenAncestor }
                    .map { root.convert($0.bounds, from: $0).maxX }.max() ?? 0
                setInset?(max(12, ceil((edge + 8) / 4) * 4))
            }
        }
    }
}
