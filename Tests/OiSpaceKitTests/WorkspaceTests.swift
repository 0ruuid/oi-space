import Foundation
import Testing
@testable import OiSpaceKit

@Test func blocksSplitAndMergeWithoutLosingStylesOrIDs() {
    var a = Block("中文😀测试"), b = Block("下一块")
    a.styles = [.init(start: 0, length: 6, format: .bold)]
    let split = BlockEdit.replace([a, b], range: NSRange(location: 4, length: 1), with: "\n")
    #expect(split.map(\.text) == ["中文😀", "试", "下一块"])
    #expect(split.map(\.id).first == a.id && split.last?.id == b.id)
    #expect(split[0].styles?.first?.length == 4 && split[1].styles?.first?.length == 1)
    b.styles = [.init(start: 0, length: 3, format: .italic)]
    let joined = BlockEdit.replace([a, b], range: NSRange(location: 6, length: 1), with: "")
    #expect(joined.first?.styles?.last == .init(start: 6, length: 3, format: .italic))
}

@Test func independentDirectoryTreesRejectCyclesAndRestoreSelection() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = LocalFile<Library>(directory.appending(path: "workspace.json"))
    var library = Library(), first = Library.Space("甲"), second = Library.Space("乙")
    let folder = Library.Node("项目", kind: .folder)
    let nested = Library.Node("设计", kind: .folder, parent: folder.id)
    let note = Library.Node("说明", kind: .document, parent: nested.id)
    let board = Library.Node("看板", kind: .board, parent: nested.id)
    first.nodes = [folder, nested, note, board]; first.openTab(to: note.id)
    second.nodes = [Library.Node("项目", kind: .document)]; second.openTab(to: second.nodes.first?.id)
    let cycle = first.move(folder.id, into: nested.id)
    #expect(!cycle)
    let reorder = first.move(board.id, into: nested.id, before: note.id)
    #expect(reorder && first.nodes.filter { $0.parent == nested.id }.map(\.id) == [board.id, note.id])
    library.spaces = [first, second]; library.active = second.id
    try file.save(library)
    let restored = try LocalFile<Library>(file.url).load()
    #expect(restored == library)
    #expect(restored?.spaces[0].path(to: note.id).map(\.id) == [folder.id, nested.id, note.id])
}

@Test func cardDropPreservesFieldsAndDeletingAColumnOnlyDeletesItsCards() throws {
    var workspace = Library.example()
    let index = try #require(workspace.nodes.firstIndex { $0.kind == .board })
    var board = try #require(workspace.nodes[index].board)
    let a = board.columns[0].cards[0], right = board.columns[1], left = board.columns[0]
    let progress = try #require(board.fields.first { $0.kind == .progress })
    let moved = board.move(a.id, to: right.id, before: right.cards[1].id)
    #expect(moved)
    #expect(board.columns[1].cards.map(\.id) == [right.cards[0].id, a.id, right.cards[1].id])
    #expect(board.columns[1].cards[1].values[progress.id] == .progress(35))
    board.columns[1].cards[1].values[progress.id] = .progress(72)
    let otherColumns = Array(board.columns.dropFirst())
    let deleted = board.removeColumn(left.id)
    #expect(deleted)
    #expect(board.columns == otherColumns)
    #expect(left.cards.dropFirst().allSatisfy { board.location(of: $0.id) == nil })
    let deletedAgain = board.removeColumn(left.id)
    #expect(!deletedAgain)
    workspace.nodes[index].board = board
    var library = Library(); library.spaces = [workspace]; library.active = workspace.id
    let reloaded = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
    #expect(reloaded == library)
    #expect(reloaded.spaces[0].nodes[index].board?.columns[0].cards[1].values[progress.id] == .progress(72))
}

@Test func removingATaskKeepsNeighborsAndDeletingTheLastColumnDoesNotRequireATarget() throws {
    var board = Board()
    var column = Board.Column("待办")
    let first = Board.Card("保留"), removed = Board.Card("删除"), last = Board.Card("保留顺序")
    column.cards = [first, removed, last]
    board.columns = [column]
    let deleted = board.removeCard(removed.id)
    let deletedAgain = board.removeCard(removed.id)
    #expect(deleted && !deletedAgain)
    let reloaded = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(board))
    #expect(reloaded.columns[0].cards == [first, last])
    let deletedColumn = board.removeColumn(column.id)
    #expect(deletedColumn)
    #expect(board.columns.isEmpty && board.location(of: first.id) == nil)
}

