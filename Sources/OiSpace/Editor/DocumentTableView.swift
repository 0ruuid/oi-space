import AppKit
import SwiftUI
import OiSpaceKit

@MainActor @Observable final class TableInteraction {
    var table: DocumentTable
    var selected: DocumentTable.Position?
    var anchor: DocumentTable.Position?
    var editing = false
    var needsFocus = false
    private(set) var revealRequest: DocumentTable.Position?
    var cellMenu: DocumentTable.Position?
    var cellMenuLinkRange: NSRange?
    var linkEdit: LinkEdit?
    @ObservationIgnored var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    struct LinkEdit: Identifiable {
        let id = UUID()
        let position: DocumentTable.Position
        let rowID: UUID
        let columnID: UUID
        let cell: DocumentTable.Cell
        let range: NSRange
        let originalURL: URL?
        var display: String { (cell.text as NSString).substring(with: range) }
        var allowsCard: Bool { range == NSRange(location: 0, length: cell.text.utf16.count) }
    }
    var settingsVisible = false
    @ObservationIgnored weak var editor: TableCellText?
    @ObservationIgnored weak var resizingBoundary: TablePointer.Region?
    @ObservationIgnored private let pointers = NSHashTable<TablePointer.Region>.weakObjects()
    @ObservationIgnored private let mountedCells = NSHashTable<TableCellText>.weakObjects()
    @ObservationIgnored private var measured: (table: DocumentTable, widths: [CGFloat], rows: DocumentTableView.Rows)?
    @ObservationIgnored var save: (DocumentTable, String) -> Bool = { _, _ in false }
    @ObservationIgnored var exit: () -> Void = {}
    @ObservationIgnored var undo: (Bool) -> Void = { _ in }
    @ObservationIgnored var focusBlock: () -> Void = {}

    init(_ table: DocumentTable) { self.table = table }

    func rowLayout(for table: DocumentTable, widths: [CGFloat]) -> DocumentTableView.Rows {
        if let measured, measured.widths == widths, measured.table == table { return measured.rows }
        let rows = DocumentTableView.rows(table, widths: widths)
        measured = (table, widths, rows)
        return rows
    }

    func register(_ editor: TableCellText) { mountedCells.add(editor) }
    func register(_ region: TablePointer.Region) { pointers.add(region) }
    func unregister(_ region: TablePointer.Region) { pointers.remove(region) }

    func pointer(at point: NSPoint) -> NSCursor {
        if resizingBoundary != nil { return .resizeLeftRight }
        let hits = pointers.allObjects.compactMap { region -> NSCursor? in
            guard let cursor = region.cursor, region.window != nil, !region.isHiddenOrHasHiddenAncestor,
                  region.cursorRegion.contains(region.convert(point, from: nil)) else { return nil }
            return cursor
        }
        for pointer in [NSCursor.resizeLeftRight, .closedHand, .openHand, .pointingHand, .arrow] {
            if hits.contains(where: { $0 === pointer }) { return pointer }
        }
        for cell in mountedCells.allObjects where cell.window != nil && cell.isEditable && !cell.isHiddenOrHasHiddenAncestor {
            let local = cell.convert(point, from: nil)
            if cell.textCursorRegion.contains(local) { return cell.link(at: local) == nil ? .iBeam : .pointingHand }
        }
        return .arrow
    }

    func consumeRevealRequest() { revealRequest = nil }

    func sync(_ value: DocumentTable) {
        if table != value { table = value }
        if let selected, !value.contains(selected) { clearSelection() }
        if let anchor, !value.contains(anchor) { self.anchor = selected }
        if let cellMenu, !value.contains(cellMenu) { self.cellMenu = nil }
        if let request = linkEdit, !matches(request) { linkEdit = nil }
    }

    @discardableResult func change(_ name: String, _ update: (inout DocumentTable) -> Void) -> Bool {
        var next = table
        update(&next)
        if next == table { return true }
        guard save(next, name) else { return false }
        sync(next)
        return true
    }

