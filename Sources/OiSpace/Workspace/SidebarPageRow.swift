import SwiftUI
import OiSpaceKit

/// The glyph, title, and disclosure indicator are one navigation target.
struct SidebarPageRow<Accessory: View>: View {
    let node: Library.Node
    let depth: Int
    let selected: Bool
    let expanded: Bool
    let isDropTarget: Bool
    let interactive: Bool
    let revealsActions: Bool
    let action: () -> Void
    @ViewBuilder var accessory: (_ close: @escaping () -> Void) -> Accessory

    @State private var hovered = false
    @State private var adding = false
    @State private var menuID = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let folder = node.kind == .folder
        let rowActive = interactive && revealsActions && (hovered || adding)
        let showAccessory = folder && rowActive
        ZStack(alignment: .trailing) {
            Button(action: action) {
                HStack(spacing: 4) {
                    if folder {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .foregroundStyle(Color.sub)
                            .frame(width: 16)
                    } else {
                        Color.clear.frame(width: 16, height: 1)
                    }
                    NodeIcon(node: node).frame(width: 16)
                    Text(node.title)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(Color.ink)
                        .lineLimit(1)
                        .padding(.leading, 4)
                }
                .padding(.leading, CGFloat(min(depth, 8) * 12 + 4))
                .padding(.trailing, folder ? 32 : 8)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(SelectionSurface(selected: selected, hovered: rowActive, isDropTarget: isDropTarget))
            .focusEffectDisabled()
            .accessibilityLabel(node.title)
            .accessibilityValue(folder ? (expanded ? "已展开" : "已收起") : node.kind.label)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityActions {
                if folder { Button("新建子页面") { adding = true } }
            }
            if folder && interactive {
                Button { adding.toggle() } label: {
                    Image(systemName: "plus").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(adding ? Color.ink : Color.sub)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                    .buttonStyle(.plain).focusEffectDisabled()
                    .help("在「\(node.title)」中新建").accessibilityLabel("在「\(node.title)」中新建")
                    .actionMenuAnchor(isPresented: $adding, id: menuID, alignment: .trailing, items: accessory)
                    .padding(.trailing, 4)
                    .opacity(showAccessory ? 1 : 0)
                    .allowsHitTesting(showAccessory)
                    .accessibilityHidden(!showAccessory)
            }
        }
        .onHover { inside in
            withAnimation(reduceMotion ? nil : Motion.hover) { hovered = inside }
        }
        .pointingCursor(interactive)
        .onChange(of: interactive) { _, active in if !active { adding = false; hovered = false } }
    }

    private struct SelectionSurface: ButtonStyle {
        let selected: Bool
        let hovered: Bool
        let isDropTarget: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.holdsMenuBackgroundAppearance) private var holdsAppearance

        func makeBody(configuration: Configuration) -> some View {
            let fill: Color = if isDropTarget { .tintBlue }
            else if configuration.isPressed { .neutralGroup }
            else if selected { .picked }
            else if hovered { .picked.opacity(0.48) }
            else { .clear }
            configuration.label
                .background(fill, in: RoundedRectangle(cornerRadius: Corners.navigation))
                .opacity(enabled || holdsAppearance ? 1 : 0.4)
        }
    }
}