@Test func blockMoveKeepsIdentityAndCodeOptions() throws {
    let intro = Block("开头"), paragraph = Block("最后")
    var code = Block("let x = 1\u{2028}print(x)", kind: .code)
    code.codeLanguage = "Swift"
    code.codeWrap = false
    let original = [intro, code, paragraph]
    #expect(BlockEdit.move(in: original, source: 1, toGap: 1) == nil)
    #expect(BlockEdit.move(in: original, source: 1, toGap: 2) == nil)
    let down = try #require(BlockEdit.move(in: original, source: 1, toGap: 3))
    #expect(down.index == 2 && down.blocks == [intro, paragraph, code])
    let up = try #require(BlockEdit.move(in: down.blocks, source: 2, toGap: 0))
    #expect(up.index == 0 && up.blocks == [code, intro, paragraph])
    let legacy = Data("""
    {"id":"00000000-0000-0000-0000-000000000001","kind":"code","text":"old","checked":false}
    """.utf8)
    let oldCode = try JSONDecoder().decode(Block.self, from: legacy)
    #expect(oldCode.codeLanguage == nil && oldCode.codeWrap == nil)
}

@Test func boardPropertiesRoundTripAndFollowTheirCard() throws {
    let start = Date(timeIntervalSinceReferenceDate: 30_000)
    let values: [(Board.Field.Kind, Board.Value)] = [
        (.text, .text("描述")), (.choice, .choice("A")), (.multiChoice, .multiChoice(["A", "B"])),
        (.number, .number(42)), (.currency, .number(75.5)), (.percent, .number(92)), (.duration, .number(2.5)),
        (.date, .date(start)), (.dateRange, .dateRange(.init(start: start, end: start.addingTimeInterval(86_400)))),
        (.checkbox, .checkbox(true)), (.progress, .progress(68)), (.rating, .number(4)),
        (.url, .text("https://example.com")), (.email, .text("sample@example.com")), (.phone, .text("+12025550115")),
        (.checklist, .checklist([.init("检查一项")]))
    ]
    var item = Board.Card("测试属性"), board = Board()
    for (index, pair) in values.enumerated() {
        let field = Board.Field("自定名称 \(index)", pair.0, visible: index.isMultiple(of: 2), options: pair.0.hasOptions ? ["A", "B"] : [])
        board.fields.append(field); item.values[field.id] = pair.1
    }
    var source = Board.Column("待办"); source.cards = [item]
    let target = Board.Column("已完成")
    board.columns = [source, target]
    let moved = board.move(item.id, to: target.id, before: nil)
    #expect(moved)
    let restored = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(board))
    #expect(restored == board)
    #expect(restored.columns[1].cards.first?.values == item.values)
    #expect(Set(restored.fields.map(\.kind)) == Set(Board.Field.Kind.allCases))
}

@Test func markdownSupportsGFMAndDoesNotRenderRawScripts() {
    let source = """
    ###### 层级

    | 项目 | 进度 |
    | --- | --- |
    | 示例 | 68% |

    - [x] 完成
    - [ ] 稍后

    **粗体** ~~删除~~ `代码` [链接](https://example.com) [危险](javascript:alert%281%29)

    > 备注[^a]

    ---

    ```swift
    let x = 1
    ```

    <script>alert(99)</script>

    [^a]: 脚注
    """
    let html = MarkdownDocument.html(source)
    for marker in ["<h6>", "<table>", "type=\"checkbox\"", "<strong>", "<del>", "<code>", "<blockquote>", "<hr", "language-swift", "footnotes"] {
        #expect(html.contains(marker))
    }
    #expect(!html.contains("<script>") && !html.contains("href=\"javascript:"))
    #expect(MarkdownDocument.marker("### ")?.headingLevel == 3)
    #expect(MarkdownDocument.marker("- [x] ")?.checked == true)
    #expect(MarkdownDocument.marker("```swift")?.language == "swift")
    #expect(MarkdownDocument.marker("---")?.kind == .divider)
    #expect(MarkdownDocument.marker("a + ") == nil)
}

