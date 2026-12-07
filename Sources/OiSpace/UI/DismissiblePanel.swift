import AppKit
import SwiftUI

extension View {
    // Apply before adding the foreground overlay, so only the layer behind it is disabled.
    func interactionBlocked(_ blocked: Bool, allowsContextSwitch: Bool = false) -> some View {
        disabled(blocked).allowsHitTesting(!blocked).accessibilityHidden(blocked)
            .transformEnvironment(\.contextMenusBlocked) { $0 = $0 || (blocked && !allowsContextSwitch) }
    }
}

extension EnvironmentValues {
    @Entry var holdsMenuBackgroundAppearance = false
}

struct OverlayBackdrop: View {
    var dimmed = false
    let close: () -> Void

    var body: some View {
        Color.black.opacity(dimmed ? 0.22 : 0)
            .contentShape(Rectangle())
            .onTapGesture(perform: close)
            .onContinuousHover { phase in if case .active = phase { NSCursor.arrow.set() } }
            .accessibilityHidden(true)
    }
}

/// A modal panel within the workspace window. A backdrop click never reaches the underlying page.
struct DismissiblePanel<Content: View>: View {
    var upper = false
    let close: () -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            OverlayBackdrop(dimmed: true, close: close)
            content()
                .foregroundStyle(Color.ink).tint(Color.primaryButton)
                .background(Color.page, in: RoundedRectangle(cornerRadius: Corners.panel))
                .contentShape(Rectangle())
                .clipShape(RoundedRectangle(cornerRadius: Corners.panel))
                .overlay(RoundedRectangle(cornerRadius: Corners.panel).strokeBorder(Color.rule).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.16), radius: 20, y: 6)
                .focusEffectDisabled().background(NativeFocusAppearance())
                .accessibilityAddTraits(.isModal)
                .onExitCommand(perform: close)
                .padding(.bottom, upper ? 72 : 0)
        }
        .background {
            Button("关闭弹窗", action: close).keyboardShortcut(.cancelAction).hidden().accessibilityHidden(true)
        }
        .ignoresSafeArea(.container, edges: .top)
        .transition(reduceMotion ? .identity : .opacity)
    }
}
