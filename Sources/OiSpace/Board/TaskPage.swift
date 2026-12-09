import SwiftUI
import OiSpaceKit

struct TaskPage: View {
    let board: Board
    let id: UUID
    let change: ((inout Board) -> Bool) -> Bool
    let showTask: (UUID?) -> Void
    var requestedField: UUID? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let editProperties: (BoardPropertyMode) -> Void
    @State private var editingField: UUID?

    private func moveField(_ source: UUID, _ destination: UUID, _ after: Bool) {
        withAnimation(reduceMotion ? nil : Motion.settle) {
            _ = change { $0.moveField(source, relativeTo: destination, after: after) }
        }
    }

    private func updateCard(_ id: UUID, field: UUID? = nil, _ edit: (inout Board.Card) -> Void) {
        _ = change { board in
            guard let loc = board.location(of: id), field == nil || board.fields.contains(where: { $0.id == field }) else { return false }
            edit(&board.columns[loc.column].cards[loc.card]); return true
        }
    }

    private func saveValue(_ value: Board.Value?, _ field: Board.Field, _ card: Board.Card) {
        updateCard(card.id, field: field.id) { $0.values[field.id] = value }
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
                    IconButton(icon: "xmark", label: "关闭任务详情") { showTask(nil) }
                }.padding(.horizontal, 12).frame(height: 44)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            InlineValue(value: card.title, placeholder: "任务标题", title: true, titleSize: 36) { value in
                                if !clean(value).isEmpty { updateCard(id) { $0.title = clean(value) } }
                            }.id(card.id).padding(.bottom, 12)
                            Text("属性").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.sub)
                                .padding(.leading, 32).padding(.bottom, 4)
                            HStack(spacing: 12) {
                                propertyLabel("状态", icon: "circle.dotted")
                                    .frame(width: 144, alignment: .leading)
                                status(column, index: location.column)
                            }.padding(.leading, 28).padding(.trailing, 4).frame(minHeight: 36)
                            ReorderRows(items: board.fields, title: \.title, move: moveField) { field in
                                HStack(spacing: 12) {
                                    Button { editProperties(.edit(field.id)) } label: {
                                        HStack(spacing: 4) {
                                            propertyLabel(field.title, icon: field.kind.icon)
                                            Spacer(minLength: 4)
                                            Image(systemName: "ellipsis").font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(Color.sub).padding(.trailing, 8)
                                        }.frame(width: 144, height: 32).contentShape(Rectangle())
                                    }.buttonStyle(QuietButton()).accessibilityLabel("编辑属性：\(field.title)（\(field.kind.label)）")
                                        .help("编辑属性：\(field.title)（\(field.kind.label)）")
                                    BoardFieldEditor(field: field, value: card.values[field.id], progressOverride: card.progressColors?[field.id],
                                                     setProgressColor: { rgb in
                                        updateCard(card.id, field: field.id) {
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
                                }.frame(maxWidth: .infinity, alignment: .leading).id(field.id)
                            }
                            Button { editProperties(.create) } label: {
                                Label("添加属性", systemImage: "plus").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.sub)
                                    .padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
                            }.buttonStyle(QuietButton()).padding(.leading, 24).padding(.top, 4)
                        }
                        .frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
                        .padding(.horizontal, 32).padding(.top, 36).padding(.bottom, 40)
                        .background(HideNativeScrollTrack())
                    }
                    .plainScrollBars(.vertical)
                    .scrollBounceBehavior(.basedOnSize)
                    .task(id: requestedField) {
                        editingField = nil
                        guard let field = requestedField else { return }
                        proxy.scrollTo(field)
                        await Task.yield()
                        if !Task.isCancelled { editingField = field }
                    }
                }
            }
        }
    }

    private func propertyLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 13)).frame(width: 16)
            Text(title).font(.system(size: 13)).lineLimit(1)
        }.foregroundStyle(Color.sub).padding(.leading, 4)
    }

    @ViewBuilder private func status(_ column: Board.Column, index: Int) -> some View {
        let colors = boardColumnColors(index, rgb: column.colorRGB)
        let badge = HStack(spacing: 4) {
            Circle().fill(colors.dot).frame(width: 8, height: 8)
            Text(column.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
        }.foregroundStyle(colors.text).padding(.horizontal, 8).frame(height: 24).background(colors.chip, in: Capsule())
        if board.columns.count > 1 {
            ActionMenuButton(accessibilityTitle: "更改状态：\(column.title)", alignment: .leading) {
                HStack(spacing: 8) {
                    badge
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .medium)).foregroundStyle(Color.sub)
                }.padding(.horizontal, 4).frame(height: 32).contentShape(Rectangle())
            } items: { close in
                ActionMenu(heading: "移动到列", width: 200) {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(board.columns) { target in
                                let active = target.id == column.id
                                Button { close(); if !active { _ = change { $0.move(id, to: target.id, before: nil) } } } label: {
                                    ActionMenuRow(title: target.title, icon: "circle.dotted", indicator: active ? "checkmark" : nil, selected: active)
                                }.buttonStyle(QuietButton())
                            }
                        }
                    }.scrollIndicators(.hidden).frame(height: CGFloat(min(7, board.columns.count) * 32))
                }
            }
        } else { badge.padding(.horizontal, 4) }
    }
}
