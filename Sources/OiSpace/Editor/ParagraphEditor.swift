import AppKit
import SwiftUI
import OiSpaceKit

struct ParagraphEditor: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let blocks: [Block]
    let save: ([Block]) -> Bool
    let rename: (String) -> Bool
    let attachment: (String) -> URL?
    let requestEmbed: (DocumentEmbed.Kind, DocumentEmbed?, @escaping (DocumentEmbed) -> Void) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = EditorScroll()
        // An invisible legacy scroller still reserves width and shifts the centered page.
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.verticalScrollElasticity = .automatic
        scroll.drawsBackground = false
        let storage = NSTextStorage()
        let layout = InlineCodeLayoutManager()
        let typesetter = BlockTypesetter()
        layout.typesetter = typesetter
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        scroll.storage = storage
        let editor = BlockTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 300), textContainer: container)
        editor.isVerticallyResizable = true
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isHorizontallyResizable = false
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainerInset = NSSize(width: 52, height: 12)
        editor.blockTypesetter = typesetter
        editor.installGutter()
        editor.isRichText = false
        editor.focusRingType = .none
        editor.allowsUndo = false // One history for native text changes and structural edits.
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.drawsBackground = false
        editor.setAccessibilityIdentifier("blockEditor")
        editor.font = .systemFont(ofSize: DocumentTypography.body)
        editor.textContainer?.lineFragmentPadding = 4
        editor.textColor = NSColor(Color.ink)
        editor.insertionPointColor = NSColor(Color.ink)
        editor.linkTextAttributes = [.foregroundColor: NSColor(Color.actionBlue), .underlineStyle: 1]
        editor.attachmentURL = attachment; editor.requestEmbed = requestEmbed
        editor.connect(blocks: blocks, save: save)
        editor.setAccessibilityLabel("文档正文")
        scroll.attach(editor: editor)
        scroll.updateTitle(title, rename: rename)
        if isCaretSnapshot() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak editor] in
                if ProcessInfo.processInfo.environment["APP_PAGE"] == "editor-menu" { editor?.showMenuForSnapshot() }
                else { editor?.focusCodeForSnapshot() }
            }
        }
        scroll.tile()
        let env = ProcessInfo.processInfo.environment
        if ["document-table-editing", "document-table-settings", "document-table-cell-menu"].contains(env["APP_PAGE"] ?? ""),
           env["APP_SNAPSHOT"]?.hasPrefix("/tmp/") == true,
           env["APP_STORE"]?.hasPrefix("/tmp/") == true {
            DispatchQueue.main.async { [weak editor] in editor?.focusFirstTableForSnapshot() }
        }
        return scroll
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: ()) {
        if let scroll = nsView as? EditorScroll {
            scroll.commitTitle()
            scroll.editor?.closeMenu(); scroll.editor?.closeLinkMenu(); scroll.editor?.closeFormatting(); scroll.editor?.hideBlockControls()
        }
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let scroll = scroll as? EditorScroll else { return }
        scroll.updateTitle(title, rename: rename)
        scroll.editor?.attachmentURL = attachment; scroll.editor?.requestEmbed = requestEmbed
        scroll.setInteractive(isEnabled)
        scroll.editor?.connect(blocks: blocks, save: save)
    }
}

/// The empty final block has no glyph. Lay it out with its own style, not the preceding newline's style.
private final class BlockTypesetter: NSATSTypesetter {
    var finalBlockAttributes: [NSAttributedString.Key: Any]?

    override var attributesForExtraLineFragment: [NSAttributedString.Key: Any] {
        finalBlockAttributes ?? super.attributesForExtraLineFragment
    }
}

/// Spacing belongs to the seam between blocks, not separately to both sides of it.
private enum DocumentTypography {
    static let body: CGFloat = 16
    static let readingWidth: CGFloat = 792
    static let listIndent: CGFloat = 26
    static let quoteIndent: CGFloat = 24
    static let codeTop: CGFloat = 31
    static let codeBottom: CGFloat = 14

    static func space(before block: Block, after previous: Block?) -> CGFloat {
        // The code surface extends beyond its text to make room for its controls.
        if block.kind == .code { return codeTop + (previous?.kind == .code ? codeBottom + 12 : 12) }
        guard let previous else { return 0 }
        let gap: CGFloat
        switch (previous.kind, block.kind) {
        case (.divider, .heading): gap = 20
        case (_, .divider): gap = 12
        case (.divider, _): gap = 14
        case (_, .heading): gap = (block.headingLevel ?? 2) <= 2 ? 24 : 18
        case (.heading, _): gap = 10
        case (.bullet, .bullet), (.numbered, .numbered), (.todo, .todo): gap = 6
        case (_, .bullet), (_, .numbered), (_, .todo): gap = 12
        case (.bullet, _), (.numbered, _), (.todo, _): gap = 12
        case (.quote, .quote): gap = 8
        case (.quote, _), (_, .quote), (.embed, _), (_, .embed): gap = 14
        // The table has its own header and footer gutters.
        case (.table, _), (_, .table): gap = 6
        default: gap = 10
        }
        return gap + (previous.kind == .code ? codeBottom : 0)
    }
}

private final class EditorScroll: NSScrollView, NSTextFieldDelegate {
    // Retain the top of the TextKit graph when using an explicit text container.
    var storage: NSTextStorage?
    private(set) var editor: BlockTextView?
    private let paper = FlippedPage(frame: .zero)
    private let heading = NSTextField(frame: .zero)
    private var savedTitle = ""
    private var rename: (String) -> Bool = { _ in false }
    private var adjusting = false
    private var titleEditing = false
    private var interactive = true

    private final class FlippedPage: NSView { override var isFlipped: Bool { true } }

    func attach(editor: BlockTextView) {
        self.editor = editor
        heading.isEditable = true
        heading.isSelectable = true
        heading.isBezeled = false
        heading.drawsBackground = false
        heading.focusRingType = .none
        heading.font = .systemFont(ofSize: 36, weight: .bold)
        heading.textColor = NSColor(Color.ink)
        heading.placeholderString = "无标题"
        heading.maximumNumberOfLines = 2
        heading.lineBreakMode = .byTruncatingTail
        heading.cell?.wraps = true
        heading.setAccessibilityLabel("文档标题")
        heading.delegate = self
        paper.addSubview(heading)
        paper.addSubview(editor)
        documentView = paper
    }

    func setInteractive(_ enabled: Bool) {
        guard enabled != interactive else { return }
        interactive = enabled
        if !enabled, let window, let responder = window.firstResponder as? NSView,
           responder.isDescendant(of: self) || responder === heading.currentEditor() {
            window.makeFirstResponder(nil)
        }
        heading.isEditable = enabled
        heading.isSelectable = enabled
        editor?.isInteractive = enabled
        window?.invalidateCursorRects(for: heading)
        if !enabled, window?.isKeyWindow == true { NSCursor.arrow.set() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        interactive ? super.hitTest(point) : nil
    }

    func updateTitle(_ title: String, rename: @escaping (String) -> Bool) {
        self.rename = rename
        guard title != savedTitle else { return }
        savedTitle = title
        if !titleEditing { heading.stringValue = title }
        updateDocumentHeight()
    }

    func commitTitle() {
        let name = heading.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != savedTitle, rename(name) { savedTitle = name }
        if heading.stringValue != savedTitle { heading.stringValue = savedTitle }
        updateDocumentHeight()
    }

    func controlTextDidBeginEditing(_ notification: Notification) { titleEditing = true }
    func controlTextDidChange(_ notification: Notification) { updateDocumentHeight() }
    func controlTextDidEndEditing(_ notification: Notification) { titleEditing = false; commitTitle() }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
        commitTitle()
        editor?.focusBody()
        return true
    }

    override func tile() {
        super.tile()
        updateDocumentHeight()
    }

    func updateDocumentHeight() {
        guard !adjusting, let editor, let manager = editor.layoutManager, let container = editor.textContainer,
              contentSize.width > 0, contentSize.height > 0 else { return }
        adjusting = true
        defer { adjusting = false }
        let viewport = contentSize
        let readingWidth = min(DocumentTypography.readingWidth, viewport.width)
        let readingInset = floor((viewport.width - readingWidth) / 2)
        let width = editor.hasWideTable ? viewport.width : readingWidth
        let x = editor.hasWideTable ? 0 : readingInset
        let textInset = readingInset - x + 52
        if editor.textContainerInset.width != textInset { editor.textContainerInset.width = textInset }
        let titleWidth = max(1, readingWidth - 112)
        let titleHeight = min(92, max(44, ceil(heading.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: titleWidth, height: 92)).height ?? 44)))
        let contentTop: CGFloat = 96 + titleHeight + 12
        heading.frame = NSRect(x: readingInset + 54, y: 96, width: titleWidth, height: titleHeight)
        let lineWidth = max(1, width - 2 * editor.textContainerInset.width)
        let resized = container.containerSize.width != lineWidth
        if resized {
            container.containerSize = NSSize(width: lineWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        editor.updateHostedWidth(width)
        manager.ensureLayout(for: container)
        let bottom = max(manager.usedRect(for: container).maxY, manager.extraLineFragmentRect.maxY)
        let bodyHeight = max(viewport.height - contentTop, ceil(bottom + editor.textContainerOrigin.y + 128))
        let pageSize = NSSize(width: viewport.width, height: max(viewport.height, contentTop + bodyHeight))
        if paper.frame.size != pageSize { paper.setFrameSize(pageSize) }
        let editorFrame = NSRect(x: x, y: contentTop, width: width, height: bodyHeight)
        if editor.frame != editorFrame { editor.frame = editorFrame }
        editor.positionEmbeds()
    }
}

@MainActor final class BlockTextView: NSTextView, NSTextViewDelegate {
    struct State {
        var blocks: [Block]
        var selected: NSRange
        // Keep a real TextKit line at a deleted gap, without saving an empty block there.
        var draftID: UUID? = nil
        var savedBlocks: [Block] {
            guard let draftID else { return blocks }
            return blocks.filter { $0.id != draftID || !$0.text.isEmpty }
        }
        mutating func normalizeDraft() {
            if let draftID, !blocks.contains(where: { $0.id == draftID && $0.kind == .paragraph && $0.text.isEmpty }) {
                self.draftID = nil
            }
        }
        var text: String { blocks.map(\.text).joined(separator: "\n") }
    }

    fileprivate var blockTypesetter: BlockTypesetter?
    private var last = State(blocks: [], selected: NSRange(location: 0, length: 0))
    private var save: ([Block]) -> Bool = { _ in true }
    private var rendering = false
    private var editOrigin: NSPoint?
    private var editDepth = 0

    private func keepingEditViewport(_ edit: () -> Void) {
        let outer = editDepth == 0
        if outer { editOrigin = enclosingScrollView?.contentView.bounds.origin }
        editDepth += 1
        defer {
            editDepth -= 1
            if outer {
                if let editOrigin { restoreViewport(editOrigin) }
                self.editOrigin = nil
                revealCaretIfNeeded()
                if slashPanel != nil { showMenu() }
            }
        }
        edit()
    }

    private func restoreViewport(_ origin: NSPoint) {
        guard let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView
        let proposed = NSRect(origin: origin, size: clip.bounds.size)
        let clamped = clip.constrainBoundsRect(proposed).origin
        if clip.bounds.origin != clamped {
            clip.scroll(to: clamped)
            scroll.reflectScrolledClipView(clip)
        }
    }

    private func revealCaretIfNeeded() {
        guard window?.firstResponder === self, !string.isEmpty, !caretOnEmbed else { return }
        let selection = selectedRange()
        guard selection.location != NSNotFound else { return }
        let face = typingAttributes[.font] as? NSFont ?? typeface(for: .paragraph)
        guard let line = textLine(at: selection.location, fallback: face) else { return }
        let visible = visibleRect
        if line.rect.minY < visible.minY || line.rect.maxY > visible.maxY {
            _ = scrollToVisible(NSRect(x: visible.minX, y: max(0, line.rect.minY - 4), width: 1, height: line.rect.height + 8))
        }
    }

    override func scrollRangeToVisible(_ range: NSRange) {
        guard !rendering, editDepth == 0 else { return }
        super.scrollRangeToVisible(range)
    }
    private var markedUpdateDepth = 0
    private var keyStartedMarked = false
    private let history = UndoManager()
    private var slashPanel: NSPanel?
    private var linkPanel: NSPanel?
    private var linkTarget: LinkTarget?
    private var linkChoice = LinkChoice.url
    private struct LinkTarget {
        let block: UUID
        let text: String
        let url: URL
        let continueOnReturn: Bool
    }
    private var formattingPanel: NSPanel?
    private var formattingColor: Block.Format?
    private var menuIndex = 0
    private var queryRange: NSRange?
    private var entries: [BlockMenuEntry] = []
    private var dismissedCommand: String?
    private var toggledFormats: [Block.Format: Bool] = [:]
    private var hover: Int?
    private var hoverPointInWindow: NSPoint?
    private var dragSource: Int?
    private let dropGuide = BlockDropGuide(frame: .zero)
    private var dragOrigin = NSPoint.zero
    private var dragGhost: NSHostingView<BlockDragPreview>?
    private var holdsDragCursor = false
    private var dragPointerOffset = NSPoint.zero
    private let addHandle = BlockHandle(frame: .zero)
    private let moveHandle = BlockHandle(frame: .zero)
    private let codeTools = NSView(frame: .zero)
    private var codeToolIndex: Int?
    private var blockMenu: NSHostingView<AnyView>?
    private var conversionMenu: NSHostingView<AnyView>?
    private var conversionTarget: UUID?
    private var conversionKeyIndex: Int?
    private var gutterEvents: Any?
    private var pressWindowPoint: NSPoint?
    private var codeMenusOpen = false
    private var wasInitialConnection = true
    private var tracking: NSTrackingArea?
    private var previousSelection = NSRange(location: 0, length: 0)
    var attachmentURL: (String) -> URL? = { _ in nil }
    var requestEmbed: ((DocumentEmbed.Kind, DocumentEmbed?, @escaping (DocumentEmbed) -> Void) -> Void)?
    private struct HostedEmbed {
        let value: DocumentEmbed
        let view: NSHostingView<EmbedFace>
        var imageRatio: CGFloat? = nil
    }
    private var embeds: [UUID: HostedEmbed] = [:]
    private var embedReflowPending = false
    private struct HostedTable {
        let session: TableInteraction
        let view: NSHostingView<AnyView>
    }
    private var tables: [UUID: HostedTable] = [:]
    private var hostedWidth: CGFloat = 600

