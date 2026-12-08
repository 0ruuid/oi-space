import AppKit
import SwiftUI
import OiSpaceKit

@MainActor @Observable final class TableInteraction {
    var table: DocumentTable
    var selected: DocumentTable.Position?
    var anchor: DocumentTable.Position?
    var editing = false
    var needsFocus = false
    var cellMenu: DocumentTable.Position?
    var settingsVisible = false
    @ObservationIgnored weak var editor: TableCellText?
    @ObservationIgnored private let mountedCells = NSHashTable<TableCellText>.weakObjects()
    @ObservationIgnored var save: (DocumentTable, String) -> Bool = { _, _ in false }
    @ObservationIgnored var exit: () -> Void = {}
    @ObservationIgnored var undo: (Bool) -> Void = { _ in }
    @ObservationIgnored var focusBlock: () -> Void = {}

    init(_ table: DocumentTable) { self.table = table }

    func register(_ editor: TableCellText) { mountedCells.add(editor) }

    func sync(_ value: DocumentTable) {
        if table != value { table = value }
        if let selected, !value.contains(selected) { clearSelection() }
        if let anchor, !value.contains(anchor) { self.anchor = selected }
        if let cellMenu, !value.contains(cellMenu) { self.cellMenu = nil }
    }

    @discardableResult func change(_ name: String, _ update: (inout DocumentTable) -> Void) -> Bool {
        var next = table
        update(&next)
        if next == table { return true }
        guard save(next, name) else { return false }
        sync(next)
        return true
    }

    func select(_ cell: DocumentTable.Position, extend: Bool = false, edit: Bool = true) {
        guard table.contains(cell), editor?.hasMarkedText() != true else { return }
        if !extend { anchor = cell }
        else if anchor == nil { anchor = selected ?? cell }
        selected = cell
        editing = edit && !extend
        needsFocus = editing
        if editing {
            mountedCells.allObjects.first { $0.input?.position == cell && $0.window != nil }?.focusIfRequested()
        } else { focusBlock() }
    }

    func beginEditing(_ cell: DocumentTable.Position) {
        guard table.contains(cell) else { return }
        if !editing || selected != cell { anchor = cell; selected = cell; editing = true }
        needsFocus = false
    }

    func stopEditing() {
        guard let selected else { return }
        select(selected, edit: false)
    }

    func openCellMenu(at cell: DocumentTable.Position) {
        guard table.contains(cell), editor?.hasMarkedText() != true else { return }
        if selected != cell && range.map({ $0.rows.contains(cell.row) && $0.columns.contains(cell.column) }) != true {
            select(cell, edit: false)
        }
        cellMenu = cell
    }

    func clearSelection() {
        editing = false; needsFocus = false; selected = nil; anchor = nil; cellMenu = nil; settingsVisible = false
    }

    func moveDown() {
        guard let selected else { return }
        let next = selected.row + 1
        if next == table.rows.count {
            guard next < DocumentTable.rowLimit, change("添加表格行", { $0.insertRow(at: next) }) else { return }
        }
        select(.init(row: next, column: selected.column))
    }

    var range: (rows: ClosedRange<Int>, columns: ClosedRange<Int>)? {
        guard let selected else { return nil }
        let start = anchor ?? selected
        return (min(start.row, selected.row)...max(start.row, selected.row), min(start.column, selected.column)...max(start.column, selected.column))
    }

    func move(_ step: Int) {
        guard let selected else { return }
        let width = table.columns.count
        let index = selected.row * width + selected.column + step
        guard index >= 0 else { exit(); return }
        if index >= table.rows.count * width {
            guard table.rows.count < DocumentTable.rowLimit, change("添加表格行", { $0.insertRow(at: $0.rows.count) }) else { exit(); return }
        }
        select(.init(row: index / width, column: index % width))
    }

