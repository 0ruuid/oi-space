import AppKit
import SwiftUI
import OiSpaceKit

@MainActor @Observable final class TableInteraction {
    var table: DocumentTable
    var selected: DocumentTable.Position?
    var anchor: DocumentTable.Position?
    var editing = false
    @ObservationIgnored var needsFocus = false
    @ObservationIgnored weak var editor: TableCellText?
    @ObservationIgnored var save: (DocumentTable, String) -> Bool = { _, _ in false }
    @ObservationIgnored var exit: () -> Void = {}
    @ObservationIgnored var undo: (Bool) -> Void = { _ in }
    @ObservationIgnored var focusBlock: () -> Void = {}

    init(_ table: DocumentTable) { self.table = table }

    func sync(_ value: DocumentTable) {
        if table != value { table = value }
        if let selected, !value.contains(selected) { clearSelection() }
        if let anchor, !value.contains(anchor) { self.anchor = selected }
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
        if !editing { focusBlock() }
    }

    func clearSelection() { editing = false; needsFocus = false; selected = nil; anchor = nil }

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
    @State private var resizeBase: CGFloat?
    @State private var resizing: (id: UUID, width: CGFloat)?
    @State private var columnDrag: (from: Int, to: Int)?
    @State private var rowDrag: (from: Int, to: Int)?
    @GestureState private var draggingRange = false
    @State private var selectionStart: DocumentTable.Position?
    @State private var addLink = false
    @State private var link = ""
    @State private var showColors = false
    @Namespace private var gridCoordinates

    private static let rowHeight: CGFloat = 44
    private static let grip: CGFloat = 24
    private static let headerHeight: CGFloat = 24
    private static let controls: CGFloat = 32
    static let visibleRows = 10
    static func height(_ table: DocumentTable) -> CGFloat {
        controls + headerHeight + CGFloat(min(visibleRows, table.rows.count)) * rowHeight + grip + 4
    }

    private var table: DocumentTable { session.table }
    private var toolsVisible: Bool { enabled && (hover || session.selected != nil || resizing != nil) }

    var body: some View {
        GeometryReader { geometry in
            let widths = columnWidths(geometry.size.width)
            VStack(spacing: 0) {
                toolbar.opacity(toolsVisible ? 1 : 0).allowsHitTesting(toolsVisible).accessibilityHidden(!toolsVisible)
                ScrollViewReader { proxy in
                    ScrollView(table.rows.count > Self.visibleRows ? [.horizontal, .vertical] : .horizontal) {
                        tableGrid(widths)
                    }.plainScrollBars(table.rows.count > Self.visibleRows ? [.horizontal, .vertical] : .horizontal)
                        .onChange(of: session.selected) { _, value in
                            if session.editing, let value { proxy.scrollTo(value) }
                        }
                }
            }
        }.onHover { hover = $0 }
            .onChange(of: enabled) { _, enabled in if !enabled { session.clearSelection() } }
            .onChange(of: draggingRange) { _, dragging in if !dragging { selectionStart = nil } }
            .alert("单元格链接", isPresented: $addLink) {
                TextField("网址", text: $link)
                Button("取消", role: .cancel) {}
                Button("应用") { format(.link(DocumentEmbed.webURL(link))) }
                    .disabled(!link.isEmpty && DocumentEmbed.webURL(link) == nil)
            }
    }

