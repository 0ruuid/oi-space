import SwiftUI
import OiSpaceKit

struct PagePicker: View {
    let space: Library.Space
    let select: (UUID) -> Void
    let create: (Library.Node.Kind) -> Void
    @State private var query = ""
    @State private var toggledFolders: Set<UUID> = []
    @State private var collapsedMatches: Set<UUID> = []
    @State private var keyboard: Choice?
    @State private var hovered: Choice?
    @FocusState private var focused: Bool
    private let rowGap: CGFloat = 4
    private let kinds: [Library.Node.Kind] = [.document, .board]

    private enum Choice: Hashable {
        case node(UUID), create(Library.Node.Kind)
    }

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let open = search.isEmpty ? space.expanded.symmetricDifference(toggledFolders)
            : Set(space.nodes.lazy.filter { $0.kind == .folder }.map(\.id)).subtracting(collapsedMatches)
        let rows = space.treeRows(expanded: open, matching: search)
        let choices = rows.map { Choice.node($0.id) } + kinds.map(Choice.create)
        let highlighted = hovered ?? keyboard
        ActionMenu(width: 320) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.sub)
                TextField("搜索或打开页面…", text: $query).textFieldStyle(.plain).font(.system(size: 13))
                    .focused($focused)
                    .task {
                        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                        focused = true
                    }
                    .onChange(of: search) { _, _ in keyboard = nil; hovered = nil; collapsedMatches = [] }
                    .onSubmit {
                        let first = rows.first { $0.node.kind != .folder } ?? rows.first
                        if let choice = highlighted ?? first.map({ .node($0.id) }) { activate(choice, searching: !search.isEmpty) }
                    }
                    .onKeyPress(.upArrow) { adjust(-1, choices: choices) }
                    .onKeyPress(.downArrow) { adjust(1, choices: choices) }
            }.padding(.horizontal, 8).frame(height: 36)
            ActionMenuDivider()
            Text("在新标签页打开").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.sub)
                .padding(.horizontal, 8).frame(height: 24)
            if rows.isEmpty {
                Text(search.isEmpty ? "没有页面" : "没有匹配的页面").font(.system(size: 13)).foregroundStyle(Color.sub)
                    .padding(.horizontal, 8).frame(height: 32)
            } else {
                tree(rows, open: open, search: search)
            }
            ActionMenuDivider()
            VStack(spacing: rowGap) {
                ForEach(kinds, id: \.self) { kind in
                    pickerButton(.create(kind), action: { create(kind) }) {
                        ActionMenuRow(title: "新建\(kind.label)", icon: kind.icon)
                    }
                }
            }.padding(.horizontal, 4)
        }
    }

    private func tree(_ rows: [Library.Space.TreeRow], open: Set<UUID>, search: String) -> some View {
        let count = min(7, rows.count)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: rowGap) {
                    ForEach(rows) { row in
                        let folder = row.node.kind == .folder
                        let expanded = open.contains(row.id)
                        pickerButton(.node(row.id), action: { activate(.node(row.id), searching: !search.isEmpty) }) {
                            HStack(spacing: 8) {
                                Color.clear.frame(width: CGFloat(8 * min(row.depth, 10)), height: 1)
                                Group {
                                    if folder {
                                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                            .font(.system(size: 9, weight: .semibold))
                                    } else { Color.clear }
                                }.frame(width: 12, height: 16).foregroundStyle(Color.sub).accessibilityHidden(true)
                                Image(systemName: row.node.kind.icon).foregroundStyle(Color.sub)
                                    .frame(width: 16).accessibilityHidden(true)
                                Text(row.node.title).lineLimit(1)
                                Spacer(minLength: 0)
                            }.font(.system(size: 13)).foregroundStyle(Color.ink)
                                .padding(.trailing, 8).frame(height: 32)
                        }
                        .accessibilityLabel(row.node.title)
                        .accessibilityValue(folder ? (expanded ? "已展开" : "已收起") : row.node.kind.label)
                        .id(row.id)
                    }
                }.padding(.horizontal, 4).background(HideNativeScrollTrack())
            }.scrollIndicators(.hidden).frame(height: CGFloat(count) * 32 + CGFloat(count - 1) * rowGap)
                .onChange(of: keyboard) { _, choice in
                    if case .node(let id) = choice { proxy.scrollTo(id) }
                }
                .onChange(of: search) { _, _ in if let first = rows.first { proxy.scrollTo(first.id, anchor: .top) } }
        }
    }

    private func pickerButton<Label: View>(_ choice: Choice, action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            label().contentShape(Rectangle())
                .background((hovered ?? keyboard) == choice ? Color.picked : .clear,
                            in: RoundedRectangle(cornerRadius: Corners.control))
        }.buttonStyle(QuietButton(hoverFill: .clear))
            .onHover { inside in
                if inside { hovered = choice }
                else if hovered == choice { hovered = nil }
            }
    }

    private func activate(_ choice: Choice, searching: Bool) {
        switch choice {
        case .create(let kind): create(kind)
        case .node(let id):
            guard let node = space.nodes.first(where: { $0.id == id }) else { return }
            guard node.kind == .folder else { select(id); return }
            if searching {
                collapsedMatches.formSymmetricDifference([id])
            } else {
                toggledFolders.formSymmetricDifference([id])
            }
        }
    }

    private func adjust(_ delta: Int, choices: [Choice]) -> KeyPress.Result {
        let current = (hovered ?? keyboard).flatMap { choices.firstIndex(of: $0) }
        let next = (current ?? (delta > 0 ? -1 : choices.count)) + delta
        hovered = nil
        keyboard = choices[min(choices.count - 1, max(0, next))]
        return .handled
    }
}
