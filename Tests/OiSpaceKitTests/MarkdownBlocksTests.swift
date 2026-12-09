import Foundation
import Testing
import OiSpaceKit

@Test func markdownPastesAsNativeBlocksWithInlineFormattingAndTables() throws {
    let blocks = try #require(MarkdownDocument.pastedBlocks("""
    ### 上线计划

    😺 **加粗**、*斜体*、~~删除~~、`命令`、[**文档**](https://example.org/docs)。

    - 项目
    - [x] 完成
    - [ ] 待办

    1. 第一步
    2. 第二步

    > 引用

    ---

    ```swift
    let first = 1
    print(first)
    ```

    | 项目 | 进度 | 备注 |
    | --- | :---: | ---: |
    | **看板** | `50%` | [资料](https://example.org) |
    """))
    #expect(blocks.map(\.kind) == [.heading, .paragraph, .bullet, .todo, .todo, .numbered, .numbered, .quote, .divider, .code, .table])
    #expect(blocks[0].headingLevel == 3)
    let text = blocks[1].text as NSString
    let styles = try #require(blocks[1].styles)
    #expect(styles.map(\.format) == [.bold, .italic, .strike, .inlineCode, .bold, .link])
    #expect(styles.map { text.substring(with: NSRange(location: $0.start, length: $0.length)) } == ["加粗", "斜体", "删除", "命令", "文档", "文档"])
    #expect(styles.last?.url?.absoluteString == "https://example.org/docs")
    #expect(blocks[3].checked && !blocks[4].checked)
    #expect(blocks[9].codeLanguage == "swift" && blocks[9].text == "let first = 1\u{2028}print(first)")
    let table = try #require(blocks.last?.table)
    #expect(table.columns.map(\.alignment) == [.leading, .center, .trailing])
    #expect(table.rows[1].cells[0].runs.first?.bold == true)
    #expect(table.rows[1].cells[1].runs.first?.code == true)
    #expect(table.rows[1].cells[2].runs.first?.link?.host == "example.org")
    #expect(MarkdownDocument.source(blocks).contains("[**文档**](<https://example.org/docs>)"))
    #expect(try JSONDecoder().decode([Block].self, from: JSONEncoder().encode(blocks)) == blocks)
}

@Test func plainPasteStaysPlainAndUnsafeMarkdownTargetsNeverBecomeLinks() {
    #expect(MarkdownDocument.pastedBlocks("普通文字\n下一行") == nil)
    #expect(MarkdownDocument.pastedBlocks("参见 https://example.org") == nil)
    #expect(MarkdownDocument.pastedBlocks(#"escaped \*literal\*"#) == nil)
    let blocks = MarkdownDocument.blocks("# 文档\n\n[相对路径](./a.md) [脚本](javascript:alert%281%29)\n\n<script>alert(0)</script>")
    #expect(blocks[1].text == "[相对路径](./a.md) [脚本](javascript:alert%281%29)")
    #expect(blocks[1].styles?.isEmpty == true)
    #expect(blocks[2].text == "<script>alert(0)</script>")
    let image = MarkdownDocument.blocks("![封面](https://example.org/a.png)").first
    #expect(image?.embed?.source?.host == "example.org" && image?.embed?.title == "封面")
    let media = DocumentEmbed(.video, file: "clip.mp4", title: "演示")
    #expect(MarkdownDocument.blocks("[演示](<file:///tmp/clip.mp4>)") { _ in media }.first?.embed == media)
}

@Test func pastingMarkdownPreservesNeighboringTextAndUsesAWritableCaret() throws {
    var host = Block("前😺选中后")
    host.styles = [.init(start: 5, length: 1, format: .link, url: URL(string: "https://example.org"))]
    let replacement = try #require(MarkdownDocument.pastedBlocks("## 标题\n\n- [x] 完成"))
    let inserted = BlockEdit.insert(replacement, replacing: NSRange(location: 3, length: 2), in: [host])
    #expect(inserted.blocks.map(\.text) == ["前😺", "标题", "完成", "后"])
    #expect(inserted.blocks[0].id == host.id && inserted.blocks[3].id != host.id)
    #expect(inserted.blocks[3].styles?.first?.start == 0 && inserted.blocks[3].styles?.first?.url?.host == "example.org")
    #expect(BlockEdit.blockLocation(in: inserted.blocks, offset: inserted.caret).index == 2)

    let inline = try #require(MarkdownDocument.pastedBlocks("**粗体**"))
    let merged = BlockEdit.insert(inline, replacing: NSRange(location: 3, length: 2), in: [host])
    #expect(merged.blocks.map(\.text) == ["前😺粗体后"])
    #expect(merged.blocks[0].styles?.contains(where: { $0.format == .bold && $0.start == 3 && $0.length == 2 }) == true)

    let table = Block(table: DocumentTable())
    let afterTable = BlockEdit.insert([table], replacing: NSRange(location: 0, length: 0), in: [Block()])
    #expect(afterTable.blocks.map(\.kind) == [.table, .paragraph])
    #expect(BlockEdit.blockLocation(in: afterTable.blocks, offset: afterTable.caret).index == 1)
    let afterCode = BlockEdit.insert([Block("text", kind: .code)], replacing: NSRange(location: 0, length: 0), in: [table])
    #expect(afterCode.blocks.map(\.kind) == [.code, .paragraph, .table])
    #expect(afterCode.blocks.last?.id == table.id)
}
