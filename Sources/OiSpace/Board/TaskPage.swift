import SwiftUI
import OiSpaceKit

struct TaskPage: View {
    let board: Board
    let id: UUID
    let change: ((inout Board) -> Bool) -> Bool
    let showTask: (UUID?) -> Void
    var requestedField: UUID? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editProperties = false
    @State private var newField: UUID?
    @State private var editingField: UUID?
    @State private var handoffTask: Task<Void, Never>?

    private func activateField(_ id: UUID, using proxy: ScrollViewProxy) {
        handoffTask?.cancel()
        handoffTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(reduceMotion ? 120 : 360)) } catch { return }
            proxy.scrollTo(id)
            await Task.yield()
            editingField = id
        }
    }

    private func moveField(_ source: UUID, _ destination: UUID, _ after: Bool) {
        withAnimation(reduceMotion ? nil : Motion.settle) {
            _ = change { $0.moveField(source, relativeTo: destination, after: after) }
        }
    }

    private func updateCard(_ id: UUID, _ edit: (inout Board.Card) -> Void) {
        _ = change { board in
            guard let loc = board.location(of: id) else { return false }
            edit(&board.columns[loc.column].cards[loc.card]); return true
        }
    }

    private func saveValue(_ value: Board.Value?, _ field: Board.Field, _ card: Board.Card) {
        updateCard(card.id) { $0.values[field.id] = value }
    }

    private func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        if let location = board.location(of: id) {
            let column = board.columns[location.column], card = column.cards[location.card]
            let cards = board.columns.flatMap(\.cards)
            let i = cards.firstIndex { $0.id == id } ?? 0
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    IconButton(icon: "chevron.up", label: "上一张卡片") { showTask(cards[i - 1].id) }.disabled(i == 0)
                    IconButton(icon: "chevron.down", label: "下一张卡片") { showTask(cards[i + 1].id) }.disabled(i + 1 >= cards.count)
                    Spacer()
                    ActionMenuButton(accessibilityTitle: "将任务移动到列") {
                        Image(systemName: "ellipsis").font(.system(size: 13)).foregroundStyle(Color.sub)
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    } items: { close in
                        ActionMenu(heading: "移动到列", width: 184) {
                            ScrollView {
                                VStack(spacing: 0) {
                                    ForEach(board.columns.filter { $0.id != column.id }) { target in
                                        Button { close(); _ = change { $0.move(id, to: target.id, before: nil) } } label: {
                                            ActionMenuRow(title: target.title, icon: "rectangle")
                                        }.buttonStyle(QuietButton())
                                    }
                                }
                            }.frame(height: CGFloat(min(7, board.columns.count - 1) * 32))
                        }
                    }.disabled(board.columns.count < 2)
                    IconButton(icon: "xmark", label: "关闭任务详情") { showTask(nil) }
                }.padding(.horizontal, 12).frame(height: 44)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            InlineValue(value: card.title, placeholder: "任务标题", title: true, titleSize: 36) { value in
                                if !clean(value).isEmpty { updateCard(id) { $0.title = clean(value) } }
                            }.id(card.id).padding(.bottom, 12)
                            propertyRow("状态", icon: "circle.dotted") {
                                let colors = boardColumnColors(location.column, rgb: column.colorRGB)
                                HStack(spacing: 4) {
                                    Circle().fill(colors.dot).frame(width: 8, height: 8)
                                    Text(column.title).font(.system(size: 12)).lineLimit(1)
                                }.foregroundStyle(colors.text).padding(.horizontal, 8).frame(height: 20)
                                    .background(colors.chip, in: Capsule())
                            }.padding(.leading, 28).padding(.trailing, 4)
                            ReorderRows(items: board.fields, title: \.title, move: moveField) { field in
                                propertyRow(field.title, icon: field.kind.icon) {
                                    BoardFieldEditor(field: field, value: card.values[field.id], progressOverride: card.progressColors?[field.id],
                                                     setProgressColor: { rgb in
                                        updateCard(card.id) {
                                            var colors = $0.progressColors ?? [:]; colors[field.id] = rgb
                                            $0.progressColors = colors.isEmpty ? nil : colors
                                        }
                                    }, save: { saveValue($0, field, card) }, addOption: { option in
                                        _ = change { b in
                                            guard let i = b.fields.firstIndex(where: { $0.id == field.id }) else { return false }
                                            if !b.fields[i].options.contains(option) { b.fields[i].options.append(option) }
                                            return true
                                        }
                                    }, startEditing: editingField == field.id).id("\(id)-\(field.id)")
                                }.id(field.id)
                            }
                            Button { editingField = nil; editProperties = true } label: {
                                Label("添加属性", systemImage: "plus").font(.system(size: 12)).foregroundStyle(Color.sub)
                                    .padding(4).contentShape(Rectangle())
                            }.buttonStyle(QuietButton()).padding(.leading, 24)
                        }
                        .frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
                        .padding(.horizontal, 32).padding(.top, 36).padding(.bottom, 40)
                        .background(HideNativeScrollTrack())
                    }
                    .plainScrollBars(.vertical)
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: requestedField, initial: true) { _, field in
                        if let field { activateField(field, using: proxy) }
                    }
                    .onChange(of: newField) { _, field in
                        if let field { activateField(field, using: proxy) }
                    }
                    .onChange(of: id) { _, _ in handoffTask?.cancel(); editingField = nil; newField = nil }
                    .onDisappear { handoffTask?.cancel() }
                }
            }
            .sheet(isPresented: $editProperties) {
                BoardProperties(fields: board.fields, creating: true, change: change, close: { editProperties = false }, onCreated: { newField = $0.id })
                    .actionMenuOverlay().focusEffectDisabled().background(NativeFocusAppearance())
            }
        }
    }

    private func propertyRow<Value: View>(_ title: String, icon: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Label(title, systemImage: icon).font(.system(size: 12)).foregroundStyle(Color.sub)
                .lineLimit(1).frame(width: 112, alignment: .leading)
            value().frame(maxWidth: .infinity, alignment: .leading)
        }.frame(minHeight: 24)
    }

}
