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