    func updateHostedWidth(_ width: CGFloat) {
        guard width != hostedWidth || textContainer?.containerSize.width != hostedReadingWidth else { return }
        hostedWidth = width
        hostedReadingWidth = textContainer?.containerSize.width ?? 600
        refreshEmbedLayout()
    }

    private var hostedReadingWidth: CGFloat = 600

    private func tableFrameWidth(_ table: DocumentTable) -> CGFloat {
        let readingInset = (hostedWidth - hostedReadingWidth) / 2
        let edge = table.wide ? min(52, readingInset) : readingInset
        return max(1, hostedWidth - 2 * (edge + 4 - DocumentTableView.sideGutter))
    }

    private func tableRows(_ table: DocumentTable, session: TableInteraction?) -> DocumentTableView.Rows {
        let widths = DocumentTableView.fittedWidths(table, in: tableFrameWidth(table))
        return session?.rowLayout(for: table, widths: widths) ?? DocumentTableView.rows(table, widths: widths)
    }
    var hasWideTable: Bool { last.blocks.contains { $0.kind == .table && $0.table?.wide == true } }

    private func hostTable(_ block: Block, table: DocumentTable, line: TextLine) {
        if tables[block.id] == nil {
            let id = block.id
            let session = TableInteraction(table)
            session.save = { [weak self] table, name in
                guard let self, self.isInteractive, let i = self.last.blocks.firstIndex(where: { $0.id == id && $0.kind == .table }) else { return false }
                var next = self.last
                next.blocks[i].table = table
                return self.apply(next, name: name)
            }
            session.exit = { [weak self] in self?.leaveTable(id) }
            session.focusBlock = { [weak self] in self?.focusTableBlock(id) }
            session.undo = { [weak self] redo in
                if redo { self?.history.redo() } else { self?.history.undo() }
            }
            let view = NSHostingView(rootView: AnyView(DocumentTableView(session: session)))
            view.sizingOptions = []; view.safeAreaRegions = []
            addSubview(view, positioned: .below, relativeTo: addHandle)
            tables[id] = HostedTable(session: session, view: view)
        }
        guard let hosted = tables[block.id] else { return }
        hosted.session.sync(table)
        let readingEdge = table.wide ? min(52, textContainerOrigin.x) : textContainerOrigin.x
        let x = readingEdge + 4 - DocumentTableView.sideGutter
        let frame = NSRect(x: x, y: line.fragment.minY, width: tableFrameWidth(table), height: line.fragment.height)
        if hosted.view.frame != frame {
            hosted.view.frame = frame
            window?.invalidateCursorRects(for: self)
        }
    }

    private var selectedTable: TableInteraction? {
        guard !last.blocks.isEmpty else { return nil }
        let i = BlockEdit.blockLocation(in: last.blocks, offset: selectedRange().location).index
        let session = tables[last.blocks[i].id]?.session
        return session?.selected != nil ? session : nil
    }

    private func focusTableBlock(_ id: UUID) {
        guard let index = last.blocks.firstIndex(where: { $0.id == id }) else { return }
        focusBody()
        setSelectedRange(NSRange(location: start(of: index), length: 0))
    }

    private func leaveTable(_ id: UUID) {
        guard let index = last.blocks.firstIndex(where: { $0.id == id }) else { return }
        tables[id]?.session.clearSelection()
        let following = index + 1
        focusParagraph(after: index, reuseNext: last.blocks.indices.contains(following) && last.blocks[following].kind == .paragraph)
    }

    private func focusParagraph(after index: Int, reuseNext: Bool) {
        let following = index + 1
        let offset = start(of: index) + last.blocks[index].text.utf16.count + 1
        let selection = NSRange(location: offset, length: 0)
        focusBody()
        if reuseNext {
            setSelectedRange(selection)
            revealCaretIfNeeded()
        } else {
            var next = last
            next.blocks.insert(Block(), at: following)
            next.selected = selection
            apply(next, name: "插入段落")
        }
    }

    private func embedWidth(_ kind: DocumentEmbed.Kind) -> CGFloat {
        let width = max(1, (textContainer?.containerSize.width ?? 600) - 8)
        return kind == .video ? min(width, 608) : width
    }

    private func embedHeight(_ block: Block, kind: DocumentEmbed.Kind) -> CGFloat {
        let current = embeds[block.id]
        return EmbedFace.height(for: kind, width: embedWidth(kind),
                                imageRatio: current?.value == block.embed ? current?.imageRatio : nil)
    }

    private func recordImageRatio(_ ratio: CGFloat, id: UUID, value: DocumentEmbed) {
        guard ratio.isFinite, ratio > 0, embeds[id]?.value == value, embeds[id]?.imageRatio != ratio else { return }
        embeds[id]?.imageRatio = ratio
        guard !embedReflowPending else { return }
        embedReflowPending = true
        DispatchQueue.main.async { [weak self] in self?.reflowEmbedsIfNeeded() }
    }

    private func reflowEmbedsIfNeeded() {
        guard embedReflowPending, !hasMarkedText() else { return }
        embedReflowPending = false
        keepingEditViewport {
            refreshEmbedLayout()
            (enclosingScrollView as? EditorScroll)?.updateDocumentHeight()
        }
    }

    func refreshEmbedLayout() {
        guard last.blocks.contains(where: { $0.kind.isAtomic }), !hasMarkedText() else { return }
        paintStyles()
    }

    // TextKit reserves a line for the atomic block; views use the same layout and scroll with the text.
    func positionEmbeds() {
        var active = Set<UUID>()
        var activeTables = Set<UUID>()
        var position = 0
        for block in last.blocks {
            defer { position += block.text.utf16.count + 1 }
            guard block.kind.isAtomic, let line = textLine(at: position, fallback: typeface(for: .paragraph)) else { continue }
            if block.kind == .table, let table = block.table {
                activeTables.insert(block.id)
                hostTable(block, table: table, line: line)
                continue
            }
            guard let embed = block.embed else { continue }
            active.insert(block.id)
            if embeds[block.id]?.value != embed {
                embeds[block.id]?.view.removeFromSuperview()
                let id = block.id
                let face = EmbedFace(embed: embed, local: embed.file.flatMap(attachmentURL), edit: { [weak self] in
                    self?.editEmbed(id)
                }, imageMeasured: { [weak self] ratio in
                    self?.recordImageRatio(ratio, id: id, value: embed)
                })
                let view = NSHostingView(rootView: face)
                view.sizingOptions = []; view.safeAreaRegions = []
                addSubview(view)
                embeds[id] = HostedEmbed(value: embed, view: view)
            }
            let width = embedWidth(embed.kind)
            let frame = NSRect(x: textContainerOrigin.x + 4, y: line.fragment.minY,
                               width: width, height: embedHeight(block, kind: embed.kind))
            if let view = embeds[block.id]?.view, view.frame != frame {
                view.frame = frame
                window?.invalidateCursorRects(for: self)
            }
        }
        let removedEmbeds = Set(embeds.keys).subtracting(active)
        for id in removedEmbeds { embeds.removeValue(forKey: id)?.view.removeFromSuperview() }
        let removedTables = Set(tables.keys).subtracting(activeTables)
        for id in removedTables { tables.removeValue(forKey: id)?.view.removeFromSuperview() }
        if !removedTables.isEmpty || !removedEmbeds.isEmpty { window?.invalidateCursorRects(for: self) }
    }

    private func editEmbed(_ id: UUID) {
        guard !hasMarkedText(), let block = last.blocks.first(where: { $0.id == id }), let current = block.embed else { return }
        requestEmbed?(current.kind, current) { [weak self] embed in
            guard let self, let index = self.last.blocks.firstIndex(where: { $0.id == id }) else { return }
            var next = self.last
            next.blocks[index].embed = embed
            self.apply(next, name: "替换嵌入区块")
        }
    }


    // The block history restores whole snapshots. Native character-range undo would replay stale offsets.
    private var nativeEditDepth = 0
    override var undoManager: UndoManager? { nativeEditDepth == 0 ? history : nil }

    private func nativeEdit(_ edit: () -> Void) {
        nativeEditDepth += 1
        defer { nativeEditDepth -= 1 }
        edit()
    }

    func installGutter() {
        for handle in [addHandle, moveHandle] {
            handle.editor = self; handle.add = handle === addHandle; handle.isHidden = true
            handle.toolTip = handle.add ? "在下方插入区块" : "拖动以移动 · 点击打开菜单"
            addSubview(handle)
        }
        codeTools.wantsLayer = true
        codeTools.isHidden = true
        addSubview(codeTools)
    }

    private var hasEditorMenu: Bool { slashPanel != nil || formattingPanel != nil || blockMenu != nil }
    private func isInsideBlockMenu(_ point: NSPoint) -> Bool {
        blockMenu?.frame.contains(point) == true || conversionMenu?.frame.contains(point) == true
    }

    func textCursorRegions() -> [NSRect] {
        // Hosted content owns its own cursor, never the underlying NSTextView's I-beam.
        let visible = visibleRect
        let inset = textContainerOrigin.x
        let textArea = visible.intersection(NSRect(x: inset, y: visible.minY, width: max(0, bounds.width - 2 * inset), height: visible.height))
        guard !textArea.isEmpty else { return [] }
        var origin = textArea.minY
        var regions: [NSRect] = []
        let surfaces = tables.values.map(\.view.frame) + embeds.values.map(\.view.frame)
        for frame in surfaces.sorted(by: { $0.minY < $1.minY }) {
            let gapEnd = min(textArea.maxY, frame.minY)
            if gapEnd > origin {
                regions.append(NSRect(x: textArea.minX, y: origin, width: textArea.width, height: gapEnd - origin))
            }
            origin = max(origin, frame.maxY)
        }
        if origin < textArea.maxY {
            regions.append(NSRect(x: textArea.minX, y: origin, width: textArea.width, height: textArea.maxY - origin))
        }
        return regions
    }

    override func resetCursorRects() {
        guard isInteractive else { return }
        for rect in textCursorRegions() { addCursorRect(rect, cursor: .iBeam) }
    }

    func pointer(at point: NSPoint) -> NSCursor? {
        guard isInteractive, visibleRect.contains(point) else { return nil }
        if dragGhost != nil { return .closedHand }
        if hasEditorMenu { return isInsideBlockMenu(point) ? .pointingHand : .arrow }
        if tables.values.contains(where: { $0.session.resizingBoundary != nil }) { return .resizeLeftRight }
        if let handle = gutterHandle(at: point) { return handle.pointer }
        if !codeTools.isHidden, codeTools.frame.contains(point) { return .pointingHand }
        if let table = tables.values.first(where: { $0.view.frame.contains(point) }) {
            if isInReadingColumn(point), DocumentTableView.isBlankFooter(point, in: table.view.frame, table: table.session.table) { return .iBeam }
            return table.session.pointer(at: convert(point, to: nil))
        }
        if let frame = embeds.values.first(where: { $0.view.frame.contains(point) })?.view.frame {
            // An embedded player's interior owns its cursor; the edge must not retain the text I-beam.
            return point.x < frame.minX + 4 || point.x >= frame.maxX - 4 ? .arrow : nil
        }
        return isInReadingColumn(point) && !isHostedRow(at: point.y) ? .iBeam : .arrow
    }

    override func cursorUpdate(with event: NSEvent) {
        pointer(at: convert(event.locationInWindow, from: nil))?.set()
    }

    private func isInReadingColumn(_ point: NSPoint) -> Bool {
        let inset = textContainerOrigin.x
        return point.x >= inset && point.x < bounds.width - inset
    }

    private func isHostedRow(at y: CGFloat) -> Bool {
        embeds.values.contains { y >= $0.view.frame.minY && y < $0.view.frame.maxY } ||
            tables.values.contains { y >= $0.view.frame.minY && y < $0.view.frame.maxY }
    }