@Test func boardColorsFollowCardAndOldBoardsStillDecode() throws {
    let field = Board.Field("进度", .progress)
    var left = Board.Column("待办"), card = Board.Card("配色"), board = Board()
    left.colorRGB = 0xF17B52
    card.progressColors = [field.id: 0x9667B7]
    card.values = [field.id: .progress(62)]
    left.cards = [card]
    board.columns = [left, Board.Column("完成")]
    board.fields = [field]
    board.fields[0].progressColorRGB = 0x359CB6
    let moved = board.move(card.id, to: board.columns[1].id, before: nil)
    #expect(moved)
    let restored = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(board))
    #expect(restored == board && restored.columns[1].cards.first?.progressColors?[field.id] == 0x9667B7)
    let old = try JSONDecoder().decode(Board.self, from: Data(#"{"columns":[],"fields":[]}"#.utf8))
    #expect(old.columns.isEmpty)
}

@Test func reorderingPropertiesDoesNotChangeCardValuesOrVisibility() throws {
    let notes = Board.Field("备注", .text, visible: false)
    let due = Board.Field("期限", .date)
    let progress = Board.Field("进度", .progress)
    var board = Board()
    board.fields = [notes, due, progress]
    var card = Board.Card("原任务")
    card.values = [notes.id: .text("保留"), progress.id: .progress(79)]
    card.progressColors = [progress.id: 0x9667B7]
    var column = Board.Column("制作中"); column.cards = [card]; board.columns = [column]
    let up = board.moveField(progress.id, relativeTo: notes.id, after: false)
    #expect(up && board.fields.map(\.id) == [progress.id, notes.id, due.id])
    let down = board.moveField(progress.id, relativeTo: due.id, after: true)
    #expect(down && board.fields.map(\.id) == [notes.id, due.id, progress.id])
    let unchanged = board.moveField(notes.id, relativeTo: due.id, after: false)
    #expect(!unchanged)
    let missing = board.moveField(notes.id, relativeTo: UUID(), after: true)
    #expect(!missing)
    let restored = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(board))
    #expect(restored.fields == [notes, due, progress])
    #expect(restored.columns.first?.cards.first == card)
}

@Test func exitCodeUsesExistingTextAndPreservesOtherBlocks() throws {
    let code = Block("let n = 1\u{2028}  ", kind: .code)
    let following = Block("原有正文")
    let blocks = [code, following]
    let exit = try #require(BlockEdit.leaveCode(in: blocks, selection: NSRange(location: code.text.utf16.count, length: 0), forced: false))
    #expect(exit.blocks.map(\.kind) == [.code, .paragraph])
    #expect(exit.blocks.map(\.text) == ["let n = 1", "原有正文"])
    #expect(exit.caret == "let n = 1".utf16.count + 1)
    #expect(exit.blocks[1].id == following.id)
    #expect(BlockEdit.leaveCode(in: blocks, selection: NSRange(location: 0, length: 0), forced: false) == nil)
    let forced = try #require(BlockEdit.leaveCode(in: [code], selection: NSRange(location: 0, length: 0), forced: true))
    #expect(forced.blocks[0] == code && forced.blocks[1].kind == .paragraph)
}

@Test func deletingAnEntireBlockKeepsItsNeighborsEditable() throws {
    let a = Block("上文"), b = Block("待删", kind: .code), c = Block("下文", kind: .heading)
    let deletion = try #require(BlockEdit.deleteBlock(in: [a, b, c], at: 1))
    #expect(deletion.blocks == [a, c])
    #expect(deletion.caret == a.text.utf16.count + 1)
    let last = try #require(BlockEdit.deleteBlock(in: [a], at: 0))
    #expect(last.blocks.count == 1 && last.blocks[0].kind == .paragraph && last.blocks[0].text.isEmpty)
    #expect(last.caret == 0)
}

@Test func sidebarCanMoveAWholeFolderBetweenSiblingsAndNestPages() {
    var space = Library.Space("项目")
    let folder = Library.Node("目录", kind: .folder)
    let article = Library.Node("笔记", kind: .document, parent: folder.id)
    let board = Library.Node("看板", kind: .board)
    let extra = Library.Node("草稿", kind: .document)
    space.nodes = [folder, article, board, extra]
    let movedFolder = space.move(folder.id, into: nil, before: extra.id)
    #expect(movedFolder)
    #expect(space.nodes.filter { $0.parent == nil }.map(\.id) == [board.id, folder.id, extra.id])
    #expect(space.path(to: article.id).map(\.id) == [folder.id, article.id])
    let nestedPage = space.move(extra.id, into: folder.id, before: article.id)
    #expect(nestedPage)
    #expect(space.nodes.filter { $0.parent == folder.id }.map(\.id) == [extra.id, article.id])
    #expect(space.expanded.contains(folder.id))
    let movedToRoot = space.move(article.id, into: nil, before: nil)
    #expect(movedToRoot)
    #expect(space.nodes.filter { $0.parent == nil }.map(\.id) == [board.id, folder.id, article.id])
}

