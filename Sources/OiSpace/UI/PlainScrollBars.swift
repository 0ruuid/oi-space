import AppKit
import SwiftUI

extension View {
    /// Use the native scroll engine with floating, trackless thumbs.
    func plainScrollBars(_ axes: Axis.Set, horizontalGutter: CGFloat = 0) -> some View {
        modifier(PlainScrollBars(axes: axes, horizontalGutter: horizontalGutter))
    }
}

private struct PlainScrollBars: ViewModifier {
    let axes: Axis.Set
    let horizontalGutter: CGFloat
    @State private var position = ScrollPosition()
    @State private var viewport = Viewport()
    private struct Viewport: Equatable {
        var content: CGSize = .zero
        var viewport: CGSize = .zero
        var offset: CGPoint = .zero
    }

    func body(content: Content) -> some View {
        content
            .scrollIndicators(.hidden)
            .scrollPosition($position)
            .onScrollGeometryChange(for: Viewport.self) { geometry in
                let inset = geometry.contentInsets
                return Viewport(content: CGSize(width: geometry.contentSize.width + inset.leading + inset.trailing,
                                                 height: geometry.contentSize.height + inset.top + inset.bottom),
                                viewport: geometry.containerSize,
                                offset: CGPoint(x: geometry.contentOffset.x + inset.leading,
                                                y: geometry.contentOffset.y + inset.top))
            } action: { _, current in viewport = current }
            .padding(.bottom, horizontalGutter)
            .overlay(alignment: .bottomLeading) {
                if axes.contains(.horizontal), viewport.content.width > viewport.viewport.width + 1 {
                    FloatingThumb(axis: .horizontal, length: viewport.viewport.width - 16,
                                  visible: viewport.viewport.width, content: viewport.content.width, offset: viewport.offset.x) { offset in
                        position.scrollTo(point: CGPoint(x: offset, y: viewport.offset.y))
                    }.padding(.horizontal, 8)
                }
            }
            .overlay(alignment: .topTrailing) {
                if axes.contains(.vertical), viewport.content.height > viewport.viewport.height + 1 {
                    FloatingThumb(axis: .vertical, length: viewport.viewport.height - 16,
                                  visible: viewport.viewport.height, content: viewport.content.height, offset: viewport.offset.y) { offset in
                        position.scrollTo(point: CGPoint(x: viewport.offset.x, y: offset))
                    }.padding(.vertical, 8)
                }
            }
    }
}

private struct FloatingThumb: View {
    let axis: Axis
    let length: CGFloat
    let visible: CGFloat
    let content: CGFloat
    let offset: CGFloat
    let scrollTo: (CGFloat) -> Void
    @State private var dragStart: CGFloat?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var horizontal: Bool { axis == .horizontal }
    private var extent: CGFloat { max(1, content - visible) }
    private var thumb: CGFloat { min(length, max(28, length * visible / content)) }
    private var travel: CGFloat { max(1, length - thumb) }
    private var displacement: CGFloat { travel * min(max(offset, 0), extent) / extent }

    var body: some View {
        if length > 28 {
            ZStack(alignment: horizontal ? .bottomLeading : .topTrailing) {
                Capsule().fill(Color.sub.opacity(hovered || dragStart != nil ? 0.55 : 0.32))
                    .frame(width: horizontal ? thumb : 4, height: horizontal ? 4 : thumb)
                    .frame(width: horizontal ? thumb : 12, height: horizontal ? 12 : thumb)
                    .contentShape(Rectangle())
                    .onHover { hovered = $0 }
                    .animation(reduceMotion ? nil : Motion.hover, value: hovered)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { drag in
                            if dragStart == nil { dragStart = offset }
                            let distance = horizontal ? drag.translation.width : drag.translation.height
                            scrollTo(min(max((dragStart ?? offset) + extent * distance / travel, 0), extent))
                        }
                        .onEnded { _ in dragStart = nil })
                    .offset(x: horizontal ? displacement : 0, y: horizontal ? 0 : displacement) // grid: ok thumb reflects scroll progress
                    .accessibilityLabel(horizontal ? "横向滚动条" : "纵向滚动条")
                    .accessibilityValue("\(Int(min(max(offset, 0), extent) * 100 / extent))%")
                    .accessibilityAdjustableAction { direction in
                        let step: CGFloat = direction == .increment ? visible : -visible
                        scrollTo(min(max(offset + step, 0), extent))
                    }
            }
            .frame(width: horizontal ? length : 12, height: horizontal ? 12 : length,
                   alignment: horizontal ? .bottomLeading : .topTrailing)
        }
    }
}

/// SwiftUI can still draw legacy AppKit tracks under an “Always” system preference.
/// Remove only the backing views' scrollers; scroll position and input stay native.
struct HideNativeScrollTrack: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.schedule() }

    final class Probe: NSView {
        private var pending = false
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); schedule() }
        override func layout() { super.layout(); schedule() }

        func schedule() {
            guard window != nil, !pending else { return }
            pending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                pending = false
                guard let scroll = enclosingScrollView else { return }
                if scroll.borderType != .noBorder { scroll.borderType = .noBorder }
                if scroll.drawsBackground { scroll.drawsBackground = false }
                scroll.horizontalScroller?.alphaValue = 0
                scroll.verticalScroller?.alphaValue = 0
                if scroll.hasHorizontalScroller { scroll.hasHorizontalScroller = false }
                if scroll.hasVerticalScroller { scroll.hasVerticalScroller = false }
            }
        }
    }
}
