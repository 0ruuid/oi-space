import SwiftUI
import OiSpaceKit

extension Library.Node.Kind {
    var label: String { switch self { case .folder: "文件夹"; case .document: "文档"; case .board: "看板" } }
    var icon: String { switch self { case .folder: "folder"; case .document: "doc.text"; case .board: "rectangle.split.3x1" } }
}

struct ContentView: View {
    let store: WorkspaceStore
    @Binding var appearance: SpaceAppearance
    var selectSettings: (UUID?) -> Void = { _ in }
    @Environment(\.openSettings) private var openSettings
    @State private var embedRequest: EmbedRequest?
    @State private var pendingEmbed: DocumentEmbed?
    @State private var embedCompletion: ((DocumentEmbed) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sidebar = true
    @State private var windowControlsInset: CGFloat = 72
    @State private var offset: CGFloat = 0
    @State private var prompt: NamePrompt?
    @State private var deleteRequest: DeleteRequest?
    @State private var editingNodeIcon: UUID?
    @State private var name = ""
    @State private var treeDrag: TreeDrag?
    @GestureState private var draggingTree = false
    @State private var treeFrames: [UUID: CGRect] = [:]
    @State private var treeHeight: CGFloat = 0
    @State private var spaceSlide: SpaceSlide?
    @State private var queuedSpace: UUID?
    @State private var hoveredRow: UUID?
    @State private var showingSearch = false
    @State private var selectedTask: UUID?
    @State private var requestedTaskField: UUID?
    @State private var markdownEditor: UUID?
    @State private var propertyMode: BoardPropertyMode?
    @State private var search = ""
    @State private var pagePickerRequest: UUID?
    @FocusState private var focusedSpace: UUID?
    @FocusState private var searchFocused: Bool
    @FocusState private var nameFocused: Bool
    private let sideWidth: CGFloat = 240

    private struct TreeDrag {
        let source: UUID
        var translation: CGSize
        let frame: CGRect
        var target: SidebarTreeDrop?
        var scrolledAt: Date = .distantPast
    }
    private struct SpaceSlide: Equatable {
        let from: UUID
        let to: UUID
        let direction: Int
    }

    private struct NamePrompt: Identifiable {
        let id = UUID()
        let title: String
        let action: (String) -> Void
    }

    private struct DeleteRequest {
        let kind: String
        let title: String
        var consequence: String? = nil
        let remove: () -> Bool
    }

    private var showingDialog: Bool {
        showingSearch || embedRequest != nil || prompt != nil || deleteRequest != nil || editingNodeIcon != nil || propertyMode != nil
    }

    var body: some View {
        let spaces = store.data.spaces
        let index = spaces.firstIndex { $0.id == store.data.active }
        let space = index.map { spaces[$0] }
        let node = space?.nodes.first { $0.id == space?.selection }
        let task = selectedTask.flatMap { id in node?.board?.location(of: id).map { _ in id } }
        let travel = reduceMotion || spaceSlide == nil ? 0 : offset / sideWidth
        HStack(spacing: 0) {
            if sidebar { sidebarView(spaces, index) }
            VStack(spacing: 0) {
                pageChrome(space, node)
                if let space, let node, node.kind == .document {
                    DocumentPage(node: node, attachment: store.attachmentURL, requestEmbed: { kind, original, insert in
                        embedCompletion = insert
                        embedRequest = EmbedRequest(kind: kind, original: original)
                    }, editingMarkdown: markdownEditor == node.id,
                                 closeMarkdown: { markdownEditor = nil }, saveMarkdown: { text in
                        store.editNode(node.id, in: space.id) { $0.markdownSource = text; return true }
                    }, save: { value in
                        store.editNode(node.id, in: space.id) { $0.blocks = value; return true }
                    }, rename: { title in
                        store.editNode(node.id, in: space.id) { $0.title = title; return true }
                    }).id(node.id)
                } else if let space, let node, let board = node.board {
                    BoardPage(board: board, title: node.title, selection: $selectedTask, change: { edit in
                        editBoard(node, in: space, edit)
                    }, requestDelete: { removal in
                        askToDelete(removal, from: node, in: space)
                    }, rename: { title in
                        guard !title.isEmpty else { return false }
                        return store.editNode(node.id, in: space.id) { $0.title = title; return true }
                    }, editProperties: { propertyMode = $0 }).id(node.id)
                } else {
                    emptyPage(space)
                }
            }
            // Keep only the active editor mounted. Its chrome and content travel together.
            .offset(x: travel * 24) // grid: ok coordinated workspace motion
            .opacity(1 - abs(travel) * 0.28)
            .background(Color.page, in: RoundedRectangle(cornerRadius: Corners.panel))
            .clipShape(RoundedRectangle(cornerRadius: Corners.panel))
            .overlay {
                if sidebar { RoundedRectangle(cornerRadius: Corners.panel).strokeBorder(Color.rule.opacity(0.85)).allowsHitTesting(false) }
            }
            .padding(.trailing, sidebar ? 8 : 0)
        }
        .padding(.vertical, sidebar ? 8 : 0)
        .background(WindowControlsInset(value: $windowControlsInset))
        .ignoresSafeArea(.container, edges: .top)
        .foregroundStyle(Color.ink)
        .tint(Color.primaryButton)
        .background(Color.shell.ignoresSafeArea())
        .gridArea("workspace", inset: 0)
        .background {
            Button("搜索页面") { if space != nil { openPageSearch() } }
                .keyboardShortcut("k", modifiers: .command).hidden().accessibilityHidden(true)
        }
        .interactionBlocked(task != nil)
        .overlay {
            if let task, let board = node?.board, let node, let space {
                GeometryReader { geo in
                    ZStack {
                        OverlayBackdrop(dimmed: true) { showTask(nil) }
                        TaskPage(board: board, id: task, change: { edit in editBoard(node, in: space, edit) }, showTask: showTask, requestedField: requestedTaskField, editProperties: { propertyMode = $0 })
                            .frame(width: min(720, geo.size.width - 64), height: min(600, geo.size.height - 88))
                            .background(Color.page, in: RoundedRectangle(cornerRadius: Corners.panel))
                            .clipShape(RoundedRectangle(cornerRadius: Corners.panel))
                            .contentShape(Rectangle())
                            .shadow(color: .black.opacity(0.20), radius: 24, y: 8)
                            .accessibilityAddTraits(.isModal)
                            .onExitCommand { showTask(nil) }
                    }
                }
                .background {
                    Button("关闭任务详情") { showTask(nil) }
                        .keyboardShortcut(.cancelAction).hidden().accessibilityHidden(true)
                }
                .ignoresSafeArea(.container, edges: .top)
                .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .background(PageTabKeys(perform: handleTabKey))
        .actionMenuOverlay()
        .interactionBlocked(showingDialog)
        .transformEnvironment(\.holdsMenuBackgroundAppearance) { $0 = $0 || propertyMode != nil }
        .overlay { workspaceDialog(space, node: node) }
        .onAppear {
            if snapshot("space-create") { createWorkspace() }
            if snapshot("search") { openPageSearch() }
            if let space, let node {
                if snapshot("page-delete") { askToDelete(node, in: space) }
                if snapshot("node-icon") { editingNodeIcon = node.id }
                if snapshot("column-delete"), let column = node.board?.columns.first { askToDelete(.column(column.id), from: node, in: space) }
                if snapshot("card-delete"), let card = node.board?.columns.first?.cards.first { askToDelete(.card(card.id), from: node, in: space) }
            }
            if snapshot("embed-insert") { embedRequest = EmbedRequest(kind: .image) }
            if snapshot("video-insert") { embedRequest = EmbedRequest(kind: .video) }
            if snapshot("editor-collapsed") { sidebar = false }
            if snapshot("properties") { propertyMode = .create }
            if snapshot("detail") || snapshot("property-date") { selectedTask = node?.board?.columns.first?.cards.first?.id }
            if snapshot("markdown-source") || snapshot("markdown-preview") { markdownEditor = node?.id }
        }
        .onChange(of: node?.id) { _, _ in resetPageOverlays() }
        .onChange(of: store.data.active) { old, _ in
            // Settings can remove the workspace currently shown by this window.
            guard let old, !store.data.spaces.contains(where: { $0.id == old }) else { return }
            offset = 0; spaceSlide = nil; queuedSpace = nil
            treeDrag = nil; treeFrames = [:]
            prompt = nil; deleteRequest = nil; pendingEmbed = nil; embedRequest = nil
        }
        .onChange(of: embedRequest?.id) { _, id in if id == nil { finishEmbed() } }
        .alert("本地数据", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("好") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }

    @ViewBuilder private func workspaceDialog(_ space: Library.Space?, node: Library.Node?) -> some View {
        if let space, let node, let board = node.board, let propertyMode {
            BoardProperties(fields: board.fields, mode: propertyMode, change: { edit in editBoard(node, in: space, edit) },
                            close: { self.propertyMode = nil }) { field in
                if let id = selectedTask, board.location(of: id) != nil {
                    requestedTaskField = field.id
                } else if let first = board.columns.first(where: { !$0.cards.isEmpty })?.cards.first {
                    showTask(first.id)
                    requestedTaskField = field.id
                }
            }.id(node.id)
        } else if showingSearch {
            DismissiblePanel(upper: true, close: closePageSearch) { searchSheet(space) }
        } else if let request = embedRequest {
            DismissiblePanel(close: { embedRequest = nil }) {
                EmbedEditor(kind: request.kind, original: request.original, assets: store.attachments,
                            close: { embedRequest = nil }) { pendingEmbed = $0 }
            }
        } else if let space, let node = space.nodes.first(where: { $0.id == editingNodeIcon }) {
            DismissiblePanel(close: { editingNodeIcon = nil }) {
                NodeIconEditor(node: node) { icon in
                    if store.editNode(node.id, in: space.id, { $0.icon = icon; return true }) {
                        editingNodeIcon = nil
                    }
                }
            }
        } else if let request = deleteRequest {
            DeleteConfirmation(kind: request.kind, title: request.title, consequence: request.consequence,
                               close: { deleteRequest = nil }) { delete(request) }
        } else if let request = prompt {
            DismissiblePanel(close: { prompt = nil }) {
                VStack(alignment: .leading, spacing: 16) {
                    Text(request.title).font(.title3.bold())
                    TextField("名称", text: $name).textFieldStyle(.plain).sheetFieldSurface()
                        .focused($nameFocused).onSubmit { submit(request) }
                    HStack(spacing: 8) {
                        Spacer()
                        SheetButton(title: "取消") { prompt = nil }
                        SheetButton(title: "确定", primary: true) { submit(request) }.keyboardShortcut(.defaultAction)
                            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.padding(24).frame(width: 344).task { nameFocused = true }
            }
        }
    }

    private func finishEmbed() {
        if let pendingEmbed { embedCompletion?(pendingEmbed) }
        pendingEmbed = nil; embedCompletion = nil
    }

    private func editBoard(_ node: Library.Node, in space: Library.Space, _ edit: (inout Board) -> Bool) -> Bool {
        store.editNode(node.id, in: space.id) { node in
            guard var board = node.board, edit(&board) else { return false }
            node.board = board; return true
        }
    }

    private func showTask(_ id: UUID?) {
        if id != selectedTask || id == nil { requestedTaskField = nil }
        withAnimation(reduceMotion ? nil : Motion.reveal) { selectedTask = id }
    }

    private func pageChrome(_ space: Library.Space?, _ node: Library.Node?) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if !sidebar { sidebarToggle }
                if let space {
                    IconButton(icon: "chevron.left", label: "返回上一页") {
                        store.editSpace(space.id) { $0.travel(-1) }
                    }.disabled(!space.canTravel(-1))
                    IconButton(icon: "chevron.right", label: "前进到下一页") {
                        store.editSpace(space.id) { $0.travel(1) }
                    }.disabled(!space.canTravel(1))
                    if !space.tabs.isEmpty {
                        PageTabs(space: space, select: { id in
                            store.editSpace(space.id) { $0.selectTab(id) }
                        }, close: { id in
                            store.editSpace(space.id) { $0.closeTab(id) }
                        }, move: { id, target, after in
                            store.editSpace(space.id) { $0.moveTab(id, relativeTo: target, after: after) }
                        }).layoutPriority(1)
                    }
                    ActionMenuButton(accessibilityTitle: "打开或新建页面", alignment: .leading,
                                     previewOpen: snapshot("page-picker"), openRequest: pagePickerRequest) {
                        menuIcon("plus")
                    } items: { close in
                        PagePicker(space: space, select: { id in close(); select(id, in: space, inNewTab: true) }, create: { kind in
                            close(); createNode(kind, in: space, parent: node?.parent, inNewTab: true)
                        })
                    }.id(space.id)
                }
                Spacer(minLength: 0)
                if let space, let node {
                    if node.kind == .document {
                        if node.markdownSource != nil && markdownEditor != node.id {
                            Button { markdownEditor = node.id } label: {
                                Text("Markdown").foregroundStyle(Color.sub).padding(.horizontal, 8).frame(height: 24)
                            }.buttonStyle(QuietButton())
                        }
                    }
                    ActionMenuButton(accessibilityTitle: "页面操作") {
                        menuIcon("ellipsis")
                    } items: { close in
                        ActionMenu(heading: "页面操作") {
                            if node.kind == .document {
                                Button { close(); markdownEditor = node.id } label: {
                                    ActionMenuRow(title: "编辑 Markdown", icon: "chevron.left.forwardslash.chevron.right")
                                }.buttonStyle(QuietButton())
                                Button {
                                    close(); exportMarkdown(node.markdownSource ?? MarkdownDocument.source(node.blocks ?? [], attachment: store.attachmentURL), title: node.title)
                                } label: { ActionMenuRow(title: "导出 Markdown", icon: "square.and.arrow.up") }.buttonStyle(QuietButton())
                            }
                            Button { close(); renameNode(space, node) } label: { ActionMenuRow(title: "重命名", icon: "pencil") }.buttonStyle(QuietButton())
                            changeIconAction(node, close: close)
                        }
                    }
                }
            }.padding(.leading, sidebar ? 12 : windowControlsInset).padding(.trailing, 12).frame(height: sidebar ? 36 : 32)
            Rectangle().fill(Color.rule).frame(height: 1)
        }
    }

    private var sidebarToggle: some View {
        IconButton(icon: "sidebar.left", label: sidebar ? "收起侧栏" : "展开侧栏") {
            if let slide = spaceSlide { queuedSpace = nil; finishSpaceSlide(slide) }
            withAnimation(reduceMotion ? nil : Motion.reveal) { sidebar.toggle() }
        }
    }

    private func resetPageOverlays() {
        selectedTask = nil; requestedTaskField = nil; propertyMode = nil; markdownEditor = nil; editingNodeIcon = nil
    }

    private func select(_ id: UUID?, in space: Library.Space, inNewTab: Bool = false) {
        store.editSpace(space.id) { inNewTab ? $0.openTab(to: id) : $0.navigate(to: id) }
    }

    private func handleTabKey(_ action: PageTabKeys.Action) -> Bool {
        guard let space = store.data.spaces.first(where: { $0.id == store.data.active }),
              !showingDialog else { return false }
        if selectedTask != nil {
            if case .close = action { showTask(nil); return true }
            return false
        }
        let tabs = space.tabs
        switch action {
        case .open:
            pagePickerRequest = UUID(); return true
        case .close:
            guard let id = space.activeTab else { return false }
            store.editSpace(space.id) { $0.closeTab(id) }; return true
        case .reopen:
            return store.editSpace(space.id) { $0.reopenTab() }
        case .cycle(let delta):
            guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == space.activeTab }) else { return false }
            return store.editSpace(space.id) { $0.selectTab(tabs[(index + delta + tabs.count) % tabs.count].id) }
        case .select(let number):
            let index = number == 9 ? tabs.count - 1 : number - 1
            guard tabs.indices.contains(index) else { return false }
            return store.editSpace(space.id) { $0.selectTab(tabs[index].id) }
        }
    }

    private func openPageSearch() {
        search = ""
        showingSearch = true
    }

    private func closePageSearch() {
        searchFocused = false
        showingSearch = false
    }

    private func searchSheet(_ space: Library.Space?) -> some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = (space?.nodes ?? []).filter { $0.kind != .folder && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.sub)
                TextField("搜索当前工作区", text: $search).textFieldStyle(.plain)
                    .focused($searchFocused).accessibilityLabel("搜索当前工作区")
                    .onSubmit { if let space, let item = matches.first { closePageSearch(); select(item.id, in: space) } }
                if !search.isEmpty {
                    IconButton(icon: "xmark.circle.fill", label: "清除搜索") { search = ""; searchFocused = true }
                }
            }.padding(.horizontal, 16).frame(height: 52)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(matches) { item in
                        Button {
                            if let space { closePageSearch(); select(item.id, in: space) }
                        } label: {
                            HStack(spacing: 8) {
                                NodeIcon(node: item)
                                Text(item.title)
                                Spacer()
                                Text(item.kind.label).foregroundStyle(Color.sub)
                            }.padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
                        }.buttonStyle(QuietButton()).accessibilityLabel(item.title).accessibilityValue(item.kind.label)
                    }
                    if matches.isEmpty { Text("没有匹配的页面").foregroundStyle(Color.sub).padding(.horizontal, 8).frame(height: 32) }
                }.padding(8)
            }.frame(height: CGFloat(max(1, min(8, matches.count)) * 36 + 12))
        }.frame(width: 480).task { searchFocused = true }
    }

    private func sidebarView(_ spaces: [Library.Space], _ index: Int?) -> some View {
        VStack(spacing: 0) {
            // On the left, reserve the native window controls; the page can reach the top edge.
            Color.clear.frame(height: 24).accessibilityHidden(true)
            HStack(spacing: 4) {
                sidebarToggle
                Spacer()
                if let index { addMenu(spaces[index], nil, label: "在根目录新建", icon: "square.and.pencil") }
            }.padding(.horizontal, 12).frame(height: 36)
            .gridProbe("sidebar-heading", area: "workspace", edge: nil)
            if index != nil {
                Button(action: openPageSearch) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                        Text("搜索页面")
                        Spacer()
                        Text("⌘K").font(.system(size: 10)).padding(.horizontal, 4)
                            .background(Color.picked, in: RoundedRectangle(cornerRadius: 4))
                    }.font(.system(size: 12)).foregroundStyle(Color.sub)
                        .padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
                        .overlay(RoundedRectangle(cornerRadius: Corners.control).strokeBorder(Color.rule))
                }.buttonStyle(QuietButton()).padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 12)
            }
            if let index {
                let current = spaces[index]
                let direction = spaceSlide?.direction ?? (offset > 0 ? -1 : 1)
                let companion = if let slide = spaceSlide {
                    spaces.first { $0.id == slide.from }
                } else if offset != 0, spaces.indices.contains(index + direction) {
                    spaces[index + direction]
                } else { nil as Library.Space? }
                ZStack(alignment: .leading) {
                    ForEach([current, companion].compactMap { $0 }) { page in
                        let active = page.id == current.id
                        let position = active ? 0 : CGFloat(spaceSlide == nil ? direction : -direction) * sideWidth
                        treePage(page, interactive: active)
                            .offset(x: reduceMotion ? 0 : position + offset) // grid: ok workspace follows the trackpad
                    }
                }
                .frame(maxHeight: .infinity).clipped()
                .task(id: spaceSlide) {
                    guard let slide = spaceSlide else { return }
                    // Give both panes their shared starting position before settling them in one transaction.
                    await Task.yield()
                    guard !Task.isCancelled, spaceSlide == slide else { return }
                    withAnimation(Motion.workspace, completionCriteria: .logicallyComplete) {
                        offset = 0
                    } completion: { finishSpaceSlide(slide) }
                }
                .background(SidebarSwipe(displacement: { delta in
                    guard spaceSlide == nil else { return }
                    let available = delta < 0 ? index + 1 < spaces.count : index > 0
                    offset = reduceMotion ? 0 : available ? min(sideWidth * 0.8, max(-sideWidth * 0.8, delta)) : delta * 0.12
                }, finished: { direction in
                    if let direction, spaces.indices.contains(index + direction) { activateSpace(spaces[index + direction].id) }
                    else { withAnimation(reduceMotion ? nil : Motion.settle) { offset = 0 } }
                }, disabled: { showingDialog || spaceSlide != nil || treeDrag != nil }))
            } else {
                Spacer()
                Spacer()
            }
            spaceDock(spaces, index)
        }.frame(width: sideWidth).padding(.bottom, 8)
    }

    @ViewBuilder private func spaceDock(_ spaces: [Library.Space], _ index: Int?) -> some View {
        HStack(spacing: 0) {
            if let index {
                let current = spaces[index]
                ActionMenuButton(accessibilityTitle: "工作区菜单：\(current.title)", edge: .top, alignment: .leading, previewOpen: snapshot("spaces")) {
                    SpaceAvatar(title: current.title, icon: current.icon)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                } items: { close in
                    ActionMenu(heading: "工作区", width: 208) {
                        Button { close(); createWorkspace() } label: { ActionMenuRow(title: "新建工作区", icon: "plus") }.buttonStyle(QuietButton())
                        Button { close(); selectSettings(current.id); openSettings() } label: { ActionMenuRow(title: "编辑空间", icon: "pencil") }.buttonStyle(QuietButton())
                        Button { close(); selectSettings(nil); openSettings() } label: {
                            ActionMenuRow(title: "设置", icon: "gearshape")
                        }.buttonStyle(QuietButton())
                        ActionMenuDivider()
                        ForEach(SpaceAppearance.allCases, id: \.self) { mode in
                            Button { appearance = mode; close() } label: {
                                ActionMenuRow(title: mode.title, icon: mode.symbol, indicator: appearance == mode ? "checkmark" : nil)
                            }.buttonStyle(QuietButton()).accessibilityAddTraits(appearance == mode ? .isSelected : [])
                        }
                        ActionMenuDivider()
                        Button { close(); askToDeleteSpace(current) } label: {
                            ActionMenuRow(title: "删除工作区", icon: "trash", destructive: true)
                        }.buttonStyle(QuietButton()).disabled(!store.canWrite)
                    }
                }
            } else {
                IconButton(icon: "plus", label: "新建工作区", action: createWorkspace)
            }
            Spacer(minLength: 0)
        }
        .overlay {
            if spaces.count > 1 {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(spaces) { space in
                                let active = store.data.active == space.id
                                Button { activateSpace(space.id) } label: {
                                    Circle().fill(active ? Color.ink.opacity(0.68) : Color.sub.opacity(0.32))
                                        .frame(width: 5, height: 5).frame(width: 16, height: 28).contentShape(Rectangle()) // grid: ok compact pagination dot
                                }.buttonStyle(QuietButton(hoverFill: .clear)).help(space.title).accessibilityLabel(space.title)
                                    .accessibilityAddTraits(active ? .isSelected : [])
                                    .focused($focusedSpace, equals: space.id)
                                    .onKeyPress(.leftArrow) { focusAdjacent(space.id, by: -1, among: spaces) }
                                    .onKeyPress(.rightArrow) { focusAdjacent(space.id, by: 1, among: spaces) }
                                    .onKeyPress(.return) { activateSpace(space.id); return .handled }
                                    .id(space.id)
                            }
                        }
                    }.scrollIndicators(.hidden).frame(width: CGFloat(min(8, spaces.count) * 16), height: 28)
                        .onChange(of: spaces.map(\.id), initial: true) { _, _ in
                            if let id = store.data.active { proxy.scrollTo(id, anchor: .center) }
                        }
                        .onChange(of: store.data.active) { _, id in
                            if let id { withAnimation(reduceMotion ? nil : Motion.settle) { proxy.scrollTo(id, anchor: .center) } }
                        }
                }
            }
        }
        .padding(.horizontal, 12).frame(height: 44)
        .gridProbe("space-dock", area: "workspace", edge: nil)
    }

    private func activateSpace(_ id: UUID) {
        if let slide = spaceSlide {
            queuedSpace = id == slide.to ? nil : id
            return
        }
        let spaces = store.data.spaces
        guard let from = store.data.active, from != id,
              let a = spaces.firstIndex(where: { $0.id == from }),
              let b = spaces.firstIndex(where: { $0.id == id }) else { return }
        withTransaction(Transaction(animation: nil)) {
            guard store.activate(id) else { offset = 0; return }
            resetPageOverlays()
            treeDrag = nil; treeFrames = [:]; hoveredRow = nil
            guard !reduceMotion, sidebar else { offset = 0; return }
            let direction = b > a ? 1 : -1
            // Rebase a live swipe around the incoming tree as the workspace changes.
            let displacement = offset * CGFloat(direction) < 0 ? offset : 0
            offset = CGFloat(direction) * sideWidth + displacement
            spaceSlide = SpaceSlide(from: from, to: id, direction: direction)
        }
    }

    private func finishSpaceSlide(_ slide: SpaceSlide) {
        guard spaceSlide == slide else { return }
        let next = queuedSpace
        withTransaction(Transaction(animation: nil)) {
            offset = 0; spaceSlide = nil; queuedSpace = nil
        }
        if let next { activateSpace(next) }
    }

    private func snapshot(_ state: String) -> Bool {
        let env = ProcessInfo.processInfo.environment
        return env["APP_SNAPSHOT"] != nil && env["APP_PAGE"] == state
    }

    private func treePage(_ space: Library.Space, interactive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("页面").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.sub)
                Spacer()
                if interactive { addMenu(space, nil, label: "新建页面", previewOpen: snapshot("page-menu")) }
            }.padding(.horizontal, 8).frame(height: 24)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(space.treeRows()) { row in
                            treeRow(row.node, depth: row.depth, space: space, interactive: interactive, proxy: proxy).id(row.id)
                        }
                        if space.nodes.isEmpty {
                            Text("创建文件夹、文档或看板").font(.caption).foregroundStyle(Color.sub)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        }
                        if interactive {
                            Capsule().fill(treeDrag?.target?.zone == .root ? Color.actionBlue : .clear).frame(height: 2)
                                .padding(.horizontal, 4).frame(height: 20, alignment: .top)
                        }
                    }.background(HideNativeScrollTrack())
                }.scrollIndicators(.hidden)
                    .coordinateSpace(name: "sidebar-tree")
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if interactive { treeHeight = $0 } }
                    .overlay(alignment: .topLeading) {
                        if interactive, let drag = treeDrag, let node = space.nodes.first(where: { $0.id == drag.source }) {
                            HStack(spacing: 8) {
                                NodeIcon(node: node)
                                Text(node.title).lineLimit(1)
                            }.font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 8).frame(width: max(100, drag.frame.width - 20), height: 28, alignment: .leading)
                                .background(Color.menuSurface, in: RoundedRectangle(cornerRadius: Corners.control))
                                .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
                                .offset(x: drag.frame.minX + drag.translation.width, y: drag.frame.minY + drag.translation.height) // grid: ok drag preview follows pointer
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .onPreferenceChange(SidebarRowFrames.self) { if interactive { treeFrames = $0 } }
                    .onChange(of: draggingTree) { _, active in if !active { treeDrag = nil } }
            }
        }.padding(.horizontal, 12)
        .frame(width: sideWidth, alignment: .leading).allowsHitTesting(interactive)
        .accessibilityHidden(!interactive)
    }

    @ViewBuilder private func treeRow(_ node: Library.Node, depth: Int, space: Library.Space, interactive: Bool, proxy: ScrollViewProxy) -> some View {
        let selected = space.selection == node.id
        let row = HStack(spacing: 2) {
            if node.kind == .folder {
                Button { toggleFolder(space, node.id) } label: {
                    Image(systemName: space.expanded.contains(node.id) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold)).frame(width: 16, height: 24).contentShape(Rectangle())
                }.buttonStyle(QuietButton(hoverFill: .clear)).foregroundStyle(Color.sub).accessibilityLabel("展开或收起\(node.title)")
            } else { Color.clear.frame(width: 16, height: 24) }
            HStack(spacing: 4) {
                if interactive {
                    Button { editingNodeIcon = node.id } label: {
                        NodeIcon(node: node).frame(width: 20, height: 24).contentShape(Rectangle())
                    }.buttonStyle(QuietButton()).help("更换图标").accessibilityLabel("更换「\(node.title)」的图标")
                } else {
                    NodeIcon(node: node).frame(width: 20, height: 24)
                }
                Button {
                    if node.kind == .folder { toggleFolder(space, node.id) }
                    else { select(node.id, in: space) }
                } label: {
                    Text(node.title).lineLimit(1).font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(QuietButton(hoverFill: .clear)).accessibilityAddTraits(selected ? .isSelected : [])
            }
            if interactive, node.kind == .folder {
                addMenu(space, node.id, label: "在\(node.title)中新建")
                    .opacity(selected || hoveredRow == node.id ? 1 : 0.55)
            }
        }
        .padding(.leading, CGFloat(min(depth, 8) * 12 + 4)).padding(.trailing, 4)
        .background(treeDrag?.target == SidebarTreeDrop(id: node.id, zone: .inside) ? Color.tintBlue : selected ? Color.picked : hoveredRow == node.id ? Color.picked.opacity(0.5) : .clear,
                    in: RoundedRectangle(cornerRadius: Corners.navigation))
        .onHover { if interactive { hoveredRow = $0 ? node.id : (hoveredRow == node.id ? nil : hoveredRow) } }
        if interactive {
            row
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("sidebar-tree"))
                    .updating($draggingTree) { _, state, _ in state = true }
                    .onChanged { event in updateTreeDrag(node, event, space: space, proxy: proxy) }
                    .onEnded { event in finishTreeDrag(node, point: event.location, space: space) })
                .opacity(treeDrag?.source == node.id ? 0.38 : 1)
                .overlay(alignment: treeDrag?.target?.zone == .after ? .bottomLeading : .topLeading) {
                    if let target = treeDrag?.target, target.id == node.id, target.zone == .before || target.zone == .after {
                        Capsule().fill(Color.actionBlue).frame(height: 2).padding(.leading, CGFloat(min(depth, 8) * 12 + 4))
                            .allowsHitTesting(false)
                    }
                }
                .background {
                    GeometryReader { geo in
                        Color.clear.preference(key: SidebarRowFrames.self, value: [node.id: geo.frame(in: .named("sidebar-tree"))])
                    }
                }
                .contextActions(available: spaceSlide == nil && treeDrag == nil) { close in
                    ActionMenu(width: 176) {
                        if node.kind == .folder {
                            createRows(space, node.id, close: close)
                            ActionMenuDivider()
                        }
                        Button { close(); renameNode(space, node) } label: {
                            ActionMenuRow(title: "重命名", icon: "pencil")
                        }.buttonStyle(QuietButton())
                        changeIconAction(node, close: close)
                        Button { close(); askToDelete(node, in: space) } label: {
                            ActionMenuRow(title: "删除\(node.kind.label)", icon: "trash", destructive: true)
                        }.buttonStyle(QuietButton())
                    }
                }
        } else { row }
    }

    private func changeIconAction(_ node: Library.Node, close: @escaping () -> Void) -> some View {
        Button { close(); editingNodeIcon = node.id } label: {
            ActionMenuRow(title: "更换图标", icon: "face.smiling")
        }.buttonStyle(QuietButton())
    }

    private func drop(at point: CGPoint, source: UUID, in space: Library.Space) -> SidebarTreeDrop? {
        guard point.x >= -8, point.x <= sideWidth - 12, point.y >= -8,
              treeHeight == 0 || point.y <= treeHeight + 8 else { return nil }
        let visible = space.treeRows().compactMap { row in treeFrames[row.id].map { (row.node, $0) } }
        let hit = visible.first { $0.1.insetBy(dx: 0, dy: -1).contains(CGPoint(x: $0.1.midX, y: point.y)) }
        if let (node, frame) = hit {
            guard node.id != source, !space.path(to: node.parent).contains(where: { $0.id == source }) else { return nil }
            let fraction = (point.y - frame.minY) / max(1, frame.height)
            let zone: SidebarTreeDrop.Zone = node.kind == .folder && (0.28...0.72).contains(fraction) ? .inside : fraction < 0.5 ? .before : .after
            return SidebarTreeDrop(id: node.id, zone: zone)
        }
        if point.y > (visible.last?.1.maxY ?? 0) { return SidebarTreeDrop(id: nil, zone: .root) }
        return nil
    }

    private func updateTreeDrag(_ node: Library.Node, _ value: DragGesture.Value, space: Library.Space, proxy: ScrollViewProxy) {
        guard spaceSlide == nil, let bounds = treeDrag?.frame ?? treeFrames[node.id] else { return }
        var drag = treeDrag ?? TreeDrag(source: node.id, translation: .zero, frame: bounds)
        drag.translation = value.translation
        drag.target = drop(at: value.location, source: node.id, in: space)
        let direction = value.location.y < 22 ? -1 : value.location.y > treeHeight - 22 ? 1 : 0
        if direction != 0, treeHeight > 44, Date().timeIntervalSince(drag.scrolledAt) > 0.14 {
            let ordered = space.treeRows().map(\.id)
            let visible = ordered.filter { id in
                treeFrames[id].map { $0.maxY > 0 && $0.minY < treeHeight } ?? false
            }
            let edge = direction < 0 ? visible.first : visible.last
            if let edge, let index = ordered.firstIndex(of: edge), ordered.indices.contains(index + direction) {
                drag.scrolledAt = Date()
                proxy.scrollTo(ordered[index + direction], anchor: direction < 0 ? .top : .bottom)
            }
        }
        treeDrag = drag
    }

    private func finishTreeDrag(_ node: Library.Node, point: CGPoint, space: Library.Space) {
        defer { treeDrag = nil }
        guard treeDrag?.source == node.id, let target = drop(at: point, source: node.id, in: space) else { return }
        let destination = target.id.flatMap { id in space.nodes.first { $0.id == id } }
        let parent: UUID?
        let before: UUID?
        switch target.zone {
        case .root: parent = nil; before = nil
        case .inside: parent = destination?.id; before = nil
        case .before: parent = destination?.parent; before = destination?.id
        case .after:
            parent = destination?.parent
            let siblings = space.nodes.filter { $0.parent == parent && $0.id != node.id }
            before = siblings.firstIndex(where: { $0.id == destination?.id }).flatMap { i in siblings.indices.contains(i + 1) ? siblings[i + 1].id : nil }
        }
        withAnimation(reduceMotion ? nil : Motion.settle) {
            _ = move(node.id, space: space, parent: parent, before: before)
        }
    }

    private func emptyPage(_ space: Library.Space?) -> some View {
        VStack(spacing: 16) {
            WorkspaceIllustration()
            if let space {
                if space.nodes.contains(where: { $0.kind != .folder }) {
                    Button(action: openPageSearch) {
                        HStack(spacing: 8) {
                            Text("打开页面").fontWeight(.medium)
                            Text("⌘K").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.sub)
                                .padding(.horizontal, 4).frame(height: 20)
                                .background(Color.shell, in: RoundedRectangle(cornerRadius: 4))
                                .accessibilityHidden(true)
                        }.font(.system(size: 13)).foregroundStyle(Color.ink)
                            .padding(.horizontal, 12).frame(height: 32).contentShape(Rectangle())
                    }.buttonStyle(QuietButton())
                } else {
                    Text("还没有页面").font(.system(size: 13)).foregroundStyle(Color.sub)
                }
            } else {
                VStack(spacing: 8) {
                    Text("你的个人工作空间").font(.headline)
                    Button("打开示例工作区") {
                        let example = Library.example()
                        store.change { $0.spaces.append(example); $0.active = example.id; return true }
                    }.buttonStyle(.link)
                }
            }
        }
        .padding(.bottom, 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func addMenu(_ space: Library.Space, _ parent: UUID?, label: String, icon: String = "plus", previewOpen: Bool = false) -> some View {
        ActionMenuButton(accessibilityTitle: label, previewOpen: previewOpen) {
            menuIcon(icon)
        } items: { close in
            ActionMenu(heading: "新建页面", width: 184) {
                createRows(space, parent, close: close)
            }
        }
    }

    private func menuIcon(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Color.sub)
            .frame(width: 28, height: 28).contentShape(Rectangle())
    }

    @ViewBuilder private func createRows(_ space: Library.Space, _ parent: UUID?, close: @escaping () -> Void) -> some View {
        ForEach(Library.Node.Kind.allCases, id: \.self) { kind in
            Button { close(); createNode(kind, in: space, parent: parent) } label: {
                ActionMenuRow(title: "新建\(kind.label)", icon: kind.icon)
            }.buttonStyle(QuietButton())
        }
    }

    private func createNode(_ kind: Library.Node.Kind, in space: Library.Space, parent: UUID?, inNewTab: Bool = false) {
        func insert(_ title: String) {
            var node = Library.Node(title, kind: kind, parent: parent)
            if kind == .board { node.board?.columns = [Board.Column("待办")] }
            store.editSpace(space.id) {
                $0.nodes.append(node)
                if kind == .folder {
                    if let parent { $0.expanded.insert(parent) }
                    return true
                }
                return inNewTab ? $0.openTab(to: node.id) : $0.navigate(to: node.id)
            }
        }
        if kind == .board { insert("任务看板") }
        else { ask("新建\(kind.label)", "", insert) }
    }

    private func focusAdjacent(_ id: UUID, by delta: Int, among spaces: [Library.Space]) -> KeyPress.Result {
        guard let index = spaces.firstIndex(where: { $0.id == id }), spaces.indices.contains(index + delta) else { return .ignored }
        focusedSpace = spaces[index + delta].id
        return .handled
    }
    private func createWorkspace() {
        ask("新建工作区", "") { title in
            let space = Library.Space(title)
            store.change { $0.spaces.append(space); $0.active = space.id; return true }
        }
    }
    private func askToDeleteSpace(_ space: Library.Space) {
        deleteRequest = DeleteRequest(kind: "工作区", title: space.title,
                                      consequence: "此工作区中的所有内容都会一并删除。") {
            store.change { $0.removeSpace(space.id) }
        }
    }

    private func askToDelete(_ node: Library.Node, in space: Library.Space) {
        let ids = space.subtreeIDs(of: node.id)
        guard !ids.isEmpty else { return }
        let count = ids.count - 1
        deleteRequest = DeleteRequest(kind: node.kind.label, title: node.title,
                                      consequence: count > 0 ? "其中的 \(count) 项内容也会一并删除。" : nil) {
            store.editSpace(space.id) { $0.removeNode(node.id) }
        }
    }

    private func askToDelete(_ removal: BoardRemoval, from node: Library.Node, in space: Library.Space) {
        guard let board = store.data.spaces.first(where: { $0.id == space.id })?.nodes.first(where: { $0.id == node.id })?.board else { return }
        switch removal {
        case .card(let id):
            guard let location = board.location(of: id) else { return }
            deleteRequest = DeleteRequest(kind: "任务", title: board.columns[location.column].cards[location.card].title) {
                editBoard(node, in: space) { $0.removeCard(id) }
            }
        case .column(let id):
            guard let column = board.columns.first(where: { $0.id == id }) else { return }
            let count = column.cards.count
            deleteRequest = DeleteRequest(kind: "列", title: column.title,
                                          consequence: count > 0 ? "列内的 \(count) 项任务也会一并删除。" : nil) {
                editBoard(node, in: space) { $0.removeColumn(id) }
            }
        }
    }

    private func delete(_ request: DeleteRequest) {
        withAnimation(reduceMotion ? nil : Motion.settle) {
            if request.remove() { hoveredRow = nil }
            deleteRequest = nil
        }
    }

    private func renameNode(_ space: Library.Space, _ node: Library.Node) {
        ask("重命名\(node.kind.label)", node.title) { title in
            store.editNode(node.id, in: space.id) { $0.title = title; return true }
        }
    }
    private func toggleFolder(_ space: Library.Space, _ key: UUID) {
        store.editSpace(space.id) { if !$0.expanded.insert(key).inserted { $0.expanded.remove(key) }; return true }
    }
    @discardableResult private func move(_ id: UUID, space: Library.Space, parent: UUID?, before: UUID?) -> Bool {
        store.editSpace(space.id) { $0.move(id, into: parent, before: before) }
    }
    private func ask(_ title: String, _ initial: String, _ action: @escaping (String) -> Void) {
        name = initial; prompt = NamePrompt(title: title, action: action)
    }
    private func submit(_ request: NamePrompt) {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }; prompt = nil; request.action(value)
    }
}
