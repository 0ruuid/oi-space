import SwiftUI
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
                ItemIconFace(icon: icon, size: size, contentSize: size * 0.58, circularImage: true) { fallback }
            }
            .accessibilityHidden(true)
    }

    private var fallback: some View {
        Text(String(title.prefix(1))).font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(Color.ink)
    }
}

struct SpaceEditor: View {
    let space: Library.Space
    @State private var title: String
    @State private var icon: Library.Space.Icon?
    @State private var error: String?
    let canDelete: Bool
    let delete: () -> Void
    let save: (String, Library.Space.Icon?) -> Bool

    init(space: Library.Space, canDelete: Bool, delete: @escaping () -> Void, save: @escaping (String, Library.Space.Icon?) -> Bool) {
        self.space = space
        _title = State(initialValue: space.title)
        _icon = State(initialValue: space.icon)
        self.canDelete = canDelete
        self.delete = delete
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("编辑空间").font(.system(size: 16, weight: .semibold))
            HStack(spacing: 12) {
                SpaceAvatar(title: title, icon: icon, size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text("名称").font(.caption).foregroundStyle(Color.sub)
                    TextField("空间名称", text: $title).textFieldStyle(.plain)
                        .sheetFieldSurface()
                        .accessibilityLabel("空间名称").onSubmit(commit)
                }
            }
            EmojiGrid(icon: icon) { icon = .emoji($0); error = nil }
            if let error { Text(error).font(.caption).foregroundStyle(Color.red) }
            HStack(spacing: 8) {
                Button(action: delete) {
                    Label("删除工作区", systemImage: "trash")
                        .font(.system(size: 13)).foregroundStyle(Color.red)
                        .padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle())
                }.buttonStyle(QuietButton()).disabled(!canDelete)
                Spacer(minLength: 0)
                SheetButton(title: "上传图片", action: pickImage)
                SheetButton(title: "恢复默认") { icon = nil; error = nil }.disabled(icon == nil)
                SheetButton(title: "保存", primary: true, action: commit)
                    .disabled(cleanTitle.isEmpty || (cleanTitle == space.title && icon == space.icon))
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func commit() {
        guard !cleanTitle.isEmpty else { return }
        if save(cleanTitle, icon) { title = cleanTitle; error = nil }
        else { error = "无法保存空间" }
    }

    private func pickImage() {
        IconImagePicker.open { data in
            if let data { icon = .image(data); error = nil }
            else { error = "无法读取这张图片" }
        }
    }
}
