import SwiftUI
import OiSpaceKit

struct NodeIcon: View {
    let node: Library.Node?
    var size: CGFloat = 16

    var body: some View {
        ItemIconFace(icon: node?.icon, size: size, contentSize: size - 2) {
            Image(systemName: node?.kind.icon ?? "square.stack")
                .font(.system(size: size - 3)).foregroundStyle(Color.sub)
        }
    }
}

struct NodeIconEditor: View {
    let node: Library.Node
    let choose: (Library.ItemIcon?) -> Void
    @State private var symbols: Bool
    @State private var imageError = false

    init(node: Library.Node, choose: @escaping (Library.ItemIcon?) -> Void) {
        self.node = node; self.choose = choose
        if case .symbol = node.icon { _symbols = State(initialValue: true) }
        else { _symbols = State(initialValue: false) }
    }

    private static let options = [
        ("doc.text", "文档"), ("folder", "文件夹"), ("rectangle.split.3x1", "看板"), ("tray", "收件箱"),
        ("archivebox", "归档"), ("book", "书"), ("bookmark", "书签"), ("flag", "旗帜"),
        ("star", "星标"), ("heart", "收藏"), ("checkmark.circle", "完成"), ("calendar", "日历"),
        ("clock", "时间"), ("bolt", "闪电"), ("flame", "火焰"), ("sparkles", "灵感"),
        ("lightbulb", "创意"), ("pin", "图钉"), ("paperclip", "附件"), ("link", "链接"),
        ("photo", "照片"), ("film", "影片"), ("music.note", "音乐"), ("pencil", "铅笔"),
        ("paintpalette", "设计"), ("camera", "相机"), ("hammer", "工具"), ("chevron.left.forwardslash.chevron.right", "代码"),
        ("terminal", "终端"), ("chart.bar", "图表"), ("globe", "网络"), ("map", "地图"),
        ("airplane", "旅行"), ("house", "家"), ("building.2", "办公室"), ("person.2", "团队"),
        ("briefcase", "工作"), ("cart", "购物"), ("gamecontroller", "游戏"), ("leaf", "植物")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                NodeIcon(node: node, size: 24)
                Text("更换图标").font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 8)
                Text(node.title).font(.system(size: 12)).foregroundStyle(Color.sub).lineLimit(1)
            }
            HStack(spacing: 4) {
                tab("Emoji", symbols: false)
                tab("图标", symbols: true)
            }
            if symbols { symbolGrid } else { EmojiGrid(icon: node.icon) { choose(.emoji($0)) } }
            HStack(spacing: 8) {
                SheetButton(title: "上传图片") {
                    IconImagePicker.open { data in
                        if let data { choose(.image(data)) } else { imageError = true }
                    }
                }
                Spacer(minLength: 0)
                SheetButton(title: "恢复默认") { choose(nil) }.disabled(node.icon == nil)
            }
            if imageError { Text("无法读取这张图片").font(.caption).foregroundStyle(Color.red) }
        }.padding(20).frame(width: 440)
    }

    private func tab(_ title: String, symbols: Bool) -> some View {
        Button { self.symbols = symbols } label: {
            Text(title).font(.system(size: 12, weight: .medium)).padding(.horizontal, 12)
                .frame(height: 28).contentShape(Rectangle())
        }.buttonStyle(QuietButton(fill: self.symbols == symbols ? .picked : .clear))
            .accessibilityAddTraits(self.symbols == symbols ? .isSelected : [])
    }

    private var symbolGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 4) {
            ForEach(Self.options, id: \.0) { symbol, label in
                let selected = node.icon == .symbol(symbol)
                Button { choose(.symbol(symbol)) } label: {
                    Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(Color.ink)
                        .frame(maxWidth: .infinity).frame(height: 36).contentShape(Rectangle())
                }.buttonStyle(QuietButton(fill: selected ? .picked : .clear))
                    .accessibilityAddTraits(selected ? .isSelected : []).accessibilityLabel(label).help(label)
            }
        }.padding(8).background(Color.shell, in: RoundedRectangle(cornerRadius: Corners.card))
    }
}
