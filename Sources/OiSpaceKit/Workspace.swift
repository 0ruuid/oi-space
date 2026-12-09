import Foundation

public struct Library: Codable, Equatable, Sendable {
    public var spaces: [Space] = []
    public var active: UUID?
    public init() {}

    @discardableResult public mutating func moveSpace(_ id: UUID, relativeTo target: UUID, after: Bool) -> Bool {
        guard id != target, let from = spaces.firstIndex(where: { $0.id == id }),
              let to = spaces.firstIndex(where: { $0.id == target }) else { return false }
        let destination = to + (after ? 1 : 0) - (from < to ? 1 : 0)
        guard from != destination else { return false }
        spaces.insert(spaces.remove(at: from), at: destination)
        return true
    }

    @discardableResult public mutating func removeSpace(_ id: UUID) -> Bool {
        guard let index = spaces.firstIndex(where: { $0.id == id }) else { return false }
        spaces.remove(at: index)
        if active == id { active = spaces.isEmpty ? nil : spaces[min(index, spaces.count - 1)].id }
        return true
    }

    public enum ItemIcon: Codable, Equatable, Sendable {
        case emoji(String), image(Data), symbol(String)
    }

    public struct Node: Codable, Identifiable, Equatable, Sendable {
        public enum Kind: String, CaseIterable, Codable, Sendable { case folder, document, board }
        public var id = UUID()
        public var kind: Kind
        public var title: String
        public var parent: UUID?
        public var icon: ItemIcon? = nil
        public var blocks: [Block]?
        public var markdownSource: String?
        public var board: Board?
        public init(_ title: String, kind: Kind, parent: UUID? = nil) {
            self.title = title; self.kind = kind; self.parent = parent
            if kind == .document { blocks = [Block()] }
            if kind == .board { board = Board() }
        }
    }
    public struct Space: Codable, Identifiable, Equatable, Sendable {
        public var id = UUID()
        public var title: String
        public var nodes: [Node] = []
        public typealias Icon = ItemIcon
        public var icon: Icon? = nil
        // Keep the original selection key so pre-tab workspaces can restore their page.
        public private(set) var selection: UUID?
        public var expanded: Set<UUID> = []
        private var tabState: TabState?

        public struct Tab: Codable, Equatable, Identifiable, Sendable {
            public let id: UUID
            fileprivate var pages: [UUID?]
            fileprivate var index = 0
            public var page: UUID? { pages[index] }

            fileprivate init(_ page: UUID?, id: UUID = UUID()) {
                self.id = id; pages = [page]
            }
        }

        private struct TabState: Codable, Equatable, Sendable {
            var items: [Tab]
            var active: UUID?
            var closed: [Tab] = []
        }

        private var session: TabState {
            if let tabState { return tabState }
            // Derive a stable tab identity until the first edit writes the new format.
            return TabState(items: selection.map { [Tab($0, id: $0)] } ?? [], active: selection)
        }

        public var tabs: [Tab] { session.items }
        public var activeTab: UUID? { session.active }

        private func activeIndex(in state: TabState) -> Int? {
            state.items.firstIndex { $0.id == state.active }
        }

        private mutating func apply(_ state: TabState) {
            tabState = state
            selection = activeIndex(in: state).flatMap { state.items[$0].page }
            expanded.formUnion(path(to: selection).dropLast().map(\.id))
        }

        /// Older versions allowed folder visits. Keep page history, but don't resurrect a folder as a tab.
        public mutating func removeFolderVisits() {
            let folders = Set(nodes.lazy.filter { $0.kind == .folder }.map(\.id))
            if let selection, folders.contains(selection) { expanded.formUnion(path(to: selection).map(\.id)) }
            removeVisits(to: folders)
        }

        public func subtreeIDs(of root: UUID) -> Set<UUID> {
            guard nodes.contains(where: { $0.id == root }) else { return [] }
            let children = Dictionary(grouping: nodes, by: \.parent)
            var ids = Set<UUID>()
            var pending = [root]
            while let id = pending.popLast() {
                if ids.insert(id).inserted { pending.append(contentsOf: (children[id] ?? []).map(\.id)) }
            }
            return ids
        }

        @discardableResult public mutating func removeNode(_ id: UUID) -> Bool {
            let removed = subtreeIDs(of: id)
            guard !removed.isEmpty else { return false }
            removeVisits(to: removed)
            nodes.removeAll { removed.contains($0.id) }
            expanded.subtract(removed)
            return true
        }

        private mutating func removeVisits(to removed: Set<UUID>) {
            guard !removed.isEmpty else { return }
            let original = session
            var state = original
            func cleaned(_ tab: Tab) -> Tab? {
                let visits = tab.pages.enumerated().filter { $0.element.map { !removed.contains($0) } ?? true }
                guard !visits.isEmpty else { return nil }
                var next = tab
                next.pages = visits.map(\.element)
                next.index = visits.lastIndex { $0.offset <= tab.index } ?? 0
                return next
            }
            state.items = original.items.compactMap(cleaned)
            state.closed = original.closed.compactMap(cleaned)
            guard state != original else { return }
            if !state.items.contains(where: { $0.id == state.active }) { state.active = state.items.first?.id }
            apply(state)
        }

