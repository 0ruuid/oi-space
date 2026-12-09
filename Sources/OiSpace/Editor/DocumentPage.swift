import SwiftUI
import OiSpaceKit

extension Block.Kind {
    var label: String {
        switch self { case .paragraph: "文本"; case .heading: "标题"; case .bullet: "项目列表"; case .numbered: "编号列表"; case .todo: "待办事项"; case .quote: "引用"; case .code: "代码块"; case .divider: "分隔线"; case .embed: "嵌入"; case .table: "表格" }
    }
    var icon: String {
        switch self { case .paragraph: "text.alignleft"; case .heading: "textformat.size.larger"; case .bullet: "list.bullet"; case .numbered: "list.number"; case .todo: "checkmark.square"; case .quote: "quote.opening"; case .code: "chevron.left.forwardslash.chevron.right"; case .divider: "minus"; case .embed: "link"; case .table: "tablecells" }
    }

}

struct DocumentPage: View {
    let node: Library.Node
    let attachment: (String) -> URL?
    let requestEmbed: (DocumentEmbed.Kind, DocumentEmbed?, @escaping (DocumentEmbed) -> Void) -> Void
    let save: ([Block]) -> Bool
    let rename: (String) -> Bool

    var body: some View {
        ParagraphEditor(title: node.title, blocks: node.blocks ?? [Block()], save: save, rename: rename, attachment: attachment, requestEmbed: requestEmbed)
    }
}
