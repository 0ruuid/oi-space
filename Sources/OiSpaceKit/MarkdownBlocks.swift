import Foundation
import cmark_gfm
import cmark_gfm_extensions

extension MarkdownDocument {
    /// A normal paste stays plain unless the parser found actual Markdown formatting.
    public static func pastedBlocks(_ source: String) -> [Block]? {
        let result = convert(source)
        return result.formatted && !result.blocks.isEmpty ? result.blocks : nil
    }

    public static func blocks(_ source: String, localAttachment: (URL) -> DocumentEmbed? = { _ in nil }) -> [Block] {
        let result = convert(source, localAttachment: localAttachment)
        return result.blocks.isEmpty ? plainBlocks(normalized(source)) : result.blocks
    }

    private static func plainBlocks(_ source: String) -> [Block] {
        source.components(separatedBy: "\n").map { Block($0.replacingOccurrences(of: Block.embedCharacter, with: "")) }
    }

    private static func normalized(_ source: String) -> String {
        source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func convert(_ source: String, localAttachment: (URL) -> DocumentEmbed? = { _ in nil }) -> (blocks: [Block], formatted: Bool) {
        let source = normalized(source)
        return parse(source) { root, _, _ in
            var reader = MarkdownBlockReader(lines: source.components(separatedBy: "\n"))
            reader.appendChildren(of: root, localAttachment: localAttachment)
            if reader.exceededDepth { return (plainBlocks(source), false) }
            return (reader.blocks, reader.formatted)
        } ?? ([], false)
    }

    /// Only explicitly supported web URLs become interactive links in the document.
    public static func linkedURL(_ url: URL?) -> URL? {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return DocumentEmbed.webURL(url.absoluteString)
    }
}

private struct MarkdownBlockReader {
    let lines: [String]
    var blocks: [Block] = []
    var formatted = false
    var exceededDepth = false

    mutating func appendChildren(of node: MarkdownDocument.Node, depth: Int = 0, localAttachment: (URL) -> DocumentEmbed?) {
        guard depth < 128 else { exceededDepth = true; return }
        for child in children(node) { append(child, depth: depth + 1, localAttachment: localAttachment) }
    }

    private mutating func append(_ node: MarkdownDocument.Node, depth: Int, localAttachment: (URL) -> DocumentEmbed?) {
        guard depth < 128 else { exceededDepth = true; return }
        switch type(node) {
        case "heading":
            var block = textBlock(node, kind: .heading)
            block.headingLevel = Int(cmark_node_get_heading_level(node)); blocks.append(block); formatted = true
        case "paragraph":
            if let child = cmark_node_first_child(node), cmark_node_next(child) == nil,
               let url = destination(child), type(child) == "image" || type(child) == "link" {
                if let embed = url.isFileURL ? localAttachment(url) : nil {
                    blocks.append(Block(embed: embed)); formatted = true; return
                }
                if type(child) == "image", let http = MarkdownDocument.linkedURL(url) {
                    let title = inlineContent(child).text
                    blocks.append(Block(embed: DocumentEmbed(.image, source: http, title: title))); formatted = true; return
                }
            }
            blocks.append(textBlock(node))
        case "list":
            formatted = true
            let ordered = cmark_node_get_list_type(node) == CMARK_ORDERED_LIST
            for item in children(node) {
                let task = type(item) == "tasklist"
                var added = false
                for child in children(item) {
                    if type(child) == "paragraph", !added {
                        var block = textBlock(child, kind: task ? .todo : ordered ? .numbered : .bullet)
                        block.checked = task && cmark_gfm_extensions_get_tasklist_item_checked(item)
                        blocks.append(block); added = true
                    } else { append(child, depth: depth + 1, localAttachment: localAttachment) }
                }
                if !added, children(item).isEmpty { blocks.append(Block("", kind: ordered ? .numbered : .bullet)) }
            }
        case "block_quote":
            formatted = true
            let start = blocks.count
            appendChildren(of: node, depth: depth, localAttachment: localAttachment)
            for index in start..<blocks.count where blocks[index].kind == .paragraph { blocks[index].kind = .quote }
        case "code_block":
            formatted = true
            var literal = value(cmark_node_get_literal(node))
            if literal.hasSuffix("\n") { literal.removeLast() }
            var block = Block(literal.replacingOccurrences(of: "\n", with: "\u{2028}")
                .replacingOccurrences(of: Block.embedCharacter, with: ""), kind: .code)
            block.codeLanguage = value(cmark_node_get_fence_info(node)).split(whereSeparator: \.isWhitespace).first.map(String.init)
            blocks.append(block)
        case "thematic_break": blocks.append(Block("", kind: .divider)); formatted = true
        case "table":
            formatted = true
            let rows = children(node), count = Int(cmark_gfm_extensions_get_table_columns(node))
            guard (1...DocumentTable.columnLimit).contains(count), (1...DocumentTable.rowLimit).contains(rows.count) else {
                blocks.append(Block(rawSource(node).joined(separator: "\u{2028}"), kind: .code)); return
            }
            var table = DocumentTable(rows: rows.count, columns: count)
            if let alignment = cmark_gfm_extensions_get_table_alignments(node) {
                for i in 0..<count {
                    if alignment[i] == UInt8(ascii: "c") { table.columns[i].alignment = .center }
                    if alignment[i] == UInt8(ascii: "r") { table.columns[i].alignment = .trailing }
                }
            }
            for (r, row) in rows.enumerated() {
                for (c, cell) in children(row).prefix(count).enumerated() {
                    let inline = inlineContent(cell)
                    table.rows[r].cells[c].text = inline.text
                    table.rows[r].cells[c].runs = inline.runs
                }
            }
            blocks.append(Block(table: table))
        case "html_block":
            // Retain literal HTML as text, without rendering it.
            blocks.append(contentsOf: rawSource(node).map { Block($0) })
        default: appendChildren(of: node, depth: depth, localAttachment: localAttachment)
        }
    }

