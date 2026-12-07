import AppKit
import SwiftUI

extension View {
    /// Opens the window with nothing focused: no focus ring and no text
    /// cursor until the person clicks or presses Tab. Use it on every window
    /// and sheet, except one whose only job is typing (a search or quick-add
    /// panel focuses its field on purpose).
    func noInitialFocus(onOpen: @escaping (NSWindow) -> Void = { _ in }) -> some View {
        background(WindowHook(onOpen: onOpen))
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

/// Runs after AppKit has attached the content and selected the initial responder.
private struct WindowHook: NSViewRepresentable {
    let onOpen: (NSWindow) -> Void

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.onOpen = onOpen
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) { probe.onOpen = onOpen }

    final class Probe: NSView {
        var onOpen: (NSWindow) -> Void = { _ in }
        private var needsOpen = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            NotificationCenter.default.removeObserver(self)
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
            // A closed window keeps its views. Clear again when it opens next time.
            NotificationCenter.default.addObserver(self, selector: #selector(willClose),
                                                   name: NSWindow.willCloseNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(didBecomeKey),
                                                   name: NSWindow.didBecomeKeyNotification, object: window)
            needsOpen = true
            if window.isKeyWindow { didOpen(window) }
        }

        @objc private func willClose(_ note: Notification) {
            needsOpen = true
        }

        @objc private func didBecomeKey(_ note: Notification) {
            if let window { didOpen(window) }
        }

        private func didOpen(_ window: NSWindow) {
            guard needsOpen else { return }
            needsOpen = false
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window, window.isKeyWindow else { return }
                window.makeFirstResponder(nil)
                onOpen(window)
            }
        }
    }
}

enum WorkspaceWindowSize {
    nonisolated static func preferred(in bounds: CGRect) -> CGSize {
        CGSize(width: (bounds.width * 0.94).rounded(.down), height: (bounds.height * 0.92).rounded(.down))
    }

    /// SwiftUI restores an existing frame before consulting the scene's new default.
    @MainActor static func migrateLegacyDefault(_ window: NSWindow, defaults: UserDefaults = .standard) {
        let key = "didAdoptLargeWorkspaceWindow"
        guard !defaults.bool(forKey: key), !window.styleMask.contains(.fullScreen), let screen = window.screen else { return }
        defaults.set(true, forKey: key)
        let bounds = screen.visibleFrame
        guard let frame = migratedFrame(from: window.frame, in: bounds) else { return }
        window.setFrame(frame, display: true, animate: false)
    }

    nonisolated static func migratedFrame(from frame: CGRect, in bounds: CGRect) -> CGRect? {
        guard abs(frame.width - 1120) <= 1, abs(frame.height - 720) <= 1 else { return nil }
        let size = preferred(in: bounds)
        guard size.width > frame.width || size.height > frame.height else { return nil }
        return CGRect(x: (bounds.midX - size.width / 2).rounded(), y: (bounds.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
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
