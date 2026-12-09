import Foundation
import Testing
import OiSpaceKit

@Test func spreadsheetClipboardExpandsTablesAndKeepsQuotedCells() throws {
    let clipboard = "甲\t乙\r\n\"一行\n二行\"\t\"a\t\"\"b\"\"\"\r\n"
    let cells = try #require(DocumentTable.spreadsheetCells(clipboard))
    #expect(cells == [["甲", "乙"], ["一行\n二行", "a\t\"b\""]])
    #expect(DocumentTable.spreadsheetCells(DocumentTable.spreadsheetText(cells)) == cells)
    #expect(DocumentTable.spreadsheetCells("甲\r\n乙\r\n") == [["甲"], ["乙"]])
    var table = DocumentTable(rows: 1, columns: 1)
    let changed = table.fill(cells, at: .init(row: 0, column: 0))
    #expect(changed && table.columns.count == 2 && table.rows.count == 2)
    #expect(table.rows.map { $0.cells.map(\.text) } == cells)
    let before = table
    let excessive = table.fill([Array(repeating: "x", count: DocumentTable.columnLimit + 1)], at: .init(row: 0, column: 0))
    #expect(!excessive && table == before)
}

@Test func tableStructureAndCellFormattingSurviveReloadAndMarkdownExport() throws {
    var table = DocumentTable(rows: 2, columns: 2)
    _ = table.fill([["任务", "状态"], ["👋 发布", "A|B"]], at: .init(row: 0, column: 0))
    table.columns[0].width = 240
    table.columns[1].alignment = .center
    table.rows[1].cells[0].format(.bold, at: NSRange(location: 3, length: 2))
    table.rows[1].cells[0].replaceText("准备 👋 发布")
    #expect(table.rows[1].cells[0].runs.first?.start == 6)
    table.rows[1].cells[1].format(.code, at: NSRange(location: 0, length: 3))
    table.rows[1].cells[1].color = 0x36A67B
    table.wide = true
    table.headerColumn = true
    table.style = .striped
    let first = table.columns[0].id
    table.moveColumn(from: 0, to: 1)
    #expect(table.columns[1].id == first && table.columns[1].width == 240)
    #expect(table.rows[1].cells[0].text == "A|B")
    table.moveRow(from: 1, to: 0)
    #expect(table.rows[0].cells[0].color == 0x36A67B)
    table.moveRow(from: 0, to: 1)
    let blocks = [Block("开头"), Block(table: table), Block("结尾")]
    #expect(try JSONDecoder().decode([Block].self, from: JSONEncoder().encode(blocks)) == blocks)
    let markdown = MarkdownDocument.source(blocks)
    let html = MarkdownDocument.html(markdown)
    #expect(html.contains("<table>"))
    #expect(html.contains("<code>A|B</code>"))
    #expect(html.contains("<strong>发布</strong>"))
    #expect(markdown.contains(":---:"))
    table.headerRow = false
    #expect(MarkdownDocument.source([Block(table: table)]).contains("| 状态 | 任务 |"))
}

@Test func tableStaysAtomicDuringBodyEdits() {
    let table = Block(table: DocumentTable())
    let original = [Block("a"), table, Block("b")]
    let ending = BlockEdit.replace(original, range: NSRange(location: 3, length: 0), with: "after")
    #expect(ending.contains(table))
    let removed = BlockEdit.replace(original, range: NSRange(location: 2, length: 1), with: "")
    #expect(!removed.contains(table))
    #expect(BlockEdit.move(in: original, source: 1, toGap: 0)?.blocks.first == table)
}

@Test func tableVerticalAlignmentDefaultsToCenterAndPersistsTop() throws {
    var table = DocumentTable()
    #expect(table.verticalAlignment == .center)
    table.verticalAlignment = .top
    let data = try JSONEncoder().encode(table)
    #expect(try JSONDecoder().decode(DocumentTable.self, from: data) == table)

    var legacy = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    legacy.removeValue(forKey: "verticalAlignment")
    let oldData = try JSONSerialization.data(withJSONObject: legacy)
    #expect(try JSONDecoder().decode(DocumentTable.self, from: oldData).verticalAlignment == .center)
}

@Test func tableLinksCanBeRenamedOrDisplayedAsCardsWithoutLosingTheDestination() throws {
    let address = try #require(URL(string: "https://example.org/launch"))
    let alternative = try #require(URL(string: "https://example.org/other"))
    var cell = DocumentTable.Cell(address.absoluteString)
    let raw = try #require(cell.wholeCellLink)
    #expect(raw.url == address)
    cell.format(.bold, at: raw.range)
    let changed = cell.setLink(address, display: "发布清单", at: raw.range, asCard: true)
    #expect(changed && cell.text == "发布清单" && cell.linkCard == true)
    #expect(cell.wholeCellLink?.url == address && cell.runs.first?.bold == true)
    #expect(try JSONDecoder().decode(DocumentTable.Cell.self, from: JSONEncoder().encode(cell)) == cell)

    var mixed = DocumentTable.Cell("前📌链接 后续")
    let span = (mixed.text as NSString).range(of: "链接")
    let tail = (mixed.text as NSString).range(of: "后续")
    mixed.format(.link(alternative), at: tail)
    let inline = mixed.setLink(address, display: "上线手册", at: span, asCard: true)
    #expect(inline && mixed.text == "前📌上线手册 后续" && mixed.linkCard != true)
    #expect(mixed.webLinks.map(\.url) == [address, alternative])
    #expect(mixed.webLinks[1].range == (mixed.text as NSString).range(of: "后续"))
    mixed.removeLink(at: mixed.webLinks[0].range)
    #expect(mixed.webLinks.map(\.url) == [alternative])
}

@Test func automaticTableLinksCanBeRemovedAndOnlyHTTPIsClickable() throws {
    var cell = DocumentTable.Cell("https://example.org")
    cell.removeLink(at: try #require(cell.wholeCellLink).range)
    #expect(cell.text == "https://example.org" && cell.webLinks.isEmpty)
    cell.replaceText("https://example.org/new")
    #expect(cell.wholeCellLink != nil)
    #expect(DocumentTable.Cell("file:///tmp/private").webLinks.isEmpty)
    #expect(DocumentTable.Cell("前往 https://example.org 网站").webLinks.isEmpty)
    #expect(DocumentTable.Cell("https://example.org\nhttps://second.example").webLinks.isEmpty)
    let unsafe = try #require(URL(string: "javascript:alert(1)"))
    let accepted = cell.setLink(unsafe, display: "脚本", at: NSRange(location: 0, length: 0), asCard: false)
    #expect(!accepted)
}
