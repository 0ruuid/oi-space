import AppKit
import SwiftUI

struct DeleteConfirmation: View {
    let kind: String
    let title: String
    var consequence: String? = nil
    let close: () -> Void
    let confirm: () -> Void

    var body: some View {
        DismissiblePanel(close: close) {
            VStack(alignment: .leading, spacing: 12) {
                Text("删除\(kind)").font(.title3.bold())
                Text("「\(title)」").font(.system(size: 14, weight: .medium)).lineLimit(2)
                Text((consequence ?? "") + "此操作无法撤销。")
                    .font(.system(size: 13)).foregroundStyle(Color.sub)
                HStack(spacing: 8) {
                    Spacer()
                    SheetButton(title: "取消", action: close)
                    HoldToDelete(action: confirm)
                }.padding(.top, 8)
            }.padding(24).frame(width: 384)
        }
    }
}

private struct HoldToDelete: View {
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var pointerDown = false
    @FocusState private var focused: Bool
    @State private var countdown: Task<Void, Never>?
    @State private var pointerCancelled = false
    @State private var filled = false
    @State private var keyboardArmed = false
    private let seconds = 1.2
    private let width: CGFloat = 136
    private let height: CGFloat = 32

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Corners.control)
        Label(keyboardArmed ? "确认删除" : "按住删除", systemImage: "trash")
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            .frame(width: width, height: height)
            .background {
                ZStack(alignment: .leading) {
                    shape.fill(Color.destructiveButton)
                    if reduceMotion {
                        if filled { shape.fill(.white.opacity(0.18)) }
                    } else {
                        Rectangle().fill(.white.opacity(0.22))
                            .frame(width: filled ? width : 0, height: height)
                    }
                }.clipShape(shape)
            }
            .overlay { if focused { shape.strokeBorder(.white.opacity(0.72), lineWidth: 1).allowsHitTesting(false) } }
            .contentShape(Rectangle())
            .pointingCursor()
            .gesture(DragGesture(minimumDistance: 0)
                .updating($pointerDown) { _, value, _ in value = true }
                .onChanged { event in
                    guard !keyboardArmed else { return }
                    guard CGRect(x: 0, y: 0, width: width, height: height).contains(event.location) else {
                        pointerCancelled = true
                        stop()
                        return
                    }
                    if countdown == nil, !pointerCancelled { start() }
                }
                .onEnded { _ in stop() })
            .onChange(of: pointerDown) { _, down in
                if !down { stop(); pointerCancelled = false }
            }
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(keys: [.space, .return], phases: [.down, .repeat]) { event in
                if event.phase == .down { keyboardPress() }
                return .handled
            }
            .onChange(of: focused) { _, active in if !active { keyboardArmed = false } }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(keyboardArmed ? "确认删除" : "按住删除")
            .accessibilityHint(keyboardArmed ? "再次激活以删除" : "鼠标按住确认，键盘或旁白可分两步确认")
            .accessibilityAction { keyboardPress() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
                if countdown != nil { pointerCancelled = true }
                stop(); keyboardArmed = false
            }
            .onDisappear { stop() }
    }

    private func keyboardPress() {
        guard !pointerDown, countdown == nil else { return }
        if keyboardArmed { action() }
        else { keyboardArmed = true }
    }

    private func start() {
        withAnimation(reduceMotion ? nil : .linear(duration: seconds)) { filled = true }
        countdown = Task {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            countdown = nil
            pointerCancelled = true
            action()
        }
    }

    private func stop() {
        countdown?.cancel(); countdown = nil
        withAnimation(reduceMotion ? nil : Motion.hover) { filled = false }
    }
}
