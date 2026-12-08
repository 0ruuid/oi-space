import SwiftUI

/// Reorder from the handle without taking over the controls inside each row.
struct ReorderRows<Item: Identifiable, Row: View>: View where Item.ID == UUID {
    let items: [Item]
    var itemName = "属性"
    let title: KeyPath<Item, String>
    let move: (UUID, UUID, Bool) -> Void
    @ViewBuilder var row: (Item) -> Row
    @Namespace private var coordinates
    @State private var frames: [UUID: CGRect] = [:]
    @GestureState private var gestureActive = false
    @State private var dragging: UUID?
    @State private var target: Target?

    private struct Target: Equatable { let id: UUID; let after: Bool }
    private struct Frames: PreferenceKey {
        static var defaultValue: [UUID: CGRect] { [:] }
        static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
            value.merge(nextValue(), uniquingKeysWith: { _, new in new })
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            ForEach(items) { item in
                HStack(spacing: 4) {
                    handle(item)
                    row(item)
                }
                .padding(.horizontal, 4).frame(minHeight: 36)
                .background(dragging == item.id ? Color.lane : .clear, in: RoundedRectangle(cornerRadius: Corners.control))
                .overlay(alignment: target?.after == true ? .bottom : .top) {
                    if target?.id == item.id {
                        Capsule().fill(Color.actionBlue).frame(height: 2).allowsHitTesting(false)
                    }
                }
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: Frames.self, value: [item.id: geometry.frame(in: .named(coordinates))])
                    }
                }
            }
        }
        .coordinateSpace(name: coordinates)
        .onPreferenceChange(Frames.self) { frames = $0 }
        .onChange(of: gestureActive) { _, active in if !active { dragging = nil; target = nil } }
    }

    private func handle(_ item: Item) -> some View {
        Canvas { context, size in
            for x in [-2.0, 2.0] { for y in [-4.0, 0, 4.0] {
                context.fill(Path(ellipseIn: CGRect(x: size.width / 2 + x - 1, y: size.height / 2 + y - 1, width: 2, height: 2)), with: .color(.sub))
            } }
        }
            .frame(width: 20, height: 28).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(coordinates))
                .updating($gestureActive) { _, state, _ in state = true }
                .onChanged { drag in
                    dragging = item.id
                    target = destination(drag.location, source: item.id)
                }
                .onEnded { drag in
                    if let drop = destination(drag.location, source: item.id) { move(item.id, drop.id, drop.after) }
                    dragging = nil; target = nil
                })
            .pointingCursor().help("拖动排序")
            .accessibilityLabel("移动\(itemName)：\(item[keyPath: title])")
            .accessibilityAdjustableAction { direction in
                guard direction == .increment || direction == .decrement,
                      let i = items.firstIndex(where: { $0.id == item.id }) else { return }
                let down = direction == .increment
                let j = i + (down ? 1 : -1)
                if items.indices.contains(j) { move(item.id, items[j].id, down) }
            }
    }

    private func destination(_ point: CGPoint, source: UUID) -> Target? {
        let ordered = items.compactMap { item in frames[item.id].map { (item.id, $0) } }
        guard let first = ordered.first, let last = ordered.last,
              point.y >= first.1.minY - 28, point.y <= last.1.maxY + 28 else { return nil }
        let row = ordered.first { point.y < $0.1.maxY + 2 } ?? last
        guard row.0 != source else { return nil }
        return Target(id: row.0, after: point.y >= row.1.midY)
    }
}
