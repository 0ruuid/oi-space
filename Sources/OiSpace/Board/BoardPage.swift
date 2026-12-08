import SwiftUI
import OiSpaceKit

enum BoardRemoval {
    case card(UUID), column(UUID)
}

struct BoardPage: View {
    let board: Board
    let title: String
    let change: ((inout Board) -> Bool) -> Bool
    let requestDelete: (BoardRemoval) -> Void
    let rename: (String) -> Bool
    let onCreatedField: (Board.Field) -> Void
    @Binding var selection: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var adding: UUID?
    @State private var draft = ""
    @State private var fieldSheet: PropertySheet?
    @Environment(\.isEnabled) private var isEnabled
    @State private var hoveredCard: UUID?
    @State private var searching = false
    @State private var query = ""
    @State private var destinationColumn: UUID?
    @FocusState private var searchFocused: Bool
    @State private var columnPanel: ColumnPanel?
    @State private var columnName = ""
    @State private var frames: [UUID: CGRect] = [:]
    @State private var drag: CardDrag?
    @State private var lastScroll: Date = .distantPast
    @FocusState private var addingFocus: Bool
    @FocusState private var columnFocus: Bool
    @FocusState private var focusedCard: UUID?

    private struct CardDrag {
        var item: Board.Card
        var origin: CGRect
        var translation: CGSize
        var target: Target?
    }
    private struct Target: Equatable { var column: UUID; var before: UUID? }
    private enum PropertySheet: String, Identifiable { case list, create; var id: Self { self } }
    private enum ColumnPanel: Identifiable {
        case add, rename(Board.Column)
        var id: String { switch self { case .add: "add"; case .rename: "rename" } }
    }
    private struct Frames: PreferenceKey {
        static let defaultValue: [UUID: CGRect] = [:]
        static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue(), uniquingKeysWith: { _, new in new }) }
    }

    init(board: Board, title: String, selection: Binding<UUID?>, change: @escaping ((inout Board) -> Bool) -> Bool, requestDelete: @escaping (BoardRemoval) -> Void, rename: @escaping (String) -> Bool, onCreatedField: @escaping (Board.Field) -> Void) {
        self.onCreatedField = onCreatedField
        self.board = board; self.title = title; self.change = change; self.requestDelete = requestDelete; self.rename = rename
        _selection = selection
        let env = ProcessInfo.processInfo.environment
        if env["APP_SNAPSHOT"] != nil {
            if env["APP_PAGE"] == "properties" { _fieldSheet = State(initialValue: .create) }
            if env["APP_PAGE"] == "composer" { _adding = State(initialValue: board.columns.first?.id) }
        }
    }

    var body: some View {
        boardBody()
            .onChange(of: isEnabled) { _, enabled in
                if !enabled { searchFocused = false; addingFocus = false; focusedCard = nil; hoveredCard = nil }
            }
            .sheet(item: $columnPanel) { renderColumnPanel($0).focusEffectDisabled().background(NativeFocusAppearance()) }
            .sheet(item: $fieldSheet) { mode in
                BoardProperties(fields: board.fields, creating: mode == .create, change: change, close: { fieldSheet = nil }, onCreated: onCreatedField)
                    .actionMenuOverlay().focusEffectDisabled().background(NativeFocusAppearance())
            }
    }

    private func showTask(_ id: UUID?) {
        withAnimation(reduceMotion ? nil : Motion.reveal) { selection = id }
    }

    private func boardBody() -> some View {
        GeometryReader { layout in
            VStack(alignment: .leading, spacing: 0) {
                InlineValue(value: title, placeholder: "任务看板", title: true, titleSize: 40, label: "看板名称") { _ = rename($0) }
                    .padding(.horizontal, 36).padding(.top, 48).padding(.bottom, 28)
                boardToolbar()
                    .padding(.horizontal, 36).padding(.bottom, 8)
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(board.columns.enumerated()), id: \.element.id) { i, column in
                                lane(column, index: i, proxy: proxy, viewport: layout.size, width: columnWidth(in: layout.size.width)).id(column.id)
                            }
                            if board.columns.isEmpty { newColumnButton }
                        }
                        .padding(.leading, 36).padding(.trailing, 24).padding(.bottom, 24).padding(.top, 4)
                        .frame(minWidth: layout.size.width, minHeight: max(120, layout.size.height - 180), alignment: .topLeading)
                        .background(HideNativeScrollTrack())
                    }
                    .plainScrollBars([.horizontal, .vertical])
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: destinationColumn) { _, id in
                        guard let id else { return }
                        proxy.scrollTo(id, anchor: .leading); destinationColumn = nil
                    }
                    .onChange(of: adding) { _, id in
                        if let id { proxy.scrollTo("composer-\(id)", anchor: .bottom) }
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if let drag {
                    cardFace(drag.item, selected: false)
                        .frame(width: drag.origin.width)
                        .rotationEffect(reduceMotion ? .zero : .degrees(2))
                        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                        .offset(x: drag.origin.minX + drag.translation.width, y: drag.origin.minY + drag.translation.height) // grid: ok dragged card follows pointer
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .coordinateSpace(name: "board")
            .onPreferenceChange(Frames.self) { frames = $0 }
            .onExitCommand { if drag != nil { drag = nil } else if adding != nil { cancelCard() } else { showTask(nil) } }
        }
    }

    private var filterIsActive: Bool { !clean(query).isEmpty }
    private func visibleCards(_ column: Board.Column) -> [Board.Card] {
        column.cards.filter { !filterIsActive || $0.title.localizedCaseInsensitiveContains(clean(query)) }
    }

    private var newColumnButton: some View {
        Button { newColumn() } label: {
            Label("新建列", systemImage: "plus").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.sub)
                .padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
        }.buttonStyle(QuietButton(hoverFill: .lane))
    }

    private func boardToolbar() -> some View {
        HStack(spacing: 4) {
            if !board.columns.isEmpty {
                Label("状态", systemImage: "rectangle.split.3x1").font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 8).frame(height: 28)
                    .background(Color.lane, in: RoundedRectangle(cornerRadius: Corners.control))
                newColumnButton
            }
            Spacer(minLength: 8)
            if searching {
                TextField("搜索任务", text: $query).textFieldStyle(.plain).font(.system(size: 12)).focused($searchFocused)
                    .padding(.horizontal, 8).frame(minWidth: 68, idealWidth: 112, maxWidth: 144, minHeight: 28)
                    .background(Color.lane, in: RoundedRectangle(cornerRadius: Corners.control))
            }
            IconButton(icon: searching ? "xmark" : "magnifyingglass", label: searching ? "清除看板搜索" : "搜索看板任务") {
                withAnimation(reduceMotion ? nil : Motion.reveal) { searching.toggle() }
                if searching { searchFocused = true } else { query = "" }
            }
            ActionMenuButton(accessibilityTitle: "视图设置") { toolbarIcon("slider.horizontal.3") } items: { close in
                ActionMenu(width: 184) {
                    Button { close(); fieldSheet = .list } label: {
                        ActionMenuRow(title: "任务属性", icon: "slider.horizontal.3", indicator: "chevron.right")
                    }.buttonStyle(QuietButton())
                }
            }
            if let first = board.columns.first {
                HStack(spacing: 0) {
                    Button { startCard(in: first.id, scroll: true) } label: {
                        Text("新建任务").font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).frame(height: 28).contentShape(Rectangle())
                    }.buttonStyle(QuietButton(hoverFill: .white.opacity(0.14)))
                    if board.columns.count > 1 {
                        Rectangle().fill(.white.opacity(0.22)).frame(width: 1, height: 16)
                        ActionMenuButton(accessibilityTitle: "选择任务列", previewOpen: snapshot("board-menu"), hoverFill: .white.opacity(0.14)) {
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                                .frame(width: 24, height: 28).contentShape(Rectangle())
                        } items: { close in
                            ActionMenu(width: 184) {
                                ScrollView {
                                    VStack(spacing: 0) {
                                        ForEach(board.columns) { column in
                                            Button { close(); startCard(in: column.id, scroll: true) } label: {
                                                ActionMenuRow(title: column.title, icon: "rectangle")
                                            }.buttonStyle(QuietButton())
                                        }
                                    }
                                }.frame(height: CGFloat(min(8, board.columns.count) * 32))
                            }
                        }
                    }
                }.foregroundStyle(.white).background(Color.primaryButton, in: RoundedRectangle(cornerRadius: Corners.control))
                    .clipShape(RoundedRectangle(cornerRadius: Corners.control))
            }
        }.frame(height: 28)
    }

    private func newColumn() { columnName = ""; columnPanel = .add }

    private func toolbarIcon(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Color.sub)
            .frame(width: 28, height: 28).contentShape(Rectangle())
    }

    private func snapshot(_ state: String) -> Bool {
        let env = ProcessInfo.processInfo.environment
        return env["APP_SNAPSHOT"] != nil && env["APP_PAGE"] == state
    }

    private func startCard(in column: UUID, scroll: Bool = false) {
        query = ""; draft = ""
        withAnimation(reduceMotion ? nil : Motion.reveal) { adding = column }
        if scroll { destinationColumn = column }
        DispatchQueue.main.async { addingFocus = true }
    }

    private func columnWidth(in width: CGFloat) -> CGFloat {
        // Fit three readable columns in the regular window when possible.
        min(280, max(256, ((width - 84) / 3).rounded(.down)))
    }

    private func lane(_ column: Board.Column, index: Int, proxy: ScrollViewProxy, viewport: CGSize, width: CGFloat) -> some View {
        let colors = boardColumnColors(index, rgb: column.colorRGB)
        let cards = visibleCards(column)
        let shape = RoundedRectangle(cornerRadius: Corners.panel)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                ActionMenuButton(accessibilityTitle: "列颜色：\(column.title)", alignment: .leading,
                                 previewOpen: index == 0 && snapshot("column-color"), hoverFill: .clear) {
                    HStack(spacing: 4) {
                        Circle().fill(colors.dot).frame(width: 8, height: 8)
                        Text(column.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    }.foregroundStyle(colors.text).padding(.horizontal, 8).frame(height: 20)
                        .background(colors.chip, in: Capsule()).contentShape(Capsule())
                } items: { close in
                    ColorPalette(title: "列颜色", current: column.colorRGB, fallback: colors.dot) { color in
                        _ = change { board in
                            guard let i = board.columns.firstIndex(where: { $0.id == column.id }) else { return false }
                            board.columns[i].colorRGB = color; return true
                        }
                        close()
                    }
                }
                Text(String(cards.count)).font(.system(size: 11)).foregroundStyle(Color.sub).monospacedDigit()
                Spacer(minLength: 0)
                IconButton(icon: "plus", label: "在\(column.title)新建任务", foreground: colors.text, hoverFill: colors.chip) { startCard(in: column.id) }
                ActionMenuButton(accessibilityTitle: "\(column.title)操作", hoverFill: colors.chip) {
                    toolbarIcon("ellipsis").foregroundStyle(colors.text)
                } items: { close in
                    ActionMenu(heading: column.title, width: 184) {
                        Button { close(); columnName = column.title; columnPanel = .rename(column) } label: {
                            ActionMenuRow(title: "重命名", icon: "pencil")
                        }.buttonStyle(QuietButton())
                        Button { close(); reorderColumn(column.id, -1) } label: {
                            ActionMenuRow(title: "向左移动", icon: "arrow.left")
                        }.buttonStyle(QuietButton()).disabled(index == 0)
                        Button { close(); reorderColumn(column.id, 1) } label: {
                            ActionMenuRow(title: "向右移动", icon: "arrow.right")
                        }.buttonStyle(QuietButton()).disabled(index + 1 == board.columns.count)
                        ActionMenuDivider()
                        Button { close(); requestDelete(.column(column.id)) } label: {
                            ActionMenuRow(title: "删除列", icon: "trash", destructive: true)
                        }.buttonStyle(QuietButton())
                    }
                }
            }.padding(.horizontal, 4).frame(height: 28)
            VStack(spacing: 10) { // grid: ok card separation
                    ForEach(cards) { card in
                        ZStack(alignment: .top) {
                            cardFace(card, selected: selection == card.id, hoverFill: hoveredCard == card.id ? colors.chip : focusedCard == card.id ? .picked : nil)
                                .opacity(drag?.item.id == card.id ? 0.28 : 1)
                            if drag?.target == Target(column: column.id, before: card.id), drag?.item.id != card.id {
                                Capsule().fill(Color.actionBlue).frame(height: 4).offset(y: -4) // grid: ok insertion marker sits between cards
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { if drag == nil { showTask(card.id) } }
                        .onHover { if $0 { hoveredCard = card.id } else if hoveredCard == card.id { hoveredCard = nil } }
                        .pointingCursor(drag == nil)
                        .focusable(interactions: .activate)
                        .focused($focusedCard, equals: card.id)
                        .focusEffectDisabled()
                        .onKeyPress(.return) { showTask(card.id); return .handled }
                        .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("board"))
                            .onChanged { updateDrag(card, value: $0, proxy: proxy, viewport: viewport) }
                            .onEnded { finishDrag(card, point: $0.location, viewport: viewport) }, including: filterIsActive ? .none : .all)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { showTask(card.id) }
                        .contextActions(available: drag == nil) { dismiss in
                            ActionMenu(width: 184) {
                                Button { dismiss(); showTask(card.id) } label: {
                                    ActionMenuRow(title: "打开任务", icon: "arrow.up.right.square")
                                }.buttonStyle(QuietButton())
                                ActionMenuDivider()
                                Button { dismiss(); requestDelete(.card(card.id)) } label: {
                                    ActionMenuRow(title: "删除任务", icon: "trash", destructive: true)
                                }.buttonStyle(QuietButton())
                            }
                        }
                        .background(frameReader(card.id))
                    }
                    if let drag, drag.target == Target(column: column.id, before: nil) {
                        RoundedRectangle(cornerRadius: 8).fill(Color.actionBlue.opacity(0.13)).frame(height: min(drag.origin.height, 76))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.actionBlue.opacity(0.6)))
                    }
                    if adding == column.id {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.text").font(.system(size: 12)).foregroundStyle(colors.text)
                            TextField("任务名称", text: $draft, prompt: Text("任务名称").foregroundStyle(Color.placeholderInk)).textFieldStyle(.plain).font(.system(size: 13))
                                .focused($addingFocus).onAppear { addingFocus = true }.onSubmit { addCard(column.id) }
                                .onExitCommand { cancelCard() }
                            IconButton(icon: "xmark", label: "取消新建任务", foreground: colors.text, hoverFill: colors.chip) { cancelCard() }
                        }.padding(.leading, 8).padding(.trailing, 4).frame(height: 36)
                            .background(Color.card, in: RoundedRectangle(cornerRadius: Corners.control))
                            .id("composer-\(column.id)")
                    } else {
                        Button { startCard(in: column.id) } label: {
                            Label("新建任务", systemImage: "plus").font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(QuietButton(hoverFill: colors.chip)).foregroundStyle(colors.text)
                    }
            }
        }
        .padding(12).frame(width: width)
        .background(colors.lane, in: shape)
        .overlay {
            if drag?.target?.column == column.id {
                shape.strokeBorder(Color.actionBlue.opacity(0.65)).allowsHitTesting(false)
            }
        }
        .background(frameReader(column.id))
    }

    private func frameReader(_ id: UUID) -> some View {
        GeometryReader { geo in Color.clear.preference(key: Frames.self, value: [id: geo.frame(in: .named("board"))]) }
    }

    private func target(at point: CGPoint, dragging id: UUID, viewport: CGSize) -> Target? {
        guard point.x >= 0, point.x <= viewport.width, point.y >= 0, point.y <= viewport.height,
              let col = board.columns.first(where: { column in
                  guard let rect = frames[column.id] else { return false }
                  return point.x >= rect.minX - 6 && point.x <= rect.maxX + 6 && point.y >= max(0, rect.minY)
              }) else { return nil }
        let next = col.cards.first { card in card.id != id && (frames[card.id]?.midY ?? -.infinity) > point.y }
        return Target(column: col.id, before: next?.id)
    }
    private func updateDrag(_ card: Board.Card, value: DragGesture.Value, proxy: ScrollViewProxy, viewport: CGSize) {
        guard let start = drag?.origin ?? frames[card.id] else { return }
        drag = CardDrag(item: card, origin: start, translation: value.translation, target: target(at: value.location, dragging: card.id, viewport: viewport))
        if Date().timeIntervalSince(lastScroll) > 0.25, value.location.x > 0, value.location.x < viewport.width {
            let width = viewport.width
            let visible = board.columns.filter { (frames[$0.id]?.maxX ?? -1) > 12 && (frames[$0.id]?.minX ?? width) < width - 12 }
            if value.location.x > width - 36, let last = visible.last, let i = board.columns.firstIndex(where: { $0.id == last.id }), i + 1 < board.columns.count {
                lastScroll = Date(); proxy.scrollTo(board.columns[i+1].id, anchor: .trailing)
            } else if value.location.x < 36, let first = visible.first, let i = board.columns.firstIndex(where: { $0.id == first.id }), i > 0 {
                lastScroll = Date(); proxy.scrollTo(board.columns[i-1].id, anchor: .leading)
            }
        }
    }
    private func cancelCard() { withAnimation(reduceMotion ? nil : Motion.settle) { adding = nil }; draft = "" }

    private func finishDrag(_ card: Board.Card, point: CGPoint, viewport: CGSize) {
        guard drag?.item.id == card.id else { return }
        let destination = target(at: point, dragging: card.id, viewport: viewport)
        withAnimation(reduceMotion ? nil : Motion.settle) {
            drag = nil
            if let destination { _ = change { $0.move(card.id, to: destination.column, before: destination.before) } }
        }
    }

    private func cardFace(_ card: Board.Card, selected: Bool, hoverFill: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) { // grid: ok card property rhythm
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "doc.text").font(.system(size: 14)).foregroundStyle(Color.sub)
                Text(card.title).font(.system(size: 16, weight: .semibold)).lineSpacing(2).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            ForEach(board.fields.filter(\.visible)) { field in
                if let value = card.values[field.id] { cardValue(value, field: field, card: card) }
            }
        }.padding(12).frame(minHeight: 52, alignment: .leading)
            .background(selected ? Color.tintBlue : Color.card, in: RoundedRectangle(cornerRadius: Corners.card))
            .overlay(RoundedRectangle(cornerRadius: Corners.card).fill((hoverFill ?? .clear).opacity(0.32)).allowsHitTesting(false))
            .animation(reduceMotion ? nil : Motion.hover, value: hoveredCard == card.id)
            .shadow(color: Color.ink.opacity(0.08), radius: 1, y: 1)
    }

    @ViewBuilder private func cardValue(_ value: Board.Value, field: Board.Field, card: Board.Card) -> some View {
        switch value {
        case .progress(let percent):
            BoardProgressMeter(value: percent, color: (card.progressColors?[field.id] ?? field.progressColorRGB).map(Color.init(rgb:)) ?? .actionBlue, label: field.title)
        case .choice(let text): TagStrip(values: [text], palette: field.options, size: 13)
        case .multiChoice(let items): TagStrip(values: items, palette: field.options, size: 13)
        case .text(let text): Text(text).font(.system(size: 13)).foregroundStyle(Color.sub).lineSpacing(2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        case .number(let number):
            let formatted = switch field.kind {
            case .currency: "¥\(number.formatted())"
            case .percent: "\(number.formatted())%"
            case .duration: "\(number.formatted()) h"
            case .rating: "\(number.formatted()) / 5"
            default: number.formatted()
            }
            Label(formatted, systemImage: field.kind.icon).font(.system(size: 13)).foregroundStyle(Color.sub)
        case .dateRange(let span):
            Label("\(span.start.formatted(date: .numeric, time: .omitted))–\(span.end.formatted(date: .numeric, time: .omitted))", systemImage: field.kind.icon)
                .font(.system(size: 13)).foregroundStyle(Color.sub).lineLimit(2)
        case .checklist(let items):
            Label("\(items.filter(\.checked).count)/\(items.count)", systemImage: field.kind.icon).font(.system(size: 13)).foregroundStyle(Color.sub)
        case .date(let date): Label(date.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar").font(.system(size: 13)).foregroundStyle(Color.sub)
        case .checkbox(let checked): Label(field.title, systemImage: checked ? "checkmark.square" : "square").font(.system(size: 13)).foregroundStyle(Color.sub)
        }
    }

    @ViewBuilder private func renderColumnPanel(_ panel: ColumnPanel) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(panel.id == "add" ? "新建列" : "重命名列").font(.title3.bold())
            HStack(spacing: 8) {
                TextField("列名称", text: $columnName).textFieldStyle(.plain).padding(8)
                    .background(Color.lane, in: RoundedRectangle(cornerRadius: Corners.control))
                    .focused($columnFocus).onAppear { columnFocus = true }.onSubmit { saveColumn(panel) }
                Button(panel.id == "add" ? "新建" : "保存") { saveColumn(panel) }
                    .buttonStyle(QuietButton(hoverFill: .tintBlue)).foregroundStyle(Color.actionBlue)
                    .keyboardShortcut(.defaultAction).disabled(clean(columnName).isEmpty)
                IconButton(icon: "xmark", label: "取消") { columnPanel = nil }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width: 368)
    }

    private func reorderColumn(_ id: UUID, _ delta: Int) {
        _ = change { board in
            guard let i = board.columns.firstIndex(where: { $0.id == id }), board.columns.indices.contains(i + delta) else { return false }
            board.columns.swapAt(i, i + delta); return true
        }
    }
    private func saveColumn(_ panel: ColumnPanel) {
        let value = clean(columnName); guard !value.isEmpty else { return }
        if change({ board in
            switch panel {
            case .add: board.columns.append(Board.Column(value))
            case .rename(let column):
                guard let i = board.columns.firstIndex(where: { $0.id == column.id }) else { return false }
                board.columns[i].title = value
            }
            return true
        }) { columnPanel = nil }
    }
    private func addCard(_ id: UUID) {
        let title = clean(draft); guard !title.isEmpty else { return }
        if change({ board in
            guard let i = board.columns.firstIndex(where: { $0.id == id }) else { return false }
            board.columns[i].cards.append(Board.Card(title)); return true
        }) { draft = ""; addingFocus = true }
    }
    private func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct InlineValue: View {
    let value: String
    let placeholder: String
    var title = false
    var titleSize: CGFloat = 30
    var label: String? = nil
    var validate: (String) -> Bool = { _ in true }
    var invalidMessage = "无效数值"
    var focusOnRequest = false
    let commit: (String) -> Void
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.holdsMenuBackgroundAppearance) private var holdsAppearance
    @State private var draft = ""
    @FocusState private var focus: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if holdsAppearance && !isEnabled {
                HStack {
                    Text(draft.isEmpty ? placeholder : draft)
                        .foregroundStyle(draft.isEmpty ? Color.placeholderInk : Color.ink).lineLimit(1)
                    Spacer(minLength: 0)
                }.valueSurface(title: title, titleSize: titleSize, focused: false)
            } else {
                TextField(placeholder, text: $draft, prompt: Text(placeholder).foregroundStyle(Color.placeholderInk))
                    .textFieldStyle(.plain)
                    .valueSurface(title: title, titleSize: titleSize, focused: focus)
                    .overlay {
                        if !title && focus { RoundedRectangle(cornerRadius: Corners.control).strokeBorder(Color.sub.opacity(0.36)).allowsHitTesting(false) }
                    }
                    .accessibilityLabel(label ?? placeholder)
                    .focused($focus)
                    .onChange(of: focusOnRequest) { _, pending in if pending && isEnabled { focus = true } }
                    .onSubmit {
                        guard validate(draft) else { return }
                        if draft != value { commit(draft) }; focus = false
                    }
            }
            if !validate(draft) { Text(invalidMessage).font(.caption2).foregroundStyle(.red) }
        }
        .onAppear { draft = value; if focusOnRequest && isEnabled { focus = true } }
        .onChange(of: isEnabled) { _, enabled in if !enabled { focus = false } }
        .onChange(of: value) { _, v in if !focus { draft = v } }
        .onChange(of: focus) { _, active in
            if !active, draft != value {
                if validate(draft) { commit(draft) } else { draft = value }
            }
        }
    }
}

private extension View {
    func valueSurface(title: Bool, titleSize: CGFloat, focused: Bool) -> some View {
        font(title ? .system(size: titleSize, weight: .bold) : .system(size: 13))
            .tracking(title ? -0.6 : 0)
            .padding(.horizontal, title ? 0 : 8).frame(minHeight: title ? 36 : 28)
            .background(title ? Color.clear : focused ? Color.card : Color.lane, in: RoundedRectangle(cornerRadius: Corners.control))
    }
}

private struct BoardProgressMeter: View {
    let value: Int
    let color: Color
    let label: String
    var body: some View {
        HStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(color.opacity(0.13))
                    Capsule().fill(color).frame(width: geo.size.width * Double(min(100, max(0, value))) / 100)
                }
            }.frame(height: 6) // grid: ok compact progress meter
            Text("\(value)%").monospacedDigit().font(.system(size: 12, weight: .medium)).foregroundStyle(Color.sub)
        }.accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityValue("\(value)%")
    }
}