    func paste(_ values: [[String]]) -> Bool {
        let start = range.map { DocumentTable.Position(row: $0.rows.lowerBound, column: $0.columns.lowerBound) } ?? .init(row: 0, column: 0)
        var next = table
        guard next.fill(values, at: start) else { NSSound.beep(); return false }
        guard change("粘贴表格数据", { $0 = next }) else { return false }
        anchor = start
        selected = .init(row: start.row + values.count - 1, column: start.column + (values.map(\.count).max() ?? 1) - 1)
        editing = false; needsFocus = false; focusBlock()
        return true
    }

    func updateCells(_ name: String, _ update: (inout DocumentTable.Cell) -> Void) {
        guard let range else { return }
        change(name) { table in
            for y in range.rows { for x in range.columns { update(&table.rows[y].cells[x]) } }
        }
    }

    func copy() {
        guard let range else { return }
        let text = DocumentTable.spreadsheetText(range.rows.map { y in range.columns.map { table.rows[y].cells[$0].text } })
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
    }
}

struct DocumentTableView: View {
    let session: TableInteraction
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    @State private var hoveredCell: DocumentTable.Position?
    @GestureState private var dragging = false
    @State private var drag: StructureDrag?
    @State private var resize: Resize?
    @State private var rangeOrigin: DocumentTable.Position?
    private enum CellPanel { case actions, color, alignment }
    @State private var cellPanel: CellPanel = .actions
    @State private var axisMenu: AxisMenu?
    @State private var editingColumnAlignment = false
    @State private var addLink = false
    @State private var link = ""
    @Namespace private var gridCoordinates

    private enum AxisMenu: Equatable { case row(Int), column(Int) }
    private struct StructureDrag { let source: AxisMenu; let target: Int }
    private struct Resize { let index: Int; let row: Int; let start: CGFloat; var width: CGFloat; let widths: [CGFloat] }
    static let rowHeight: CGFloat = 36
    static let sideGutter: CGFloat = 24
    private static let topGutter: CGFloat = 24
    private static let bottomGutter: CGFloat = 20
    static let visibleRows = 12
    static func height(_ table: DocumentTable) -> CGFloat {
        topGutter + CGFloat(min(visibleRows, table.rows.count)) * rowHeight + bottomGutter
    }

    private var table: DocumentTable { session.table }
    private var interactive: Bool { enabled && (hover || session.selected != nil || drag != nil || resize != nil || axisMenu != nil || session.settingsVisible || session.cellMenu != nil) }
    private var hotCell: DocumentTable.Position? { hoveredCell ?? session.selected }

