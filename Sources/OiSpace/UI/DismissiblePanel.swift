import SwiftUI

/// A modal panel within the workspace window. A backdrop click never reaches the underlying page.
struct DismissiblePanel<Content: View>: View {
    var upper = false
    let close: () -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Button(action: close) {
                Color.black.opacity(0.22).contentShape(Rectangle())
            }.buttonStyle(.plain).focusable(false).accessibilityHidden(true)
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
