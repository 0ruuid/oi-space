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
            .anchorPreference(key: OpenActionMenu.self, value: .bounds) { anchor in
                guard showing else { return nil }
                return OpenActionMenu.Item(id: identity, anchor: anchor, edge: edge, alignment: alignment,
                                           face: AnyView(items { showing = false }), close: { showing = false })
            }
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

extension View {
    func actionMenuOverlay() -> some View {
        overlayPreferenceValue(OpenActionMenu.self) { menu in
            if let menu {
                GeometryReader { geo in
                    ActionMenuLayer(menu: menu, anchor: geo[menu.anchor], available: geo.size)
                        .id(menu.id)
                }
            }
        }
    }
}

private struct ActionMenuLayer: View {
    let menu: OpenActionMenu.Item
    let anchor: CGRect
    let available: CGSize
    @State private var size: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let desiredX = menu.alignment == .leading ? anchor.minX : anchor.maxX - size.width
        let below = anchor.maxY + 4
        let above = anchor.minY - size.height - 4
        let desiredY = menu.edge == .top || (below + size.height > available.height - 8 && above >= 8) ? above : below
        let x = min(max(8, desiredX), max(8, available.width - size.width - 8))
        let y = min(max(8, desiredY), max(8, available.height - size.height - 8))
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: menu.close).accessibilityHidden(true)
            menu.face.fixedSize()
                .clipShape(RoundedRectangle(cornerRadius: Corners.popover))
                .overlay(RoundedRectangle(cornerRadius: Corners.popover).strokeBorder(Color.menuBorder).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .opacity(size == .zero ? 0 : 1)
                .animation(reduceMotion ? nil : Motion.hover, value: size == .zero)
                .offset(x: x, y: y) // grid: ok popover tracks the source control and window edges
                .accessibilityAddTraits(.isModal)
                .onExitCommand(perform: menu.close)
            Button("关闭菜单", action: menu.close).keyboardShortcut(.cancelAction).hidden().accessibilityHidden(true)
        }
    }
}
