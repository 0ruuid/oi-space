import SwiftUI
import OiSpaceKit

/// Reorder only from the handle, leaving dates, sliders and text fields free to handle their own gestures.
struct PropertyReorder<Row: View>: View {
    let fields: [Board.Field]
    let move: (UUID, UUID, Bool) -> Void
    @ViewBuilder var row: (Board.Field) -> Row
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
            ForEach(fields) { field in
                HStack(spacing: 4) {
                    handle(field)
                    row(field)
                }
                .padding(.horizontal, 4).frame(minHeight: 36)
                .background(dragging == field.id ? Color.lane : .clear, in: RoundedRectangle(cornerRadius: Corners.control))
                .overlay(alignment: target?.after == true ? .bottom : .top) {
                    if target?.id == field.id {
                        Capsule().fill(Color.actionBlue).frame(height: 2).allowsHitTesting(false)
                    }
                }
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: Frames.self, value: [field.id: geometry.frame(in: .named(coordinates))])
                    }
                }
            }
        }
        .coordinateSpace(name: coordinates)
        .onPreferenceChange(Frames.self) { frames = $0 }
        .onChange(of: gestureActive) { _, active in if !active { dragging = nil; target = nil } }
    }

    private func handle(_ field: Board.Field) -> some View {
        Canvas { context, size in
            for x in [-2.0, 2.0] { for y in [-4.0, 0, 4.0] {
                context.fill(Path(ellipseIn: CGRect(x: size.width / 2 + x - 1, y: size.height / 2 + y - 1, width: 2, height: 2)), with: .color(.sub))
            } }
        }
            .frame(width: 20, height: 28).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(coordinates))
                .updating($gestureActive) { _, state, _ in state = true }
                .onChanged { drag in
                    dragging = field.id
                    target = destination(drag.location, source: field.id)
                }
                .onEnded { drag in
                    if let drop = destination(drag.location, source: field.id) { move(field.id, drop.id, drop.after) }
                    dragging = nil; target = nil
                })
            .pointingCursor().help("拖动排序")
            .accessibilityLabel("移动属性：\(field.title)")
            .accessibilityAdjustableAction { direction in
                guard let i = fields.firstIndex(where: { $0.id == field.id }) else { return }
                let down = direction == .increment
                let j = i + (down ? 1 : -1)
                if fields.indices.contains(j) { move(field.id, fields[j].id, down) }
            }
    }

    private func destination(_ point: CGPoint, source: UUID) -> Target? {
        let ordered = fields.compactMap { field in frames[field.id].map { (field.id, $0) } }
        guard let first = ordered.first, let last = ordered.last,
              point.y >= first.1.minY - 28, point.y <= last.1.maxY + 28 else { return nil }
        let row = ordered.first { point.y < $0.1.maxY + 2 } ?? last
        guard row.0 != source else { return nil }
        return Target(id: row.0, after: point.y >= row.1.midY)
    }
}
