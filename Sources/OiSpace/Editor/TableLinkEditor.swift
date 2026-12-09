import SwiftUI
import OiSpaceKit

struct TableLinkEditor: View {
    let request: TableInteraction.LinkEdit
    let apply: (URL, String, Bool) -> Void
    let remove: () -> Void
    let open: (URL) -> Void
    let close: () -> Void
    @State private var address: String
    @State private var display: String
    @State private var asCard: Bool
    @FocusState private var addressFocused: Bool

    init(request: TableInteraction.LinkEdit, apply: @escaping (URL, String, Bool) -> Void,
         remove: @escaping () -> Void, open: @escaping (URL) -> Void, close: @escaping () -> Void) {
        self.request = request; self.apply = apply; self.remove = remove; self.open = open; self.close = close
        _address = State(initialValue: request.originalURL?.absoluteString ?? "")
        let literal = DocumentTable.Cell.explicitURL(request.display) != nil
        _display = State(initialValue: literal ? "" : request.display)
        _asCard = State(initialValue: request.allowsCard && request.cell.linkCard == true)
    }

    private var url: URL? { DocumentEmbed.webURL(address) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(request.originalURL == nil ? "添加链接" : "编辑链接").font(.system(size: 14, weight: .semibold))
                Spacer()
                if let url = request.originalURL {
                    IconButton(icon: "arrow.up.right", label: "打开链接") { close(); open(url) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("网址").font(.caption).foregroundStyle(Color.sub)
                TextField("https://example.com", text: $address).textFieldStyle(.plain)
                    .sheetFieldSurface().focused($addressFocused).accessibilityLabel("网址")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("显示文字").font(.caption).foregroundStyle(Color.sub)
                TextField(asCard ? "默认显示网站域名" : "留空时显示网址", text: $display).textFieldStyle(.plain)
                    .sheetFieldSurface().accessibilityLabel("显示文字")
            }
            if request.allowsCard {
                HStack {
                    Text("显示为").font(.caption).foregroundStyle(Color.sub)
                    Spacer(minLength: 8)
                    HStack(spacing: 4) {
                        styleButton("文字链接", card: false)
                        styleButton("链接卡片", card: true)
                    }.padding(4).background(Color.shell, in: RoundedRectangle(cornerRadius: Corners.control))
                }
            }
            HStack(spacing: 8) {
                if request.originalURL != nil {
                    Button(action: remove) {
                        Text("移除链接").font(.system(size: 13)).foregroundStyle(Color.red)
                            .padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
                    }.buttonStyle(QuietButton())
                }
                Spacer(minLength: 0)
                SheetButton(title: "取消", action: close).keyboardShortcut(.cancelAction)
                SheetButton(title: "保存", primary: true, action: save).keyboardShortcut(.defaultAction).disabled(url == nil)
            }
        }.padding(12).frame(width: 296)
            .background(Color.menuSurface).foregroundStyle(Color.ink)
            .focusEffectDisabled()
            .onSubmit(save)
            .task { addressFocused = request.originalURL == nil }
    }

    private func save() { if let url { apply(url, display, asCard) } }

    private func styleButton(_ title: String, card: Bool) -> some View {
        Button { asCard = card } label: {
            Text(title).font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 8).frame(height: 24).contentShape(Rectangle())
        }.buttonStyle(QuietButton(fill: asCard == card ? .picked : .clear))
            .accessibilityAddTraits(asCard == card ? .isSelected : [])
    }
}

struct TableLinkCard: View {
    let title: String
    let url: URL
    let alignment: DocumentTable.Alignment
    let pointer: TablePointer
    let open: () -> Void
    let edit: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 4) {
                    Image(systemName: "globe").font(.system(size: 12)).foregroundStyle(Color.sub).accessibilityHidden(true)
                    Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }.padding(.leading, 8).frame(height: 28).contentShape(Rectangle())
            }.buttonStyle(QuietButton(showsPointer: false)).background(pointer)
                .help(url.absoluteString).accessibilityLabel("打开\(title)").accessibilityHint(url.host ?? url.absoluteString)
            Button(action: edit) {
                Image(systemName: "ellipsis").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.sub)
                    .frame(width: 24, height: 28).contentShape(Rectangle())
            }.buttonStyle(QuietButton(showsPointer: false)).background(pointer)
                .help("编辑链接").accessibilityLabel("编辑链接")
        }.foregroundStyle(Color.ink)
            .background(Color.shell, in: RoundedRectangle(cornerRadius: Corners.control))
            .overlay(RoundedRectangle(cornerRadius: Corners.control).strokeBorder(Color.rule).allowsHitTesting(false))
            .frame(maxWidth: 256, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
            .padding(.vertical, 4)
    }
}
