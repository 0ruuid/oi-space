import AppKit
import SwiftUI
import OiSpaceKit

@MainActor enum TableCellTypography {
    static let inset = NSSize(width: 10, height: 8) // grid: ok cell text insets
    static let baseSize: CGFloat = 14
    static let cardRowHeight: CGFloat = 38
    static let emptyHeight = height(.init(" "), width: 96, header: false, alignment: .leading)

    static func height(_ cell: DocumentTable.Cell, width: CGFloat, header: Bool, alignment: DocumentTable.Alignment) -> CGFloat {
        let storage = NSTextStorage(attributedString: attributed(cell, header: header, alignment: alignment))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: max(1, width - inset.width * 2), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
        return ceil(max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY) + inset.height * 2)
    }

    static func attributed(_ cell: DocumentTable.Cell, header: Bool, alignment: DocumentTable.Alignment) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.alignment = switch alignment { case .leading: .left; case .center: .center; case .trailing: .right }
        let value = NSMutableAttributedString(string: cell.text, attributes: [
            .font: NSFont.systemFont(ofSize: baseSize, weight: header ? .semibold : .regular),
            .foregroundColor: NSColor(Color.ink), .paragraphStyle: paragraph
        ])
        for run in cell.runs where run.start >= 0 && run.start < value.length && run.length > 0 {
            let range = NSRange(location: run.start, length: min(value.length - run.start, run.length))
            let weight: NSFont.Weight = run.bold || header ? .semibold : .regular
            let size = run.fontSize.map { CGFloat(min(32, max(10, $0))) } ?? (run.code ? baseSize - 1 : baseSize)
            let face = run.code ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
            value.addAttribute(.font, value: run.italic == true ? NSFontManager.shared.convert(face, toHaveTrait: .italicFontMask) : face, range: range)
            if run.code { value.addAttributes([.inlineCodeChip: true, .foregroundColor: NSColor(Color.codeLiteral)], range: range) }

            if run.underline == true { value.addAttribute(.underlineStyle, value: 1, range: range) }
            if run.strike == true { value.addAttribute(.strikethroughStyle, value: 1, range: range) }
            if let color = run.textColor { value.addAttribute(.foregroundColor, value: NSColor(Color(rgb: color)), range: range) }
            if let color = run.highlight { value.addAttribute(run.code ? .inlineCodeTint : .backgroundColor, value: NSColor(Color(rgb: color).opacity(0.26)), range: range) }
        }
        for link in cell.webLinks {
            value.addAttributes([.link: link.url, .underlineStyle: 1, .foregroundColor: NSColor(Color.actionBlue)], range: link.range)
        }
        if cell.runs.contains(where: \.code) { value.spaceInlineCode(in: NSRange(location: 0, length: value.length)) }
        return value
    }
}

struct TableCellEditor: NSViewRepresentable {
    let cell: DocumentTable.Cell
    let header: Bool
    let alignment: DocumentTable.Alignment
    let verticalInset: CGFloat
    let position: DocumentTable.Position
    let session: TableInteraction
    let onChange: (DocumentTable.Cell) -> Bool
    let move: (Int) -> Void
    let exit: () -> Void
    let pasteGrid: ([[String]]) -> Bool
    let undo: (Bool) -> Void
    @Environment(\.isEnabled) private var enabled

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        let layout = InlineCodeLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        let editor = TableCellText(frame: .zero, textContainer: container)
        editor.cellStorage.addLayoutManager(layout)
        session.register(editor)
        scroll.hasHorizontalScroller = false; scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .none; scroll.verticalScrollElasticity = .none
        editor.delegate = editor
        editor.isRichText = false; editor.allowsUndo = false
        editor.drawsBackground = false; editor.focusRingType = .none
        editor.linkTextAttributes = [.foregroundColor: NSColor(Color.actionBlue), .underlineStyle: 1]
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = NSSize(width: TableCellTypography.inset.width, height: verticalInset)
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.enabledTextCheckingTypes = 0
        editor.isGrammarCheckingEnabled = false
        editor.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? TableCellText else { return }
        view.input = self
        let editable = enabled && !(cell.linkCard == true && cell.wholeCellLink != nil)
        view.isEditable = editable; view.isSelectable = editable
        if !editable { view.closeSelectionFormatting() }
        view.setAccessibilityIdentifier("table-cell")
        view.setAccessibilityLabel("第\(position.row + 1)行第\(position.column + 1)列")
        view.refresh()
        if view.textContainerInset.height != verticalInset {
            view.textContainerInset = NSSize(width: TableCellTypography.inset.width, height: verticalInset)
        }
        if editable { view.focusIfRequested() }
        else if view.window?.firstResponder === view { view.window?.makeFirstResponder(nil) }
    }
}