        @discardableResult public mutating func navigate(to page: UUID?) -> Bool {
            guard page == nil || nodes.contains(where: { $0.id == page && $0.kind != .folder }) else { return false }
            var state = session
            guard let i = activeIndex(in: state) else { return page != nil && openTab(to: page) }
            guard state.items[i].page != page else { return false }
            var tab = state.items[i]
            tab.pages = Array(tab.pages.prefix(tab.index + 1)) + [page]
            tab.index = tab.pages.count - 1
            state.items[i] = tab
            apply(state); return true
        }

        @discardableResult public mutating func openTab(to page: UUID?) -> Bool {
            guard page == nil || nodes.contains(where: { $0.id == page && $0.kind != .folder }) else { return false }
            if let existing = tabs.first(where: { $0.page == page }) { return selectTab(existing.id) }
            var state = session
            let tab = Tab(page)
            state.items.append(tab); state.active = tab.id
            apply(state); return true
        }

        @discardableResult public mutating func selectTab(_ id: UUID) -> Bool {
            var state = session
            guard state.items.contains(where: { $0.id == id }) else { return false }
            state.active = id
            apply(state); return true
        }

        @discardableResult public mutating func closeTab(_ id: UUID) -> Bool {
            var state = session
            guard let i = state.items.firstIndex(where: { $0.id == id }) else { return false }
            state.closed = Array((state.closed + [state.items.remove(at: i)]).suffix(12))
            if state.active == id {
                state.active = state.items.isEmpty ? nil : state.items[min(i, state.items.count - 1)].id
            }
            apply(state); return true
        }

        @discardableResult public mutating func reopenTab() -> Bool {
            var state = session
            guard let tab = state.closed.popLast() else { return false }
            state.items.append(tab); state.active = tab.id
            apply(state); return true
        }

        @discardableResult public mutating func moveTab(_ id: UUID, relativeTo target: UUID, after: Bool) -> Bool {
            var state = session
            guard id != target, let from = state.items.firstIndex(where: { $0.id == id }),
                  let to = state.items.firstIndex(where: { $0.id == target }) else { return false }
            let tab = state.items.remove(at: from)
            state.items.insert(tab, at: to + (after ? 1 : 0) - (from < to ? 1 : 0))
            apply(state); return true
        }

        public func canTravel(_ delta: Int) -> Bool {
            let state = session
            guard let i = activeIndex(in: state) else { return false }
            return state.items[i].pages.indices.contains(state.items[i].index + delta)
        }