    var body: some View {
        GeometryReader { geometry in
            let widths = columnWidths(geometry.size.width)
            let axes: Axis.Set = table.rows.count > Self.visibleRows ? [.horizontal, .vertical] : .horizontal
            ScrollViewReader { proxy in
                ScrollView(axes) { grid(widths) }
                    .plainScrollBars(axes)
                    .onChange(of: session.selected) { _, value in
                        if rangeOrigin == nil, let value { proxy.scrollTo(value) }
                    }
            }
            .overlay(alignment: .topTrailing) {
                if interactive {
                    Button { session.settingsVisible = true } label: {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 12))
                            .frame(width: 24, height: Self.topGutter).contentShape(Rectangle())
                    }.buttonStyle(QuietButton()).foregroundStyle(Color.sub)
                        .background(TablePointer(cursor: .pointingHand))
                        .help("表格设置").accessibilityLabel("表格设置")
                        .popover(isPresented: Binding(get: { session.settingsVisible }, set: { session.settingsVisible = $0 }), arrowEdge: .top) { settingsMenu }
                }
            }
        }
        .onHover { inside in hover = inside; if !inside { hoveredCell = nil } }
        .onChange(of: enabled) { _, enabled in if !enabled { session.clearSelection(); axisMenu = nil } }
        .onChange(of: session.cellMenu) { _, _ in cellPanel = .actions }
        .onChange(of: dragging) { _, active in
            if !active { drag = nil; resize = nil; rangeOrigin = nil }
        }
        .alert("单元格链接", isPresented: $addLink) {
            TextField("网址", text: $link)
            Button("取消", role: .cancel) {}
            Button("应用") { format(.link(DocumentEmbed.webURL(link))) }
                .disabled(!link.isEmpty && DocumentEmbed.webURL(link) == nil)
        }
    }

    private func columnWidths(_ available: CGFloat) -> [CGFloat] {
        if let resize { return resize.widths.enumerated().map { $0.offset == resize.index ? resize.width : $0.element } }
        let fixed = table.columns.reduce(0.0) { $0 + $1.width }
        let flexible = CGFloat(max(1, table.columns.filter { $0.width == 0 }.count))
        let auto = min(720, max(96, floor((available - 2 * Self.sideGutter - fixed) / flexible)))
        return table.columns.map { column in
            column.width > 0 ? column.width : auto
        }
    }

    private func grid(_ widths: [CGFloat]) -> some View {
        let width = widths.reduce(0, +)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.sideGutter)
                ForEach(table.columns.indices, id: \.self) { index in
                    handle(.column(index), widths: widths, visible: hotCell?.column == index)
                        .frame(width: widths[index], height: Self.topGutter)
                        .onHover { if $0 { noteHover(column: index) } }
                }
            }
            HStack(alignment: .top, spacing: 0) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(table.rows.enumerated()), id: \.element.id) { y, row in
                        HStack(spacing: 0) {
                            handle(.row(y), widths: widths, visible: hotCell?.row == y)
                                .frame(width: Self.sideGutter, height: Self.rowHeight)
                                .onHover { if $0 { noteHover(row: y) } }
                            HStack(spacing: 0) {
                                ForEach(Array(table.columns.enumerated()), id: \.element.id) { x, _ in
                                    // The editor and its text layout stay mounted when the cell gains focus.
                                    cell(row.cells[x], at: .init(row: y, column: x), widths: widths)
                                        .id(DocumentTable.Position(row: y, column: x))
                                }
                            }.background(Color.page)
                            .overlay { if y == 0 { Rectangle().fill(Color.rule).frame(height: 1).frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false) } }
                        }
                    }
                }.frame(width: width + Self.sideGutter)
                edgeAdd(isRow: false).frame(width: Self.sideGutter, height: Self.rowHeight)
            }
            edgeAdd(isRow: true).frame(width: width, height: Self.bottomGutter).padding(.leading, Self.sideGutter)
        }.coordinateSpace(name: gridCoordinates)
    }

    private func cell(_ value: DocumentTable.Cell, at point: DocumentTable.Position, widths: [CGFloat]) -> some View {
        let header = (point.row == 0 && table.headerRow) || (point.column == 0 && table.headerColumn)
        let alignment = value.alignment ?? table.columns[point.column].alignment
        let selected = session.range.map { $0.rows.contains(point.row) && $0.columns.contains(point.column) } ?? false
        let editing = session.editing && session.selected == point
        let fill: Color = value.color.map { Color(rgb: $0).opacity(0.22) }
            ?? (header ? .shell : table.style == .striped && point.row % 2 == 1 ? .shell.opacity(0.55) : .clear)
        return TableCellEditor(cell: value, header: header, alignment: alignment, position: point, session: session, onChange: { new in
            session.change("编辑单元格") { if $0.contains(point) { $0.rows[point.row].cells[point.column] = new } }
        }, move: session.move, exit: session.stopEditing, pasteGrid: session.paste, undo: session.undo)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .frame(width: widths[point.column], height: Self.rowHeight)
            .background {
                Rectangle().fill(fill)
                if selected { Rectangle().fill(editing ? Color.picked.opacity(0.64) : Color.tintBlue.opacity(0.82)) }
            }
            .overlay(alignment: .bottom) { Rectangle().fill(Color.rule).frame(height: 1).allowsHitTesting(false) }
            .overlay(alignment: .leading) {
                Rectangle().fill(Color.rule.opacity(point.column == 0 || table.style == .grid ? 1 : 0.60)).frame(width: 1).allowsHitTesting(false)
            }
            .overlay(alignment: .trailing) {
                if point.column == widths.count - 1 { Rectangle().fill(Color.rule).frame(width: 1).allowsHitTesting(false) }
            }
            .overlay(alignment: .trailing) {
                if interactive && (hotCell == point || resize?.index == point.column && resize?.row == point.row) {
                    resizeHandle(point, widths: widths)
                }
            }
            .overlay(alignment: .bottom) {
                if interactive {
                    Color.clear.frame(height: 4).contentShape(Rectangle())
                        .background(TablePointer(cursor: .arrow))
                        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(gridCoordinates))
                            .updating($dragging) { _, active, _ in active = true }
                            .onChanged { drag in
                                if rangeOrigin == nil {
                                    rangeOrigin = point; session.select(point, edit: false)
                                }
                                session.select(position(at: drag.location, widths: widths), extend: true, edit: false)
                            }.onEnded { _ in rangeOrigin = nil })
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .leading) {
                if case .column = drag?.source, drag?.target == point.column {
                    Rectangle().fill(Color.actionBlue.opacity(0.72)).frame(width: 2).allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if case .row = drag?.source, drag?.target == point.row {
                    Rectangle().fill(Color.actionBlue.opacity(0.72)).frame(height: 2).allowsHitTesting(false)
                }
            }
            .onHover { if $0 { hoveredCell = point } }
            .accessibilityAction(named: Text("单元格操作")) { session.openCellMenu(at: point) }
            .popover(isPresented: Binding(get: { session.cellMenu == point }, set: {
                if !$0, session.cellMenu == point { session.cellMenu = nil }
            }), arrowEdge: .bottom) { cellMenu }
    }

    private func noteHover(row: Int? = nil, column: Int? = nil) {
        let current = hotCell ?? .init(row: 0, column: 0)
        hoveredCell = .init(row: row ?? current.row, column: column ?? current.column)
    }

    private func edgeAdd(isRow: Bool) -> some View {
        Button {
            session.change(isRow ? "添加表格行" : "添加表格列") {
                if isRow { $0.insertRow(at: $0.rows.count) } else { $0.insertColumn(at: $0.columns.count) }
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 10, weight: .medium))
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(QuietButton()).foregroundStyle(Color.sub)
            .background(TablePointer(cursor: interactive ? .pointingHand : nil))
            .accessibilityLabel(isRow ? "添加行" : "添加列")
            .disabled(isRow ? table.rows.count >= DocumentTable.rowLimit : table.columns.count >= DocumentTable.columnLimit)
            .opacity(interactive ? 1 : 0).allowsHitTesting(interactive).accessibilityHidden(!interactive)
    }

    private func handle(_ axis: AxisMenu, widths: [CGFloat], visible: Bool) -> some View {
        let label: String = switch axis { case .row(let i): "第\(i + 1)行操作"; case .column(let i): "第\(i + 1)列操作" }
        let shown = interactive && (visible || drag?.source == axis || axisMenu == axis)
        return Button { editingColumnAlignment = false; axisMenu = axis } label: {
            Canvas { context, _ in
                for x in [8.0, 12.0] { for y in [6.0, 10.0, 14.0] {
                    context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(.sub))
                } }
            }.frame(width: 20, height: 20)
                .rotationEffect(isRow(axis) ? .zero : .degrees(90)).contentShape(Rectangle())
        }.buttonStyle(QuietButton(showsPointer: false))
            .background(TablePointer(cursor: shown ? (drag?.source == axis ? .closedHand : .openHand) : nil))
            .help(label + " · 拖动排序").accessibilityLabel(label)
            .simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named(gridCoordinates))
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { value in
                    let point = position(at: value.location, widths: widths)
                    drag = StructureDrag(source: axis, target: isRow(axis) ? point.row : point.column)
                }
                .onEnded { value in
                    let point = position(at: value.location, widths: widths)
                    axisMenu = nil; drag = nil
                    reorder(axis, to: isRow(axis) ? point.row : point.column)
                })
            .accessibilityAdjustableAction { direction in
                let i = axisIndex(axis)
                if direction == .increment { reorder(axis, to: i + 1) }
                if direction == .decrement { reorder(axis, to: i - 1) }
            }
            .popover(isPresented: Binding(get: { axisMenu == axis }, set: { if !$0 { axisMenu = nil } }), arrowEdge: isRow(axis) ? .leading : .top) {
                structureMenu(axis)
            }
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(interactive && visible).accessibilityHidden(!interactive || !visible)
    }

    private func resizeHandle(_ point: DocumentTable.Position, widths: [CGFloat]) -> some View {
        let index = point.column
        return Rectangle().fill(resize?.index == index ? Color.actionBlue.opacity(0.7) : .clear)
            .frame(width: 2).frame(width: 8).frame(height: Self.rowHeight).contentShape(Rectangle())
            .background(TablePointer(cursor: .resizeLeftRight))
            .help("拖动列边界调整宽度")
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { value in
                    var state = resize ?? Resize(index: index, row: point.row, start: widths[index], width: widths[index], widths: widths)
                    state.width = min(720, max(80, state.start + value.translation.width))
                    resize = state
                }.onEnded { value in
                    let width = min(720, max(80, (resize?.start ?? widths[index]) + value.translation.width))
                    let before = resize?.widths ?? widths
                    session.change("调整列宽") {
                        // Freeze the neighbors where they were at drag start. Only the grabbed edge moves.
                        for i in $0.columns.indices where before.indices.contains(i) { $0.columns[i].width = i == index ? width : before[i] }
                    }
                    resize = nil
                })
            .accessibilityHidden(true)
    }

    private func structureMenu(_ axis: AxisMenu) -> some View {
        let row = isRow(axis), index = axisIndex(axis)
        return ActionMenu(width: 180) {
            if !row, editingColumnAlignment, table.columns.indices.contains(index) {
                ForEach(DocumentTable.Alignment.allCases, id: \.self) { alignment in
                    menuAction(alignment.label, alignment.icon, selected: table.columns[index].alignment == alignment) {
                        session.change("列对齐") { $0.columns[index].alignment = alignment }
                    }
                }
            } else {
                menuAction(row ? "上方插入行" : "左侧插入列", row ? "arrow.up" : "arrow.left") { insert(axis, after: false) }
                menuAction(row ? "下方插入行" : "右侧插入列", row ? "arrow.down" : "arrow.right") { insert(axis, after: true) }
                if !row {
                    Button { editingColumnAlignment = true } label: {
                        ActionMenuRow(title: "列对齐", icon: "text.alignleft", indicator: "chevron.right")
                    }.buttonStyle(QuietButton())
                }
                ActionMenuDivider()
                menuAction(row ? "删除行" : "删除列", "trash", destructive: true) {
                    session.clearSelection()
                    session.change(row ? "删除表格行" : "删除表格列") {
                        if row { $0.removeRow(at: index) } else { $0.removeColumn(at: index) }
                    }
                }.disabled(row ? table.rows.count == 1 : table.columns.count == 1)
            }
        }
    }

    var settingsMenu: some View {
        ActionMenu(width: 216) {
            ForEach(DocumentTable.Style.allCases, id: \.self) { style in
                menuAction(style.label, "tablecells", selected: table.style == style) { session.change("表格样式") { $0.style = style } }
            }
            ActionMenuDivider()
            menuAction("首行表头", "tablecells", selected: table.headerRow) { session.change("首行表头") { $0.headerRow.toggle() } }
            menuAction("首列表头", "tablecells", selected: table.headerColumn) { session.change("首列表头") { $0.headerColumn.toggle() } }
            menuAction("宽表", "arrow.left.and.right", selected: table.wide) { session.change("表格宽度") { $0.wide.toggle() } }
            menuAction("重置列宽", "arrow.counterclockwise") { session.change("重置列宽") { for i in $0.columns.indices { $0.columns[i].width = 0 } } }
        }
    }

    @ViewBuilder var cellMenu: some View {
        switch cellPanel {
        case .actions:
            ActionMenu(width: 184) {
                menuAction("粗体", "bold") { format(.bold) }
                menuAction("行内代码", "chevron.left.forwardslash.chevron.right") { format(.code) }
                menuAction("链接", "link") { link = ""; addLink = true }
                Button { cellPanel = .color } label: { ActionMenuRow(title: "底色", icon: "paintpalette", indicator: "chevron.right") }
                    .buttonStyle(QuietButton())
                Button { cellPanel = .alignment } label: { ActionMenuRow(title: "对齐", icon: "text.alignleft", indicator: "chevron.right") }
                    .buttonStyle(QuietButton())
                ActionMenuDivider()
                menuAction("复制", "document.on.document", action: session.copy)
                menuAction("粘贴", "document.on.clipboard", action: pasteSelection)
                menuAction("清空", "eraser", destructive: true) { session.updateCells("清空单元格") { $0.text = ""; $0.runs = [] } }
            }
        case .color:
            ColorPalette(title: "单元格底色", current: selectedColor, fallback: .shell) { color in
                session.updateCells("单元格底色") { $0.color = color }; session.cellMenu = nil
            }
        case .alignment:
            ActionMenu(width: 180) {
                ForEach(DocumentTable.Alignment.allCases, id: \.self) { alignment in
                    menuAction(alignment.label, alignment.icon) { session.updateCells("单元格对齐") { $0.alignment = alignment } }
                }
                menuAction("使用列对齐", "arrow.counterclockwise") { session.updateCells("单元格对齐") { $0.alignment = nil } }
            }
        }
    }

    private func menuAction(_ title: String, _ icon: String, selected: Bool = false, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button { axisMenu = nil; session.settingsVisible = false; session.cellMenu = nil; action() } label: {
            ActionMenuRow(title: title, icon: icon, indicator: selected ? "checkmark" : nil, destructive: destructive)
        }.buttonStyle(QuietButton())
    }

    private var selectedColor: UInt32? {
        guard let selected = session.selected, table.contains(selected) else { return nil }
        return table.rows[selected.row].cells[selected.column].color
    }

    private func format(_ style: DocumentTable.Cell.Format) {
        if session.editing, let editor = session.editor { editor.apply(style) }
        else { session.updateCells("单元格格式") { $0.format(style, at: NSRange(location: 0, length: $0.text.utf16.count)) } }
    }

    private func pasteSelection() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        _ = session.paste(DocumentTable.spreadsheetCells(text) ?? [[text]])
    }

    private func isRow(_ axis: AxisMenu) -> Bool { if case .row = axis { true } else { false } }
    private func axisIndex(_ axis: AxisMenu) -> Int { switch axis { case .row(let i), .column(let i): i } }
    private func insert(_ axis: AxisMenu, after: Bool) {
        let index = axisIndex(axis) + (after ? 1 : 0)
        session.clearSelection()
        session.change(isRow(axis) ? "添加表格行" : "添加表格列") {
            if isRow(axis) { $0.insertRow(at: index) } else { $0.insertColumn(at: index) }
        }
    }
    private func reorder(_ axis: AxisMenu, to: Int) {
        let index = axisIndex(axis)
        guard index != to, (isRow(axis) ? table.rows.indices : table.columns.indices).contains(to) else { return }
        session.clearSelection()
        session.change(isRow(axis) ? "移动表格行" : "移动表格列") {
            if isRow(axis) { $0.moveRow(from: index, to: to) } else { $0.moveColumn(from: index, to: to) }
        }
    }
    private func position(at point: CGPoint, widths: [CGFloat]) -> DocumentTable.Position {
        let row = min(table.rows.count - 1, max(0, Int((point.y - Self.topGutter) / Self.rowHeight)))
        var edge = Self.sideGutter
        for (column, width) in widths.enumerated() {
            edge += width
            if point.x < edge { return .init(row: row, column: column) }
        }
        return .init(row: row, column: widths.count - 1)
    }
}

private extension DocumentTable.Style {
    var label: String { switch self { case .simple: "简洁"; case .grid: "网格"; case .striped: "隔行底色" } }
}
private extension DocumentTable.Alignment {
    var label: String { switch self { case .leading: "左对齐"; case .center: "居中"; case .trailing: "右对齐" } }
    var icon: String { switch self { case .leading: "text.alignleft"; case .center: "text.aligncenter"; case .trailing: "text.alignright" } }
}