@Test func tabsMigrateLegacySelectionAndKeepIndependentHistory() throws {
    let document = Library.Node("说明", kind: .document)
    let folder = Library.Node("项目", kind: .folder)
    let board = Library.Node("看板", kind: .board, parent: folder.id)
    struct LegacySpace: Encodable {
        let id = UUID()
        let title = "项目"
        let nodes: [Library.Node]
        let selection: UUID
        let expanded: Set<UUID> = []
    }
    let legacy = try JSONEncoder().encode(LegacySpace(nodes: [document, folder, board], selection: document.id))
    var space = try JSONDecoder().decode(Library.Space.self, from: legacy)
    #expect(space.tabs.map(\.page) == [document.id])
    let documentTab = try #require(space.activeTab)
    #expect(space.openTab(to: board.id) == true)
    let boardTab = try #require(space.activeTab)
    #expect(space.tabs.map(\.page) == [document.id, board.id])
    #expect(space.expanded.contains(folder.id))
    #expect(space.navigate(to: folder.id) == false)
    #expect(space.openTab(to: folder.id) == false)
    #expect(space.navigate(to: document.id) == true)
    #expect(space.canTravel(-1))
    #expect(space.selectTab(documentTab) == true)
    #expect(!space.canTravel(-1))
    #expect(space.selectTab(boardTab) == true)
    #expect(space.travel(-1) == true)
    #expect(space.selection == board.id)
    #expect(space.openTab(to: board.id) == true)
    #expect(space.tabs.count == 2)
    #expect(space.moveTab(boardTab, relativeTo: documentTab, after: false) == true)
    #expect(space.tabs.map(\.id) == [boardTab, documentTab])
    #expect(space.closeTab(boardTab) == true)
    #expect(space.activeTab == documentTab)
    #expect(space.nodes.map(\.id) == [document.id, folder.id, board.id])
    #expect(space.closeTab(documentTab) == true)
    let closed = try JSONDecoder().decode(Library.Space.self, from: JSONEncoder().encode(space))
    #expect(closed.tabs.isEmpty && closed.selection == nil)
    var reopened = closed
    #expect(reopened.reopenTab() == true)
    #expect(reopened.reopenTab() == true)
    #expect(reopened.canTravel(1))
    #expect(reopened.selection == board.id)
}

@Test func pageTreeFiltersWithoutFlatteningOrChangingDirectoryOrder() {
    var space = Library.Space("工作室")
    let folder = Library.Node("项目", kind: .folder)
    let nested = Library.Node("设计", kind: .folder, parent: folder.id)
    let first = Library.Node("草稿", kind: .document, parent: nested.id)
    let board = Library.Node("发布排期", kind: .board, parent: nested.id)
    let other = Library.Node("灵感", kind: .document)
    space.nodes = [folder, other, nested, first, board]
    space.expanded = [folder.id]
    #expect(space.treeRows().map(\.id) == [folder.id, nested.id, other.id])
    let open = Set([folder.id, nested.id])
    let matches = space.treeRows(expanded: open, matching: "发布")
    #expect(matches.map(\.id) == [folder.id, nested.id, board.id])
    #expect(matches.map(\.depth) == [0, 1, 2])
    #expect(space.treeRows(expanded: open, matching: "项目/设计").map(\.id) == [folder.id, nested.id, first.id, board.id])
    #expect(space.treeRows(expanded: [folder.id], matching: "发布").map(\.id) == [folder.id, nested.id])
    #expect(space.expanded == [folder.id])
}