        @discardableResult public mutating func travel(_ delta: Int) -> Bool {
            var state = session
            guard let i = activeIndex(in: state), canTravel(delta) else { return false }
            state.items[i].index += delta
            apply(state); return true
        }
        /// A restored workspace has independent page identities, but keeps its layout and tab history.
        func restoredCopy() throws -> Space {
            let state = session
            let nodeIDs = Set(nodes.map(\.id))
            let folders = Set(nodes.filter { $0.kind == .folder }.map(\.id))
            let visits = state.items + state.closed
            guard nodeIDs.count == nodes.count,
                  Set(treeRows(expanded: folders).map(\.id)) == nodeIDs,
                  Set(visits.map(\.id)).count == visits.count,
                  visits.allSatisfy({ tab in
                      tab.pages.indices.contains(tab.index) && tab.pages.allSatisfy { $0.map(nodeIDs.contains) ?? true }
                  }), state.active.map({ id in state.items.contains { $0.id == id } }) ?? state.items.isEmpty else {
                throw WorkspaceBackup.Failure.invalidBackup
            }
            let pages = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, UUID()) })
            func mapPage(_ id: UUID?) -> UUID? { id.flatMap { pages[$0] } }
            let tabIDs = Dictionary(uniqueKeysWithValues: visits.map { ($0.id, UUID()) })
            func remap(_ tab: Tab) -> Tab {
                var updated = Tab(nil, id: tabIDs[tab.id]!)
                updated.pages = tab.pages.map(mapPage)
                updated.index = tab.index
                return updated
            }
            var copy = self
            copy.id = UUID()
            for index in copy.nodes.indices {
                let node = copy.nodes[index]
                copy.nodes[index].id = pages[node.id]!
                copy.nodes[index].parent = mapPage(node.parent)
            }
            copy.expanded = Set(expanded.compactMap { pages[$0] })
            copy.apply(TabState(items: state.items.map(remap), active: state.active.flatMap { tabIDs[$0] }, closed: state.closed.map(remap)))
            copy.removeFolderVisits()
            return copy
        }

        public init(_ title: String) { self.title = title }

        public struct TreeRow: Identifiable, Sendable {
            public let node: Node
            public let depth: Int
            public var id: UUID { node.id }
        }

        public func treeRows(expanded open: Set<UUID>? = nil, matching query: String = "") -> [TreeRow] {
            let open = open ?? expanded
            let searching = !query.isEmpty
            let groups = Dictionary(grouping: nodes, by: \.parent)
            var result: [TreeRow] = [], seen: Set<UUID> = [], matches: Set<UUID> = []
            var pending = (groups[nil] ?? []).reversed().map { (row: TreeRow(node: $0, depth: 0), prefix: "") }
            while let (row, prefix) = pending.popLast() {
                guard seen.insert(row.id).inserted else { continue }
                result.append(row)
                let path = searching ? prefix + row.node.title : ""
                if searching, path.localizedCaseInsensitiveContains(query) { matches.insert(row.id) }
                if row.node.kind == .folder, searching || open.contains(row.id) {
                    pending.append(contentsOf: (groups[row.id] ?? []).reversed().map {
                        (TreeRow(node: $0, depth: row.depth + 1), searching ? path + "/" : "")
                    })
                }
            }
            guard searching else { return result }
            // Keep the path to each match, even when the matching page is below a closed folder.
            for row in result.reversed() where matches.contains(row.id) {
                if let parent = row.node.parent { matches.insert(parent) }
            }
            var collapsedDepth: Int?
            return result.filter { row in
                if let depth = collapsedDepth, row.depth > depth { return false }
                guard matches.contains(row.id) else { return false }
                collapsedDepth = row.node.kind == .folder && !open.contains(row.id) ? row.depth : nil
                return true
            }
        }

        public func path(to id: UUID?) -> [Node] {
            var result: [Node] = []
            var current = id
            var seen: Set<UUID> = []
            while let key = current, seen.insert(key).inserted, let node = nodes.first(where: { $0.id == key }) {
                result.append(node); current = node.parent
            }
            return result.reversed()
        }

        @discardableResult public mutating func move(_ id: UUID, into parent: UUID?, before anchor: UUID? = nil) -> Bool {
            guard let old = nodes.firstIndex(where: { $0.id == id }),
                  parent == nil || nodes.contains(where: { $0.id == parent && $0.kind == .folder }),
                  !path(to: parent).contains(where: { $0.id == id }),
                  anchor == nil || nodes.contains(where: { $0.id == anchor && $0.parent == parent }) else { return false }
            if anchor == id { return true }
            var node = nodes.remove(at: old)
            node.parent = parent
            let insertion = nodes.firstIndex(where: { $0.id == anchor }) ?? nodes.count
            nodes.insert(node, at: insertion)
            if let parent { expanded.insert(parent) }
            return true
        }
    }

    public static func example() -> Space {
        var space = Space("工作室")
        let projects = Node("项目", kind: .folder)
        let design = Node("品牌更新", kind: .folder, parent: projects.id)
        var brief = Node("项目说明", kind: .document, parent: design.id)
        brief.blocks = [
            Block("用一个更清楚、更一致的视觉语言，整理下一次品牌发布。这里记录目标、约束和交付清单。"),
            Block("我们要做什么", kind: .heading),
            Block("梳理主站的叙事顺序与关键页面", kind: .bullet),
            Block("统一字体、色彩与可复用的视觉组件", kind: .bullet),
            Block("把每一步的负责人和交付日期放进同目录的看板", kind: .bullet),
            Block("交付前检查", kind: .heading),
            Block("确认首页和产品页的文字", kind: .todo),
            Block("导出浅色、深色版本的预览", kind: .todo),
            Block("先让最常用的路径清楚，再考虑更多变化。", kind: .quote),
            Block("let editions = [\"浅色\", \"深色\"]\u{2028}for edition in editions {\u{2028}    print(edition)\u{2028}}", kind: .code), Block()
        ]
        if let code = brief.blocks?.firstIndex(where: { $0.kind == .code }) { brief.blocks?[code].codeLanguage = "Swift" }
        var boardNode = Node("发布排期", kind: .board, parent: design.id)
        let progress = Board.Field("进度", .progress)
        let priority = Board.Field("优先级", .choice, options: ["高", "普通", "低"])
        let due = Board.Field("截止日期", .date, visible: false)
        let note = Board.Field("备注", .text, visible: false)
        var board = Board(); board.fields = [progress, priority, due, note]
        func card(_ title: String, _ value: Int, _ level: String) -> Board.Card {
            var item = Board.Card(title)
            item.values = [progress.id: .progress(value), priority.id: .choice(level)]
            return item
        }
        var inbox = Board.Column("待整理"), review = Board.Column("制作中"), complete = Board.Column("已交付")
        inbox.cards = [card("收集发布素材", 35, "高"), card("整理反馈记录", 0, "普通"), card("更新发布清单", 0, "普通")]
        review.cards = [card("核对首页文案", 72, "高"), card("导出视觉预览", 50, "普通")]
        complete.cards = [card("确认项目目标", 100, "普通")]
        board.columns = [inbox, review, complete]; boardNode.board = board
        space.nodes = [projects, design, brief, boardNode, Node("灵感手记", kind: .document)]
        space.expanded = [projects.id, design.id]; space.openTab(to: brief.id)
        return space
    }
}
