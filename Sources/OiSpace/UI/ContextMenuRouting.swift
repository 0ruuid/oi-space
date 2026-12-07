import AppKit
import SwiftUI

extension EnvironmentValues {
    @Entry var contextMenusBlocked = false
    @Entry var contextMenuRouter: ContextMenuRouter? = nil
}

/// One router per overlay host. A secondary click may replace a lightweight menu,
/// but it cannot act through a modal panel or through the visible menu face.
@MainActor @Observable final class ContextMenuRouter {
    struct Presentation {
        let id: UUID
        let point: CGPoint
        let face: AnyView
    }

    private(set) var menu: Presentation?
    private let targets = NSHashTable<ContextMenuTarget.Probe>.weakObjects()
    weak var host: NSView?
    private let faces = NSHashTable<ContextMenuFace.Probe>.weakObjects()
    var face: ContextMenuFace.Probe? {
        faces.allObjects.first { $0.presentationID == menu?.id && $0.close != nil && $0.window === host?.window }
    }
    private var consumedDown: NSEvent.EventType?

    func register(_ target: ContextMenuTarget.Probe) { targets.add(target) }
    func unregister(_ target: ContextMenuTarget.Probe) { targets.remove(target) }
    func register(_ face: ContextMenuFace.Probe) { faces.add(face) }
    func unregister(_ face: ContextMenuFace.Probe) { faces.remove(face) }
    func dismiss() { menu = nil }

    func openFromKeyboard(_ id: UUID) {
        guard let target = targets.allObjects.first(where: { $0.id == id }),
              let host, let window = host.window, window.attachedSheet == nil, NSApp.modalWindow == nil,
              let build = target.build, target.window === window,
              !target.hitRegion.isEmpty else { return }
        let bounds = target.convert(target.hitRegion, to: host)
        present(at: CGPoint(x: bounds.minX, y: bounds.maxY), build: build)
    }

    private func present(at point: CGPoint, build: (@escaping () -> Void) -> AnyView) {
        face?.close?()
        let id = UUID()
        menu = Presentation(id: id, point: point, face: build { [weak self] in
            if self?.menu?.id == id { self?.dismiss() }
        })
    }

    func route(_ event: NSEvent, in host: ContextMenuMonitor.Probe) -> Bool {
        guard let window = host.window, event.window === window else { return false }
        if event.type == .leftMouseUp || event.type == .rightMouseUp {
            let matches = consumedDown == (event.type == .leftMouseUp ? .leftMouseDown : .rightMouseDown)
            if matches { consumedDown = nil }
            return matches
        }
        guard event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return false }
        consumedDown = nil
        guard window.attachedSheet == nil, NSApp.modalWindow == nil else { return false }
        return routeSecondaryDown(at: event.locationInWindow, type: event.type, in: host)
    }

    func routeSecondaryDown(at point: CGPoint, type: NSEvent.EventType, in host: ContextMenuMonitor.Probe) -> Bool {
        let local = host.convert(point, from: nil)
        guard !host.blocked, host.visibleRect.contains(local) else { return false }
        let current = face.flatMap { $0.window === host.window ? $0 : nil }
        // Let controls inside a menu (e.g. a search field) handle their own secondary click.
        if let current, current.bounds.intersection(current.visibleRect).contains(current.convert(point, from: nil)) { return false }
        if let build = targets.allObjects.first(where: {
            $0.window === host.window && !$0.isHiddenOrHasHiddenAncestor && $0.build != nil &&
            $0.hitRegion.contains($0.convert(point, from: nil))
        })?.build {
            present(at: local, build: build)
        } else if let current {
            current.close?()
        } else if menu != nil {
            dismiss()
        } else {
            return false
        }
        consumedDown = type
        return true
    }
}

struct ContextMenuTarget: NSViewRepresentable {
    let router: ContextMenuRouter?
    let id: UUID
    let build: ((@escaping () -> Void) -> AnyView)?

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        if view.router !== router {
            view.router?.unregister(view)
            view.router = router
            router?.register(view)
        }
        view.id = id
        view.build = build
    }
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.router?.unregister(view) }

    final class Probe: NSView {
        weak var router: ContextMenuRouter?
        var id: UUID?
        var build: ((@escaping () -> Void) -> AnyView)?
        var hitRegion: NSRect { bounds.intersection(visibleRect) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

struct ContextMenuMonitor: NSViewRepresentable {
    @Environment(\.contextMenusBlocked) private var blocked
    let router: ContextMenuRouter
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        view.router = router
        view.blocked = blocked
        router.host = view
    }

    final class Probe: NSView {
        weak var router: ContextMenuRouter?
        var blocked = false
        private var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard newWindow != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .rightMouseUp, .leftMouseDown, .leftMouseUp]) { [weak self] event in
                let consumed = MainActor.assumeIsolated {
                    guard let self else { return false }
                    return self.router?.route(event, in: self) == true
                }
                return consumed ? nil : event
            }
        }
    }
}

struct ContextMenuFace: NSViewRepresentable {
    @Environment(\.isEnabled) private var enabled
    let router: ContextMenuRouter
    let presentationID: UUID?
    let close: () -> Void
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        if view.router !== router {
            view.router?.unregister(view)
            view.router = router
            router.register(view)
        }
        view.presentationID = presentationID
        view.close = enabled ? close : nil
    }
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.router?.unregister(view) }

    final class Probe: NSView {
        weak var router: ContextMenuRouter?
        var presentationID: UUID?
        var close: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

extension View {
    func contextActions<Items: View>(available: Bool = true, @ViewBuilder items: @escaping (@escaping () -> Void) -> Items) -> some View {
        modifier(ContextActions(available: available) { close in AnyView(items(close)) })
    }
}

private struct ContextActions: ViewModifier {
    let available: Bool
    let build: (@escaping () -> Void) -> AnyView
    @Environment(\.contextMenusBlocked) private var blocked
    @Environment(\.contextMenuRouter) private var router
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { geometry in
                ContextMenuTarget(router: router, id: id, build: available && !blocked ? build : nil)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }.accessibilityAction(named: Text("打开操作菜单")) { router?.openFromKeyboard(id) }
    }
}
