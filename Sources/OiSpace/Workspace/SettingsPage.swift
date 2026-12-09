import AppKit
import SwiftUI
import UniformTypeIdentifiers
import OiSpaceKit

@MainActor @Observable final class SettingsSelection {
    enum Section: String, CaseIterable {
        case general = "通用", spaces = "工作区", backup = "备份"
        var icon: String { switch self { case .general: "gearshape"; case .spaces: "square.stack"; case .backup: "archivebox" } }
    }
    var section: Section = .general
    var space: UUID?
}

struct SettingsPage: View {
    let store: WorkspaceStore
    @Binding var appearance: SpaceAppearance
    @Bindable var selection: SettingsSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var deleting: Library.Space?
    @State private var working = false
    @State private var importedCount: Int?
    @State private var lastBackup: URL?
    @State private var backupError: String?

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(SettingsSelection.Section.allCases, id: \.self) { section in
                    Button { selection.section = section } label: {
                        ActionMenuRow(title: section.rawValue, icon: section.icon)
                    }.buttonStyle(QuietButton(fill: selection.section == section ? .picked : .clear))
                        .accessibilityAddTraits(selection.section == section ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }.padding(12).frame(width: 144).background(Color.shell)
            VStack(alignment: .leading, spacing: 20) {
                Text(selection.section.rawValue).font(.title2.bold())
                switch selection.section {
                case .general: general
                case .spaces: workspaces
                case .backup: backup
                }
                Spacer(minLength: 0)
            }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 860, height: 536)
        .foregroundStyle(Color.ink).background(Color.page)
        .focusEffectDisabled().background(NativeFocusAppearance()).background(HiddenSettingsTitle())
        .environment(\.holdsMenuBackgroundAppearance, deleting != nil)
        .interactionBlocked(deleting != nil)
        .overlay {
            if let deleting {
                DeleteConfirmation(kind: "工作区", title: deleting.title,
                                   consequence: "此工作区中的所有内容都会一并删除。", close: { self.deleting = nil }) {
                    withAnimation(reduceMotion ? nil : Motion.settle) {
                        if store.change({ $0.removeSpace(deleting.id) }) { selection.space = store.data.active }
                        self.deleting = nil
                    }
                }
            }
        }
        .alert("无法保存", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("好") { store.error = nil }
        } message: { Text(store.error ?? "") }
    }

    private var general: some View {
        HStack {
            Text("外观").font(.system(size: 14, weight: .medium))
            Spacer()
            HStack(spacing: 4) {
                ForEach(SpaceAppearance.allCases, id: \.self) { option in
                    Button { appearance = option } label: {
                        Label(option.title, systemImage: option.symbol).font(.system(size: 13))
                            .padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle()) // grid: ok compact appearance selector
                    }.buttonStyle(QuietButton(fill: appearance == option ? .card : .clear))
                        .accessibilityAddTraits(appearance == option ? .isSelected : [])
                }
            }.padding(4).background(Color.shell, in: RoundedRectangle(cornerRadius: Corners.card))
        }.padding(12)
    }

    private var workspaces: some View {
        let spaces = store.data.spaces
        let selected = spaces.first(where: { $0.id == selection.space })
            ?? spaces.first(where: { $0.id == store.data.active }) ?? spaces.first
        return HStack(alignment: .top, spacing: 20) {
            VStack(spacing: 8) {
                ScrollView {
                    ReorderRows(items: spaces, itemName: "空间", title: \.title, move: { source, target, after in
                        withAnimation(reduceMotion ? nil : Motion.settle) {
                            _ = store.change { $0.moveSpace(source, relativeTo: target, after: after) }
                        }
                    }) { space in
                        Button { selection.space = space.id } label: {
                            HStack(spacing: 8) {
                                SpaceAvatar(title: space.title, icon: space.icon)
                                Text(space.title).lineLimit(1)
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 8).frame(height: 36).contentShape(Rectangle())
                        }.buttonStyle(QuietButton(fill: selected?.id == space.id ? .picked : .clear))
                            .accessibilityAddTraits(selected?.id == space.id ? .isSelected : [])
                    }.padding(4).background(HideNativeScrollTrack())
                }.scrollIndicators(.hidden)
                Button(action: createSpace) {
                    ActionMenuRow(title: "新建空间", icon: "plus")
                }.buttonStyle(QuietButton())
            }.frame(width: 180).padding(8)
                .background(Color.shell, in: RoundedRectangle(cornerRadius: Corners.card))
            if let selected {
                SpaceEditor(space: selected, canDelete: store.canWrite, delete: { deleting = selected }) { title, icon in
                    store.editSpace(selected.id) { $0.title = title; $0.icon = icon; return true }
                }.id(selected.id)
            } else {
                Text("还没有工作区").font(.system(size: 13)).foregroundStyle(Color.sub)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(height: 420)
    }

    private func createSpace() {
        let space = Library.Space("新空间")
        if store.change({ library in
            library.spaces.append(space)
            if library.active == nil { library.active = space.id }
            return true
        }) { selection.space = space.id }
    }

    private var backup: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("工作区备份", systemImage: "archivebox").font(.system(size: 16, weight: .semibold))
            Text("导出工作区和本地附件为 ZIP。导入会新增独立工作区，不覆盖现有内容。")
                .font(.system(size: 13)).foregroundStyle(Color.sub)
            HStack(spacing: 8) {
                SheetButton(title: "导出备份", primary: true, action: chooseBackupDestination)
                    .disabled(working || !store.canWrite)
                SheetButton(title: "导入备份", action: chooseBackupSource)
                    .disabled(working || !store.canWrite)
                if working { ProgressView().controlSize(.small) }
                if let lastBackup {
                    SheetButton(title: "在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([lastBackup]) }
                }
            }
            if let backupError { Text(backupError).font(.caption).foregroundStyle(.red) }
            if let importedCount {
                Label(importedCount == 0 ? "备份中没有工作区" : "已导入 \(importedCount) 个工作区", systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(Color.sub)
            }
            if let lastBackup {
                Label(lastBackup.lastPathComponent, systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(Color.sub).textSelection(.enabled)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.shell, in: RoundedRectangle(cornerRadius: Corners.card))
    }

    private func chooseBackupSource() {
        guard !working, store.canWrite, let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return }
                working = true; backupError = nil; importedCount = nil
                let worker = Task.detached(priority: .utility) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try WorkspaceBackup.prepareImport(from: url)
                }
                Task {
                    defer { working = false }
                    do {
                        let backup = try await worker.value
                        defer { backup.discard() }
                        importedCount = try store.restore(backup)
                    } catch { backupError = error.localizedDescription }
                }
            }
        }
    }

    private func chooseBackupDestination() {
        guard !working, store.canWrite, let window = NSApp.keyWindow else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "OiSpace-\(Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())).zip"
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return }
                let library = store.data, attachments = store.attachments
                let chosen = url.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
                let protected = attachments.resolvingSymlinksInPath().pathComponents
                guard !chosen.starts(with: protected) else { backupError = "请选择附件目录以外的位置。"; return }
                working = true; backupError = nil; lastBackup = nil; importedCount = nil
                let worker = Task.detached(priority: .utility) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    try WorkspaceBackup.write(library, attachments: attachments, to: url)
                }
                Task {
                    defer { working = false }
                    do { try await worker.value; lastBackup = url }
                    catch { backupError = error.localizedDescription }
                }
            }
        }
    }
}

/// Hide only the automatic title, leaving the native title bar and window controls intact.
private struct HiddenSettingsTitle: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.titleVisibility = .hidden
            // Settings may still be applying the scene's title-bar configuration.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                window.titleVisibility = .hidden
            }
        }
    }
}
