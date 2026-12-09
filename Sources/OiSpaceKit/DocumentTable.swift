import Foundation

public struct DocumentTable: Codable, Equatable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable { case simple, grid, striped }
    public enum Alignment: String, Codable, CaseIterable, Sendable { case leading, center, trailing }
    public enum VerticalAlignment: String, Codable, CaseIterable, Sendable { case center, top }
    public struct Column: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public var width: Double = 0 // Zero fits the default reading width.
        public var alignment: Alignment = .leading
    }
    public struct Cell: Codable, Equatable, Sendable {
        public var text = ""
        public var runs: [Run] = []
        public var alignment: Alignment?
        public var color: UInt32?
        public var linkCard: Bool?
        public var suppressAutomaticLink: Bool?
        public struct Run: Codable, Equatable, Sendable {
            public var start: Int
            public var length: Int
            public var bold: Bool
            public var code: Bool
            public var link: URL?
            public var italic: Bool?
            public var underline: Bool?
            public var strike: Bool?
            public var textColor: UInt32?
            public var highlight: UInt32?
            public var fontSize: Int?
            public init(start: Int, length: Int, bold: Bool, code: Bool, link: URL?) {
                self.start = start; self.length = length; self.bold = bold; self.code = code; self.link = link
            }
        }
        public init(_ text: String = "") { self.text = text }
    }
    public struct Row: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public var cells: [Cell]
    }
    public struct Position: Hashable, Sendable {
        public let row: Int
        public let column: Int
        public init(row: Int, column: Int) { self.row = row; self.column = column }
    }

    public static let rowLimit = 256
    public static let columnLimit = 64
    public var columns: [Column]
    public var rows: [Row]
    public var style: Style = .simple
    public var verticalAlignment: VerticalAlignment = .center
    public var headerRow = true
    public var headerColumn = false
    public var wide = false

    public init(rows: Int = 3, columns: Int = 3) {
        let count = min(Self.columnLimit, max(1, columns))
        self.columns = (0..<count).map { _ in Column() }
        self.rows = (0..<min(Self.rowLimit, max(1, rows))).map { _ in Row(cells: Array(repeating: Cell(), count: count)) }
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        columns = try values.decode([Column].self, forKey: .columns)
        rows = try values.decode([Row].self, forKey: .rows)
        style = try values.decode(Style.self, forKey: .style)
        verticalAlignment = try values.decodeIfPresent(VerticalAlignment.self, forKey: .verticalAlignment) ?? .center
        headerRow = try values.decode(Bool.self, forKey: .headerRow)
        headerColumn = try values.decode(Bool.self, forKey: .headerColumn)
        wide = try values.decode(Bool.self, forKey: .wide)
        guard (1...Self.columnLimit).contains(columns.count), (1...Self.rowLimit).contains(rows.count),
              rows.allSatisfy({ $0.cells.count == columns.count }),
              columns.allSatisfy({ $0.width == 0 || (80...720).contains($0.width) }) else {
            throw DecodingError.dataCorruptedError(forKey: .rows, in: values, debugDescription: "Invalid table dimensions")
        }
    }

    public func contains(_ position: Position) -> Bool {
        rows.indices.contains(position.row) && columns.indices.contains(position.column)
    }

    public mutating func insertRow(at index: Int) {
        guard rows.count < Self.rowLimit, (0...rows.count).contains(index) else { return }
        rows.insert(Row(cells: Array(repeating: Cell(), count: columns.count)), at: index)
    }
    public mutating func insertColumn(at index: Int) {
        guard columns.count < Self.columnLimit, (0...columns.count).contains(index) else { return }
        columns.insert(Column(), at: index)
        for i in rows.indices { rows[i].cells.insert(Cell(), at: index) }
    }
    public mutating func removeRow(at index: Int) {
        guard rows.count > 1, rows.indices.contains(index) else { return }
        rows.remove(at: index)
    }
    public mutating func removeColumn(at index: Int) {
        guard columns.count > 1, columns.indices.contains(index) else { return }
        columns.remove(at: index)
        for i in rows.indices { rows[i].cells.remove(at: index) }
    }
    public mutating func moveRow(from: Int, to: Int) {
        guard rows.indices.contains(from), rows.indices.contains(to), from != to else { return }
        rows.insert(rows.remove(at: from), at: to)
    }
    public mutating func moveColumn(from: Int, to: Int) {
        guard columns.indices.contains(from), columns.indices.contains(to), from != to else { return }
        columns.insert(columns.remove(at: from), at: to)
        for index in rows.indices {
            var cells = rows[index].cells
            cells.insert(cells.remove(at: from), at: to)
            rows[index].cells = cells
        }
    }

    @discardableResult public mutating func fill(_ values: [[String]], at start: Position) -> Bool {
        guard contains(start), let widest = values.map(\.count).max(), widest > 0,
              values.count <= Self.rowLimit - start.row, widest <= Self.columnLimit - start.column else { return false }
        while columns.count < start.column + widest { insertColumn(at: columns.count) }
        while rows.count < start.row + values.count { insertRow(at: rows.count) }
        for (y, row) in values.enumerated() {
            for (x, text) in row.enumerated() {
                rows[start.row + y].cells[start.column + x].text = text
                rows[start.row + y].cells[start.column + x].runs = []
                rows[start.row + y].cells[start.column + x].linkCard = nil
                rows[start.row + y].cells[start.column + x].suppressAutomaticLink = nil
            }
        }
        return true
    }

    /// Spreadsheet clipboard format, including quoted cells with embedded tabs and line breaks.
    public static func spreadsheetCells(_ text: String) -> [[String]]? {
        let input = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard input.contains("\t") || input.dropLast().contains("\n") else { return nil }
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
        var index = input.startIndex
        while index < input.endIndex {
            let char = input[index]
            input.formIndex(after: &index)
            if quoted, char == "\"" {
                if index < input.endIndex, input[index] == "\"" { cell.append(char); input.formIndex(after: &index) }
                else { quoted = false }
            } else if !quoted, char == "\"", cell.isEmpty { quoted = true }
            else if !quoted, char == "\t" || char == "\n" {
                row.append(cell); cell = ""
                if char == "\n" { rows.append(row); row = [] }
            } else { cell.append(char) }
        }
        if !row.isEmpty || !cell.isEmpty || !input.hasSuffix("\n") { rows.append(row + [cell]) }
        return rows
    }

    public static func spreadsheetText(_ rows: [[String]]) -> String {
        rows.map { row in row.map { cell in
            if cell.contains(where: { $0 == "\"" || $0 == "\t" || $0.isNewline }) {
                return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return cell
        }.joined(separator: "\t") }.joined(separator: "\n")
    }
}

