import SwiftUI

/// In-app command menus share the same geometry as the editor's slash menu.
struct ActionMenu<Content: View>: View {
    var heading: String? = nil
    var width: CGFloat = 216
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let heading {
                Text(heading).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.sub)
                    .padding(.horizontal, 8).frame(height: 28, alignment: .leading)
            }
            content()
        }
        .padding(4).frame(width: width).background(Color.menuSurface)
    }
}

struct ActionMenuRow: View {
    let title: String
    let icon: String
    var trailing = ""
    var indicator: String? = nil
    var selected = false
    var destructive = false
    var iconText: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let iconText { Text(iconText).font(.system(size: 13, weight: .medium)) }
                else { Image(systemName: icon).font(.system(size: 13)) }
            }.foregroundStyle(Color.sub).frame(width: 20).accessibilityHidden(true)
            Text(title).font(.system(size: 13)).lineLimit(1)
                .foregroundStyle(destructive ? Color.red : Color.ink)
            Spacer(minLength: 8)
            if !trailing.isEmpty {
                Text(trailing).font(.system(size: 11)).foregroundStyle(Color.sub).lineLimit(1)
            }
            if let indicator {
                Image(systemName: indicator).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.sub)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
        .background(selected ? Color.picked : .clear, in: RoundedRectangle(cornerRadius: Corners.control))
    }
}

struct ActionMenuDivider: View {
    var body: some View { Rectangle().fill(Color.rule).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 4) }
}

struct ActionMenuButton<Label: View, Items: View>: View {
    var accessibilityTitle: String
    var edge: VerticalEdge = .bottom
    var alignment: HorizontalAlignment = .trailing
    var previewOpen = false
    var openOnRequest = false
    var openRequest: UUID? = nil
    var hoverFill: Color = .picked
    @ViewBuilder var label: () -> Label
    @ViewBuilder var items: (_ close: @escaping () -> Void) -> Items
    @State private var showing = false
    @State private var identity = UUID()

    var body: some View {
        Button { showing.toggle() } label: { label() }
            .buttonStyle(QuietButton(hoverFill: hoverFill)).accessibilityLabel(accessibilityTitle).help(accessibilityTitle)
            .actionMenuAnchor(isPresented: $showing, id: identity, edge: edge, alignment: alignment, items: items)
            .onChange(of: openOnRequest, initial: true) { _, open in if open { showing = true } }
            .onChange(of: openRequest) { _, request in if request != nil { showing = true } }
            .onAppear { if previewOpen { showing = true } }
    }
}

private enum OpenActionMenu: PreferenceKey {
    struct Item {
        let id: UUID
        let anchor: Anchor<CGRect>
        let edge: VerticalEdge
        let alignment: HorizontalAlignment
        let face: AnyView
        let close: () -> Void
    }
    static var defaultValue: Item? { nil }
    static func reduce(value: inout Item?, nextValue: () -> Item?) { value = nextValue() ?? value }
}

private enum ActionMenuPresented: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() || value }
}

extension View {
    func actionMenuAnchor<Items: View>(isPresented: Binding<Bool>, id: UUID, edge: VerticalEdge = .bottom,
                                       alignment: HorizontalAlignment = .leading,
                                       @ViewBuilder items: @escaping (_ close: @escaping () -> Void) -> Items) -> some View {
        preference(key: ActionMenuPresented.self, value: isPresented.wrappedValue)
            .anchorPreference(key: OpenActionMenu.self, value: .bounds) { anchor in
                guard isPresented.wrappedValue else { return nil }
                let close = { isPresented.wrappedValue = false }
                return OpenActionMenu.Item(id: id, anchor: anchor, edge: edge, alignment: alignment,
                                           face: AnyView(items(close)), close: close)
            }
    }

    func actionMenuOverlay() -> some View {
        modifier(ActionMenuOverlay())
    }
}

private struct ActionMenuOverlay: ViewModifier {
    @State private var presented = false
    @State private var router = ContextMenuRouter()
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.interactionBlocked(presented || router.menu != nil, allowsContextSwitch: true)
            .transformEnvironment(\.holdsMenuBackgroundAppearance) { $0 = $0 || presented || router.menu != nil }
            .environment(\.contextMenuRouter, router)
            .onPreferenceChange(ActionMenuPresented.self) { presented = $0 }
            .background(ContextMenuMonitor(router: router))
            .overlayPreferenceValue(OpenActionMenu.self) { menu in
                if let menu {
                    GeometryReader { geo in
                        ActionMenuLayer(face: menu.face, placement: ActionMenuPlacement(
                            anchor: geo[menu.anchor], edge: menu.edge, alignment: menu.alignment), close: menu.close, router: router)
                            .id(menu.id)
                    }
                }
            }
            .overlay {
                if let context = router.menu {
                    ActionMenuLayer(face: context.face, placement: ActionMenuPlacement(
                        anchor: CGRect(origin: context.point, size: .zero), atPointer: true,
                        edge: .bottom, alignment: .leading), close: router.dismiss, router: router, contextID: context.id)
                        .id(context.id)
                }
            }
            .onChange(of: isEnabled) { _, enabled in if !enabled { router.dismiss() } }
    }
}

private struct ActionMenuLayer: View {
    let face: AnyView
    let placement: ActionMenuPlacement
    let close: () -> Void
    let router: ContextMenuRouter
    var contextID: UUID? = nil

    var body: some View {
        ZStack {
            OverlayBackdrop(close: close)
            placement {
                face.fixedSize()
                    .overlay {
                        GeometryReader { geometry in
                            ContextMenuFace(router: router, presentationID: contextID, close: close)
                                .frame(width: geometry.size.width, height: geometry.size.height)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Corners.popover))
                    .overlay(RoundedRectangle(cornerRadius: Corners.popover).strokeBorder(Color.menuBorder).allowsHitTesting(false))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .accessibilityAddTraits(.isModal)
                    .onExitCommand(perform: close)
            }
            Button("关闭菜单", action: close).keyboardShortcut(.cancelAction).hidden().accessibilityHidden(true)
        }
    }
}

// Measure and position in the same layout pass, before the menu accepts clicks.
private struct ActionMenuPlacement: Layout {
    let anchor: CGRect
    var atPointer = false
    let edge: VerticalEdge
    let alignment: HorizontalAlignment

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let menu = subviews.first else { return }
        let size = menu.sizeThatFits(.unspecified)
        let point = origin(menuSize: size, available: bounds.size)
        menu.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), anchor: .topLeading, proposal: ProposedViewSize(size))
    }

    func origin(menuSize size: CGSize, available: CGSize) -> CGPoint {
        let margin: CGFloat = 8
        let gap: CGFloat = 4
        let right = max(margin, available.width - size.width - margin)
        let bottom = max(margin, available.height - size.height - margin)
        let desiredX: CGFloat
        let below: CGFloat
        let above: CGFloat
        if atPointer {
            let x = anchor.minX
            let y = anchor.minY
            desiredX = x <= right ? x : x - size.width
            below = y + gap
            above = y - size.height - gap
        } else {
            desiredX = alignment == .leading ? anchor.minX : anchor.maxX - size.width
            below = anchor.maxY + gap
            above = anchor.minY - size.height - gap
        }
        let desiredY = edge == .top || (below > bottom && above >= margin) ? above : below
        return CGPoint(x: min(max(margin, desiredX), right), y: min(max(margin, desiredY), bottom))
    }
}
