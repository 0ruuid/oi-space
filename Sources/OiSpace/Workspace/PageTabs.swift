import AppKit
import SwiftUI
import OiSpaceKit

struct PageTabs: View {
    let space: Library.Space
    let select: (UUID) -> Void
    let close: (UUID) -> Void
    let move: (UUID, UUID, Bool) -> Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.contextMenusBlocked) private var contextMenusBlocked
    @Environment(\.holdsMenuBackgroundAppearance) private var holdsAppearance
    @Environment(\.contextMenuRouter) private var contextMenuRouter
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tabs = space.tabs
        let active = tabs.firstIndex { $0.id == space.activeTab }.map {
            TabLocation(id: tabs[$0].id, x: CGFloat($0) * TabMetrics.stride)
        }
        let width = max(0, CGFloat(tabs.count) * TabMetrics.stride - TabMetrics.spacing)
        TabScroll(width: width, active: active, interactive: isEnabled,
                  strip: PageTabStrip(space: space, select: select, close: close, move: move)
                    .disabled(!isEnabled).focusEffectDisabled().environment(\.colorScheme, colorScheme)
                    .environment(\.holdsMenuBackgroundAppearance, holdsAppearance)
                    .environment(\.contextMenuRouter, contextMenuRouter).environment(\.contextMenusBlocked, contextMenusBlocked))
    }
}

private enum TabMetrics {
    static let width: CGFloat = 144
    static let height: CGFloat = 28
    static let spacing: CGFloat = 4
    static let stride = width + spacing
}

private struct TabLocation: Equatable {
    let id: UUID
    let x: CGFloat
}

// Unlike a SwiftUI ScrollView with its scrollers hidden after layout, this view never creates a scroller.
private struct TabScroll<Strip: View>: NSViewRepresentable {
    let width: CGFloat
    let active: TabLocation?
    let interactive: Bool
    let strip: Strip

    func makeNSView(context: Context) -> Scroll {
        Scroll(strip: strip)
    }

    func updateNSView(_ scroll: Scroll, context: Context) {
        scroll.interactive = interactive
        scroll.update(strip: strip, width: width, active: active)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Scroll, context: Context) -> CGSize? {
        CGSize(width: min(width, proposal.width ?? width), height: TabMetrics.height)
    }

    final class Scroll: NSScrollView {
        var interactive = true
        private let host: NSHostingView<Strip>
        private var active: TabLocation?

        init(strip: Strip) {
            host = NSHostingView(rootView: strip)
            super.init(frame: .zero)
            borderType = .noBorder
            drawsBackground = false
            hasHorizontalScroller = false
            hasVerticalScroller = false
            horizontalScrollElasticity = .none
            verticalScrollElasticity = .none
            automaticallyAdjustsContentInsets = false
            host.sizingOptions = []
            host.safeAreaRegions = []
            documentView = host
        }

        required init?(coder: NSCoder) { nil }

        func update(strip: Strip, width: CGFloat, active: TabLocation?) {
            let reveal = self.active != active
            self.active = active
            host.rootView = strip
            if host.frame.width != width || host.frame.height != TabMetrics.height {
                host.setFrameSize(NSSize(width: width, height: TabMetrics.height))
                scroll(to: contentView.bounds.minX)
            }
            if reveal { revealActiveTab() }
        }

        override func setFrameSize(_ newSize: NSSize) {
            let widthChanged = frame.width != newSize.width
            super.setFrameSize(newSize)
            if widthChanged { revealActiveTab() }
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            interactive ? super.hitTest(point) : nil
        }

        override func scrollWheel(with event: NSEvent) {
            guard interactive else { return }
            guard event.scrollingDeltaX == 0, event.scrollingDeltaY != 0,
                  host.frame.width > contentView.bounds.width else {
                super.scrollWheel(with: event)
                return
            }
            let step = event.hasPreciseScrollingDeltas ? 1 : TabMetrics.height
            scroll(to: contentView.bounds.minX - event.scrollingDeltaY * step)
        }

        private func revealActiveTab() {
            let viewport = contentView.bounds
            guard let activeX = active?.x, viewport.width > 0 else { return }
            let right = activeX + TabMetrics.width
            if activeX < viewport.minX { scroll(to: activeX) }
            else if right > viewport.maxX { scroll(to: right - viewport.width) }
        }

        private func scroll(to x: CGFloat) {
            let viewport = contentView.bounds
            let x = min(max(0, x), max(0, host.frame.width - viewport.width))
            guard x != viewport.minX else { return }
            contentView.scroll(to: NSPoint(x: x, y: 0))
            reflectScrolledClipView(contentView)
        }
    }
}

private struct PageTabStrip: View {
    let space: Library.Space
    let select: (UUID) -> Void
    let close: (UUID) -> Void
    let move: (UUID, UUID, Bool) -> Bool
    @GestureState private var drag: Drag?

    private struct Drag {
        let id: UUID
        let x: CGFloat
    }