    private func columnWidths(_ available: CGFloat) -> [CGFloat] {
        let fixed = table.columns.filter { $0.width > 0 }.reduce(0.0) { $0 + $1.width }
        let flexible = CGFloat(max(1, table.columns.filter { $0.width == 0 }.count))
        let auto = max(100, floor((available - 2 * Self.grip - fixed) / flexible))
        return table.columns.map { column in
            if let resizing, resizing.id == column.id { return resizing.width }
            return column.width > 0 ? column.width : auto
        }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            if session.selected != nil {
                IconButton(icon: "bold", label: "粗体") { format(.bold) }
                IconButton(icon: "chevron.left.forwardslash.chevron.right", label: "行内代码") { format(.code) }
                IconButton(icon: "link", label: "链接") { link = ""; addLink = true }
                Menu {
                    ForEach(DocumentTable.Alignment.allCases, id: \.self) { alignment in
                        Button(alignment.label) { session.updateCells("单元格对齐") { $0.alignment = alignment } }
                    }
                    Button("使用列对齐") { session.updateCells("单元格对齐") { $0.alignment = nil } }
                } label: { Image(systemName: "text.alignleft").accessibilityLabel("单元格对齐") }
                    .menuStyle(.borderlessButton).tint(Color.sub).fixedSize()
                IconButton(icon: "paintpalette", label: "单元格底色") { showColors.toggle() }
                    .popover(isPresented: $showColors, arrowEdge: .bottom) {
                        ColorPalette(title: "单元格底色", current: selectedColor, fallback: .shell) { color in
                            session.updateCells("单元格底色") { $0.color = color }; showColors = false
                        }
                    }
            }
            Menu {
                ForEach(DocumentTable.Style.allCases, id: \.self) { style in
                    Button { session.change("表格样式") { $0.style = style } } label: {
                        Label(style.label, systemImage: table.style == style ? "checkmark" : "tablecells")
                    }
                }
                Divider()
                Toggle("首行表头", isOn: setting(\.headerRow, "首行表头"))
                Toggle("首列表头", isOn: setting(\.headerColumn, "首列表头"))
                Toggle("宽表", isOn: setting(\.wide, "表格宽度"))
                Button("重置列宽") { session.change("重置列宽") { for i in $0.columns.indices { $0.columns[i].width = 0 } } }
                Divider()
                Button("复制所选单元格", action: session.copy).disabled(session.selected == nil)
                Button("粘贴单元格", action: pasteSelection)
                Button("清空所选内容") { session.updateCells("清空单元格") { $0.text = ""; $0.runs = [] } }.disabled(session.selected == nil)
            } label: { Image(systemName: "slider.horizontal.3").accessibilityLabel("表格设置") }
                .menuStyle(.borderlessButton).tint(Color.sub).fixedSize()
        }.padding(.trailing, 4).frame(height: Self.controls)
    }

    private var selectedColor: UInt32? {
        guard let selected = session.selected, table.contains(selected) else { return nil }
        return table.rows[selected.row].cells[selected.column].color
    }

    private func setting(_ key: WritableKeyPath<DocumentTable, Bool>, _ name: String) -> Binding<Bool> {
        Binding(get: { table[keyPath: key] }, set: { value in session.change(name) { $0[keyPath: key] = value } })
    }
    private func format(_ style: DocumentTable.Cell.Format) {
        if session.editing, let editor = session.editor { editor.apply(style) }
        else { session.updateCells("单元格格式") { $0.format(style, at: NSRange(location: 0, length: $0.text.utf16.count)) } }
    }
    private func pasteSelection() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        _ = session.paste(DocumentTable.spreadsheetCells(text) ?? [[text]])
    }

    private func tableGrid(_ widths: [CGFloat]) -> some View {
        let width = widths.reduce(0, +)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.grip, height: Self.headerHeight)
                ForEach(Array(table.columns.enumerated()), id: \.element.id) { i, column in
                    columnHandle(i, widths: widths).frame(width: widths[i], height: Self.headerHeight)
                }
            }.opacity(toolsVisible ? 1 : 0).allowsHitTesting(toolsVisible).accessibilityHidden(!toolsVisible)
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(table.rows.enumerated()), id: \.element.id) { i, _ in rowHandle(i) }
                }.frame(width: Self.grip).opacity(toolsVisible ? 1 : 0).allowsHitTesting(toolsVisible).accessibilityHidden(!toolsVisible)
                VStack(spacing: 0) {
                    ForEach(Array(table.rows.enumerated()), id: \.element.id) { y, row in
                        HStack(spacing: 0) {
                            ForEach(Array(table.columns.enumerated()), id: \.element.id) { x, column in
                                cell(row.cells[x], at: .init(row: y, column: x), widths: widths)
                                    .id(DocumentTable.Position(row: y, column: x))
                            }
                        }
                    }
                }.clipShape(RoundedRectangle(cornerRadius: Corners.control))
                    .overlay { RoundedRectangle(cornerRadius: Corners.control).strokeBorder(Color.rule).allowsHitTesting(false) }
                Button { session.change("添加表格列") { $0.insertColumn(at: $0.columns.count) } } label: {
                    Image(systemName: "plus").frame(width: Self.grip, height: Self.rowHeight).contentShape(Rectangle())
                }.buttonStyle(QuietButton()).foregroundStyle(Color.sub).accessibilityLabel("添加列")
                    .disabled(table.columns.count >= DocumentTable.columnLimit)
                    .opacity(toolsVisible ? 1 : 0).allowsHitTesting(toolsVisible).accessibilityHidden(!toolsVisible)
            }
            Button { session.change("添加表格行") { $0.insertRow(at: $0.rows.count) } } label: {
                Image(systemName: "plus").frame(width: width, height: Self.grip).contentShape(Rectangle())
            }.buttonStyle(QuietButton()).foregroundStyle(Color.sub).accessibilityLabel("添加行")
                .padding(.leading, Self.grip).disabled(table.rows.count >= DocumentTable.rowLimit)
                .opacity(toolsVisible ? 1 : 0).allowsHitTesting(toolsVisible).accessibilityHidden(!toolsVisible)
        }.coordinateSpace(name: gridCoordinates).padding(.bottom, 4)
    }

    private func cell(_ value: DocumentTable.Cell, at position: DocumentTable.Position, widths: [CGFloat]) -> some View {
        let header = (position.row == 0 && table.headerRow) || (position.column == 0 && table.headerColumn)
        let alignment = value.alignment ?? table.columns[position.column].alignment
        let highlighted = session.range.map { $0.rows.contains(position.row) && $0.columns.contains(position.column) } ?? false
        return ZStack(alignment: .top) {
            if session.editing && session.selected == position {
                TableCellEditor(cell: value, header: header, alignment: alignment, position: position, session: session, onChange: { new in
                    session.change("编辑单元格") { if $0.contains(position) { $0.rows[position.row].cells[position.column] = new } }
                }, move: session.move, exit: session.exit, pasteGrid: session.paste, undo: session.undo)
            } else {
                Button {
                    session.select(position, extend: NSEvent.modifierFlags.contains(.shift))
                } label: {
                    Text(AttributedString(TableCellTypography.attributed(value, header: header, alignment: alignment)))
                        .font(.system(size: 13, weight: header ? .semibold : .regular)).lineLimit(2)
                        .multilineTextAlignment(alignment.text)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment.frame)
                        .padding(.horizontal, 8).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("第\(position.row + 1)行第\(position.column + 1)列")
                    .accessibilityValue(value.text)
                    .accessibilityAddTraits(highlighted ? .isSelected : [])
            }
            if toolsVisible {
                // Only the cell edge starts a cell-range drag. The text body keeps native text selection.
                Color.clear.frame(height: 4).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(gridCoordinates))
                        .updating($draggingRange) { _, active, _ in active = true }
                        .onChanged { drag in
                            if selectionStart == nil { selectionStart = position; session.select(position, edit: false) }
                            if let end = hitCell(drag.location, widths: widths) { session.select(end, extend: true, edit: false) }
                        }.onEnded { _ in selectionStart = nil })
                    .accessibilityHidden(true)
            }
        }.frame(width: widths[position.column], height: Self.rowHeight)
            .background {
                Rectangle().fill(value.color.map { Color(rgb: $0).opacity(0.22) }
                    ?? (header ? .picked : table.style == .striped && position.row % 2 == 1 ? .shell : .page))
            }
            .overlay { if highlighted { Color.tintBlue.opacity(0.38).allowsHitTesting(false) } }
            .overlay(alignment: .bottom) { Rectangle().fill(Color.rule).frame(height: 1).allowsHitTesting(false) }
            .overlay(alignment: .trailing) {
                if table.style == .grid || (table.headerColumn && position.column == 0) {
                    Rectangle().fill(Color.rule).frame(width: 1).allowsHitTesting(false)
                }
            }
            .overlay { if highlighted { Rectangle().strokeBorder(Color.actionBlue.opacity(0.7)).allowsHitTesting(false) } }
    }

    // Supply the exact widths of the row being drawn, including temporary resize feedback.
    private func hitCell(_ point: CGPoint, widths: [CGFloat]) -> DocumentTable.Position? {
        guard !widths.isEmpty, !table.rows.isEmpty else { return nil }
        let y = min(table.rows.count - 1, max(0, Int((point.y - Self.headerHeight) / Self.rowHeight)))
        return .init(row: y, column: columnAt(point.x, widths: widths))
    }
    private func columnAt(_ x: CGFloat, widths: [CGFloat]) -> Int {
        var end = Self.grip
        for (index, width) in widths.enumerated() { end += width; if x < end { return index } }
        return max(0, widths.count - 1)
    }

    private func columnHandle(_ index: Int, widths: [CGFloat]) -> some View {
        let column = table.columns[index]
        return HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal").frame(width: 24, height: 24).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(gridCoordinates))
                    .onChanged { columnDrag = (index, columnAt($0.location.x, widths: widths)) }
                    .onEnded {
                        let destination = columnAt($0.location.x, widths: widths)
                        columnDrag = nil; session.clearSelection()
                        session.change("移动表格列") { $0.moveColumn(from: index, to: destination) }
                    })
                .pointingCursor().help("拖动列排序")
                .accessibilityLabel("第\(index + 1)列，拖动排序")
                .accessibilityAdjustableAction { direction in
                    if direction == .increment || direction == .decrement {
                        session.clearSelection()
                        session.change("移动表格列") { $0.moveColumn(from: index, to: index + (direction == .increment ? 1 : -1)) }
                    }
                }
            Menu {
                Button("左侧插入列") { session.clearSelection(); session.change("添加表格列") { $0.insertColumn(at: index) } }
                Button("右侧插入列") { session.clearSelection(); session.change("添加表格列") { $0.insertColumn(at: index + 1) } }
                Menu("列对齐") {
                    ForEach(DocumentTable.Alignment.allCases, id: \.self) { alignment in
                        Button(alignment.label) { session.change("列对齐") { $0.columns[index].alignment = alignment } }
                    }
                }
                Button("删除列", role: .destructive) { session.clearSelection(); session.change("删除表格列") { $0.removeColumn(at: index) } }.disabled(table.columns.count == 1)
            } label: { Text("\(index + 1)").font(.system(size: 11).monospacedDigit()).accessibilityLabel("第\(index + 1)列操作") }
                .menuStyle(.borderlessButton).tint(Color.sub).fixedSize()
            Spacer(minLength: 0)
            Image(systemName: "arrow.left.and.right").font(.system(size: 9))
                .frame(width: 20, height: 24).contentShape(Rectangle()).help("拖动调整列宽")
                .onContinuousHover { phase in
                    if case .active = phase { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
                }
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { drag in
                        let base = resizeBase ?? widths[index]
                        resizeBase = base; resizing = (column.id, min(720, max(80, base + drag.translation.width)))
                    }.onEnded { _ in
                        if let resizing { session.change("调整列宽") { $0.columns[index].width = resizing.width } }
                        resizeBase = nil; resizing = nil
                    })
        }.padding(.horizontal, 4).foregroundStyle(Color.sub)
            .background(columnDrag?.to == index ? Color.tintBlue : .clear, in: RoundedRectangle(cornerRadius: Corners.control))
    }

    private func rowHandle(_ index: Int) -> some View {
        Image(systemName: "line.3.horizontal").font(.system(size: 10)).foregroundStyle(Color.sub)
            .frame(width: Self.grip, height: Self.rowHeight).contentShape(Rectangle())
            .background(rowDrag?.to == index ? Color.tintBlue : .clear, in: RoundedRectangle(cornerRadius: Corners.control))
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(gridCoordinates))
                .onChanged { rowDrag = (index, rowAt($0.location.y)) }
                .onEnded { drag in
                    rowDrag = nil; session.clearSelection()
                    session.change("移动表格行") { $0.moveRow(from: index, to: rowAt(drag.location.y)) }
                })
            .pointingCursor().help("拖动行排序").accessibilityLabel("第\(index + 1)行，拖动排序")
            .accessibilityAdjustableAction { direction in
                if direction == .increment || direction == .decrement {
                    session.clearSelection()
                    session.change("移动表格行") { $0.moveRow(from: index, to: index + (direction == .increment ? 1 : -1)) }
                }
            }
            .contextMenu {
                Button("上方插入行") { session.clearSelection(); session.change("添加表格行") { $0.insertRow(at: index) } }
                Button("下方插入行") { session.clearSelection(); session.change("添加表格行") { $0.insertRow(at: index + 1) } }
                Button("删除行", role: .destructive) { session.clearSelection(); session.change("删除表格行") { $0.removeRow(at: index) } }.disabled(table.rows.count == 1)
            }
    }
    private func rowAt(_ y: CGFloat) -> Int { min(table.rows.count - 1, max(0, Int((y - Self.headerHeight) / Self.rowHeight))) }
}

private extension DocumentTable.Style {
    var label: String { switch self { case .simple: "简洁"; case .grid: "网格"; case .striped: "隔行底色" } }
}
private extension DocumentTable.Alignment {
    var label: String { switch self { case .leading: "左对齐"; case .center: "居中"; case .trailing: "右对齐" } }
    var text: TextAlignment { switch self { case .leading: .leading; case .center: .center; case .trailing: .trailing } }
    var frame: Alignment { switch self { case .leading: .leading; case .center: .center; case .trailing: .trailing } }
}