@Test func embeddedBlocksRoundTripAndSurviveAdjacentEdits() throws {
    let intro = Block("中文")
    let embed = Block(embed: DocumentEmbed(.image, file: "local.png", title: "参考图"))
    let outro = Block("最后")
    let blocks = [intro, embed, outro]
    #expect(try JSONDecoder().decode([Block].self, from: JSONEncoder().encode(blocks)) == blocks)
    let typeBefore = BlockEdit.replace(blocks, range: NSRange(location: 3, length: 0), with: "新段落")
    #expect(typeBefore.map(\.text) == ["中文", "新段落", Block.embedCharacter, "最后"])
    #expect(typeBefore[2] == embed)
    let replaceEmbed = BlockEdit.replace(blocks, range: NSRange(location: 3, length: 1), with: "说明")
    #expect(replaceEmbed.map(\.text) == ["中文", "说明", "最后"])
    #expect(replaceEmbed[1].kind == .paragraph && replaceEmbed[1].embed == nil)
    let deleteEmbed = BlockEdit.replace(blocks, range: NSRange(location: 2, length: 3), with: "")
    #expect(deleteEmbed.map(\.text) == ["中文最后"])
    #expect(BlockEdit.move(in: blocks, source: 1, toGap: 0)?.blocks.first == embed)
    #expect(MarkdownDocument.source(blocks, attachment: { URL(fileURLWithPath: "/tmp/" + $0) }).contains("![参考图](<file:///tmp/local.png>)"))
}

@Test func providerLinksNormalizeAndLookalikeDomainsAreRejected() throws {
    let youtube = try #require(DocumentEmbed.webURL("youtu.be/M7lc1UVf-VE?si=abc"))
    #expect(DocumentEmbed(.youtube, source: youtube).playerURL?.absoluteString == "https://www.youtube.com/embed/M7lc1UVf-VE")
    let bilibili = try #require(DocumentEmbed.webURL("https://www.bilibili.com/video/BV1B7411m7LV/?p=2"))
    #expect(DocumentEmbed(.bilibili, source: bilibili).playerURL?.absoluteString == "https://player.bilibili.com/player.html?bvid=BV1B7411m7LV&autoplay=0&p=2")
    let forged = try #require(DocumentEmbed.webURL("https://youtube.com.example.com/watch?v=M7lc1UVf-VE"))
    #expect(DocumentEmbed(.youtube, source: forged).playerURL == nil)
    #expect(DocumentEmbed.webURL("file:///tmp/private.png") == nil)
    #expect(DocumentEmbed.webURL("https://guest:secret@example.com/") == nil)
    var space = Library.Space("资料")
    space.icon = .emoji("🚀")
    #expect(try JSONDecoder().decode(Library.Space.self, from: JSONEncoder().encode(space)).icon == .emoji("🚀"))
    space.icon = .image(Data([0, 1, 2]))
    #expect(try JSONDecoder().decode(Library.Space.self, from: JSONEncoder().encode(space)).icon == .image(Data([0, 1, 2])))
}


@Test func oldFolderTabsDisappearAndHistoryKeepsTheLastRealPage() throws {
    let folder = Library.Node("资料", kind: .folder)
    let document = Library.Node("说明", kind: .document, parent: folder.id)
    let board = Library.Node("看板", kind: .board)
    let contentTab = UUID(), folderTab = UUID()
    var original = Library.Space("测试")
    original.nodes = [folder, document, board]
    var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
    saved["selection"] = folder.id.uuidString
    saved["tabState"] = ["active": folderTab.uuidString, "items": [
        ["id": contentTab.uuidString, "pages": [document.id, folder.id, board.id].map(\.uuidString), "index": 1],
        ["id": folderTab.uuidString, "pages": [folder.id.uuidString], "index": 0]
    ], "closed": [["id": UUID().uuidString, "pages": [folder.id.uuidString], "index": 0]]]
    var reopened = try JSONDecoder().decode(Library.Space.self, from: JSONSerialization.data(withJSONObject: saved))
    reopened.removeFolderVisits()
    #expect(reopened.tabs.map(\.id) == [contentTab])
    #expect(reopened.selection == document.id)
    #expect(reopened.expanded.contains(folder.id))
    #expect(reopened.travel(1) == true)
    #expect(reopened.selection == board.id)
    #expect(reopened.reopenTab() == false)
    #expect(reopened.nodes == original.nodes)
    saved.removeValue(forKey: "tabState")
    var legacy = try JSONDecoder().decode(Library.Space.self, from: JSONSerialization.data(withJSONObject: saved))
    legacy.removeFolderVisits()
    #expect(legacy.tabs.isEmpty && legacy.selection == nil && legacy.expanded.contains(folder.id))
}

