import Foundation
import cmark_gfm
import cmark_gfm_extensions

public enum MarkdownDocument {
    private static let registered: Void = cmark_gfm_core_extensions_ensure_registered()

    /// GFM preview only. cmark's safe output mode omits raw HTML and unsafe links.
    public static func html(_ source: String) -> String {
        _ = registered
        let options = CMARK_OPT_FOOTNOTES | CMARK_OPT_STRIKETHROUGH_DOUBLE_TILDE
        guard let parser = cmark_parser_new(options) else { return "" }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink", "tagfilter", "tasklist"] {
            if let syntax = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, syntax) }
        }
        source.withCString { cmark_parser_feed(parser, $0, source.utf8.count) }
        guard let node = cmark_parser_finish(parser) else { return "" }
        defer { cmark_node_free(node) }
        guard let result = cmark_render_html(node, options, cmark_parser_get_syntax_extensions(parser)) else { return "" }
        defer { free(result) }
        return String(cString: result)
    }

    public struct Marker: Equatable, Sendable {
        public let kind: Block.Kind
        public var headingLevel: Int? = nil
        public var checked = false
        public var language: String? = nil
    }

    /// Only recognized block-start markers are consumed. Literal text is undisturbed.
    public static func marker(_ text: String) -> Marker? {
        if let heading = text.firstMatch(of: #/^(#{1,6}) $/#) { return Marker(kind: .heading, headingLevel: heading.1.count) }
        if text == "- " || text == "* " || text == "+ " { return Marker(kind: .bullet) }
        if text.wholeMatch(of: #/[0-9]{1,9}[.)] /#) != nil { return Marker(kind: .numbered) }
        if text == "[ ] " || text == "- [ ] " { return Marker(kind: .todo) }
        if ["[x] ", "[X] ", "- [x] ", "- [X] "].contains(text) { return Marker(kind: .todo, checked: true) }
        if text == "> " { return Marker(kind: .quote) }
        if let code = text.wholeMatch(of: /```([\w+-]*)/) {
            return Marker(kind: .code, language: code.1.isEmpty ? nil : String(code.1))
        }
        if ["---", "***", "___"].contains(text) { return Marker(kind: .divider) }
        return nil
    }

    public struct InlineShortcut {
        public let range: NSRange
        public let content: String
        public let formats: [Block.Format]
    }

    public static func inlineShortcut(in text: String, endingAt offset: Int) -> InlineShortcut? {
        let source = text as NSString
        guard offset > 0, offset <= source.length else { return nil }
        let prefix = source.substring(to: offset)
        let patterns: [(String, [Block.Format])] = [
            (#"(?<![\\*])\*\*\*([^*\r\n]+)\*\*\*$"#, [.bold, .italic]),
            (#"(?<![\\*])\*\*([^*\r\n]+)\*\*$"#, [.bold]),
            (#"(?<![\\_])__([^_\r\n]+)__$"#, [.bold]),
            (#"(?<![\\~])~~([^~\r\n]+)~~$"#, [.strike]),
            (#"(?<![\\`])`([^`\r\n]+)`$"#, [.inlineCode]),
            (#"(?<![\\*])\*([^*\r\n]+)\*$"#, [.italic]),
            (#"(?<![\\_\p{L}\p{N}])_([^_\r\n]+)_$"#, [.italic])
        ]
        for (pattern, styles) in patterns {
            guard let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: prefix, range: NSRange(location: 0, length: offset)) else { continue }
            let body = source.substring(with: match.range(at: 1))
            guard let first = body.first, let last = body.last, !first.isWhitespace, !last.isWhitespace else { continue }
            return InlineShortcut(range: match.range, content: body, formats: styles)
        }
        return nil
    }

    /// Export blocks without losing their inline formatting. Source-mode documents bypass this conversion.
    public static func source(_ blocks: [Block], attachment: (String) -> URL? = { _ in nil }) -> String {
        var lines: [String] = []
        var previous: Block.Kind?
        var number = 0
        for block in blocks {
            if block.kind == .numbered { number += 1 } else { number = 0 }
            let list = [.bullet, .numbered, .todo].contains(block.kind)
            if !lines.isEmpty, !list || previous != block.kind { lines.append("") }
            let text = inline(block).replacingOccurrences(of: "\u{2028}", with: "  \n")
            switch block.kind {
            case .heading: lines.append(String(repeating: "#", count: min(6, max(1, block.headingLevel ?? 2))) + " " + text)
            case .bullet: lines.append("- " + text.replacingOccurrences(of: "\n", with: "\n  "))
            case .numbered: lines.append("\(number). " + text.replacingOccurrences(of: "\n", with: "\n    "))
            case .todo: lines.append("- [\(block.checked ? "x" : " ")] " + text.replacingOccurrences(of: "\n", with: "\n  "))
            case .quote: lines.append(text.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n"))
            case .divider: lines.append("---")
            case .table:
                if let table = block.table { lines.append(contentsOf: tableLines(table)) }
            case .embed:
                if let embed = block.embed {
                    let title = (embed.title ?? embed.kind.rawValue).replacingOccurrences(of: "[", with: "\\[")
                        .replacingOccurrences(of: "]", with: "\\]")
                    if let url = embed.source ?? embed.file.flatMap(attachment) {
                        lines.append((embed.kind == .image ? "!" : "") + "[\(title)](<\(url.absoluteString)>)")
                    } else { lines.append(title) }
                }
            case .code:
                let raw = block.text.replacingOccurrences(of: "\u{2028}", with: "\n")
                let fence = String(repeating: "`", count: max(3, (raw.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0) + 1))
                let language = (block.codeLanguage ?? "").lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || "_+-".contains($0)) }
                lines.append(fence + language + "\n" + raw + "\n" + fence)
            case .paragraph: lines.append(text)
            }
            previous = block.kind
        }
        return lines.joined(separator: "\n")
    }

    private static func tableLines(_ table: DocumentTable) -> [String] {
        guard !table.columns.isEmpty else { return [] }
        func row(_ cells: [DocumentTable.Cell]) -> String {
            "| " + table.columns.indices.map { i in cells.indices.contains(i) ? tableCell(cells[i]) : "" }.joined(separator: " | ") + " |"
        }
        let headings = row(table.headerRow ? table.rows.first?.cells ?? [] : [])
        let rules = "| " + table.columns.map { column in
            switch column.alignment { case .leading: "---"; case .center: ":---:"; case .trailing: "---:" }
        }.joined(separator: " | ") + " |"
        return [headings, rules] + table.rows.dropFirst(table.headerRow ? 1 : 0).map { row($0.cells) }
    }

    private static func tableCell(_ cell: DocumentTable.Cell) -> String {
        let content = cell.text as NSString
        var result = "", offset = 0
        func append(_ text: String, bold: Bool = false, italic: Bool = false, strike: Bool = false, code: Bool = false, link: URL? = nil) {
            let block = Block(text.components(separatedBy: .newlines).joined(separator: " "))
            if code {
                let fence = String(repeating: "`", count: (block.text.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0) + 1)
                let escaped = block.text.replacingOccurrences(of: "|", with: "\\|")
                let body = fence + " " + escaped + " " + fence
                result += link.map { "[\(body)](<\($0.absoluteString)>)" } ?? body
            } else {
                var body = inline(block)
                if bold, !body.isEmpty { body = "**" + body + "**" }
                if italic, !body.isEmpty { body = "*" + body + "*" }
                if strike, !body.isEmpty { body = "~~" + body + "~~" }
                result += link.map { "[\(body)](<\($0.absoluteString)>)" } ?? body
            }
        }
        for run in cell.runs where run.start >= 0 && run.start >= offset && run.start < content.length && run.length > 0 {
            append(content.substring(with: NSRange(location: offset, length: run.start - offset)))
            let length = min(run.length, content.length - run.start)
            append(content.substring(with: NSRange(location: run.start, length: length)), bold: run.bold, italic: run.italic == true, strike: run.strike == true, code: run.code, link: run.link)
            offset = run.start + length
        }
        if offset < content.length { append(content.substring(from: offset)) }
        return result
    }

    private static func inline(_ block: Block) -> String {
        let text = block.text
        let styles = block.styles ?? []
        let formats: [Block.Format] = [.bold, .italic, .strike, .inlineCode]
        var current: [Block.Format] = [], output = "", offset = 0
        for ch in text {
            let active = formats.filter { format in styles.contains { $0.format == format && offset >= $0.start && offset < $0.start + $0.length } }
            if active != current {
                let shared = zip(active, current).prefix { $0 == $1 }.count
                output += current.dropFirst(shared).reversed().map(delimiter).joined()
                output += active.dropFirst(shared).map(delimiter).joined()
                current = active
            }
            if !current.contains(.inlineCode), "\\`*_[]<>~#|".contains(ch) { output.append("\\") }
            output.append(ch)
            offset += String(ch).utf16.count
        }
        return output + current.reversed().map(delimiter).joined()
    }

    private static func delimiter(_ format: Block.Format) -> String {
        switch format { case .bold: "**"; case .italic: "*"; case .strike: "~~"; case .inlineCode: "`"; case .underline, .textColor, .highlight: "" }
    }
}
