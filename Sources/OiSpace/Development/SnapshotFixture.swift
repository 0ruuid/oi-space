import Foundation
import OiSpaceKit

enum SnapshotFixture {
    static func library(page: String?, snapshots: Bool) -> Library {
        let board = ["board", "column-delete", "card-delete", "detail", "property-date", "board-menu", "properties", "composer", "single-column", "empty-board", "overflow-board", "column-color"].contains(page ?? "")
        var example = Library.example()
        if board, let i = example.nodes.firstIndex(where: { $0.kind == .board }) {
            example.navigate(to: example.nodes[i].id)
            if page == "single-column" { example.nodes[i].board?.columns = [Board.Column("待办")] }
            if page == "empty-board" { example.nodes[i].board?.columns = [] }
            if page == "overflow-board" {
                example.nodes[i].board?.columns += [Board.Column("待确认"), Board.Column("归档")]
                example.nodes[i].board?.columns[0].cards += (1...6).map { Board.Card("附加任务 \($0)") }
            }
        }
        if snapshots,
           ["markdown-source", "markdown-preview"].contains(page ?? ""),
           let i = example.nodes.firstIndex(where: { $0.id == example.selection }) {
            example.nodes[i].markdownSource = """
            # 项目说明

            **发布准备** · *小组校对* · `v1.0`

            | 项目 | 优先级 | 进度 |
            | :--- | :--- | ---: |
            | 首页文案 | 高 | 72% |
            | 发布素材 | 普通 | 35% |

            - [x] 整理素材
            - [ ] 校对预览

            > 先看常用路径，再确认边界。[^note]

            ---

            ```swift
            let release = "v1.0"
            ```

            [查看示例](https://example.com)

            [^note]: 验收记录在项目目录中。
            """
        }
        if snapshots,
           page == "tabs",
           let board = example.nodes.first(where: { $0.kind == .board }) {
            example.openTab(to: board.id)
        }
        if snapshots,
           page == "overflow-tabs" {
            let initial = example.activeTab
            for title in ["设计笔记", "这一周要做的事", "参考资料", "三月排期", "品牌资产", "项目清单", "灵感库"] {
                let page = Library.Node(title, kind: .document)
                example.nodes.append(page)
                example.openTab(to: page.id)
            }
            if let initial { example.selectTab(initial) }
        }
        if snapshots {
            switch page {
            case "no-tabs":
                if let tab = example.activeTab { example.closeTab(tab) }
            case "document-table", "document-table-editing", "document-table-wide", "document-table-settings", "document-table-cell-menu":
                if let i = example.nodes.firstIndex(where: { $0.id == example.selection }) {
                    var table = DocumentTable(rows: 4)
                    _ = table.fill([["交付内容", "负责人", "进度"], ["首页校对", "林晓", "75%"],
                                    ["素材归档", "陈可", "完成"], ["发布前检查", "李宁", "待确认"]], at: .init(row: 0, column: 0))
                    table.style = .striped
                    table.columns[2].alignment = .center
                    table.rows[2].cells[2].color = 0x36A67B
                    table.wide = page == "document-table-wide"
                    if table.wide { table.columns[0].width = 320; table.columns[1].width = 280; table.columns[2].width = 264 }
                    example.nodes[i].blocks = [Block("用这张表记录本次发布的交付进度。"), Block(table: table), Block("下次更新：周五。")]
                }
            case "node-icon", "node-icons":
                for i in example.nodes.indices {
                    switch example.nodes[i].kind {
                    case .document: example.nodes[i].icon = .emoji("👾")
                    case .folder: example.nodes[i].icon = .symbol("archivebox")
                    case .board: example.nodes[i].icon = .emoji("🎯")
                    }
                }
            case "spaces":
                example.icon = .emoji("👩🏽‍💻")
            case "embeds", "embed-insert":
                if let i = example.nodes.firstIndex(where: { $0.id == example.selection }) {
                    example.nodes[i].title = "项目资料"
                    let site = DocumentEmbed(.bookmark, source: URL(string: "https://developer.apple.com/design/"), title: "Apple Design Resources")
                    let video = DocumentEmbed(.youtube, source: URL(string: "https://www.youtube.com/watch?v=M7lc1UVf-VE"))
                    example.nodes[i].blocks = [Block("设计参考"), Block(embed: site), Block(embed: video), Block()]
                }
            default: break
            }
        }
        var library = Library()
        library.spaces = [example, Library.Space("个人")]
        library.active = example.id
        return library
    }
}
