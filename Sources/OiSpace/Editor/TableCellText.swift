import AppKit
import SwiftUI
import OiSpaceKit

@MainActor enum TableCellTypography {
    static func attributed(_ cell: DocumentTable.Cell, header: Bool, alignment: DocumentTable.Alignment) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = switch alignment { case .leading: .left; case .center: .center; case .trailing: .right }
        let value = NSMutableAttributedString(string: cell.text, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: header ? .semibold : .regular),
            .foregroundColor: NSColor(Color.ink), .paragraphStyle: paragraph
        ])
        for run in cell.runs where run.start >= 0 && run.start < value.length && run.length > 0 {
            let range = NSRange(location: run.start, length: min(value.length - run.start, run.length))
            let weight: NSFont.Weight = run.bold || header ? .semibold : .regular
            if run.bold || run.code {
                value.addAttribute(.font, value: run.code ? NSFont.monospacedSystemFont(ofSize: 12, weight: weight) : NSFont.systemFont(ofSize: 13, weight: weight), range: range)
            }
            if run.code { value.addAttribute(.backgroundColor, value: NSColor(Color.codePaper), range: range) }
            if run.link != nil {
                value.addAttributes([.foregroundColor: NSColor(Color.actionBlue), .underlineStyle: 1], range: range)
            }
        }
        return value
    }
}

struct TableCellEditor: NSViewRepresentable {
    let cell: DocumentTable.Cell
    let header: Bool
    let alignment: DocumentTable.Alignment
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
        let editor = TableCellText(frame: .zero)
        session.register(editor)
        scroll.hasHorizontalScroller = false; scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .none; scroll.verticalScrollElasticity = .none
        editor.delegate = editor
        editor.isRichText = false; editor.allowsUndo = false
        editor.drawsBackground = false; editor.focusRingType = .none
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = NSSize(width: 8, height: 8)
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
        view.isEditable = enabled; view.isSelectable = enabled
        view.setAccessibilityIdentifier("table-cell")
        view.setAccessibilityLabel("第\(position.row + 1)行第\(position.column + 1)列")
        view.refresh()
        if enabled { view.focusIfRequested() }
        else if view.window?.firstResponder === view { view.window?.makeFirstResponder(nil) }
    }
}

final class TableCellText: NSTextView, NSTextViewDelegate {
    var input: TableCellEditor?
    private var rendered: DocumentTable.Cell?
    private var savedHeader: Bool?
    private var savedAlignment: DocumentTable.Alignment?
    private var needsPaint = false
    private var editingMarkedText = false
    private var keyStartedMarked = false

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); focusIfRequested() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsPaint = true; refresh() }

    func focusIfRequested() {
        guard isEditable, let input, input.session.needsFocus, input.session.selected == input.position,
              let window else { return }
        guard window.makeFirstResponder(self) else { return }
        input.session.needsFocus = false
        setSelectedRange(NSRange(location: string.utf16.count, length: 0))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        guard isEditable else { return }
        // Leave the range-selection strip and the resize boundary to their own controls.
        let region = bounds.insetBy(dx: 8, dy: 4).intersection(visibleRect)
        if !region.isEmpty { addCursorRect(region, cursor: .iBeam) }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEditable, let input else { return }
        if event.modifierFlags.contains(.shift), let anchor = input.session.anchor, anchor != input.position {
            input.session.select(input.position, extend: true, edit: false)
            return
        }
        if window?.firstResponder === self { input.session.beginEditing(input.position) }
        // AppKit places the caret at the click and tracks text selection without swapping views.
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard isEditable, let input else { return nil }
        if hasMarkedText() { return super.menu(for: event) }
        input.session.openCellMenu(at: input.position)
        return nil
    }

    func textView(_ textView: NSTextView, shouldSetSpellingState value: Int, range affectedCharRange: NSRange) -> Int { 0 }

    override func scrollWheel(with event: NSEvent) {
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
        font = .systemFont(ofSize: 13, weight: input.header ? .semibold : .regular)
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
        typingAttributes = defaults
        insertionPointColor = ink
        selectedTextAttributes = [.backgroundColor: NSColor(Color.tintBlue), .foregroundColor: ink]
        rendered = cell; savedHeader = input.header; savedAlignment = input.alignment; needsPaint = false
    }

    func textDidChange(_ notification: Notification) { commit() }
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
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
        keyStartedMarked = hasMarkedText()
        defer { keyStartedMarked = false }
        super.keyDown(with: event)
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
        guard !hasMarkedText(), let input, let text = NSPasteboard.general.string(forType: .string),
              let cells = DocumentTable.spreadsheetCells(text) else { super.paste(sender); return }
        _ = input.pasteGrid(cells)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, !hasMarkedText(), event.modifierFlags.contains(.command), let input {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "z": input.undo(event.modifierFlags.contains(.shift)); return true
            case "b": apply(.bold); return true
            case "e": apply(.code); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    func apply(_ format: DocumentTable.Cell.Format) {
        guard let input, !hasMarkedText(), var cell = rendered else { return }
        let range = selectedRange()
        cell.format(format, at: range.length > 0 ? range : NSRange(location: 0, length: cell.text.utf16.count))
        if input.onChange(cell) { paint(cell, input: input) }
    }
}
