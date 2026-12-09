import Foundation
import Testing
@testable import OiSpaceKit

@Test func mergingParagraphIntoHeadingPreservesHeadingAndInlineStyles() throws {
    var heading = Block("测😀试", kind: .heading); heading.headingLevel = 2
    var body = Block("xxx"); body.styles = [.init(start: 0, length: 3, format: .bold)]
    let seam = heading.text.utf16.count
    let next = try #require(BlockEdit.mergeWithPrevious(in: [heading, body], at: seam + 1))
    #expect(next.caret == seam)
    #expect(next.blocks.map(\.id) == [heading.id])
    #expect(next.blocks[0].kind == .heading && next.blocks[0].headingLevel == 2)
    #expect(next.blocks[0].text == "测😀试xxx")
    #expect(next.blocks[0].styles == [.init(start: seam, length: 3, format: .bold)])
    #expect(BlockEdit.mergeWithPrevious(in: [Block(table: .init()), body], at: 2) == nil)
    #expect(BlockEdit.mergeWithPrevious(in: [Block(kind: .divider), body], at: 1) == nil)
    #expect(BlockEdit.mergeWithPrevious(in: [heading], at: 0) == nil)
}

@Test func typingMarkerConsumesOnlyPrefixAndShiftsExistingFormatting() throws {
    var paragraph = Block("## 原有文字😀")
    paragraph.styles = [.init(start: 3, length: 6, format: .italic)]
    let above = Block("上一行")
    let start = above.text.utf16.count + 1
    let heading = try #require(BlockEdit.applyTypingMarker(in: [above, paragraph], at: start + 3))
    #expect(heading.caret == start && heading.blocks[0] == above)
    #expect(heading.blocks[1].id == paragraph.id)
    #expect(heading.blocks[1].kind == .heading && heading.blocks[1].headingLevel == 2)
    #expect(heading.blocks[1].text == "原有文字😀")
    #expect(heading.blocks[1].styles == [.init(start: 0, length: 6, format: .italic)])
    let quote = try #require(BlockEdit.applyTypingMarker(in: [Block(">　原文")], at: 2))
    #expect(quote.blocks[0].kind == .quote && quote.blocks[0].text == "原文")
    #expect(BlockEdit.applyTypingMarker(in: [Block("说明 > 原文")], at: 5) == nil)
    #expect(BlockEdit.applyTypingMarker(in: [Block("## 原文", kind: .code)], at: 3) == nil)
}

@Test func changingBlockTypeRetainsContentAndCannotConvertHostedBlocks() throws {
    var code = Block("alpha\u{2028}beta", kind: .code); code.codeLanguage = "swift"; code.codeWrap = false
    code.styles = [.init(start: 6, length: 4, format: .inlineCode)]
    let heading = try #require(BlockEdit.convert(code, to: .heading, headingLevel: 4))
    #expect(heading.id == code.id && heading.text == code.text && heading.styles == code.styles)
    #expect(heading.kind == .heading && heading.headingLevel == 4 && heading.codeLanguage == nil && heading.codeWrap == nil)
    #expect(BlockEdit.convert(code, to: .divider) == nil)
    #expect(BlockEdit.convert(Block(table: .init()), to: .paragraph) == nil)
}