    private func paragraphTarget(at point: NSPoint) -> (index: Int, reuseNext: Bool)? {
        guard !embeds.isEmpty || !tables.isEmpty, visibleRect.contains(point), isInReadingColumn(point) else { return nil }
        // Find the last hosted block at or above the click. Never jump across following text.
        var preceding: (index: Int, frame: NSRect)?
        for (index, block) in last.blocks.enumerated() where block.kind.isAtomic {
            guard let frame = embeds[block.id]?.view.frame ?? tables[block.id]?.view.frame else { continue }
            if frame.minY > point.y { break }
            preceding = (index, frame)
        }
        guard let preceding else { return nil }
        let footer = last.blocks[preceding.index].table.map { DocumentTableView.isBlankFooter(point, in: preceding.frame, table: $0) } ?? false
        guard point.y >= preceding.frame.maxY || footer else { return nil }
        let next = preceding.index + 1
        let reuse = last.blocks.indices.contains(next) && last.blocks[next].kind == .paragraph
        // An empty paragraph is itself part of the blank area. A populated line keeps its native hit testing.
        let following = next + (reuse && last.blocks[next].text.isEmpty ? 1 : 0)
        if last.blocks.indices.contains(following) {
            guard let frame = blockDropBounds(following, start: start(of: following)), point.y < frame.minY else { return nil }
        }
        return (preceding.index, reuse)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let gutterEvents { NSEvent.removeMonitor(gutterEvents); self.gutterEvents = nil }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        gutterEvents = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel]) { [weak self] event in
            let captured = MainActor.assumeIsolated { self?.routeEditorMouse(event) == true }
            return captured ? nil : event
        }
    }

    var isInteractive = true {
        didSet {
            guard oldValue != isInteractive else { return }
            isEditable = isInteractive
            isSelectable = isInteractive
            if !isInteractive { closeMenu(); closeLinkMenu(); closeFormatting(); hideBlockControls() }
            for hosted in tables.values {
                if !isInteractive { hosted.session.clearSelection() }
                hosted.view.rootView = AnyView(DocumentTableView(session: hosted.session).disabled(!isInteractive).allowsHitTesting(isInteractive))
            }
            window?.invalidateCursorRects(for: self)
        }
    }

    // Observe window events before NSTextView can consume gutter clicks as text selection.
    private func routeEditorMouse(_ event: NSEvent) -> Bool {
        guard isInteractive, let window else { return false }
        if dragSource != nil {
            if event.type == .leftMouseDragged { updateBlockDrag(event); return true }
            if event.type == .leftMouseUp { endBlockDrag(event); return true }
        }
        if linkPanel != nil, event.type == .leftMouseDown || event.type == .rightMouseDown, event.window !== linkPanel { closeLinkMenu() }
        if formattingPanel != nil, event.type == .leftMouseDown || event.type == .rightMouseDown, event.window !== formattingPanel { closeFormatting() }
        if event.type == .scrollWheel { for table in tables.values { table.session.editor?.closeSelectionFormatting() } }
        guard event.window === window else { return false }
        let point = convert(event.locationInWindow, from: nil)
        // In particular, let a short conversion menu scroll without dismissing it or scrolling the document behind it.
        if visibleRect.contains(point), isInsideBlockMenu(point) { return false }
        if event.type == .scrollWheel { closeBlockMenu() }
        let hitTable = tables.values.first { $0.view.frame.contains(point) && visibleRect.contains(point) }
        let insideEmbed = visibleRect.contains(point) && embeds.values.contains { $0.view.frame.contains(point) }
        if !hasEditorMenu, event.type == .leftMouseDown, !event.modifierFlags.contains(.control),
           !hasMarkedText(), let handle = gutterHandle(at: point) {
            beginGutterAction(add: handle.add, event: event)
            return true
        }
        if event.type == .leftMouseDown {
            for hosted in tables.values {
                hosted.session.editor?.closeSelectionFormatting()
                if hosted.session !== hitTable?.session { hosted.session.clearSelection() }
            }
        }
        if !hasEditorMenu, event.type == .leftMouseDown,
           event.modifierFlags.intersection([.control, .command, .shift, .option]).isEmpty,
           !hasMarkedText(), visibleRect.contains(point) {
            if let target = paragraphTarget(at: point) {
                tables[last.blocks[target.index].id]?.session.clearSelection()
                focusParagraph(after: target.index, reuseNext: target.reuseNext)
                return true
            }
            if hitTable == nil, isHostedRow(at: point.y) {
                // A click on media or its margin must not leave another paragraph armed for typing.
                if window.firstResponder === self || window.firstResponder is TableCellText { window.makeFirstResponder(nil) }
                return !insideEmbed
            }
        }
        if hitTable != nil, !hasEditorMenu {
            if event.type == .mouseMoved {
                refreshGutter(afterLeaving: event)
                pointer(at: point)?.set()
            }
            if event.type == .scrollWheel, let hitTable, !tableRows(hitTable.session.table, session: hitTable.session).scrollsVertically,
               abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX), let scroll = enclosingScrollView {
                scroll.scrollWheel(with: event)
                return true
            }
            return false
        }
        if event.type == .scrollWheel {
            // WebKit has its own scrolling surface; wheel here should move the document instead.
            guard visibleRect.contains(point), embeds.values.contains(where: {
                ($0.value.kind == .youtube || $0.value.kind == .bilibili) && $0.view.frame.contains(point)
            }), let scroll = enclosingScrollView else { return false }
            closeFormatting(); closeBlockMenu(); closeMenu(); positionGutter(at: nil)
            scroll.scrollWheel(with: event)
            return true
        }
        if hasEditorMenu {
            if event.type == .mouseMoved, visibleRect.contains(point) {
                NSCursor.arrow.set()
                return true
            }
            if visibleRect.contains(point), event.type == .leftMouseDown || event.type == .rightMouseDown {
                closeFormatting(); closeBlockMenu(); closeMenu(); positionGutter(at: nil)
                // Secondary clicks can open the text context menu with the same gesture.
                return event.type == .leftMouseDown && !event.modifierFlags.contains(.control)
            }
        }
        if event.type == .mouseMoved {
            refreshGutter(afterLeaving: event)
            if let pointer = pointer(at: point), pointer !== NSCursor.iBeam {
                pointer.set()
                return !insideEmbed
            }
            return false
        }
        guard event.type == .leftMouseDown, !event.modifierFlags.contains(.control), !hasMarkedText(),
              let index = hoveredBlock(at: point) else { return false }
        positionGutter(at: index)
        let code = last.blocks[index].kind == .code
        if code, !codeTools.isHidden, codeTools.frame.contains(point) {
            let part = point.x - codeTools.frame.minX
            switch part {
            case ..<102: showLanguages(for: index)
            case ..<128: copyBlock(index)
            case ..<152: editCode(index, language: nil, toggleWrap: true)
            default: showBlockActions(at: index, from: codeTools)
            }
            return true
        }
        guard let handle = gutterHandle(at: point) else { return false }
        beginGutterAction(add: handle.add, event: event)
        return true
    }

    func connect(blocks: [Block], save: @escaping ([Block]) -> Bool) {
        self.save = save
        delegate = self
        if last.savedBlocks != blocks && !hasMarkedText() {
            closeLinkMenu(); closeBlockMenu()
            render(State(blocks: blocks, selected: selectedRange()))
            if wasInitialConnection { enclosingScrollView?.contentView.scroll(to: .zero) }
        }
        wasInitialConnection = false
    }

    override func keyDown(with event: NSEvent) {
        guard isInteractive else { return }
        if blockMenu != nil {
            if handleConversionKey(event.keyCode) { return }
            closeBlockMenu()
            if event.keyCode == 53 { return }
        }
        if event.keyCode == 53, formattingPanel != nil { closeFormatting(); return }
        if event.keyCode == 53, dragSource != nil { cancelBlockDrag(); return }
        if !hasMarkedText(), let table = selectedTable, let cell = table.selected {
            switch event.keyCode {
            case 53: table.exit(); return
            case 36, 76: table.select(cell); return
            case 48: table.move(event.modifierFlags.contains(.shift) ? -1 : 1); return
            case 51, 117: table.updateCells("清空单元格") { $0.text = ""; $0.runs = [] }; return
            case 123...126:
                let horizontal = event.keyCode == 123 ? -1 : event.keyCode == 124 ? 1 : 0
                let vertical = event.keyCode == 126 ? -1 : event.keyCode == 125 ? 1 : 0
                table.select(.init(row: cell.row + vertical, column: cell.column + horizontal), extend: event.modifierFlags.contains(.shift), edit: false, reveal: true)
                return
            default: break
            }
        }
        keyStartedMarked = hasMarkedText()
        if !keyStartedMarked, linkTarget != nil, !event.modifierFlags.contains(.command) {
            switch event.keyCode {
            case 53: closeLinkMenu(); return
            case 125, 126, 48: linkChoice = linkChoice == .url ? .bookmark : .url; drawLinkMenu(); return
            case 36, 76: chooseLink(linkChoice); return
            default: closeLinkMenu()
            }
        }
        if !keyStartedMarked, slashPanel != nil {
            switch event.keyCode {
            case 53: dismissedCommand = string; closeMenu(); return
            case 125: stepMenu(1); return
            case 126: stepMenu(-1); return
            case 36, 76, 48:
                if entries.indices.contains(menuIndex) { choose(entries[menuIndex]); return }
            default: break
            }
        }
        defer { keyStartedMarked = false }
        super.keyDown(with: event)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if slashPanel != nil { closeMenu() }
        closeLinkMenu()
        closeFormatting()
        keepingEditViewport {
            markedUpdateDepth += 1
            defer { markedUpdateDepth -= 1 }
            nativeEdit { super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange) }
        }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let typingShortcuts = !hasMarkedText() && !keyStartedMarked
        closeLinkMenu()
        keepingEditViewport {
            markedUpdateDepth += 1
            nativeEdit { super.insertText(string, replacementRange: replacementRange) }
            markedUpdateDepth -= 1
            commitText(typingShortcuts: typingShortcuts)
            reflowEmbedsIfNeeded()
        }
    }

    override func unmarkText() {
        keepingEditViewport {
            nativeEdit { super.unmarkText() }
            commitText()
            reflowEmbedsIfNeeded()
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, event.modifierFlags.contains(.command), !hasMarkedText() {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "z":
                closeMenu(); closeLinkMenu()
                if event.modifierFlags.contains(.shift) { history.redo() } else { history.undo() }; return true
            case "b": format(.bold); return true
            case "i": format(.italic); return true
            case "u": format(.underline); return true
            case "e": format(.inlineCode); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRanges oldRanges: [NSValue], toCharacterRanges newRanges: [NSValue]) -> [NSValue] {
        guard !embeds.isEmpty || !tables.isEmpty, !rendering, !hasMarkedText(), !keyStartedMarked, markedUpdateDepth == 0,
              oldRanges.count == 1, newRanges.count == 1, !last.blocks.isEmpty, last.text == string else { return newRanges }
        let old = oldRanges[0].rangeValue, proposed = newRanges[0].rangeValue
        guard old.location != proposed.location, proposed.length == 0 else { return newRanges }
        let index = BlockEdit.blockLocation(in: last.blocks, offset: proposed.location).index
        guard last.blocks[index].kind.isAtomic, tables[last.blocks[index].id]?.session.selected == nil else { return newRanges }
        let forward = proposed.location > old.location
        let step = forward ? 1 : -1
        var destination = index
        while last.blocks.indices.contains(destination), last.blocks[destination].kind.isAtomic { destination += step }
        guard last.blocks.indices.contains(destination) else { return oldRanges }
        let offset = start(of: destination) + (forward ? 0 : last.blocks[destination].text.utf16.count)
        return [NSValue(range: NSRange(location: offset, length: 0))]
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if !rendering, !hasMarkedText(), markedUpdateDepth == 0, last.text == string {
            if linkTarget != nil, selectedRange() != previousSelection { closeLinkMenu() }
            if selectedRange() != previousSelection { toggledFormats.removeAll() }
            previousSelection = selectedRange()
            last.selected = selectedRange()
            if slashPanel != nil { refreshMenu() }
            if selectedRange().length == 0 { closeFormatting() }
        }
    }

    func textDidChange(_ notification: Notification) { commitText() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if rendering || hasMarkedText() || keyStartedMarked { return false }
        let range = selectedRange()
        guard !last.blocks.isEmpty else { return false }
        let position = BlockEdit.blockLocation(in: last.blocks, offset: range.location)
        let block = last.blocks[position.index]
        let softReturn = selector == #selector(insertNewlineIgnoringFieldEditor(_:)) || selector == #selector(insertLineBreak(_:))
        if block.kind == .code, softReturn || selector == #selector(insertNewline(_:)),
           let exit = BlockEdit.leaveCode(in: last.blocks, selection: range, forced: softReturn) {
            last.selected = range
            apply(State(blocks: exit.blocks, selected: NSRange(location: exit.caret, length: 0), draftID: last.draftID), name: "退出代码块")
            return true
        }
        if block.kind.isAtomic, softReturn || selector == #selector(insertNewline(_:)) {
            var next = last
            next.blocks.insert(Block(), at: position.index + 1)
            next.selected = NSRange(location: start(of: position.index) + block.text.utf16.count + 1, length: 0)
            apply(next, name: "插入段落")
            return true
        }
        if softReturn || (selector == #selector(insertNewline(_:)) && block.kind == .code) {
            last.selected = range
            replace(range, with: "\u{2028}", selection: NSRange(location: range.location + 1, length: 0), name: "块内换行")
            return true
        }
        if selector == #selector(insertNewline(_:)), range.length == 0,
           position.offset == block.text.utf16.count, block.kind == .paragraph,
           let marker = MarkdownDocument.marker(block.text), marker.kind == .code || marker.kind == .divider {
            var next = last
            next.blocks[position.index].text = ""
            next.blocks[position.index].styles = nil
            next.blocks[position.index].kind = marker.kind
            next.blocks[position.index].codeLanguage = marker.language
            if marker.kind == .divider { next.blocks.insert(Block(), at: position.index + 1) }
            next.selected = NSRange(location: start(of: position.index) + (marker.kind == .divider ? 1 : 0), length: 0)
            apply(next, name: "Markdown 区块")
            return true
        }
        if selector == #selector(insertNewline(_:)), block.kind == .divider {
            var next = last
            next.blocks.insert(Block(), at: position.index + 1)
            next.selected = NSRange(location: start(of: position.index) + block.text.utf16.count + 1, length: 0)
            apply(next, name: "插入段落")
            return true
        }
        if selector == #selector(insertNewline(_:)) {
            if offerLinkChoice(continueOnReturn: true) { return true }
            last.selected = range
            if block.text.isEmpty, block.kind != .paragraph { setKind(.paragraph, at: position.index); return true }
            replace(range, with: "\n", selection: NSRange(location: range.location + 1, length: 0), name: "拆分块")
            closeMenu()
            return true
        }
        if range.length == 0 && (selector == #selector(deleteBackward(_:)) || selector == #selector(deleteForward(_:))) {
            if block.kind.isAtomic || block.id == last.draftID && block.text.isEmpty { return true }
            if block.text.isEmpty, removeEmptyBlock(at: range, backwards: selector == #selector(deleteBackward(_:))) { return true }
        }
        if selector == #selector(deleteBackward(_:)), range.length == 0, position.offset == 0 {
            guard position.index > 0 else { return false }
            guard let merged = BlockEdit.mergeWithPrevious(in: last.blocks, at: range.location) else { return true }
            last.selected = range
            apply(State(blocks: merged.blocks, selected: NSRange(location: merged.caret, length: 0), draftID: last.draftID), name: "合并块")
            return true
        }
        return false
    }

    private func removeEmptyBlock(at range: NSRange, backwards: Bool) -> Bool {
        // Discard an older transient line for this calculation, but keep the target by identity.
        let original = BlockEdit.blockLocation(in: last.blocks, offset: range.location)
        let targetID = last.blocks[original.index].id
        let blocks = last.savedBlocks
        guard let index = blocks.firstIndex(where: { $0.id == targetID }) else { return false }
        let offset = blocks.prefix(index).reduce(0) { $0 + $1.text.utf16.count + 1 }
        let modelRange = NSRange(location: offset + original.offset, length: range.length)
        guard let removed = BlockEdit.deleteEmptyBlock(in: blocks, at: modelRange, backwards: backwards) else { return false }
        let destination = BlockEdit.blockLocation(in: removed.blocks, offset: removed.caret)
        var next = State(blocks: removed.blocks, selected: NSRange(location: removed.caret, length: 0))
        if removed.blocks[destination.index].kind.isAtomic {
            // If neither neighbor is editable, replace the deleted line with an unsaved input line.
            let draft = Block()
            next.blocks.insert(draft, at: index)
            next.draftID = draft.id
            next.selected = NSRange(location: offset, length: 0)
        }
        last.selected = range
        closeMenu(); closeFormatting()
        apply(next, name: "删除空区块")
        return true
    }

    override func copy(_ sender: Any?) {
        if let table = selectedTable { table.copy(); return }
        super.copy(sender)
    }

    override func paste(_ sender: Any?) {
        if let text = NSPasteboard.general.string(forType: .string), insertPastedText(text) { return }
        closeLinkMenu()
        keepingEditViewport { nativeEdit { super.paste(sender) } }
    }

    @discardableResult func insertPastedText(_ text: String) -> Bool {
        if let table = selectedTable {
            _ = table.paste(DocumentTable.spreadsheetCells(text) ?? [[text]])
            return true
        }
        guard !hasMarkedText(), string == last.text, !last.blocks.isEmpty else { return false }
        let selection = selectedRange()
        let from = BlockEdit.blockLocation(in: last.blocks, offset: selection.location)
        let to = BlockEdit.blockLocation(in: last.blocks, offset: NSMaxRange(selection))
        if from.index == to.index, last.blocks[from.index].kind == .code {
            let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\n", with: "\u{2028}")
            last.selected = selection
            replace(selection, with: normalized, selection: NSRange(location: selection.location + normalized.utf16.count, length: 0), name: "粘贴代码")
            return true
        }
        if insertPastedLink(text) { return true }
        guard let incoming = MarkdownDocument.pastedBlocks(text) else { return false }
        closeMenu(); closeLinkMenu(); closeFormatting(); closeBlockMenu()
        last.selected = selection
        let inserted = BlockEdit.insert(incoming, replacing: selection, in: last.blocks)
        apply(State(blocks: inserted.blocks, selected: NSRange(location: inserted.caret, length: 0),
                    draftID: last.draftID), name: "粘贴 Markdown")
        return true
    }

    // Only intercept a single URL; let AppKit handle paragraphs and other pasteboard types normally.
    @discardableResult func insertPastedLink(_ text: String) -> Bool {
        guard Self.explicitWebURL(text) != nil, !hasMarkedText() else { return false }
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        insertText(link, replacementRange: selectedRange())
        _ = offerLinkChoice(continueOnReturn: false)
        return true
    }

    override func cut(_ sender: Any?) {
        closeLinkMenu()
        keepingEditViewport { nativeEdit { super.cut(sender) } }
    }

    override func deleteBackward(_ sender: Any?) {
        closeLinkMenu()
        keepingEditViewport { nativeEdit { super.deleteBackward(sender) } }
    }

    override func deleteForward(_ sender: Any?) {
        closeLinkMenu()
        keepingEditViewport { nativeEdit { super.deleteForward(sender) } }
    }

    private func commitText(typingShortcuts: Bool = false) {
        guard !rendering, markedUpdateDepth == 0, !hasMarkedText(), last.text != string else { return }
        let old = Array(last.text), new = Array(string)
        let prefix = zip(old, new).prefix { $0 == $1 }.count
        let suffix = zip(old.dropFirst(prefix).reversed(), new.dropFirst(prefix).reversed()).prefix { $0 == $1 }.count
        let start = String(old.prefix(prefix)).utf16.count
        let length = String(old.dropFirst(prefix).dropLast(suffix)).utf16.count
        let incoming = String(new.dropFirst(prefix).dropLast(suffix))
        replace(NSRange(location: start, length: length), with: incoming, selection: selectedRange(), name: "编辑文字", typingShortcuts: typingShortcuts)
        refreshMenu()
    }

    private func replace(_ range: NSRange, with text: String, selection: NSRange, name: String, typingShortcuts: Bool = false) {
        var blocks = BlockEdit.replace(last.blocks, range: range, with: text)
        if !text.isEmpty, !text.contains("\n"), !toggledFormats.isEmpty {
            let site = BlockEdit.blockLocation(in: blocks, offset: range.location)
            for (format, enabled) in toggledFormats {
                changeStyle(&blocks[site.index], format, start: site.offset, end: site.offset + text.utf16.count, enable: enabled)
            }
        }
        var caret = selection
        if !text.isEmpty, range.length == 0 {
            let site = BlockEdit.blockLocation(in: last.blocks, offset: range.location)
            if last.blocks.indices.contains(site.index), last.blocks[site.index].kind.isAtomic, site.offset == 1 {
                caret.location += 1 // A paragraph separator follows the protected embed.
            }
        }
        if typingShortcuts, selection.length == 0, !blocks.isEmpty, [" ", "　", "*", "_", "~", "`"].contains(text) {
            let point = BlockEdit.blockLocation(in: blocks, offset: caret.location)
            let block = blocks[point.index]
            if (text == " " || text == "　"), let shortcut = BlockEdit.applyTypingMarker(in: blocks, at: caret.location) {
                blocks = shortcut.blocks
                caret.location = shortcut.caret
            } else if block.kind.hasEditableText, block.kind != .code,
                      let inline = MarkdownDocument.inlineShortcut(in: block.text, endingAt: point.offset) {
                let lower = caret.location - point.offset + inline.range.location
                blocks = BlockEdit.replace(blocks, range: NSRange(location: lower, length: inline.range.length), with: inline.content)
                let upper = inline.range.location + inline.content.utf16.count
                for style in inline.formats {
                    changeStyle(&blocks[point.index], style, start: inline.range.location, end: upper, enable: true)
                }
                caret.location = lower + inline.content.utf16.count
            }
        }
        apply(State(blocks: blocks, selected: caret, draftID: last.draftID), name: name)
    }

    @discardableResult private func apply(_ proposed: State, name: String) -> Bool {
        var next = proposed
        next.normalizeDraft()
        let previous = last
        guard next.savedBlocks == previous.savedBlocks || save(next.savedBlocks) else { render(previous); return false }
        history.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated { editor.apply(previous, name: name) }
        }
        history.setActionName(name)
        render(next, revealCaret: true)
        return true
    }

    private func render(_ next: State, revealCaret: Bool = false) {
        let origin = editOrigin ?? enclosingScrollView?.contentView.bounds.origin
        let hoveredID = hover.flatMap { last.blocks.indices.contains($0) ? last.blocks[$0].id : nil }
        rendering = true
        defer {
            if let origin { restoreViewport(origin) }
            rendering = false
            if revealCaret, editDepth == 0 { revealCaretIfNeeded() }
            if dragSource == nil, let hoveredID {
                codeToolIndex = nil
                if let point = hoverPointInWindow { positionGutter(at: hoveredBlock(at: convert(point, from: nil))) }
                else { positionGutter(at: last.blocks.firstIndex { $0.id == hoveredID }) }
            }
        }
        last = next
        if string != next.text { string = next.text }
        paintStyles()
        (enclosingScrollView as? EditorScroll)?.updateDocumentHeight()
        let length = next.text.utf16.count
        let start = min(length, next.selected.location)
        let range = NSRange(location: start, length: min(length - start, next.selected.length))
        if range != selectedRange() { setSelectedRange(range) }
        previousSelection = range
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard !hasMarkedText() else { return }
        paintStyles(); needsDisplay = true
    }

    private func typeface(for kind: Block.Kind, headingLevel: Int? = nil) -> NSFont {
        switch kind {
        case .heading:
            let level = min(6, max(1, headingLevel ?? 2))
            return .systemFont(ofSize: [29, 24, 21, 18, 17, 16][level - 1], weight: .semibold)
        case .code: return NSFont(name: "Menlo-Regular", size: 14) ?? .monospacedSystemFont(ofSize: 14, weight: .regular)
        case .divider: return .systemFont(ofSize: 10)
        default: return .systemFont(ofSize: DocumentTypography.body)
        }
    }

    private func paintStyles() {
        guard let storage = textStorage else { return }
        let old = selectedRange()
        let clipOrigin = enclosingScrollView?.contentView.bounds.origin
        defer { if let clipOrigin, !rendering { restoreViewport(clipOrigin) } }
        var start = 0
        var finalAttributes: [NSAttributedString.Key: Any]?
        storage.beginEditing()
        for (index, block) in last.blocks.enumerated() {
            let count = block.text.utf16.count
            let whole = NSRange(location: start, length: count + (index + 1 < last.blocks.count ? 1 : 0))
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = block.kind == .code ? 4 : block.kind == .heading ? 3 : 5.5
            let previous = index > 0 ? last.blocks[index - 1] : nil
            paragraph.paragraphSpacingBefore = DocumentTypography.space(before: block, after: previous)
            switch block.kind {
            case .bullet, .todo:
                paragraph.firstLineHeadIndent = DocumentTypography.listIndent; paragraph.headIndent = DocumentTypography.listIndent
            case .numbered:
                // Leave room for the number, including a multi-digit marker.
                paragraph.firstLineHeadIndent = 38; paragraph.headIndent = 38
            case .quote:
                paragraph.firstLineHeadIndent = DocumentTypography.quoteIndent; paragraph.headIndent = DocumentTypography.quoteIndent
            case .code:
                paragraph.firstLineHeadIndent = 20; paragraph.headIndent = 20; paragraph.tailIndent = -20
                if block.codeWrap == false { paragraph.lineBreakMode = .byClipping }
            case .embed, .table:
                let kind = block.embed?.kind ?? .bookmark
                let height = block.table.map { tableRows($0, session: tables[block.id]?.session).height } ?? embedHeight(block, kind: kind)
                paragraph.lineSpacing = 0
                paragraph.minimumLineHeight = height
                paragraph.maximumLineHeight = height
            default: break
            }
            let face = typeface(for: block.kind, headingLevel: block.headingLevel)
            var attributes: [NSAttributedString.Key: Any] = [.font: face, .paragraphStyle: paragraph,
                .foregroundColor: NSColor(block.kind == .todo && block.checked ? Color.sub : Color.ink)]
            if block.kind.isAtomic { attributes[.foregroundColor] = NSColor.clear }
            if block.kind == .todo && block.checked { attributes[.strikethroughStyle] = 1 }
            if whole.length > 0, NSMaxRange(whole) <= storage.length {
                storage.setAttributes(attributes, range: whole)
                if !block.kind.isAtomic, block.kind != .code, block.text.range(of: "http", options: .caseInsensitive) != nil {
                    let text = block.text as NSString
                    Self.webLinks?.enumerateMatches(in: block.text, range: NSRange(location: 0, length: count)) { match, _, _ in
                        guard let match, let url = Self.explicitWebURL(text.substring(with: match.range)) else { return }
                        storage.addAttributes([.link: url, .foregroundColor: NSColor(Color.actionBlue), .underlineStyle: 1],
                                              range: NSRange(location: start + match.range.location, length: match.range.length))
                    }
                }
                if block.kind == .code, let language = block.codeLanguage, language != "纯文本" {
                    paintCode(block.text, in: storage, start: start)
                }
                for style in block.styles ?? [] where style.start >= 0 && style.length > 0 && style.start < count {
                    let range = NSRange(location: start + style.start, length: min(style.length, count - style.start))
                    switch style.format {
                    case .bold, .italic:
                        var existing: [(NSRange, NSFont)] = []
                        storage.enumerateAttribute(.font, in: range) { font, range, _ in existing.append((range, (font as? NSFont) ?? face)) }
                        for (range, current) in existing {
                            storage.addAttribute(.font, value: NSFontManager.shared.convert(current, toHaveTrait: style.format == .bold ? .boldFontMask : .italicFontMask), range: range)
                        }
                    case .link:
                        if let url = MarkdownDocument.linkedURL(style.url) {
                            storage.addAttributes([.link: url, .foregroundColor: NSColor(Color.actionBlue), .underlineStyle: 1], range: range)
                        }
                    case .underline: storage.addAttribute(.underlineStyle, value: 1, range: range)
                    case .strike: storage.addAttribute(.strikethroughStyle, value: 1, range: range)
                    case .inlineCode:
                        storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: max(11, face.pointSize - 2), weight: .regular),
                                               .foregroundColor: NSColor(Color.codeLiteral), .inlineCodeChip: true], range: range)
                        storage.addAttribute(.kern, value: 0.75, range: range) // grid: ok typographic spacing
                    case .textColor, .highlight: break // Apply these after code and link defaults.
                    }
                }
                if count > 0, block.styles?.contains(where: { $0.format == .inlineCode }) == true {
                    storage.spaceInlineCode(in: NSRange(location: start, length: count))
                }
                for style in block.styles ?? [] where (style.format == .textColor || style.format == .highlight) && style.start >= 0 && style.start < count && style.length > 0 {
                    guard let rgb = style.rgb else { continue }
                    let range = NSRange(location: start + style.start, length: min(style.length, count - style.start))
                    let color = Color(rgb: rgb)
                    if style.format == .highlight {
                        var parts: [(NSRange, Bool)] = []
                        storage.enumerateAttribute(.inlineCodeChip, in: range) { value, span, _ in
                            parts.append((span, value as? Bool == true))
                        }
                        for (span, isCode) in parts {
                            storage.addAttribute(isCode ? .inlineCodeTint : .backgroundColor, value: NSColor(color.opacity(0.26)), range: span)
                        }
                    } else {
                        storage.addAttribute(.foregroundColor, value: NSColor(color), range: range)
                    }
                }
            }
            if index == last.blocks.count - 1 {
                finalAttributes = attributes
            }
            start += count + 1
        }
        blockTypesetter?.finalBlockAttributes = finalAttributes
        storage.endEditing()
        if NSMaxRange(old) <= storage.length, old != selectedRange() { setSelectedRange(old) }
        if old.location == storage.length, last.blocks.last?.text.isEmpty == true, let finalAttributes {
            typingAttributes = finalAttributes
        }
    }

    func format(_ format: Block.Format) {
        guard !hasMarkedText(), !last.blocks.isEmpty else { return }
        _ = window?.makeFirstResponder(self)
        let selection = selectedRange()
        let cursor = BlockEdit.blockLocation(in: last.blocks, offset: selection.location)
        if selection.length == 0 {
            let enabled = (last.blocks[cursor.index].styles ?? []).contains { $0.format == format && $0.start < cursor.offset && $0.start + $0.length >= cursor.offset }
            toggledFormats[format] = !(toggledFormats[format] ?? enabled)
            return
        }
        var next = last
        var offset = 0
        var ranges: [(Int, Int, Int)] = []
        for (i, block) in next.blocks.enumerated() {
            let end = offset + block.text.utf16.count
            let a = max(selection.location, offset), b = min(NSMaxRange(selection), end)
            if b > a { ranges.append((i, a - offset, b - offset)) }
            offset = end + 1
        }
        let allStyled = ranges.allSatisfy { i, a, b in (next.blocks[i].styles ?? []).contains { $0.format == format && $0.start <= a && $0.start + $0.length >= b } }
        for (i, a, b) in ranges { changeStyle(&next.blocks[i], format, start: a, end: b, enable: !allStyled) }
        next.selected = selection
        apply(next, name: "设置文字样式")
    }

    private func changeStyle(_ block: inout Block, _ format: Block.Format, start: Int, end: Int, enable: Bool, rgb: UInt32? = nil) {
        var styles: [Block.InlineStyle] = []
        for style in block.styles ?? [] {
            let hi = style.start + style.length
            if style.format != format || hi <= start || style.start >= end { styles.append(style); continue }
            if style.start < start { styles.append(.init(start: style.start, length: start - style.start, format: format, rgb: style.rgb, url: style.url)) }
            if hi > end { styles.append(.init(start: end, length: hi - end, format: format, rgb: style.rgb, url: style.url)) }
        }
        if enable { styles.append(.init(start: start, length: end - start, format: format, rgb: rgb)) }
        block.styles = styles
    }

    private func start(of index: Int) -> Int { last.blocks.prefix(index).reduce(0) { $0 + $1.text.utf16.count + 1 } }

    func focusBody() { _ = window?.makeFirstResponder(self) }

    func focusFirstTableForSnapshot() {
        guard let session = tables.values.first?.session else { return }
        let cell = DocumentTable.Position(row: 1, column: 0)
        session.select(cell)
        switch ProcessInfo.processInfo.environment["APP_PAGE"] {
        case "document-table-settings": session.settingsVisible = true
        case "document-table-cell-menu": session.openCellMenu(at: cell)
        default: break
        }
    }

    func showMenuForSnapshot() {
        guard !last.blocks.isEmpty else { return }
        focusBody()
        insertBlockMenu(at: 0)
    }

    func focusCodeForSnapshot() {
        guard let index = last.blocks.firstIndex(where: { $0.kind == .code }) else { return }
        focusBody()
        let range = NSRange(location: start(of: index) + last.blocks[index].text.utf16.count, length: 0)
        setSelectedRange(range)
        scrollRangeToVisible(range)
        positionGutter(at: index)
    }

    private func insertBlockMenu(at current: Int) {
        guard last.blocks.indices.contains(current), !hasMarkedText() else { return }
        closeFormatting(); focusBody()
        if last.blocks[current].text.isEmpty {
            insertText("/", replacementRange: NSRange(location: start(of: current), length: 0))
        } else {
            var next = last
            next.blocks.insert(Block("/"), at: current + 1)
            next.selected = NSRange(location: start(of: current + 1) + 1, length: 0)
            apply(next, name: "插入块")
        }
        dismissedCommand = nil; refreshMenu()
    }

    func applyFormattingColor(_ kind: Block.Format, rgb: UInt32?) {
        let selection = selectedRange()
        guard !hasMarkedText(), selection.length > 0, kind == .textColor || kind == .highlight else { return }
        var next = last
        var offset = 0
        for (index, block) in next.blocks.enumerated() {
            let end = offset + block.text.utf16.count
            let from = max(offset, selection.location), to = min(end, NSMaxRange(selection))
            if from < to, !block.kind.isAtomic, block.kind != .divider {
                changeStyle(&next.blocks[index], kind, start: from - offset, end: to - offset, enable: rgb != nil, rgb: rgb)
            }
            offset = end + 1
        }
        if next.blocks != last.blocks { next.selected = selection; apply(next, name: "设置文字颜色") }
        if formattingPanel != nil { formattingColor = nil; showFormatting() }
    }

    func showFormatting() {
        let range = selectedRange()
        guard let parent = window, parent.firstResponder === self, range.length > 0, !hasMarkedText() else { closeFormatting(); return }
        closeMenu()
        let panel = formattingPanel ?? makePanel(in: parent)
        formattingPanel = panel
        positionGutter(at: nil)
        panel.appearance = effectiveAppearance
        let content: AnyView
        if let formattingColor {
            content = AnyView(InlineColorChoices(title: formattingColor == .highlight ? "高亮颜色" : "文字颜色") { [weak self] color in
                self?.applyFormattingColor(formattingColor, rgb: color)
            })
        } else {
            content = AnyView(SelectionFormatting(apply: { [weak self] style in self?.format(style) }, color: { [weak self] kind in
                self?.formattingColor = kind; self?.showFormatting()
            }))
        }
        installSelectionPanel(panel, content: content, anchor: firstRect(forCharacterRange: range, actualRange: nil), in: parent)
    }

    private func makePanel(in parent: NSWindow) -> NSPanel { makeEditorPanel(in: parent) }

    func closeFormatting() {
        if let formattingPanel { formattingPanel.parent?.removeChildWindow(formattingPanel); formattingPanel.orderOut(nil); self.formattingPanel = nil }
        formattingColor = nil
    }

    private static let webLinks = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static func explicitWebURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://") else { return nil }
        return DocumentEmbed.webURL(trimmed)
    }

    @discardableResult private func offerLinkChoice(continueOnReturn: Bool) -> Bool {
        guard let parent = window, parent.firstResponder === self, !hasMarkedText(), !last.blocks.isEmpty else { return false }
        let range = selectedRange()
        guard range.length == 0 else { return false }
        let position = BlockEdit.blockLocation(in: last.blocks, offset: range.location)
        let block = last.blocks[position.index]
        guard block.kind == .paragraph, position.offset == block.text.utf16.count,
              let url = Self.explicitWebURL(block.text) else { return false }
        closeMenu(); closeFormatting(); closeLinkMenu()
        linkTarget = LinkTarget(block: block.id, text: block.text, url: url, continueOnReturn: continueOnReturn)
        linkChoice = .url
        linkPanel = makePanel(in: parent)
        drawLinkMenu()
        return true
    }

    private func drawLinkMenu() {
        guard let parent = window, let panel = linkPanel else { return }
        let menu = LinkPasteMenu(choice: linkChoice) { [weak self] in self?.chooseLink($0) }
        let host = NSHostingView(rootView: menu)
        panel.appearance = effectiveAppearance
        panel.contentView = host
        let size = host.fittingSize
        let anchor = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        let safe = (parent.screen ?? NSScreen.main)?.visibleFrame ?? parent.frame
        let x = min(max(safe.minX + 8, anchor.minX), safe.maxX - size.width - 8)
        let below = anchor.minY - size.height - 6
        let y = min(max(safe.minY + 8, below < safe.minY ? anchor.maxY + 6 : below), safe.maxY - size.height - 8)
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        // The child stays offscreen in noninteractive fixtures.
        if parent.isVisible { panel.orderFront(nil) }
    }

    fileprivate func closeLinkMenu() {
        if let linkPanel { linkPanel.parent?.removeChildWindow(linkPanel); linkPanel.orderOut(nil) }
        linkPanel = nil; linkTarget = nil
    }

    private func chooseLink(_ choice: LinkChoice) {
        guard let target = linkTarget else { return }
        closeLinkMenu()
        guard let index = last.blocks.firstIndex(where: { $0.id == target.block && $0.text == target.text }) else { return }
        if choice == .url {
            if target.continueOnReturn { focusParagraph(after: index, reuseNext: false) }
            return
        }
        let offset = start(of: index)
        var next = last
        var bookmark = Block(embed: DocumentEmbed(.bookmark, source: target.url)); bookmark.id = target.block
        next.blocks[index] = bookmark
        if index + 1 == next.blocks.count || next.blocks[index + 1].kind != .paragraph { next.blocks.insert(Block(), at: index + 1) }
        next.selected = NSRange(location: offset + bookmark.text.utf16.count + 1, length: 0)
        focusBody()
        apply(next, name: "插入网页卡片")
    }

    private func refreshMenu() {
        guard !hasMarkedText(), !last.blocks.isEmpty, window?.firstResponder === self, last.text != dismissedCommand,
              selectedRange().length == 0 else { closeMenu(); return }
        let cursor = BlockEdit.blockLocation(in: last.blocks, offset: selectedRange().location)
        let block = last.blocks[cursor.index]
        guard (block.text.hasPrefix("/") || block.text.hasPrefix("／")), cursor.offset == block.text.utf16.count,
              !block.text.contains("\u{2028}") else { closeMenu(); return }
        let query = String(block.text.dropFirst()).trimmingCharacters(in: .whitespaces).lowercased()
        let options = BlockMenuEntry.all.filter { $0.matches(query) }
        if entries != options { menuIndex = 0 }
        entries = options
        queryRange = NSRange(location: start(of: cursor.index), length: block.text.utf16.count)
        showMenu()
    }
    private func stepMenu(_ delta: Int) {
        guard !entries.isEmpty else { return }
        menuIndex = (menuIndex + delta + entries.count) % entries.count
        showMenu()
    }
    private func choose(_ entry: BlockMenuEntry) {
        let kind = entry.kind
        guard let command = queryRange, !hasMarkedText() else { return }
        let index = BlockEdit.blockLocation(in: last.blocks, offset: command.location).index
        closeMenu()
        if kind == .table {
            var next = last
            var block = Block(table: .init()); block.id = next.blocks[index].id
            next.blocks[index] = block
            if index + 1 == next.blocks.count || next.blocks[index + 1].kind != .paragraph {
                next.blocks.insert(Block(), at: index + 1)
            }
            next.selected = NSRange(location: command.location, length: 0)
            if apply(next, name: "插入表格") {
                if let hosted = tables[block.id] {
                    _ = hosted.view.scrollToVisible(NSRect(x: 0, y: 0, width: hosted.view.bounds.width, height: 100))
                    hosted.session.select(.init(row: 0, column: 0))
                }
            }
            return
        }
        if let embedKind = entry.embedKind {
            let id = last.blocks[index].id
            requestEmbed?(embedKind, nil) { [weak self] embed in
                guard let self, let position = self.last.blocks.firstIndex(where: { $0.id == id }) else { return }
                var next = self.last
                var block = Block(embed: embed); block.id = id
                next.blocks[position] = block
                if position + 1 == next.blocks.count || next.blocks[position + 1].kind != .paragraph {
                    next.blocks.insert(Block(), at: position + 1)
                }
                next.selected = NSRange(location: self.start(of: position) + 2, length: 0)
                self.focusBody()
                self.apply(next, name: "嵌入\(embed.kind.label)")
            }
            return
        }
        var next = last
        next.blocks[index].kind = kind; next.blocks[index].text = ""; next.blocks[index].styles = []; next.blocks[index].checked = false
        next.blocks[index].headingLevel = entry.level
        if kind == .divider { next.blocks.insert(Block(), at: index + 1) }
        next.selected = NSRange(location: command.location + (kind == .divider ? 1 : 0), length: 0)
        apply(next, name: "插入\(entry.label)")
        _ = window?.makeFirstResponder(self)
    }
    private func setKind(_ kind: Block.Kind, at index: Int, level: Int? = nil, moveCaret: Bool = false) {
        guard let changed = BlockEdit.convert(last.blocks[index], to: kind, headingLevel: level) else { return }
        var next = last
        next.blocks[index] = changed
        if moveCaret {
            let offset = start(of: index)
            let selection = selectedRange()
            let end = offset + changed.text.utf16.count
            if selection.location < offset || NSMaxRange(selection) > end {
                next.selected = NSRange(location: min(end, max(offset, selection.location)), length: 0)
            }
        }
        if changed != last.blocks[index] || next.selected != last.selected { apply(next, name: "转换区块") }
    }

    private func showMenu() {
        guard let parent = window, let queryRange else { return }
        closeFormatting()
        let panel = slashPanel ?? makePanel(in: parent)
        if slashPanel == nil { positionGutter(at: nil) }
        slashPanel = panel
        panel.appearance = effectiveAppearance
        panel.contentView = NSHostingView(rootView: SlashMenu(entries: entries, current: menuIndex) { [weak self] kind in self?.choose(kind) }.focusEffectDisabled())
        let height = CGFloat(max(1, min(9, entries.count)) * 32 + 64)
        let anchor = firstRect(forCharacterRange: NSRange(location: queryRange.location, length: 0), actualRange: nil)
        let safe = (parent.screen ?? NSScreen.main)?.visibleFrame ?? parent.frame
        let x = min(max(safe.minX + 8, anchor.minX), safe.maxX - 256)
        let y = anchor.minY - height - 6 < safe.minY ? min(safe.maxY - height, anchor.maxY + 6) : anchor.minY - height - 6
        panel.setFrame(NSRect(x: x, y: y, width: 248, height: height), display: true)
        panel.orderFront(nil)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .inVisibleRect], owner: self)
        tracking = area; addTrackingArea(area)
    }
    override func scrollWheel(with event: NSEvent) {
        closeFormatting(); closeBlockMenu(); closeMenu(); positionGutter(at: nil)
        super.scrollWheel(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        refreshGutter(afterLeaving: event)
        if let pointer = pointer(at: point) { pointer.set() }
    }
    override func mouseExited(with event: NSEvent) { refreshGutter(afterLeaving: event); super.mouseExited(with: event) }

    private struct TextLine {
        let rect: NSRect
        let fragment: NSRect
        let baseline: CGFloat
        let center: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
    }

    /// Used line rect excludes paragraph margins and line spacing. Glyph locations are relative to the full fragment.
    private func textLine(at character: Int, fallback: NSFont) -> TextLine? {
        guard let layoutManager, let textContainer else { return nil }
        let origin = textContainerOrigin
        let length = (string as NSString).length
        let used: NSRect
        let fragmentRect: NSRect
        let baseline: CGFloat
        let font: NSFont
        if character >= length, string.isEmpty || string.hasSuffix("\n") || string.hasSuffix("\u{2028}") {
            layoutManager.ensureLayout(for: textContainer)
            let extra = layoutManager.extraLineFragmentUsedRect
            font = blockTypesetter?.finalBlockAttributes?[.font] as? NSFont ?? fallback
            let height = layoutManager.defaultLineHeight(for: font)
            used = extra.height <= 0 ? NSRect(x: 0, y: 0, width: textContainer.size.width, height: height) : extra
            fragmentRect = layoutManager.extraLineFragmentRect.isEmpty ? used : layoutManager.extraLineFragmentRect
            baseline = used.minY + min(used.height, layoutManager.defaultBaselineOffset(for: font))
        } else {
            guard length > 0 else { return nil }
            let index = min(character, length - 1)
            let glyph = layoutManager.glyphIndexForCharacter(at: index)
            var line = NSRange()
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
            fragmentRect = fragment
            used = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            font = textStorage?.attribute(.font, at: index, effectiveRange: nil) as? NSFont ?? fallback
            if (string as NSString).character(at: index) == 10, line.length == 1 {
                // TextKit gives a standalone newline a different glyph baseline than a typed letter.
                baseline = used.minY + layoutManager.defaultBaselineOffset(for: font)
            } else {
                baseline = fragment.minY + layoutManager.location(forGlyphAt: line.location).y
            }
        }
        let rect = used.offsetBy(dx: origin.x, dy: origin.y)
        let y = baseline + origin.y
        return TextLine(rect: rect, fragment: fragmentRect.offsetBy(dx: origin.x, dy: origin.y), baseline: y, center: y - font.capHeight / 2,
                        ascent: min(font.ascender, max(0, y - rect.minY)),
                        descent: min(-font.descender, max(0, rect.maxY - y)))
    }

    private func blockLines(_ index: Int, start: Int) -> (first: TextLine, last: TextLine)? {
        let block = last.blocks[index]
        let face = typeface(for: block.kind, headingLevel: block.headingLevel)
        guard let first = textLine(at: start, fallback: face) else { return nil }
        let count = block.text.utf16.count
        // A final in-block newline is an editable line, not inter-block spacing.
        let end = start + (block.text.hasSuffix("\u{2028}") ? count : max(0, count - 1))
        return (first, end == start ? first : textLine(at: end, fallback: face) ?? first)
    }

    private func row(at point: NSPoint) -> Int? {
        var offset = 0
        var active: Int?
        for (i, block) in last.blocks.enumerated() {
            guard let line = textLine(at: offset, fallback: typeface(for: block.kind)), line.rect.minY - 3 <= point.y else { break }
            active = i
            offset += block.text.utf16.count + 1
        }
        return active
    }

    private var caretOnEmbed: Bool {
        guard !last.blocks.isEmpty, selectedRange().length == 0, !hasMarkedText() else { return false }
        let position = BlockEdit.blockLocation(in: last.blocks, offset: selectedRange().location)
        return last.blocks[position.index].kind.isAtomic
    }

    override func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        // There is no text input position to advertise on a hosted block's placeholder glyph.
        if caretOnEmbed, range.length == 0, range.location == selectedRange().location {
            actualRange?.pointee = NSRange(location: NSNotFound, length: 0)
            return .zero
        }
        return super.firstRect(forCharacterRange: range, actualRange: actualRange)
    }

    override func accessibilityFrame(for range: NSRange) -> NSRect {
        // Accessibility clients must follow the same caret as input methods, not the preceding glyph's frame.
        if range.length == 0, range == selectedRange(), !hasMarkedText() {
            return firstRect(forCharacterRange: range, actualRange: nil)
        }
        return super.accessibilityFrame(for: range)
    }

    override var shouldDrawInsertionPoint: Bool { super.shouldDrawInsertionPoint && !caretOnEmbed }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        guard !caretOnEmbed else { return }
        let location = selectedRange().location
        let face = typingAttributes[.font] as? NSFont ?? typeface(for: .paragraph)
        guard let line = textLine(at: location, fallback: face), rect.intersects(line.rect.insetBy(dx: -2, dy: -4)) else {
            super.drawInsertionPoint(in: rect, color: insertionPointColor, turnedOn: flag)
            return
        }
        // Keep AppKit's blink/IME behavior; trim the drawn caret to the current glyph line.
        let top = max(rect.minY, line.baseline - line.ascent)
        let bottom = min(rect.maxY, line.baseline + line.descent)
        let caret = NSRect(x: rect.minX, y: top, width: 1, height: max(1, bottom - top))
        super.drawInsertionPoint(in: caret, color: insertionPointColor, turnedOn: flag || isCaretSnapshot())
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        var offset = 0
        let origin = textContainerOrigin
        for (i, block) in last.blocks.enumerated() {
            defer { offset += block.text.utf16.count + 1 }
            guard block.kind == .code, let lines = blockLines(i, start: offset) else { continue }
            let top = max(3, lines.first.rect.minY - DocumentTypography.codeTop)
            let surface = NSRect(x: origin.x + 4, y: top, width: max(0, bounds.width - origin.x * 2 - 8),
                                 height: lines.last.rect.maxY + DocumentTypography.codeBottom - top)
            guard surface.intersects(rect) else { continue }
            NSColor(Color.codePaper).setFill()
            NSBezierPath(roundedRect: surface, xRadius: Corners.card, yRadius: Corners.card).fill()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty, last.blocks.count <= 1, last.blocks.first?.kind == .paragraph {
            let face = typeface(for: .paragraph)
            let line = textLine(at: 0, fallback: face)
            ("按 / 插入区块" as NSString).draw(at: NSPoint(x: textContainerOrigin.x + 4, y: (line?.baseline ?? textContainerOrigin.y + face.ascender) - face.ascender),
                withAttributes: [.font: face, .foregroundColor: NSColor(Color.sub)])
        }
        var list = 0, offset = 0
        let guideX = textContainerOrigin.x
        for (i, block) in last.blocks.enumerated() {
            defer { offset += block.text.utf16.count + 1 }
            if block.kind == .numbered { list += 1 } else { list = 0 }
            let needsMark = [.bullet, .numbered, .todo, .quote, .divider].contains(block.kind)
            guard needsMark, let lines = blockLines(i, start: offset),
                  lines.first.rect.union(lines.last.rect).intersects(dirtyRect.insetBy(dx: -60, dy: -8)) else { continue }
            let centerY = lines.first.center
            switch block.kind {
            case .bullet:
                NSColor(Color.ink).setFill()
                NSBezierPath(ovalIn: NSRect(x: guideX + 9, y: centerY - 2.5, width: 5, height: 5)).fill() // grid: ok typographic bullet
            case .numbered:
                let face = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
                ("\(list)." as NSString).draw(at: NSPoint(x: guideX + 4, y: lines.first.baseline - face.ascender),
                    withAttributes: [.font: face, .foregroundColor: NSColor(Color.ink)])
            case .todo:
                let square = NSRect(x: guideX + 5, y: centerY - 7, width: 14, height: 14) // grid: ok aligned to body glyphs
                let box = NSBezierPath(roundedRect: square, xRadius: 3, yRadius: 3)
                if block.checked {
                    NSColor(Color.ink).setFill(); box.fill()
                    NSColor(Color.page).setStroke()
                    let path = NSBezierPath(); path.move(to: NSPoint(x: square.minX + 3, y: square.midY));
                    path.line(to: NSPoint(x: square.midX - 1, y: square.maxY - 4)); path.line(to: NSPoint(x: square.maxX - 3, y: square.minY + 4)); path.lineWidth = 1.5; path.stroke()
                } else { NSColor(Color.quoteRule).setStroke(); box.stroke() }
            case .divider:
                NSColor(Color.rule).setFill()
                NSBezierPath(rect: NSRect(x: guideX + 4, y: centerY.rounded(), width: max(1, bounds.width - guideX * 2 - 8), height: 1)).fill()
            case .quote:
                NSColor(Color.ink.opacity(0.78)).setFill()
                let top = (lines.first.baseline - lines.first.ascent - 1).rounded()
                let bottom = (lines.last.baseline + lines.last.descent + 1).rounded()
                NSBezierPath(roundedRect: NSRect(x: guideX + 4, y: top, width: 3, height: max(1, bottom - top)), xRadius: 1, yRadius: 1).fill() // grid: ok typographic quote rule
            default: break
            }
        }
    }
    override func rightMouseDown(with event: NSEvent) {
        showTextContextMenu(at: convert(event.locationInWindow, from: nil))
    }

    override func menu(for event: NSEvent) -> NSMenu? { nil }

    override func mouseDown(with event: NSEvent) {
        guard isInteractive else { return }
        if event.modifierFlags.contains(.control) {
            showTextContextMenu(at: convert(event.locationInWindow, from: nil))
            return
        }
        closeFormatting(); closeBlockMenu()
        let point = convert(event.locationInWindow, from: nil)
        if !hasMarkedText(), let index = hoveredBlock(at: point), let lines = blockLines(index, start: start(of: index)) {
            let x = textContainerOrigin.x
            let handleCenter = gutterCenter(for: index, line: lines.first)
            let onHandle = abs(handleCenter - point.y) < 13
            positionGutter(at: index)
            if let handle = gutterHandle(at: point) { beginGutterAction(add: handle.add, event: event); return }
            if onHandle, last.blocks[index].kind == .todo, (x...(x + 21)).contains(point.x) {
                var next = last; next.blocks[index].checked.toggle(); apply(next, name: "切换待办"); return
            }
        }
        guard !isHostedRow(at: point.y) else { return }
        super.mouseDown(with: event)
        showFormatting()
    }
    override func mouseDragged(with event: NSEvent) {
        if dragSource != nil { updateBlockDrag(event) } else { super.mouseDragged(with: event) }
    }
    override func mouseUp(with event: NSEvent) {
        if dragSource != nil { endBlockDrag(event) } else { super.mouseUp(with: event) }
    }

    private func hoveredBlock(at point: NSPoint) -> Int? {
        guard isInteractive, !hasEditorMenu, visibleRect.contains(point) else { return nil }
        let row = row(at: point) ?? 0
        for i in [row + 1, row] where last.blocks.indices.contains(i) {
            guard let lines = blockLines(i, start: start(of: i)) else { continue }
            if last.blocks[i].kind.isAtomic, point.y >= lines.first.fragment.minY, point.y <= lines.first.fragment.maxY { return i }
            let code = last.blocks[i].kind == .code
            let top = lines.first.rect.minY - (code ? 31 : 3)
            let bottom = lines.last.rect.maxY + (code ? 14 : 3)
            if point.y >= top, point.y <= bottom { return i }
        }
        return nil
    }

    func refreshGutter(afterLeaving event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hoverPointInWindow = visibleRect.contains(point) ? event.locationInWindow : nil
        positionGutter(at: hoveredBlock(at: point))
    }

    private func gutterCenter(for index: Int, line: TextLine) -> CGFloat {
        switch last.blocks[index].kind {
        case .code: max(3, line.rect.minY - DocumentTypography.codeTop) + 14
        case .embed, .table: line.fragment.minY + 15
        default: line.center
        }
    }

    private func positionGutter(at index: Int?) {
        guard dragSource == nil, !codeMenusOpen else { return }
        hover = index
        guard let index, let lines = blockLines(index, start: start(of: index)) else {
            addHandle.isHidden = true; moveHandle.isHidden = true; codeTools.isHidden = true; return
        }
        let wideTable = last.blocks[index].table?.wide == true
        let x = wideTable ? min(52, textContainerOrigin.x) : textContainerOrigin.x
        let y = (gutterCenter(for: index, line: lines.first) - 11).rounded()
        for (handle, left) in [(addHandle, x - 47), (moveHandle, x - 25)] {
            handle.frame = NSRect(x: left, y: y, width: 20, height: 22) // grid: ok alignment to text midpoint
            handle.isHidden = false
        }
        if last.blocks[index].kind == .code { showCodeTools(at: index, top: max(3, lines.first.rect.minY - DocumentTypography.codeTop)) }
        else { codeTools.isHidden = true }
    }

    private func gutterHandle(at point: NSPoint) -> BlockHandle? {
        guard visibleRect.contains(point) else { return nil }
        return [addHandle, moveHandle].first { !$0.isHidden && $0.frame.contains(point) }
    }

    func hideBlockControls() { closeBlockMenu(); cancelBlockDrag(); positionGutter(at: nil) }

    func activateGutter(add: Bool) -> Bool {
        guard let hover, !hasMarkedText() else { return false }
        if add { insertBlockMenu(at: hover) } else { showBlockActions(at: hover) }
        return true
    }

    func beginGutterAction(add: Bool, event: NSEvent) {
        guard let index = hover, !hasMarkedText() else { return }
        closeMenu(); closeFormatting(); closeBlockMenu()
        if add { insertBlockMenu(at: index); return }
        window?.makeFirstResponder(self)
        dragSource = index
        dragOrigin = convert(event.locationInWindow, from: nil)
        pressWindowPoint = event.locationInWindow
    }

    func updateBlockDrag(_ event: NSEvent) {
        guard let source = dragSource else { return }
        let point = convert(event.locationInWindow, from: nil)
        if dragGhost == nil {
            guard hypot(point.x - dragOrigin.x, point.y - dragOrigin.y) >= 4,
                  let lines = blockLines(source, start: start(of: source)) else { return }
            let width = min(max(bounds.width - textContainerOrigin.x * 2, 200), 560)
            let height = min(max(lines.last.rect.maxY - lines.first.rect.minY + 16, 36), 120)
            let block = last.blocks[source]
            let title = block.table.map { "表格 · \($0.rows.count) 行 × \($0.columns.count) 列" } ?? block.embed.map { $0.title ?? $0.kind.label } ?? block.text.replacingOccurrences(of: "\u{2028}", with: "\n")
            let ghost = NSHostingView(rootView: BlockDragPreview(text: title, kind: last.blocks[source].kind))
            ghost.frame = NSRect(x: textContainerOrigin.x, y: lines.first.rect.minY - 8, width: width, height: height)
            dragPointerOffset = NSPoint(x: dragOrigin.x - ghost.frame.minX, y: dragOrigin.y - ghost.frame.minY)
            addSubview(ghost); dragGhost = ghost
            codeTools.isHidden = true
            addHandle.isHidden = true; moveHandle.isHidden = true
            if window?.isKeyWindow == true { NSCursor.closedHand.push(); holdsDragCursor = true }
        }
        _ = autoscroll(with: event)
        let current = convert(event.locationInWindow, from: nil)
        dragGhost?.setFrameOrigin(NSPoint(x: current.x - dragPointerOffset.x, y: current.y - dragPointerOffset.y))
        if let gap = targetGap(at: current), let frame = dropGuideFrame(at: gap, source: source) {
            dropGuide.frame = frame
            if dropGuide.superview == nil { addSubview(dropGuide, positioned: .above, relativeTo: nil) }
        } else { dropGuide.removeFromSuperview() }
    }

    private func targetGap(at point: NSPoint) -> Int? {
        guard visibleRect.insetBy(dx: -8, dy: -4).contains(point) else { return nil }
        var offset = 0
        for (index, block) in last.blocks.enumerated() {
            defer { offset += block.text.utf16.count + 1 }
            if let frame = blockDropBounds(index, start: offset), point.y <= frame.midY { return index }
        }
        return last.blocks.count
    }

    func dropGuideFrame(at gap: Int, source: Int) -> NSRect? {
        guard (0...last.blocks.count).contains(gap), gap != source, gap != source + 1 else { return nil }
        let upper = gap > 0 ? blockDropBounds(gap - 1, start: start(of: gap - 1)) : nil
        let lower = gap < last.blocks.count ? blockDropBounds(gap, start: start(of: gap)) : nil
        // Align to the target, including wide tables, without ever drawing on the player's surface.
        guard let target = lower ?? upper else { return nil }
        let y: CGFloat
        if let upper, let lower {
            y = min(lower.minY - 2, (upper.maxY + lower.minY) / 2)
        } else if let lower { y = lower.minY - 4 }
        else { y = target.maxY + 4 }
        return NSRect(x: target.minX, y: y.rounded() - 1, width: target.width, height: 2)
    }

    private func blockDropBounds(_ index: Int, start: Int) -> NSRect? {
        let block = last.blocks[index]
        if let embed = embeds[block.id]?.view { return embed.frame }
        if let table = tables[block.id]?.view {
            return table.frame.insetBy(dx: DocumentTableView.sideGutter, dy: 0)
        }
        guard let lines = blockLines(index, start: start) else { return nil }
        let code = block.kind == .code
        let top = code ? max(3, lines.first.rect.minY - DocumentTypography.codeTop) : lines.first.rect.minY
        let bottom = lines.last.rect.maxY + (code ? DocumentTypography.codeBottom : 0)
        let x = textContainerOrigin.x + 4
        return NSRect(x: x, y: top, width: max(1, bounds.width - 2 * x), height: bottom - top)
    }

    func endBlockDrag(_ event: NSEvent) {
        guard let source = dragSource else { return }
        let point = convert(event.locationInWindow, from: nil)
        let press = pressWindowPoint ?? event.locationInWindow
        let movedPointer = dragGhost != nil || hypot(event.locationInWindow.x - press.x, event.locationInWindow.y - press.y) >= 4
        let gap = movedPointer ? targetGap(at: point) : nil
        cancelBlockDrag()
        if let gap { moveBlock(source, to: gap) }
        else if !movedPointer { showBlockActions(at: source) }
        positionGutter(at: hoveredBlock(at: point))
    }

    private func cancelBlockDrag() {
        dragGhost?.removeFromSuperview(); dragGhost = nil
        if holdsDragCursor { NSCursor.pop(); holdsDragCursor = false }
        dropGuide.removeFromSuperview()
        dragSource = nil; pressWindowPoint = nil
    }

    private func moveBlock(_ source: Int, to gap: Int) {
        guard let moved = BlockEdit.move(in: last.blocks, source: source, toGap: gap) else { return }
        let selection = NSRange(location: moved.blocks.prefix(moved.index).reduce(0) { $0 + $1.text.utf16.count + 1 }, length: 0)
        apply(State(blocks: moved.blocks, selected: selection, draftID: last.draftID), name: "移动区块")
    }

    private func copyBlock(_ index: Int) {
        guard last.blocks.indices.contains(index) else { return }
        let text = last.blocks[index].text.replacingOccurrences(of: "\u{2028}", with: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func showCodeTools(at index: Int, top: CGFloat) {
        guard last.blocks.indices.contains(index) else { return }
        let block = last.blocks[index]
        if codeToolIndex != index {
            codeTools.subviews.forEach { $0.removeFromSuperview() }
            let face = CodeToolbar(language: block.codeLanguage ?? "纯文本", wraps: block.codeWrap != false,
                                   copy: { [weak self] in self?.copyBlock(index) },
                                   wrap: { [weak self] in self?.editCode(index, language: nil, toggleWrap: true) },
                                   chooseLanguage: { [weak self] in self?.showLanguages(for: index) },
                                   more: { [weak self] in self?.showBlockActions(at: index, from: self?.codeTools) })
            let view = NSHostingView(rootView: face.focusEffectDisabled())
            view.frame = NSRect(x: 0, y: 0, width: 176, height: 28)
            codeTools.addSubview(view)
            codeToolIndex = index
        }
        codeTools.frame = NSRect(x: max(textContainerOrigin.x + 36, bounds.width - textContainerOrigin.x - 184), y: top + 3, width: 176, height: 28)
        codeTools.isHidden = false
    }

    private func editCode(_ index: Int, language: String?, toggleWrap: Bool = false) {
        guard last.blocks.indices.contains(index), last.blocks[index].kind == .code else { return }
        closeBlockMenu()
        var next = last
        if let language { next.blocks[index].codeLanguage = language }
        if toggleWrap { next.blocks[index].codeWrap = next.blocks[index].codeWrap == false }
        apply(next, name: language == nil ? "代码换行" : "设置代码语言")
    }

    private func showLanguages(for index: Int) {
        guard last.blocks.indices.contains(index) else { return }
        let selected = last.blocks[index].codeLanguage ?? "纯文本"
        let choices = ["纯文本", "Swift", "JavaScript", "TypeScript", "Python", "JSON", "Shell", "R"]
        presentBlockMenu(from: codeTools, width: 176, height: CGFloat(choices.count * 32 + 36)) {
            ActionMenu(heading: "代码语言", width: 176) {
                ForEach(choices, id: \.self) { item in
                    Button { [weak self] in self?.editCode(index, language: item) } label: {
                        ActionMenuRow(title: item, icon: "chevron.left.forwardslash.chevron.right", indicator: item == selected ? "checkmark" : nil)
                    }.buttonStyle(QuietButton())
                }
            }
        }
    }

    private func showBlockActions(at index: Int, from anchor: NSView? = nil, atPointer point: NSPoint? = nil) {
        guard last.blocks.indices.contains(index), !hasMarkedText() else { return }
        let available = last.blocks.count
        let kind = last.blocks[index].kind
        let code = kind == .code
        let canConvert = kind.hasEditableText
        let wraps = last.blocks[index].codeWrap != false
        let asset = last.blocks[index].embed
        let external = asset?.source ?? asset?.file.flatMap(attachmentURL)
        let height: CGFloat = 205 + (code ? 32 : 0) + (canConvert ? 32 : 0) + (external == nil ? 0 : 32)
        let source = anchor ?? moveHandle
        guard point != nil || !source.isHidden else { return }
        let frame = point.map { NSRect(origin: $0, size: .zero) } ?? convert(source.bounds, from: source)
        presentBlockMenu(at: frame, width: 200, height: height) {
            ActionMenu(heading: "区块操作", width: 200) {
                if canConvert {
                    Button { [weak self] in self?.showBlockConversions() } label: {
                        ActionMenuRow(title: "转换成", icon: "arrow.left.arrow.right", indicator: "chevron.right")
                    }.buttonStyle(QuietButton())
                        .onHover { [weak self] entered in if entered { self?.showBlockConversions() } }
                }
                Button { [weak self] in self?.closeBlockMenu(); self?.moveBlock(index, to: index - 1) } label: {
                    ActionMenuRow(title: "上移", icon: "arrow.up")
                }.buttonStyle(QuietButton()).disabled(index == 0)
                Button { [weak self] in self?.closeBlockMenu(); self?.moveBlock(index, to: index + 2) } label: {
                    ActionMenuRow(title: "下移", icon: "arrow.down")
                }.buttonStyle(QuietButton()).disabled(index + 1 >= available)
                if kind == .embed {
                    Button { [weak self] in
                        guard let self, self.last.blocks.indices.contains(index) else { return }
                        self.closeBlockMenu(); self.editEmbed(self.last.blocks[index].id)
                    } label: { ActionMenuRow(title: "替换内容", icon: "pencil") }.buttonStyle(QuietButton())
                    if let external {
                        Button { [weak self] in self?.closeBlockMenu(); NSWorkspace.shared.open(external) } label: {
                            ActionMenuRow(title: external.isFileURL ? "打开文件" : "打开原链接", icon: "arrow.up.right")
                        }.buttonStyle(QuietButton())
                    }
                } else {
                    Button { [weak self] in self?.closeBlockMenu(); self?.copyBlock(index) } label: {
                        ActionMenuRow(title: code ? "复制代码" : "复制文本", icon: "document.on.document")
                    }.buttonStyle(QuietButton())
                }
                if code {
                    Button { [weak self] in self?.editCode(index, language: nil, toggleWrap: true) } label: {
                        ActionMenuRow(title: "自动换行", icon: "arrow.turn.down.left", indicator: wraps ? "checkmark" : nil)
                    }.buttonStyle(QuietButton())
                }
                ActionMenuDivider()
                Button { [weak self] in self?.closeBlockMenu(); self?.duplicateBlock(index) } label: {
                    ActionMenuRow(title: "复制区块副本", icon: "plus.square.on.square")
                }.buttonStyle(QuietButton())
                Button { [weak self] in self?.deleteBlock(at: index) } label: {
                    ActionMenuRow(title: "删除区块", icon: "trash", destructive: true)
                }.buttonStyle(QuietButton())
            }
        }
        if canConvert, blockMenu != nil { conversionTarget = last.blocks[index].id }
    }

    private func showBlockConversions(keyboardIndex: Int? = nil) {
        guard let root = blockMenu, let target = conversionTarget,
              let block = last.blocks.first(where: { $0.id == target }), !hasMarkedText(),
              conversionMenu == nil || keyboardIndex != nil else { return }
        let viewport = visibleRect
        let entries = BlockMenuEntry.convertible
        let rows = min(entries.count, max(1, Int((viewport.height - 44) / 32)))
        let width: CGFloat = 200
        let height = CGFloat(rows * 32 + 36)
        let right = root.frame.maxX + 2
        let left = root.frame.minX - width - 2
        let x = right + width <= viewport.maxX - 4 ? right : max(viewport.minX + 4, left)
        let y = max(viewport.minY + 4, min(root.frame.minY + 28, viewport.maxY - height - 4))
        let frame = NSRect(x: x, y: y, width: width, height: height)
        let current = conversionIndex(for: block)
        let face = blockMenuFace {
            ActionMenu(heading: "转换成", width: width) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(entries.indices, id: \.self) { i in
                                let entry = entries[i]
                                Button { [weak self] in self?.convertBlock(to: entry) } label: {
                                    ActionMenuRow(title: entry.label, icon: entry.icon, trailing: entry.shortcut,
                                                  indicator: current == i ? "checkmark" : nil, selected: keyboardIndex == i,
                                                  iconText: entry.headingIcon)
                                }.buttonStyle(QuietButton()).accessibilityAddTraits(current == i ? .isSelected : []).id(i)
                            }
                        }.background(HideNativeScrollTrack())
                    }.scrollIndicators(.hidden).frame(height: CGFloat(rows * 32))
                        .onAppear { if let index = keyboardIndex ?? current, index >= rows { proxy.scrollTo(index) } }
                        .onChange(of: keyboardIndex) { _, index in if let index { proxy.scrollTo(index) } }
                }
            }
        }
        conversionKeyIndex = keyboardIndex
        if let menu = conversionMenu { menu.rootView = face; menu.frame = frame }
        else { conversionMenu = hostBlockMenu(face, at: frame) }
    }

    private func conversionIndex(for block: Block) -> Int? {
        BlockMenuEntry.convertible.firstIndex {
            $0.kind == block.kind && (block.kind != .heading || $0.level == (block.headingLevel ?? 2))
        }
    }

    private func handleConversionKey(_ code: UInt16) -> Bool {
        guard let target = conversionTarget, let block = last.blocks.first(where: { $0.id == target }) else { return false }
        let current = conversionKeyIndex ?? conversionIndex(for: block) ?? 0
        switch code {
        case 124:
            showBlockConversions(keyboardIndex: current)
        case 125, 126:
            let count = BlockMenuEntry.convertible.count
            showBlockConversions(keyboardIndex: conversionMenu == nil ? current : (current + (code == 125 ? 1 : count - 1)) % count)
        case 36 where conversionMenu != nil, 76 where conversionMenu != nil:
            convertBlock(to: BlockMenuEntry.convertible[current])
        case 53 where conversionMenu != nil, 123 where conversionMenu != nil:
            closeBlockConversions()
        default: return false
        }
        return true
    }

    private func convertBlock(to entry: BlockMenuEntry) {
        guard let target = conversionTarget, let index = last.blocks.firstIndex(where: { $0.id == target }), !hasMarkedText() else { return }
        closeBlockMenu()
        focusBody()
        setKind(entry.kind, at: index, level: entry.level, moveCaret: true)
    }

    private func closeBlockConversions() {
        conversionMenu?.removeFromSuperview(); conversionMenu = nil; conversionKeyIndex = nil
    }

    private func deleteBlock(at index: Int) {
        closeBlockMenu()
        guard let result = BlockEdit.deleteBlock(in: last.blocks, at: index) else { return }
        focusBody()
        apply(State(blocks: result.blocks, selected: NSRange(location: result.caret, length: 0), draftID: last.draftID), name: "删除区块")
    }

    private func duplicateBlock(_ index: Int) {
        guard last.blocks.indices.contains(index) else { return }
        var next = last
        var block = next.blocks[index]; block.id = UUID(); next.blocks.insert(block, at: index + 1)
        next.selected = NSRange(location: start(of: index) + block.text.utf16.count + 1, length: 0)
        apply(next, name: "复制区块")
    }

    private func showTextContextMenu(at point: NSPoint) {
        guard isInteractive, !hasMarkedText(), visibleRect.contains(point) else { return }
        if let index = row(at: point), last.blocks[index].kind.isAtomic {
            if last.blocks[index].kind == .embed { showBlockActions(at: index, atPointer: point) }
            return
        }
        guard !last.blocks.isEmpty, let window, window.makeFirstResponder(self) else { return }
        for table in tables.values { table.session.clearSelection() }
        closeFormatting(); closeLinkMenu(); closeMenu(); closeBlockMenu(); positionGutter(at: nil)
        let location = min(characterIndexForInsertion(at: point), (string as NSString).length)
        let old = selectedRange()
        if !NSLocationInRange(location, old) { setSelectedRange(NSRange(location: location, length: 0)) }
        let hasSelection = selectedRange().length > 0
        let rich = hasSelection && last.blocks[BlockEdit.blockLocation(in: last.blocks, offset: selectedRange().location).index].kind != .code
        let width: CGFloat = 192
        presentBlockMenu(at: NSRect(origin: point, size: .zero), width: width, height: rich ? 241 : 104) {
            ActionMenu(width: width) { [weak self] in
                Button { [weak self] in self?.closeBlockMenu(); self?.cut(nil) } label: {
                    ActionMenuRow(title: "剪切", icon: "scissors", trailing: "⌘X")
                }.buttonStyle(QuietButton()).disabled(!hasSelection)
                Button { [weak self] in self?.closeBlockMenu(); self?.copy(nil) } label: {
                    ActionMenuRow(title: "复制", icon: "document.on.document", trailing: "⌘C")
                }.buttonStyle(QuietButton()).disabled(!hasSelection)
                Button { [weak self] in self?.closeBlockMenu(); self?.paste(nil) } label: {
                    ActionMenuRow(title: "粘贴", icon: "document.on.clipboard", trailing: "⌘V")
                }.buttonStyle(QuietButton()).disabled(NSPasteboard.general.availableType(from: [.string]) == nil)
                if rich {
                    ActionMenuDivider()
                    self?.textContextFormat("加粗", icon: "bold", shortcut: "⌘B", format: .bold)
                    self?.textContextFormat("斜体", icon: "italic", shortcut: "⌘I", format: .italic)
                    self?.textContextFormat("下划线", icon: "underline", shortcut: "⌘U", format: .underline)
                    self?.textContextFormat("行内代码", icon: "chevron.left.forwardslash.chevron.right", shortcut: "⌘E", format: .inlineCode)
                }
            }
        }
    }

    private func textContextFormat(_ title: String, icon: String, shortcut: String, format: Block.Format) -> some View {
        Button { [weak self] in self?.closeBlockMenu(); self?.format(format) } label: {
            ActionMenuRow(title: title, icon: icon, trailing: shortcut)
        }.buttonStyle(QuietButton())
    }

    private func presentBlockMenu<Menu: View>(from anchor: NSView, width: CGFloat, height: CGFloat, @ViewBuilder content: () -> Menu) {
        guard !anchor.isHidden else { return }
        presentBlockMenu(at: convert(anchor.bounds, from: anchor), width: width, height: height, content: content)
    }

    private func presentBlockMenu<Menu: View>(at frame: NSRect, width: CGFloat, height: CGFloat, @ViewBuilder content: () -> Menu) {
        closeBlockMenu(); closeFormatting(); closeMenu(); closeLinkMenu()
        guard window != nil else { return }
        let viewport = visibleRect
        let x = max(viewport.minX + 4, min(frame.minX, viewport.maxX - width - 4))
        let below = frame.maxY + 4
        let above = frame.minY - height - 4
        let y = below + height <= viewport.maxY - 4 ? below
            : above >= viewport.minY + 4 ? above : max(viewport.minY + 4, viewport.maxY - height - 4)
        blockMenu = hostBlockMenu(blockMenuFace(content: content), at: NSRect(x: x, y: y, width: width, height: height))
        codeMenusOpen = true
    }

    private func blockMenuFace<Menu: View>(@ViewBuilder content: () -> Menu) -> AnyView {
        AnyView(content().fixedSize()
            .clipShape(RoundedRectangle(cornerRadius: Corners.popover))
            .overlay(RoundedRectangle(cornerRadius: Corners.popover).strokeBorder(Color.menuBorder).allowsHitTesting(false))
            .focusEffectDisabled())
    }

    private func hostBlockMenu(_ face: AnyView, at frame: NSRect) -> NSHostingView<AnyView> {
        let menu = NSHostingView(rootView: face)
        menu.frame = frame
        menu.appearance = effectiveAppearance
        menu.wantsLayer = true
        menu.layer?.shadowColor = NSColor.black.cgColor
        menu.layer?.shadowOpacity = 0.14
        menu.layer?.shadowRadius = 7
        menu.layer?.shadowOffset = NSSize(width: 0, height: -4)
        addSubview(menu, positioned: .above, relativeTo: nil)
        return menu
    }

    private func closeBlockMenu() {
        closeBlockConversions(); conversionTarget = nil
        blockMenu?.removeFromSuperview(); blockMenu = nil
        codeMenusOpen = false
    }

    // A small lexical pass provides readable colors, not a language parser.
    private static let codeTokens = try? NSRegularExpression(pattern: #"//[^\r\n\u2028]*|#[^\r\n\u2028]*|"(?:\\.|[^"\\\r\n\u2028])*"|'(?:\\.|[^'\\\r\n\u2028])*'|\b(?:let|var|const|func|function|def|for|in|if|else|while|return|import|from|class|struct|enum|public|private|static|async|await|try|catch|new|true|false|null|nil|None|True|False|print|echo)\b|\b[0-9]+(?:\.[0-9]+)?\b"#)
    private func paintCode(_ text: String, in storage: NSTextStorage, start: Int) {
        let source = text as NSString
        for match in Self.codeTokens?.matches(in: text, range: NSRange(location: 0, length: source.length)) ?? [] {
            let token = source.substring(with: match.range)
            let color: Color
            if token.hasPrefix("//") || token.hasPrefix("#") { color = .codeComment }
            else if token.hasPrefix("\"") || token.hasPrefix("'") || token.first?.isNumber == true { color = .codeLiteral }
            else { color = .codeKeyword }
            storage.addAttribute(.foregroundColor, value: NSColor(color), range: NSRange(location: start + match.range.location, length: match.range.length))
        }
    }

    func closeMenu() {
        if let slashPanel { slashPanel.parent?.removeChildWindow(slashPanel); slashPanel.orderOut(nil); self.slashPanel = nil }
        queryRange = nil; entries = []; menuIndex = 0
    }
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { closeMenu(); closeLinkMenu(); closeFormatting(); hideBlockControls() }
        return result
    }
}