final class TableCellText: NSTextView, NSTextViewDelegate {
    let cellStorage = NSTextStorage()
    var input: TableCellEditor?
    private var rendered: DocumentTable.Cell?
    private var savedHeader: Bool?
    private var savedAlignment: DocumentTable.Alignment?
    private var needsPaint = false
    private var editingMarkedText = false
    private var keyStartedMarked = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { closeSelectionFormatting() }
        focusIfRequested()
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { closeSelectionFormatting() }
        return result
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsPaint = true; refresh() }

    func focusIfRequested() {
        guard isEditable, let input, input.session.needsFocus, input.session.selected == input.position,
              let window else { return }
        guard window.makeFirstResponder(self) else { return }
        input.session.needsFocus = false
        setSelectedRange(NSRange(location: string.utf16.count, length: 0))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Leave the range-selection strip and the resize boundary to their own controls.
    var textCursorRegion: NSRect { bounds.insetBy(dx: 8, dy: 4).intersection(visibleRect) }

    override func resetCursorRects() {
        if isEditable, !textCursorRegion.isEmpty { addCursorRect(textCursorRegion, cursor: .iBeam) }
    }

    override func cursorUpdate(with event: NSEvent) {
        guard isEditable, let input else { return }
        input.session.pointer(at: event.locationInWindow).set()
    }

    func link(at point: NSPoint) -> (url: URL, range: NSRange)? {
        guard isEditable, !hasMarkedText(), visibleRect.contains(point),
              let storage = textStorage, storage.length > 0, let layoutManager, let textContainer else { return nil }
        let origin = textContainerOrigin
        let position = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layoutManager.glyphIndex(for: position, in: textContainer)
        guard glyph < layoutManager.numberOfGlyphs,
              layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(position) else { return nil }
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        var range = NSRange()
        guard index < storage.length, let url = storage.attribute(.link, at: index, effectiveRange: &range) as? URL else { return nil }
        return (url, range)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let url = link as? URL { input?.session.follow(url) }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        guard isEditable, let input else { return }
        if event.modifierFlags.contains(.shift), let anchor = input.session.anchor, anchor != input.position {
            input.session.select(input.position, extend: true, edit: false)
            return
        }
        if event.clickCount == 1, event.modifierFlags.intersection([.shift, .option, .control]).isEmpty,
           let link = link(at: convert(event.locationInWindow, from: nil)) {
            closeSelectionFormatting(); input.session.follow(link.url); return
        }
        if window?.firstResponder === self { input.session.beginEditing(input.position) }
        // AppKit places the caret at the click and tracks text selection without swapping views.
        closeSelectionFormatting()
        super.mouseDown(with: event)
        showSelectionFormatting()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard isEditable, let input else { return nil }
        if hasMarkedText() { return super.menu(for: event) }
        closeSelectionFormatting()
        let target = link(at: convert(event.locationInWindow, from: nil))?.range
        let selection = selectedRange()
        input.session.openCellMenu(at: input.position, linkRange: target ?? (selection.length > 0 ? selection : nil))
        return nil
    }

    func textView(_ textView: NSTextView, shouldSetSpellingState value: Int, range affectedCharRange: NSRange) -> Int { 0 }

    override func scrollWheel(with event: NSEvent) {
        closeSelectionFormatting()
        // A wheel over a cell should still move the table/document, not an inner editor.
        enclosingScrollView?.superview?.scrollWheel(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result, let input {
            input.session.editor = self
            let cell = input.position
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window?.firstResponder === self, let input = self.input,
                      input.position == cell, !input.session.needsFocus else { return }
                input.session.beginEditing(cell)
            }
        }
        return result
    }

    func refresh() {
        guard let input, !hasMarkedText(), !editingMarkedText else { return }
        let value = input.cell
        guard needsPaint || value != rendered || input.header != savedHeader || input.alignment != savedAlignment else { return }
        paint(value, input: input)
    }

    private func paint(_ cell: DocumentTable.Cell, input: TableCellEditor) {
        let selection = selectedRange()
        let current = TableCellTypography.attributed(cell, header: input.header, alignment: input.alignment)
        font = .systemFont(ofSize: TableCellTypography.baseSize, weight: input.header ? .semibold : .regular)
        alignment = switch input.alignment { case .leading: .left; case .center: .center; case .trailing: .right }
        let location = min(selection.location, current.length)
        let ink = NSColor(Color.ink)
        textColor = ink
        textStorage?.setAttributedString(current)
        if current.length > 0 {
            layoutManager?.removeTemporaryAttribute(.spellingState, forCharacterRange: NSRange(location: 0, length: current.length))
        }
        setSelectedRange(NSRange(location: location, length: min(selection.length, current.length - location)))
        var defaults = TableCellTypography.attributed(.init(" "), header: input.header, alignment: input.alignment).attributes(at: 0, effectiveRange: nil)
        if current.length > 0 { defaults = current.attributes(at: max(0, min(location - 1, current.length - 1)), effectiveRange: nil) }
        defaults.removeValue(forKey: .link)
        typingAttributes = defaults
        insertionPointColor = ink
        selectedTextAttributes = [.backgroundColor: NSColor(Color.tintBlue), .foregroundColor: ink]
        rendered = cell; savedHeader = input.header; savedAlignment = input.alignment; needsPaint = false
    }

    func textDidChange(_ notification: Notification) { commit() }
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        closeSelectionFormatting()
        editingMarkedText = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        editingMarkedText = false
    }
    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        commit()
    }
    override func unmarkText() { super.unmarkText(); commit() }

    private func commit() {
        guard let input, !hasMarkedText(), !editingMarkedText, let old = rendered, old.text != string else { return }
        var next = old
        next.replaceText(string)
        if input.onChange(next) { paint(next, input: input) }
        else { paint(old, input: input) }
    }

    override func keyDown(with event: NSEvent) {
        let closedOnEscape = event.keyCode == 53 && selectionPanel != nil
        closeSelectionFormatting()
        if closedOnEscape { return }
        keyStartedMarked = hasMarkedText()
        defer { keyStartedMarked = false }
        super.keyDown(with: event)
        if event.modifierFlags.contains(.shift), (123...126).contains(event.keyCode) { showSelectionFormatting() }
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !hasMarkedText(), !keyStartedMarked, let input else { return false }
        switch selector {
        case #selector(insertTab(_:)): input.move(1)
        case #selector(insertBacktab(_:)): input.move(-1)
        case #selector(insertNewline(_:)): input.session.moveDown()
        case #selector(insertNewlineIgnoringFieldEditor(_:)), #selector(insertLineBreak(_:)):
            insertText("\n", replacementRange: selectedRange())
        case #selector(cancelOperation(_:)): input.exit()
        default: return false
        }
        return true
    }

    override func paste(_ sender: Any?) {
        if let text = NSPasteboard.general.string(forType: .string), insertPastedText(text) { return }
        super.paste(sender)
    }

    @discardableResult func insertPastedText(_ text: String) -> Bool {
        guard !hasMarkedText(), let input else { return false }
        if let url = DocumentTable.Cell.explicitURL(text), var cell = rendered {
            let selection = selectedRange()
            let label = (cell.text as NSString).substring(with: selection).trimmingCharacters(in: .whitespacesAndNewlines)
            guard cell.setLink(url, display: label, at: selection, asCard: false) else { return false }
            closeSelectionFormatting()
            if input.onChange(cell) {
                paint(cell, input: input)
                let caret = selection.location + (label.isEmpty ? url.absoluteString : label).utf16.count
                setSelectedRange(NSRange(location: min(caret, string.utf16.count), length: 0))
            }
            return true
        }
        guard let cells = DocumentTable.spreadsheetCells(text) else { return false }
        _ = input.pasteGrid(cells)
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, !hasMarkedText(), event.modifierFlags.contains(.command), let input {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "z": input.undo(event.modifierFlags.contains(.shift)); return true
            case "a": selectAll(nil); showSelectionFormatting(); return true
            case "b": apply(.bold); return true
            case "i": apply(.italic); return true
            case "u": apply(.underline); return true
            case "e": apply(.code); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    private enum SelectionPage { case tools, textColor, highlight, size }
    private var selectionPage: SelectionPage = .tools
    private var selectionPanel: NSPanel?

    func closeSelectionFormatting() {
        if let selectionPanel {
            selectionPanel.parent?.removeChildWindow(selectionPanel)
            selectionPanel.orderOut(nil)
        }
        selectionPanel = nil; selectionPage = .tools
    }

    func showSelectionFormatting() {
        let range = selectedRange()
        guard let window, window.firstResponder === self, input?.session.cellMenu == nil,
              isEditable, range.length > 0, !hasMarkedText() else { closeSelectionFormatting(); return }
        let panel = selectionPanel ?? makeEditorPanel(in: window)
        selectionPanel = panel
        panel.appearance = effectiveAppearance
        let content: AnyView
        switch selectionPage {
        case .tools:
            content = AnyView(TableSelectionTools(apply: { [weak self] in self?.apply($0) }, more: { [weak self] page in
                self?.selectionPage = page; self?.showSelectionFormatting()
            }, editLink: { [weak self] in
                guard let self, let input = self.input else { return }
                input.session.editLink(at: input.position, range: self.selectedRange())
            }))
        case .size:
            content = AnyView(ActionMenu(heading: "字号", width: 128) {
                Button { [weak self] in self?.apply(.fontSize(nil)) } label: {
                    ActionMenuRow(title: "默认", icon: "arrow.counterclockwise")
                }.buttonStyle(QuietButton())
                ForEach([11, 13, 15, 17, 20, 24], id: \.self) { size in
                    Button { [weak self] in self?.apply(.fontSize(size)) } label: {
                        ActionMenuRow(title: "\(size) pt", icon: "textformat")
                    }.buttonStyle(QuietButton())
                }
            }.clipShape(RoundedRectangle(cornerRadius: Corners.popover)))
        case .textColor, .highlight:
            let highlight = selectionPage == .highlight
            content = AnyView(InlineColorChoices(title: highlight ? "高亮颜色" : "文字颜色") { [weak self] rgb in
                self?.apply(highlight ? .highlight(rgb) : .textColor(rgb))
            })

        }
        installSelectionPanel(panel, content: content, anchor: firstRect(forCharacterRange: range, actualRange: nil), in: window)
    }

    private struct TableSelectionTools: View {
        let apply: (DocumentTable.Cell.Format) -> Void
        let more: (SelectionPage) -> Void
        let editLink: () -> Void
        var body: some View {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    InlineStyleButton(glyph: "Aa", label: "字号") { more(.size) }
                    IconButton(icon: "bold", label: "粗体 ⌘B") { apply(.bold) }
                    IconButton(icon: "italic", label: "斜体 ⌘I") { apply(.italic) }
                    IconButton(icon: "underline", label: "下划线 ⌘U") { apply(.underline) }
                    InlineStyleButton(glyph: "T×", label: "清除格式") { apply(.clear) }
                }
                HStack(spacing: 4) {
                    IconButton(icon: "link", label: "编辑链接", action: editLink)
                    IconButton(icon: "strikethrough", label: "删除线") { apply(.strike) }
                    IconButton(icon: "chevron.left.forwardslash.chevron.right", label: "行内代码 ⌘E") { apply(.code) }
                    InlineStyleButton(glyph: "A", label: "文字颜色", underlined: true) { more(.textColor) }
                    IconButton(icon: "highlighter", label: "高亮颜色") { more(.highlight) }
                }
            }.padding(4)
                .background(Color.menuSurface, in: RoundedRectangle(cornerRadius: Corners.popover))
                .overlay(RoundedRectangle(cornerRadius: Corners.popover).strokeBorder(Color.menuBorder).allowsHitTesting(false))
        }
    }

    func apply(_ format: DocumentTable.Cell.Format) {
        guard let input, !hasMarkedText(), var cell = rendered else { return }
        let range = selectedRange()
        cell.format(format, at: range.length > 0 ? range : NSRange(location: 0, length: cell.text.utf16.count))
        if cell != rendered, input.onChange(cell) { paint(cell, input: input) }
        if range.length > 0 { selectionPage = .tools; showSelectionFormatting() }
        else { closeSelectionFormatting() }
    }
}
