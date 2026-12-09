import Foundation
import Testing
@testable import OiSpaceKit

@Test func sameNameFieldsCanBeEditedReorderedAndRemovedIndependently() throws {
    var board = Board()
    let amount = Board.Field("进度", .percent)
    var progress = Board.Field("进度", .progress)
    board.fields = [amount, progress]
    board.columns = [.init("进行中"), .init("完成")]
    for i in board.columns.indices {
        var card = Board.Card("卡片 \(i)")
        card.values = [amount.id: .number(Double(i)), progress.id: .progress(70 + i)]
        card.progressColors = [progress.id: 0xFD9143]
        board.columns[i].cards = [card]
    }
    progress.title = "交付进度"
    progress.visible = false
    progress.progressColorRGB = 0x3C7FBD
    let edited = board.updateField(progress)
    #expect(edited)
    let reordered = board.moveField(progress.id, relativeTo: amount.id, after: false)
    #expect(reordered)
    board = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(board))
    #expect(board.fields == [progress, amount])
    #expect(board.columns[1].cards[0].values[progress.id] == .progress(71))
    let removed = board.removeField(progress.id)
    #expect(removed)
    let removedAgain = board.removeField(progress.id)
    #expect(!removedAgain)
    let staleEdit = board.updateField(progress)
    #expect(!staleEdit) // A stale editor cannot resurrect a deleted field.
    board = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(board))
    #expect(board.fields == [amount])
    for (i, column) in board.columns.enumerated() {
        #expect(column.cards[0].values == [amount.id: .number(Double(i))])
        #expect(column.cards[0].progressColors == nil)
    }
}

@Test func editingOptionsRenamesSelectionsWithoutDiscardingOtherValues() {
    var board = Board()
    var labels = Board.Field("标签", .multiChoice, options: ["甲", "乙", "旧"])
    var priority = Board.Field("优先级", .choice, options: ["低"])
    board.fields = [labels, priority]
    board.columns = [.init("待办")]
    var card = Board.Card("素材")
    card.values = [labels.id: .multiChoice(["甲", "乙", "旧"]), priority.id: .choice("低")]
    board.columns[0].cards = [card]
    labels.options = ["乙"]
    priority.options = ["稍后"]
    let updatedLabels = board.updateField(labels, renamingOptions: ["甲": "乙"])
    #expect(updatedLabels)
    let updatedPriority = board.updateField(priority, renamingOptions: ["低": "稍后"])
    #expect(updatedPriority)
    #expect(board.columns[0].cards[0].values[labels.id] == .multiChoice(["乙", "旧"]))
    #expect(board.columns[0].cards[0].values[priority.id] == .choice("稍后"))
    priority.kind = .date
    let changedType = board.updateField(priority)
    #expect(!changedType)
}