private enum LinkChoice: CaseIterable { case url, bookmark }

private struct LinkPasteMenu: View {
    let choice: LinkChoice
    let choose: (LinkChoice) -> Void

    var body: some View {
        ActionMenu(heading: "链接显示为", width: 184) {
            ForEach(LinkChoice.allCases, id: \.self) { item in
                Button { choose(item) } label: {
                    ActionMenuRow(title: item == .url ? "URL" : "网页卡片", icon: item == .url ? "link" : "globe", selected: choice == item)
                }.buttonStyle(QuietButton()).focusEffectDisabled()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Corners.card))
        .overlay(RoundedRectangle(cornerRadius: Corners.card).strokeBorder(Color.rule).allowsHitTesting(false))
    }
}

/// Render above the hosted player, table, and drag preview without taking mouse input.
final class BlockDropGuide: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(Color.actionBlue).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 1, yRadius: 1).fill()
    }
}

private struct BlockDragPreview: View {
    let text: String
    let kind: Block.Kind
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: kind.icon).font(.system(size: 12)).foregroundStyle(Color.sub)
            Text(text.isEmpty ? kind.label : text).lineLimit(4)
                .font(.system(size: 15, weight: kind == .heading ? .semibold : .regular, design: kind == .code ? .monospaced : .default))
        }.foregroundStyle(Color.ink).padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.menuSurface, in: RoundedRectangle(cornerRadius: Corners.card))
            .overlay(RoundedRectangle(cornerRadius: Corners.card).strokeBorder(Color.menuBorder))
            .opacity(0.92).allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct CodeToolbar: View {
    let language: String
    let wraps: Bool
    let copy: () -> Void
    let wrap: () -> Void
    let chooseLanguage: () -> Void
    let more: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            Button(action: chooseLanguage) {
                HStack(spacing: 4) {
                    Text(language).font(.system(size: 11)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 8))
                }.padding(.horizontal, 4).frame(width: 100, height: 24).contentShape(Rectangle())
            }.buttonStyle(QuietButton()).help("选择代码语言")
            Rectangle().fill(Color.rule).frame(width: 1, height: 16)
            tool("document.on.document", "复制代码", copy)
            tool("arrow.turn.down.left", wraps ? "关闭自动换行" : "开启自动换行", wrap, selected: wraps)
            tool("ellipsis", "代码块操作", more)
        }.foregroundStyle(Color.sub).frame(width: 176, height: 28)
            .background(alignment: .trailing) {
                RoundedRectangle(cornerRadius: Corners.control).fill(Color.menuSurface)
                    .overlay(RoundedRectangle(cornerRadius: Corners.control).strokeBorder(Color.menuBorder))
            }
    }
    private func tool(_ icon: String, _ title: String, _ action: @escaping () -> Void, selected: Bool = false) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11)).frame(width: 24, height: 24).contentShape(Rectangle())
                .background(selected ? Color.picked : .clear, in: RoundedRectangle(cornerRadius: 4))
        }.buttonStyle(QuietButton()).help(title).accessibilityLabel(title)
    }
}

