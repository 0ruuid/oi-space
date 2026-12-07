import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import OiSpaceKit

enum SpaceAppearance: String, CaseIterable {
    case system, light, dark
    var scheme: ColorScheme? { self == .system ? nil : self == .light ? .light : .dark }
    var title: String { switch self { case .system: "跟随系统"; case .light: "日间"; case .dark: "夜间" } }
    var symbol: String { switch self { case .system: "circle.lefthalf.filled"; case .light: "sun.max"; case .dark: "moon" } }
}

struct SpaceAvatar: View {
    let title: String
    let icon: Library.Space.Icon?
    var size: CGFloat = 24

    var body: some View {
        Circle().fill(Color.neutralGroup).frame(width: size, height: size)
            .overlay {
                switch icon {
                case .emoji(let emoji):
                    Text(emoji).font(.system(size: size * 0.58)).fixedSize()
                case .image(let data):
                    if let image = NSImage(data: data) {
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: size, height: size).clipShape(Circle())
                    } else { fallback }
                case nil: fallback
                }
            }
            .accessibilityHidden(true)
    }

    private var fallback: some View {
        Text(String(title.prefix(1))).font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(Color.ink)
    }
}

struct SpaceEditor: View {
    let close: () -> Void
    @State private var title: String
    @State private var icon: Library.Space.Icon?
    @State private var category: Int
    @State private var error: String?
    @FocusState private var nameField: Bool
    let save: (String, Library.Space.Icon?) -> Bool

    init(space: Library.Space, close: @escaping () -> Void, save: @escaping (String, Library.Space.Icon?) -> Bool) {
        _title = State(initialValue: space.title)
        _icon = State(initialValue: space.icon)
        if case .emoji(let value) = space.icon {
            _category = State(initialValue: Self.catalog.firstIndex { $0.emoji.contains(value) } ?? 0)
        } else { _category = State(initialValue: 0) }
        self.close = close; self.save = save
    }

    private static let catalog: [(title: String, emoji: [String])] = {
        guard let url = Bundle.main.url(forResource: "EmojiCatalog", withExtension: "txt"),
              let contents = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return contents.split(separator: "\n").compactMap { line in
            let columns = line.split(separator: "\t", maxSplits: 1)
            guard columns.count == 2 else { return nil }
            return (String(columns[0]), columns[1].split(separator: " ").map(String.init))
        }
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("编辑空间").font(.title3.bold())
            HStack(spacing: 12) {
                SpaceAvatar(title: title, icon: icon, size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text("名称").font(.caption).foregroundStyle(Color.sub)
                    TextField("空间名称", text: $title).textFieldStyle(.plain).focused($nameField)
                        .sheetFieldSurface()
                        .accessibilityLabel("空间名称").onSubmit(commit)
                }
            }
            if Self.catalog.indices.contains(category) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 4) {
                        ForEach(Self.catalog.indices, id: \.self) { index in
                            Button { category = index } label: {
                                Text(Self.catalog[index].title).font(.system(size: 12, weight: .medium))
                                    .frame(maxWidth: .infinity).frame(height: 28).contentShape(Rectangle())
                            }.buttonStyle(QuietButton(fill: category == index ? .picked : .clear))
                                .accessibilityAddTraits(category == index ? .isSelected : [])
                        }
                    }
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 10), spacing: 4) {
                            ForEach(Self.catalog[category].emoji, id: \.self) { emoji in
                                let selected = icon == .emoji(emoji)
                                Button { icon = .emoji(emoji); error = nil } label: {
                                    Text(emoji).font(.system(size: 21)).frame(maxWidth: .infinity).frame(height: 32)
                                        .contentShape(Rectangle())
                                }.buttonStyle(QuietButton(fill: selected ? .picked : .clear))
                                    .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }.padding(8).background(HideNativeScrollTrack())
                    }.scrollIndicators(.hidden).frame(height: 224)
                        .background(Color.shell, in: RoundedRectangle(cornerRadius: Corners.card))
                        .id(category)
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(Color.red) }
            HStack(spacing: 8) {
                SheetButton(title: "上传图片…", action: pickImage)
                SheetButton(title: "恢复默认") { icon = nil; error = nil }.disabled(icon == nil)
                Spacer(minLength: 0)
                SheetButton(title: "取消", action: close)
                SheetButton(title: "保存", primary: true, action: commit).keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 472)
            .foregroundStyle(Color.ink).focusEffectDisabled().background(NativeFocusAppearance())
            .task { nameField = true }
    }

    private func commit() {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if save(title, icon) { close() } else { error = "无法保存空间" }
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = false
        guard let window = NSApp.keyWindow else { return }
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return }
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 192
                      ] as CFDictionary),
                      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                    error = "无法读取这张图片"; return
                }
                icon = .image(png); error = nil
            }
        }
    }
}