extension DocumentTable.Cell {
    public enum Format: Sendable {
        case bold, italic, underline, strike, code, link(URL?), textColor(UInt32?), highlight(UInt32?), fontSize(Int?), clear
    }

    public struct WebLink: Equatable, Sendable {
        public let url: URL
        public let range: NSRange
    }

    public static func explicitURL(_ text: String) -> URL? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = URLComponents(string: value)?.scheme?.lowercased(), ["https", "http"].contains(scheme) else { return nil }
        return DocumentEmbed.webURL(value)
    }

    public var webLinks: [WebLink] {
        var links: [WebLink] = []
        for run in boundedRuns.sorted(by: { $0.start < $1.start }) {
            guard let source = run.link, let url = Self.explicitURL(source.absoluteString) else { continue }
            if let last = links.last, last.url == url, NSMaxRange(last.range) == run.start {
                links[links.count - 1] = WebLink(url: url, range: NSUnionRange(last.range, NSRange(location: run.start, length: run.length)))
            } else {
                links.append(WebLink(url: url, range: NSRange(location: run.start, length: run.length)))
            }
        }
        if links.isEmpty, suppressAutomaticLink != true, let url = Self.explicitURL(text) {
            links.append(WebLink(url: url, range: NSRange(location: 0, length: text.utf16.count)))
        }
        return links
    }

    public var wholeCellLink: WebLink? {
        let links = webLinks
        guard links.count == 1, links[0].range == NSRange(location: 0, length: text.utf16.count) else { return nil }
        return links[0]
    }

    @discardableResult public mutating func setLink(_ url: URL, display: String, at range: NSRange, asCard: Bool) -> Bool {
        guard let safe = Self.explicitURL(url.absoluteString), let target = Range(range, in: text) else { return false }
        let wholeCell = range == NSRange(location: 0, length: text.utf16.count)
        let label = display.trimmingCharacters(in: .whitespacesAndNewlines)
        let replacement = label.isEmpty ? (asCard && wholeCell ? safe.host ?? safe.absoluteString : safe.absoluteString) : label
        // Carry the first character’s formatting onto a renamed link.
        let traits = boundedRuns.first { $0.start <= range.location && range.location < $0.start + $0.length }
        if replacement != text[target] {
            replaceText(text.replacingCharacters(in: target, with: replacement))
            let newRange = NSRange(location: range.location, length: replacement.utf16.count)
            if var traits {
                format(.clear, at: newRange)
                traits.start = newRange.location; traits.length = newRange.length
                traits.link = nil
                runs.append(traits); runs.sort { $0.start < $1.start }
            }
        }
        format(.link(safe), at: NSRange(location: range.location, length: replacement.utf16.count))
        suppressAutomaticLink = nil
        linkCard = wholeCell && asCard ? true : nil
        return true
    }

    public mutating func removeLink(at range: NSRange) {
        format(.link(nil), at: range)
        suppressAutomaticLink = Self.explicitURL(text) != nil ? true : nil
        if wholeCellLink == nil { linkCard = nil }
    }

    public mutating func replaceText(_ new: String) {
        if text != new { suppressAutomaticLink = nil }
        if runs.isEmpty { text = new; return }
        let old = Array(text), incoming = Array(new)
        let prefix = zip(old, incoming).prefix { $0 == $1 }.count
        let suffix = zip(old.dropFirst(prefix).reversed(), incoming.dropFirst(prefix).reversed()).prefix { $0 == $1 }.count
        let start = String(old.prefix(prefix)).utf16.count
        let end = start + String(old.dropFirst(prefix).dropLast(suffix)).utf16.count
        let delta = new.utf16.count - text.utf16.count
        runs = boundedRuns.compactMap { run in
            let lower = run.start, upper = run.start + run.length
            var next = run
            if upper <= start { return run }
            if lower >= end { next.start += delta; return next }
            next.start = min(start, lower)
            next.length = (upper > end ? upper + delta : start) - next.start
            return next.length > 0 ? next : nil
        }
        text = new
    }

    private var boundedRuns: [Run] {
        let size = text.utf16.count
        return runs.compactMap { run in
            guard run.start >= 0, run.start < size, run.length > 0 else { return nil }
            var next = run; next.length = min(run.length, size - run.start)
            return next
        }
    }

    public mutating func format(_ format: Format, at range: NSRange) {
        let size = text.utf16.count
        guard range.location >= 0, range.location < size, range.length > 0 else { return }
        let end = range.location + min(range.length, size - range.location)
        let validRuns = boundedRuns
        let points = Set([0, size, range.location, end] + validRuns.flatMap { [$0.start, $0.start + $0.length] }).sorted()
        let segments = zip(points, points.dropFirst()).map { lower, upper -> Run in
            var segment = validRuns.first { $0.start <= lower && lower < $0.start + $0.length }
                ?? Run(start: lower, length: upper - lower, bold: false, code: false, link: nil)
            segment.start = lower; segment.length = upper - lower
            return segment
        }
        let shouldEnable = !segments.filter { $0.start >= range.location && $0.start + $0.length <= end }.allSatisfy { run in
            switch format {
            case .bold: run.bold
            case .italic: run.italic == true
            case .underline: run.underline == true
            case .strike: run.strike == true
            case .code: run.code
            default: false
            }
        }
        runs = segments.compactMap { segment in
            var next = segment
            if next.start >= range.location && next.start + next.length <= end {
                switch format {
                case .bold: next.bold = shouldEnable
                case .italic: next.italic = shouldEnable ? true : nil
                case .underline: next.underline = shouldEnable ? true : nil
                case .strike: next.strike = shouldEnable ? true : nil
                case .code: next.code = shouldEnable
                case .link(let url): next.link = url
                case .textColor(let rgb): next.textColor = rgb
                case .highlight(let rgb): next.highlight = rgb
                case .fontSize(let size): next.fontSize = size.map { min(32, max(10, $0)) }
                case .clear: return nil
                }
            }
            return next.bold || next.code || next.link != nil || next.italic == true || next.underline == true || next.strike == true ||
                next.textColor != nil || next.highlight != nil || next.fontSize != nil ? next : nil
        }
    }
}