private struct SelectionFormatting: View {
    let apply: (Block.Format) -> Void
    let color: (Block.Format) -> Void
    var body: some View {
        HStack(spacing: 4) {
            IconButton(icon: "bold", label: "粗体 ⌘B") { apply(.bold) }
            IconButton(icon: "italic", label: "斜体 ⌘I") { apply(.italic) }
            IconButton(icon: "underline", label: "下划线 ⌘U") { apply(.underline) }
            IconButton(icon: "strikethrough", label: "删除线") { apply(.strike) }
            IconButton(icon: "chevron.left.forwardslash.chevron.right", label: "行内代码 ⌘E") { apply(.inlineCode) }
            InlineStyleButton(glyph: "A", label: "文字颜色", underlined: true) { color(.textColor) }
            IconButton(icon: "highlighter", label: "高亮颜色") { color(.highlight) }
        }.padding(.horizontal, 4).frame(height: 36)
            .background(Color.menuSurface, in: RoundedRectangle(cornerRadius: Corners.popover))
            .overlay(RoundedRectangle(cornerRadius: Corners.popover).strokeBorder(Color.menuBorder).allowsHitTesting(false))
    }
}

private struct BlockMenuEntry: Equatable {
    let kind: Block.Kind
    var level: Int? = nil
    var embedKind: DocumentEmbed.Kind? = nil
    static let all = [Self(kind: .paragraph)] + (1...6).map { Self(kind: .heading, level: $0) }
        + Block.Kind.allCases.filter { $0 != .heading && $0 != .paragraph && $0 != .embed }.map { Self(kind: $0) }
        + [DocumentEmbed.Kind.image, .video, .bookmark].map { Self(kind: .embed, embedKind: $0) }
    static let convertible = all.filter { $0.kind.hasEditableText }
    var headingIcon: String? { level.map { "H" + ["₁", "₂", "₃", "₄", "₅", "₆"][$0 - 1] } }
    var label: String { embedKind?.label ?? level.map { "标题 \($0)" } ?? kind.label }
    var icon: String { embedKind?.icon ?? kind.icon }
    var shortcut: String {
        if let level { return String(repeating: "#", count: level) }
        return switch kind {
        case .bullet: "-"; case .numbered: "1."; case .todo: "[ ]"; case .quote: ">"; case .code: "```"; case .divider: "---"
        default: ""
        }
    }
    func matches(_ query: String) -> Bool {
        guard !query.isEmpty else { return true }
        if let embedKind {
            return label.lowercased().contains(query) || embedKind.rawValue.contains(query)
                || (embedKind == .video && ["b站", "哔哩哔哩", "bilibili", "youtube"].contains { $0.contains(query) })
                || (embedKind == .bookmark && ("embed".contains(query) || "链接".contains(query)))
        }
        if query.hasPrefix("#"), let level { return query == String(repeating: "#", count: level) }
        if let level { return label.replacingOccurrences(of: " ", with: "").contains(query.replacingOccurrences(of: " ", with: "")) || query == "h" || query == "h\(level)" || query == "heading" }
        return label.contains(query) || kind.rawValue.lowercased().contains(query) || (kind == .paragraph && ("text".contains(query) || query == "段落"))
    }
}