@Test func deletingFolderClearsLiveAndClosedVisitsWithoutAffectingOtherPages() throws {
    var space = Library.Space("项目")
    let folder = Library.Node("归档", kind: .folder)
    let deep = Library.Node("子目录", kind: .folder, parent: folder.id)
    let note = Library.Node("文档", kind: .document, parent: deep.id)
    let board = Library.Node("看板", kind: .board, parent: folder.id)
    let remaining = Library.Node("保留", kind: .document)
    space.nodes = [folder, deep, note, board, remaining]
    space.openTab(to: board.id)
    space.closeTab(try #require(space.activeTab))
    space.openTab(to: remaining.id)
    space.navigate(to: note.id)
    space.openTab(to: board.id)
    #expect(space.subtreeIDs(of: folder.id) == [folder.id, deep.id, note.id, board.id])
    let removed = space.removeNode(folder.id)
    #expect(removed)
    #expect(space.nodes.map(\.id) == [remaining.id])
    #expect(space.tabs.map(\.page) == [remaining.id])
    #expect(space.selection == remaining.id && space.expanded.isEmpty)
    let backwards = space.travel(-1), forwards = space.travel(1), reopened = space.reopenTab()
    #expect(!backwards && !forwards && !reopened)
    let data = try JSONEncoder().encode(space)
    #expect(try JSONDecoder().decode(Library.Space.self, from: data) == space)
    let removedLast = space.removeNode(remaining.id)
    #expect(removedLast && space.tabs.isEmpty && space.selection == nil)
}

@Test func customPageIconsRoundTripWithoutChangingNodeTypesOrWorkspaceIcons() throws {
    var library = Library()
    var space = Library.Space("项目")
    space.icon = .emoji("🏠")
    var folder = Library.Node("归档", kind: .folder)
    folder.icon = .symbol("archivebox")
    var document = Library.Node("说明", kind: .document, parent: folder.id)
    document.icon = .emoji("👾")
    var board = Library.Node("任务", kind: .board, parent: folder.id)
    board.icon = .image(Data([2, 4, 6]))
    space.nodes = [folder, document, board]
    space.navigate(to: document.id)
    library.spaces = [space]; library.active = space.id
    let reloaded = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
    #expect(reloaded == library)
    #expect(reloaded.spaces[0].selection == document.id)
    #expect(reloaded.spaces[0].nodes.map(\.kind) == [.folder, .document, .board])
    library.spaces[0].nodes[1].icon = nil
    let reset = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
    #expect(reset.spaces[0].nodes[1].icon == nil && reset.spaces[0].nodes[2].icon == board.icon)
    let legacy = Data(#"{"id":"00000000-0000-0000-0000-000000000001","kind":"document","title":"旧文档"}"#.utf8)
    #expect(try JSONDecoder().decode(Library.Node.self, from: legacy).icon == nil)
}

@Test func unifiedVideoEntrySelectsTheProviderAndKeepsDirectFiles() throws {
    let sources: [(String, DocumentEmbed.Kind)] = [
        ("https://www.bilibili.com/video/BV1B7411m7LV/?p=2", .bilibili),
        ("https://youtu.be/M7lc1UVf-VE", .youtube),
        ("https://www.youtube.com/shorts/M7lc1UVf-VE", .youtube),
        ("https://example.com/assets/clip.mp4", .video)
    ]
    for (link, kind) in sources {
        let url = try #require(DocumentEmbed.webURL(link))
        let embed = try #require(DocumentEmbed.videoLink(url))
        #expect(embed.kind == kind && embed.source == url)
        #expect((embed.playerURL != nil) == (kind != .video))
        #expect(try JSONDecoder().decode(DocumentEmbed.self, from: JSONEncoder().encode(embed)) == embed)
    }
    let unresolved = try #require(DocumentEmbed.webURL("https://b23.tv/example"))
    #expect(DocumentEmbed.videoProvider(for: unresolved) == .bilibili)
    #expect(DocumentEmbed.videoLink(unresolved) == nil)
    let channel = try #require(DocumentEmbed.webURL("https://www.youtube.com/@channel"))
    #expect(DocumentEmbed.videoLink(channel) == nil)
    let lookalike = try #require(DocumentEmbed.webURL("https://bilibili.com.example.com/video/BV1B7411m7LV"))
    #expect(DocumentEmbed.videoProvider(for: lookalike) == nil)
    #expect(DocumentEmbed.videoLink(URL(fileURLWithPath: "/tmp/movie.mp4")) == nil)
}

@Test func deletingEmptyBlocksDoesNotMergeOrRemoveAtomicNeighbors() throws {
    let image = Block(embed: DocumentEmbed(.image)), table = Block(table: DocumentTable())
    let empty = Block(), next = Block("接下来的正文", kind: .heading)
    let afterMedia = try #require(BlockEdit.deleteEmptyBlock(in: [image, empty, next], at: NSRange(location: 2, length: 0), backwards: true))
    #expect(afterMedia.blocks == [image, next] && afterMedia.caret == 2)
    let between = try #require(BlockEdit.deleteEmptyBlock(in: [image, empty, table], at: NSRange(location: 2, length: 0), backwards: true))
    #expect(between.blocks == [image, table] && between.caret == 2)
    let distant = Block("前面的段落😀")
    let afterTable = distant.text.utf16.count + 3
    let tail = try #require(BlockEdit.deleteEmptyBlock(in: [distant, table, empty], at: NSRange(location: afterTable, length: 0), backwards: true))
    #expect(tail.blocks == [distant, table] && tail.caret == afterTable - 1)
    let start = try #require(BlockEdit.deleteEmptyBlock(in: [empty, next], at: NSRange(location: 0, length: 0), backwards: true))
    #expect(start.blocks == [next] && start.caret == 0)
    let previous = Block("前文😀", kind: .quote)
    let end = try #require(BlockEdit.deleteEmptyBlock(in: [previous, Block("", kind: .code)], at: NSRange(location: previous.text.utf16.count + 1, length: 0), backwards: false))
    #expect(end.blocks == [previous] && end.caret == previous.text.utf16.count)
    #expect(BlockEdit.deleteEmptyBlock(in: [empty], at: NSRange(location: 0, length: 0), backwards: true) == nil)
    #expect(BlockEdit.deleteEmptyBlock(in: [image], at: NSRange(location: 0, length: 0), backwards: true) == nil)
    #expect(BlockEdit.deleteEmptyBlock(in: [next], at: NSRange(location: 0, length: 0), backwards: true) == nil)
}

@Test func cellRichStylesSurviveEditingAndLegacyDecoding() throws {
    let legacy = Data(#"{"text":"AB","runs":[{"start":0,"length":2,"bold":true,"code":false}]}"#.utf8)
    var cell = try JSONDecoder().decode(DocumentTable.Cell.self, from: legacy)
    let first = NSRange(location: 0, length: 1)
    cell.format(.italic, at: first)
    cell.format(.underline, at: first)
    cell.format(.strike, at: first)
    cell.format(.fontSize(20), at: first)
    cell.format(.textColor(0xAC4C3A), at: first)
    cell.format(.highlight(0xDFAB31), at: first)
    let colored = try #require(cell.runs.first)
    #expect(colored.bold && colored.italic == true && colored.underline == true && colored.strike == true)
    #expect(colored.fontSize == 20 && colored.textColor == 0xAC4C3A && colored.highlight == 0xDFAB31)
    #expect(try JSONDecoder().decode(DocumentTable.Cell.self, from: JSONEncoder().encode(cell)) == cell)
    cell.replaceText("😀AB")
    #expect(cell.runs.first?.start == 2 && cell.runs.first?.textColor == colored.textColor)
    cell.format(.clear, at: NSRange(location: 2, length: 1))
    #expect(cell.runs.count == 1 && cell.runs.first?.start == 3 && cell.runs.first?.bold == true)
}

@Test func paragraphColorsTrackRangesAndDoNotBreakMarkdown() throws {
    var block = Block("a代码z")
    block.styles = [.init(start: 1, length: 2, format: .inlineCode),
                    .init(start: 1, length: 2, format: .textColor, rgb: 0xAC4C3A)]
    let edited = BlockEdit.replace([block], range: NSRange(location: 0, length: 0), with: "😀")
    #expect(edited.first?.styles?.first(where: { $0.format == .textColor })?.start == 3)
    #expect(edited.first?.styles?.first(where: { $0.format == .textColor })?.rgb == 0xAC4C3A)
    #expect(MarkdownDocument.source(edited).contains("`代码`"))
    #expect(try JSONDecoder().decode([Block].self, from: JSONEncoder().encode(edited)) == edited)
}