    func select(_ cell: DocumentTable.Position, extend: Bool = false, edit: Bool = true, reveal: Bool = false) {
        guard table.contains(cell), editor?.hasMarkedText() != true else { return }
        if !extend { anchor = cell }
        else if anchor == nil { anchor = selected ?? cell }
        selected = cell
        revealRequest = reveal ? cell : nil
        let value = table.rows[cell.row].cells[cell.column]
        editing = edit && !extend && !(value.linkCard == true && value.wholeCellLink != nil)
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

    func openCellMenu(at cell: DocumentTable.Position, linkRange: NSRange? = nil) {
        guard table.contains(cell), editor?.hasMarkedText() != true else { return }
        if selected != cell && range.map({ $0.rows.contains(cell.row) && $0.columns.contains(cell.column) }) != true {
            select(cell, edit: false)
        }
        cellMenu = cell; cellMenuLinkRange = linkRange
    }

    func editLink(at position: DocumentTable.Position, range preferred: NSRange? = nil) {
        guard table.contains(position), editor?.hasMarkedText() != true else { return }
        let cell = table.rows[position.row].cells[position.column]
        let whole = NSRange(location: 0, length: cell.text.utf16.count)
        let range = preferred.flatMap { Range($0, in: cell.text) != nil ? $0 : nil } ?? whole
        let existing = cell.webLinks.first { link in
            range.length == 0 ? (NSLocationInRange(range.location, link.range) || range.location == NSMaxRange(link.range))
                : NSIntersectionRange(link.range, range) == range
        }
        let target = existing?.range ?? range
        editor?.closeSelectionFormatting()
        cellMenu = nil; cellMenuLinkRange = nil
        linkEdit = LinkEdit(position: position, rowID: table.rows[position.row].id, columnID: table.columns[position.column].id,
                            cell: cell, range: target, originalURL: existing?.url)
    }

    func saveLink(_ request: LinkEdit, url: URL, display: String, asCard: Bool) {
        guard matches(request) else { linkEdit = nil; return }
        var cell = request.cell
        guard cell.setLink(url, display: display, at: request.range, asCard: asCard) else { return }
        if replaceLinkCell(request, with: cell), cell.linkCard == true { stopEditing() }
    }

    func removeLink(_ request: LinkEdit) {
        var cell = request.cell
        cell.removeLink(at: request.range)
        _ = replaceLinkCell(request, with: cell)
    }

    func follow(_ url: URL) {
        if let safe = DocumentTable.Cell.explicitURL(url.absoluteString) { openURL(safe) }
    }

    private func matches(_ request: LinkEdit) -> Bool {
        let point = request.position
        return table.contains(point) && table.rows[point.row].id == request.rowID && table.columns[point.column].id == request.columnID
            && table.rows[point.row].cells[point.column] == request.cell
    }

    @discardableResult private func replaceLinkCell(_ request: LinkEdit, with cell: DocumentTable.Cell) -> Bool {
        guard matches(request) else { linkEdit = nil; return false }
        let point = request.position
        let saved = change("编辑链接") { $0.rows[point.row].cells[point.column] = cell }
        if saved { linkEdit = nil }
        return saved
    }

    func clearSelection() {
        editing = false; needsFocus = false; selected = nil; anchor = nil; revealRequest = nil; cellMenu = nil; cellMenuLinkRange = nil; linkEdit = nil; settingsVisible = false
    }

    func moveDown() {
        guard let selected else { return }
        let next = selected.row + 1
        if next == table.rows.count {
            guard next < DocumentTable.rowLimit, change("添加表格行", { $0.insertRow(at: next) }) else { return }
        }
        select(.init(row: next, column: selected.column), reveal: true)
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
        select(.init(row: index / width, column: index % width), reveal: true)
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
    @Namespace private var gridCoordinates

    private enum AxisMenu: Equatable { case row(UUID), column(UUID) }
    private struct StructureDrag { let source: AxisMenu; let target: Int }
    private struct Resize { let index: Int; let start: CGFloat; var width: CGFloat; let widths: [CGFloat] }
    private static let minimumRowHeight: CGFloat = 38
    static let sideGutter: CGFloat = 24
    private static let topGutter: CGFloat = 24
    private static let bottomGutter: CGFloat = 20
    private static let scrollLane: CGFloat = 12
    private static let resizeTarget: CGFloat = 12
    private static let minimumViewport: CGFloat = 12 * minimumRowHeight
    private static let maximumViewport: CGFloat = 576

    @MainActor struct Rows {
        let heights: [CGFloat]
        let cellHeights: [[CGFloat]]
        let viewport: CGFloat
        let contentHeight: CGFloat
        var scrollsVertically: Bool { contentHeight > viewport }
        var height: CGFloat { topGutter + viewport + bottomGutter + scrollLane }
    }

    static func rows(_ table: DocumentTable, widths: [CGFloat]) -> Rows {
        let cellHeights = table.rows.enumerated().map { row, value in
            value.cells.enumerated().map { column, cell in
                if cell.linkCard == true, cell.wholeCellLink != nil { return TableCellTypography.cardRowHeight }
                guard !cell.text.isEmpty else { return TableCellTypography.emptyHeight }
                let header = (row == 0 && table.headerRow) || (column == 0 && table.headerColumn)
                return TableCellTypography.height(cell, width: widths[column], header: header,
                                                  alignment: cell.alignment ?? table.columns[column].alignment)
            }
        }
        let heights = cellHeights.map { max(minimumRowHeight, $0.max() ?? 0) }
        let contentHeight = heights.reduce(0, +)
        return Rows(heights: heights, cellHeights: cellHeights,
                    viewport: min(contentHeight, maximumViewport, max(minimumViewport, heights.max() ?? 0)), contentHeight: contentHeight)
    }

    static func isBlankFooter(_ point: NSPoint, in frame: NSRect, table: DocumentTable) -> Bool {
        guard frame.contains(point), point.y >= frame.maxY - bottomGutter - scrollLane else { return false }
        let overflowing = needsHorizontalScroll(fittedWidths(table, in: frame.width), in: frame.width)
        let top = frame.maxY - bottomGutter - (overflowing ? 0 : scrollLane)
        let addRow = point.y < top + bottomGutter && abs(point.x - frame.midX) <= sideGutter / 2
        return point.y >= top && !addRow
    }

    private static func needsHorizontalScroll(_ widths: [CGFloat], in available: CGFloat) -> Bool {
        widths.reduce(0, +) + 2 * sideGutter > available + 1
    }

    private var table: DocumentTable { session.table }
    private var interactive: Bool { enabled && (hover || session.selected != nil || drag != nil || resize != nil || axisMenu != nil || session.settingsVisible || session.cellMenu != nil) }
    private var hotCell: DocumentTable.Position? { hoveredCell ?? session.selected }

    var body: some View {
        GeometryReader { geometry in
            let snapshot = session.table
            let widths = columnWidths(geometry.size.width, table: snapshot)
            let overflows = Self.needsHorizontalScroll(widths, in: geometry.size.width)
            // Width changes reflow cell text as soon as the resize gesture finishes.
            let rows = session.rowLayout(for: snapshot, widths: Self.fittedWidths(snapshot, in: geometry.size.width))
            let axes: Axis.Set = rows.scrollsVertically ? [.horizontal, .vertical] : .horizontal
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView(axes) { grid(widths, rows: rows, table: snapshot) }
                            .plainScrollBars(axes, horizontalGutter: overflows ? Self.scrollLane : 0)
                            .onChange(of: session.revealRequest) { _, value in
                                guard let value else { return }
                                proxy.scrollTo(value)
                                session.consumeRevealRequest()
                            }
                    }
                    VStack(spacing: 0) {
                        Button { session.settingsVisible = true } label: {
                            Image(systemName: "slider.horizontal.3").font(.system(size: 12))
                                .frame(width: Self.sideGutter, height: Self.topGutter).contentShape(Rectangle())
                        }.buttonStyle(QuietButton(showsPointer: false)).foregroundStyle(Color.sub)
                            .background(TablePointer(cursor: interactive ? .pointingHand : nil, session: session))
                            .help("表格设置").accessibilityLabel("表格设置")
                            .popover(isPresented: Binding(get: { session.settingsVisible }, set: { session.settingsVisible = $0 }), arrowEdge: .top) { settingsMenu }
                            .opacity(interactive ? 1 : 0).allowsHitTesting(interactive).accessibilityHidden(!interactive)
                        edgeAdd(isRow: false).frame(width: Self.sideGutter, height: Self.minimumRowHeight, alignment: .center)
                    }
                }
                edgeAdd(isRow: true)
                    .frame(height: Self.bottomGutter)
                    .padding(.bottom, overflows ? 0 : Self.scrollLane)
            }
        }
        .onHover { inside in hover = inside; if !inside { hoveredCell = nil } }
        .onChange(of: enabled) { _, enabled in if !enabled { session.clearSelection(); axisMenu = nil; resize = nil } }
        .onChange(of: session.cellMenu) { _, _ in cellPanel = .actions }
        .onChange(of: dragging) { _, active in
            if !active { drag = nil; rangeOrigin = nil }
        }

    }

    private func columnWidths(_ available: CGFloat, table: DocumentTable) -> [CGFloat] {
        if let resize, resize.widths.count == table.columns.count {
            return resize.widths.enumerated().map { $0.offset == resize.index ? resize.width : $0.element }
        }
        return Self.fittedWidths(table, in: available)
    }

    static func fittedWidths(_ table: DocumentTable, in available: CGFloat) -> [CGFloat] {
        let fixed = table.columns.reduce(0.0) { $0 + $1.width }
        let flexible = CGFloat(max(1, table.columns.filter { $0.width == 0 }.count))
        let auto = min(720, max(96, floor((available - 2 * Self.sideGutter - fixed) / flexible)))
        return table.columns.map { column in
            column.width > 0 ? column.width : auto
        }
    }

    private func grid(_ widths: [CGFloat], rows: Rows, table: DocumentTable) -> some View {
        let width = widths.reduce(0, +)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.sideGutter)
                ForEach(Array(table.columns.enumerated()), id: \.element.id) { index, column in
                    handle(.column(column.id), index: index, widths: widths, rows: rows, visible: hotCell?.column == index)
                        .frame(width: widths[index], height: Self.topGutter)
                        .onHover { if $0 { noteHover(column: index) } }
                }
            }
            LazyVStack(spacing: 0) {
                ForEach(Array(table.rows.enumerated()), id: \.element.id) { y, row in
                    HStack(spacing: 0) {
                        handle(.row(row.id), index: y, widths: widths, rows: rows, visible: hotCell?.row == y)
                            .frame(width: Self.sideGutter, height: rows.heights[y])
                            .onHover { if $0 { noteHover(row: y) } }
                        HStack(spacing: 0) {
                            ForEach(Array(table.columns.enumerated()), id: \.element.id) { x, _ in
                                // The editor and its text layout stay mounted when the cell gains focus.
                                cell(row.cells[x], at: .init(row: y, column: x), widths: widths, rows: rows, table: table)
                                    .id(DocumentTable.Position(row: y, column: x))
                            }
                        }.background(Color.page)
                        .overlay { if y == 0 { Rectangle().fill(Color.rule).frame(height: 1).frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false) } }
                    }
                }
            }.frame(width: width + Self.sideGutter)
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.sideGutter).allowsHitTesting(false)
                ForEach(Array(table.columns.enumerated()), id: \.element.id) { index, _ in
                    resizeHandle(index, widths: widths)
                        .offset(x: index == widths.count - 1 ? 0 : Self.resizeTarget / 2) // grid: ok center hit area on the column edge
                        .frame(width: widths[index], alignment: .trailing)
                }
            }.padding(.top, Self.topGutter)
        }
        .coordinateSpace(name: gridCoordinates)
    }

    private func cell(_ value: DocumentTable.Cell, at point: DocumentTable.Position, widths: [CGFloat], rows: Rows, table: DocumentTable) -> some View {
        let header = (point.row == 0 && table.headerRow) || (point.column == 0 && table.headerColumn)
        let rowID = table.rows[point.row].id
        let column = table.columns[point.column]
        let alignment = value.alignment ?? column.alignment
        let selected = session.range.map { $0.rows.contains(point.row) && $0.columns.contains(point.column) } ?? false
        let editing = session.editing && session.selected == point
        let fill: Color = value.color.map { Color(rgb: $0).opacity(0.22) }
            ?? (header ? .shell : table.style == .striped && point.row % 2 == 1 ? .shell.opacity(0.55) : .clear)
        let extraInset = table.verticalAlignment == .center
            ? max(0, (rows.heights[point.row] - rows.cellHeights[point.row][point.column]) / 2) : 0
        let cardLink = value.linkCard == true ? value.wholeCellLink : nil
        return TableCellEditor(cell: value, header: header, alignment: alignment,
                               verticalInset: TableCellTypography.inset.height + extraInset,
                               position: point, session: session, onChange: { new in
            session.change("编辑单元格") {
                guard $0.contains(point), $0.rows[point.row].id == rowID,
                      $0.columns[point.column].id == column.id else { return }
                $0.rows[point.row].cells[point.column] = new
            }
        }, move: session.move, exit: session.stopEditing, pasteGrid: session.paste, undo: session.undo)
            .opacity(cardLink != nil ? 0 : 1)
            .allowsHitTesting(cardLink == nil)
            .accessibilityHidden(cardLink != nil)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .frame(width: widths[point.column], height: rows.heights[point.row])
            .overlay {
                if let cardLink {
                    TableLinkCard(title: value.text, url: cardLink.url, alignment: alignment,
                                  pointer: TablePointer(cursor: .pointingHand, session: session),
                                  open: { session.follow(cardLink.url) }, edit: { session.editLink(at: point) })
                        .padding(.horizontal, 4)
                        .frame(maxHeight: .infinity, alignment: table.verticalAlignment == .top ? .top : .center)
                }
            }
            .background {
                Rectangle().fill(fill)
                if selected { Rectangle().fill(editing ? Color.picked.opacity(0.64) : Color.tintBlue.opacity(0.82)) }
            }
            .overlay(alignment: .bottom) { Rectangle().fill(Color.rule).frame(height: 1).allowsHitTesting(false) }
            .overlay(alignment: .leading) {
                Rectangle().fill(Color.rule.opacity(point.column == 0 || table.style == .grid ? 1 : 0.35)).frame(width: 1).allowsHitTesting(false)
            }
            .overlay(alignment: .trailing) {
                if point.column == widths.count - 1 { Rectangle().fill(Color.rule).frame(width: 1).allowsHitTesting(false) }
            }
            .overlay(alignment: .bottom) {
                if interactive {
                    Color.clear.frame(height: 4).contentShape(Rectangle())
                        .background(TablePointer(cursor: .arrow, session: session))
                        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(gridCoordinates))
                            .updating($dragging) { _, active, _ in active = true }
                            .onChanged { drag in
                                if rangeOrigin == nil {
                                    rangeOrigin = point; session.select(point, edit: false)
                                }
                                session.select(position(at: drag.location, widths: widths, rows: rows), extend: true, edit: false)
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
            .popover(isPresented: Binding(get: { session.cellMenu == point || session.linkEdit?.position == point }, set: {
                if !$0 {
                    if session.cellMenu == point { session.cellMenu = nil }
                    if session.linkEdit?.position == point { session.linkEdit = nil }
                }
            }), arrowEdge: .bottom) {
                if let request = session.linkEdit, request.position == point {
                    TableLinkEditor(request: request, apply: { session.saveLink(request, url: $0, display: $1, asCard: $2) },
                                    remove: { session.removeLink(request) }, open: session.follow,
                                    close: { session.linkEdit = nil }).id(request.id)
                } else { cellMenu }
            }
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
                .frame(width: Self.sideGutter, height: Self.bottomGutter).contentShape(Rectangle())
        }.buttonStyle(QuietButton(showsPointer: false)).foregroundStyle(Color.sub)
            .background(TablePointer(cursor: interactive ? .pointingHand : nil, session: session))
            .accessibilityLabel(isRow ? "添加行" : "添加列")
            .disabled(isRow ? table.rows.count >= DocumentTable.rowLimit : table.columns.count >= DocumentTable.columnLimit)
            .opacity(interactive ? 1 : 0).allowsHitTesting(interactive).accessibilityHidden(!interactive)
    }

    private func handle(_ axis: AxisMenu, index: Int, widths: [CGFloat], rows: Rows, visible: Bool) -> some View {
        let label = "第\(index + 1)\(isRow(axis) ? "行" : "列")操作"
        let shown = interactive && (visible || drag?.source == axis || axisMenu == axis)
        return Button { axisMenu = axis } label: {
            Canvas { context, _ in
                for x in [8.0, 12.0] { for y in [6.0, 10.0, 14.0] {
                    context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(.sub))
                } }
            }.frame(width: 20, height: 20)
                .rotationEffect(isRow(axis) ? .zero : .degrees(90)).contentShape(Rectangle())
        }.buttonStyle(QuietButton(showsPointer: false))
            .background(TablePointer(cursor: shown ? (drag?.source == axis ? .closedHand : .openHand) : nil, session: session))
            .help(label + " · 拖动排序").accessibilityLabel(label)
            .simultaneousGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named(gridCoordinates))
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { value in
                    let point = position(at: value.location, widths: widths, rows: rows)
                    drag = StructureDrag(source: axis, target: isRow(axis) ? point.row : point.column)
                }
                .onEnded { value in
                    let point = position(at: value.location, widths: widths, rows: rows)
                    axisMenu = nil; drag = nil
                    reorder(axis, to: isRow(axis) ? point.row : point.column)
                })
            .accessibilityAdjustableAction { direction in
                guard let i = axisIndex(axis, in: table) else { return }
                if direction == .increment { reorder(axis, to: i + 1) }
                if direction == .decrement { reorder(axis, to: i - 1) }
            }
            .popover(isPresented: Binding(get: { axisMenu == axis }, set: { if !$0, axisMenu == axis { axisMenu = nil } }), arrowEdge: isRow(axis) ? .leading : .top) {
                structureMenu(axis)
            }
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(interactive && visible).accessibilityHidden(!interactive || !visible)
    }

    private func resizeHandle(_ index: Int, widths: [CGFloat]) -> some View {
        TablePointer(cursor: .resizeLeftRight, session: session, resize: { delta, finished in
            let state = resize ?? Resize(index: index, start: widths[index], width: widths[index], widths: widths)
            let width = min(720, max(80, state.start + delta))
            if finished {
                resize = nil
                guard abs(delta) >= 2, width != state.start else { return }
                session.change("调整列宽") {
                    // Keep the other edges at their drag-start widths, including automatic columns.
                    for i in $0.columns.indices where state.widths.indices.contains(i) {
                        $0.columns[i].width = i == index ? width : state.widths[i]
                    }
                }
            } else {
                resize = Resize(index: index, start: state.start, width: width, widths: state.widths)
            }
        })
        .frame(width: index == widths.count - 1 ? Self.resizeTarget / 2 : Self.resizeTarget)
        .overlay(alignment: index == widths.count - 1 ? .trailing : .center) {
            if resize?.index == index {
                Rectangle().fill(Color.actionBlue.opacity(0.7)).frame(width: 2).allowsHitTesting(false)
            }
        }
        .accessibilityHidden(true)
    }

    private func structureMenu(_ axis: AxisMenu) -> some View {
        let row = isRow(axis)
        return ActionMenu(width: 180) {
            let snapshot = session.table
            let index = axisIndex(axis, in: snapshot)
            let currentAlignment = row ? nil : index.map { snapshot.columns[$0].alignment }
            menuAction(row ? "上方插入行" : "左侧插入列", row ? "arrow.up" : "arrow.left") { insert(axis, after: false) }.disabled(index == nil)
            menuAction(row ? "下方插入行" : "右侧插入列", row ? "arrow.down" : "arrow.right") { insert(axis, after: true) }.disabled(index == nil)
            if let currentAlignment {
                ActionMenuDivider()
                HStack(spacing: 4) {
                    Text("对齐").font(.system(size: 12)).foregroundStyle(Color.sub)
                    Spacer(minLength: 4)
                    ForEach(DocumentTable.Alignment.allCases, id: \.self) { alignment in
                        let active = currentAlignment == alignment
                        Button {
                            axisMenu = nil
                            session.change("列对齐") {
                                guard let index = axisIndex(axis, in: $0) else { return }
                                $0.columns[index].alignment = alignment
                            }
                        } label: {
                            Image(systemName: alignment.icon).font(.system(size: 12))
                                .frame(width: 28, height: 28).contentShape(Rectangle())
                        }.buttonStyle(QuietButton(fill: active ? .picked : .clear))
                            .help(alignment.label).accessibilityLabel(alignment.label)
                            .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }.padding(.horizontal, 8).frame(height: 36)
            }
            ActionMenuDivider()
            menuAction(row ? "删除行" : "删除列", "trash", destructive: true) { remove(axis) }.disabled(index == nil || (row ? snapshot.rows.count == 1 : snapshot.columns.count == 1))
        }
    }

    var settingsMenu: some View {
        ActionMenu(width: 216) {
            ForEach(DocumentTable.Style.allCases, id: \.self) { style in
                menuAction(style.label, "tablecells", selected: table.style == style) { session.change("表格样式") { $0.style = style } }
            }
            ActionMenuDivider()
            menuAction("垂直居中", "align.vertical.center", selected: table.verticalAlignment == .center) {
                session.change("表格垂直对齐") { $0.verticalAlignment = .center }
            }
            menuAction("顶部对齐", "align.vertical.top", selected: table.verticalAlignment == .top) {
                session.change("表格垂直对齐") { $0.verticalAlignment = .top }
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
                if let point = session.cellMenu, session.table.contains(point) {
                    let cell = session.table.rows[point.row].cells[point.column]
                    Button { session.editLink(at: point, range: session.cellMenuLinkRange) } label: {
                        ActionMenuRow(title: cell.webLinks.isEmpty ? "添加链接" : "编辑链接", icon: "link")
                    }.buttonStyle(QuietButton())
                }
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
    // A closing menu may still receive an update after positions have shifted.
    private func axisIndex(_ axis: AxisMenu, in table: DocumentTable) -> Int? {
        switch axis {
        case .row(let id): table.rows.firstIndex { $0.id == id }
        case .column(let id): table.columns.firstIndex { $0.id == id }
        }
    }
    private func remove(_ axis: AxisMenu) {
        let row = isRow(axis)
        guard let index = axisIndex(axis, in: table), (row ? table.rows.count : table.columns.count) > 1 else { return }
        session.clearSelection()
        session.change(row ? "删除表格行" : "删除表格列") {
            if row { $0.removeRow(at: index) } else { $0.removeColumn(at: index) }
        }
    }
    private func insert(_ axis: AxisMenu, after: Bool) {
        session.clearSelection()
        session.change(isRow(axis) ? "添加表格行" : "添加表格列") {
            guard let anchor = axisIndex(axis, in: $0) else { return }
            let index = anchor + (after ? 1 : 0)
            if isRow(axis) { $0.insertRow(at: index) } else { $0.insertColumn(at: index) }
        }
    }
    private func reorder(_ axis: AxisMenu, to: Int) {
        guard let index = axisIndex(axis, in: table), index != to,
              (isRow(axis) ? table.rows.indices : table.columns.indices).contains(to) else { return }
        session.clearSelection()
        session.change(isRow(axis) ? "移动表格行" : "移动表格列") {
            if isRow(axis) { $0.moveRow(from: index, to: to) } else { $0.moveColumn(from: index, to: to) }
        }
    }
    private func position(at point: CGPoint, widths: [CGFloat], rows: Rows) -> DocumentTable.Position {
        var rowEdge = Self.topGutter
        let row = rows.heights.firstIndex { height in rowEdge += height; return point.y < rowEdge } ?? (rows.heights.count - 1)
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