    var body: some View {
        let tabs = space.tabs
        return HStack(spacing: TabMetrics.spacing) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                let node = space.nodes.first { $0.id == tab.page }
                PageTab(title: node?.title ?? space.title, icon: node?.kind.icon ?? "square.stack",
                        active: tab.id == space.activeTab, select: { select(tab.id) }, close: { close(tab.id) },
                        reorder: DragGesture(minimumDistance: 5, coordinateSpace: .named("page-tabs"))
                            .updating($drag) { value, state, _ in state = Drag(id: tab.id, x: value.location.x) }
                            .onEnded { value in
                                let gap = insertionGap(at: value.location.x)
                                let target = tabs[min(gap, tabs.count - 1)]
                                _ = move(tab.id, target.id, gap == tabs.count)
                            })
                    .frame(width: TabMetrics.width)
                    .opacity(drag?.id == tab.id ? 0.5 : 1)
                    .contextActions(available: drag == nil) { dismiss in
                        ActionMenu(width: 176) {
                            if index > 0 {
                                Button { dismiss(); _ = move(tab.id, tabs[index - 1].id, false) } label: {
                                    ActionMenuRow(title: "向左移动", icon: "arrow.left")
                                }.buttonStyle(QuietButton())
                            }
                            if index + 1 < tabs.count {
                                Button { dismiss(); _ = move(tab.id, tabs[index + 1].id, true) } label: {
                                    ActionMenuRow(title: "向右移动", icon: "arrow.right")
                                }.buttonStyle(QuietButton())
                            }
                            Button { dismiss(); close(tab.id) } label: {
                                ActionMenuRow(title: "关闭标签页", icon: "xmark")
                            }.buttonStyle(QuietButton())
                        }
                    }
                    .id(tab.id)
            }
        }
        .overlay(alignment: .leading) {
            if let drag, let index = tabs.firstIndex(where: { $0.id == drag.id }) {
                let gap = insertionGap(at: drag.x)
                if gap != index, gap != index + 1 {
                    Capsule().fill(Color.actionBlue).frame(width: 2, height: 20)
                        .offset(x: max(0, CGFloat(gap) * TabMetrics.stride - TabMetrics.spacing / 2)) // grid: ok tab insertion marker
                        .allowsHitTesting(false)
                }
            }
        }
        .coordinateSpace(name: "page-tabs")
    }

    private func insertionGap(at x: CGFloat) -> Int {
        min(space.tabs.count, max(0, Int((x + TabMetrics.width / 2 + TabMetrics.spacing) / TabMetrics.stride)))
    }
}

private struct PageTab<Reorder: Gesture>: View {
    let title: String
    let icon: String
    let active: Bool
    let select: () -> Void
    let close: () -> Void
    let reorder: Reorder
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            Button(action: select) {
                HStack(spacing: 8) {
                    Image(systemName: icon).foregroundStyle(Color.sub)
                    Text(title).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12, weight: active ? .semibold : .regular))
                .foregroundStyle(active || hovered ? Color.ink : Color.sub)
                .padding(.leading, 8).frame(height: TabMetrics.height).contentShape(Rectangle())
            }.buttonStyle(QuietButton(hoverFill: .clear)).help(title)
                .accessibilityLabel(title).accessibilityAddTraits(active ? .isSelected : [])
                .simultaneousGesture(reorder)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.sub).frame(width: 20, height: 20).contentShape(Rectangle())
            }.buttonStyle(QuietButton(hoverFill: Color.ink.opacity(0.10)))
                .opacity(active || hovered ? 1 : 0.58)
                .help("关闭标签页").accessibilityLabel("关闭标签页：\(title)")
        }
        .padding(.trailing, 4)
        .background(active ? Color.picked : hovered ? Color.picked.opacity(0.55) : .clear,
                    in: RoundedRectangle(cornerRadius: Corners.control))
        .animation(reduceMotion ? nil : Motion.hover, value: hovered)
        .onHover { hovered = $0 }
    }
}

// Route tab shortcuts before the window's default ⌘W, including while editing a document.
struct PageTabKeys: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let perform: (Action) -> Bool
    enum Action { case open, close, reopen, cycle(Int), select(Int) }

    func makeNSView(context: Context) -> Monitor { Monitor() }
    func updateNSView(_ view: Monitor, context: Context) { view.perform = isEnabled ? perform : nil }

    final class Monitor: NSView {
        var perform: ((Action) -> Bool)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard newWindow != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let handled = MainActor.assumeIsolated { self?.handle(event) == true }
                return handled ? nil : event
            }
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil,
                  let perform else { return false }
            let mods = event.modifierFlags.intersection([.command, .shift, .control, .option])
            if event.keyCode == 48 {
                if mods == .control { return perform(.cycle(1)) }
                if mods == [.control, .shift] { return perform(.cycle(-1)) }
            }
            switch (mods, event.charactersIgnoringModifiers?.lowercased()) {
            case (.command, "t"): return perform(.open)
            case (.command, "w"): return perform(.close)
            case ([.command, .shift], "t"): return perform(.reopen)
            case ([.command, .shift], "{"): return perform(.cycle(-1))
            case ([.command, .shift], "}"): return perform(.cycle(1))
            case (.command, let character):
                guard let character, let number = Int(character), (1...9).contains(number) else { return false }
                return perform(.select(number))
            default: return false
            }
        }
    }
}