    private func rawSource(_ node: MarkdownDocument.Node) -> [String] {
        let start = max(0, Int(cmark_node_get_start_line(node)) - 1)
        let end = min(lines.count, Int(cmark_node_get_end_line(node)))
        guard start < end else { return [] }
        return lines[start..<end].map { $0.replacingOccurrences(of: Block.embedCharacter, with: "") }
    }

    private mutating func textBlock(_ node: MarkdownDocument.Node, kind: Block.Kind = .paragraph) -> Block {
        let inline = inlineContent(node)
        var block = Block(inline.text, kind: kind)
        block.styles = inline.runs.flatMap { run -> [Block.InlineStyle] in
            let formats: [(Bool, Block.Format)] = [(run.bold, .bold), (run.italic == true, .italic), (run.strike == true, .strike), (run.code, .inlineCode), (run.link != nil, .link)]
            return formats.compactMap { enabled, format in
                enabled ? .init(start: run.start, length: run.length, format: format, url: format == .link ? run.link : nil) : nil
            }
        }
        return block
    }

    private mutating func inlineContent(_ node: MarkdownDocument.Node) -> (text: String, runs: [DocumentTable.Cell.Run]) {
        struct Face {
            var bold = false, italic = false, strike = false, code = false
            var url: URL?
        }
        var text = "", length = 0, runs: [DocumentTable.Cell.Run] = []
        func add(_ value: String, _ face: Face) {
            let value = value.replacingOccurrences(of: Block.embedCharacter, with: "")
            guard !value.isEmpty else { return }
            let count = value.utf16.count
            if face.bold || face.italic || face.strike || face.code || face.url != nil {
                var run = DocumentTable.Cell.Run(start: length, length: count, bold: face.bold, code: face.code, link: face.url)
                run.italic = face.italic; run.strike = face.strike
                runs.append(run)
            }
            text += value; length += count
        }
        func walk(_ node: MarkdownDocument.Node, _ style: Face, depth: Int) {
            guard depth < 128 else { exceededDepth = true; return }
            var face = style
            switch type(node) {
            case "text", "html_inline": add(value(cmark_node_get_literal(node)), face); return
            case "softbreak", "linebreak": add("\u{2028}", face); return
            case "code": face.code = true; add(value(cmark_node_get_literal(node)), face); formatted = true; return
            case "strong": face.bold = true; formatted = true
            case "emph": face.italic = true; formatted = true
            case "strikethrough": face.strike = true; formatted = true
            case "link":
                if let url = MarkdownDocument.linkedURL(destination(node)) { face.url = url; formatted = true }
                else {
                    add("[", face)
                    for child in children(node) { walk(child, face, depth: depth + 1) }
                    add("](\(value(cmark_node_get_url(node))))", face)
                    return
                }
            case "image":
                add("![", face)
                for child in children(node) { walk(child, face, depth: depth + 1) }
                add("](\(value(cmark_node_get_url(node))))", face)
                return
            default: break
            }
            for child in children(node) { walk(child, face, depth: depth + 1) }
        }
        for child in children(node) { walk(child, Face(), depth: 0) }
        return (text, runs)
    }

    private func children(_ node: MarkdownDocument.Node) -> [MarkdownDocument.Node] {
        var result: [MarkdownDocument.Node] = [], next = cmark_node_first_child(node)
        while let node = next { result.append(node); next = cmark_node_next(node) }
        return result
    }

    private func value(_ string: UnsafePointer<CChar>?) -> String { string.map { String(cString: $0) } ?? "" }
    private func type(_ node: MarkdownDocument.Node) -> String { value(cmark_node_get_type_string(node)) }
    private func destination(_ node: MarkdownDocument.Node) -> URL? {
        guard let url = cmark_node_get_url(node) else { return nil }
        return URL(string: String(cString: url))
    }
}