private struct SlashMenu: View {
    let entries: [BlockMenuEntry]
    let current: Int
    let choose: (BlockMenuEntry) -> Void
    var body: some View {
        ActionMenu(heading: "插入区块", width: 248) {
            if entries.isEmpty {
                Text("没有匹配的块").font(.system(size: 13)).foregroundStyle(Color.sub)
                    .padding(.horizontal, 8).frame(height: 32)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                                Button { choose(entry) } label: {
                                    ActionMenuRow(title: entry.label, icon: entry.icon, trailing: entry.shortcut,
                                                  indicator: index == current ? "return" : nil, selected: index == current,
                                                  iconText: entry.headingIcon)
                                }.buttonStyle(QuietButton()).id(index)
                            }
                        }.background(HideNativeScrollTrack())
                    }.scrollIndicators(.hidden).frame(height: CGFloat(min(9, entries.count) * 32))
                        .onAppear { if current > 8 { proxy.scrollTo(current, anchor: .bottom) } }
                        .onChange(of: current) { _, next in proxy.scrollTo(next) }
                }
            }
            HStack {
                Text("↑ ↓  选择    ↵  插入")
                Spacer()
                Text("Esc  关闭")
            }.font(.system(size: 10)).foregroundStyle(Color.sub).padding(.horizontal, 8).frame(height: 28)
        }.clipShape(RoundedRectangle(cornerRadius: Corners.popover))
            .overlay(RoundedRectangle(cornerRadius: Corners.popover).strokeBorder(Color.menuBorder).allowsHitTesting(false))
    }
}
