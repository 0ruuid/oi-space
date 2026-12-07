import Foundation
import Observation
import OiSpaceKit

@MainActor @Observable final class WorkspaceStore {
    private(set) var data = Library()
    var error: String?
    private let file: LocalFile<Library>
    let attachments: URL

    func attachmentURL(_ name: String) -> URL? {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\") else { return nil }
        return attachments.appendingPathComponent(name, isDirectory: false)
    }
    private var canWrite = true

    init(url: URL, seed: () -> Library = { Library() }) {
        file = LocalFile(url)
        attachments = url.deletingLastPathComponent().appendingPathComponent("Attachments", isDirectory: true)
        do {
            var initial = try file.load() ?? seed()
            for index in initial.spaces.indices { initial.spaces[index].removeFolderVisits() }
            data = initial
        } catch {
            canWrite = false
            self.error = "无法读取工作区。原文件未覆盖：\(error.localizedDescription)"
        }
    }

    @discardableResult func change(_ edit: (inout Library) -> Bool) -> Bool {
        guard canWrite else { return false }
        var next = data
        guard edit(&next) else { return false }
        if next == data { return true }
        do { try file.save(next); data = next; return true }
        catch { self.error = "无法保存：\(error.localizedDescription)"; return false }
    }

    @discardableResult func editSpace(_ id: UUID, _ edit: (inout Library.Space) -> Bool) -> Bool {
        change { library in
            guard let index = library.spaces.firstIndex(where: { $0.id == id }) else { return false }
            return edit(&library.spaces[index])
        }
    }

    @discardableResult func editNode(_ id: UUID, in space: UUID, _ edit: (inout Library.Node) -> Bool) -> Bool {
        editSpace(space) { workspace in
            guard let index = workspace.nodes.firstIndex(where: { $0.id == id }) else { return false }
            return edit(&workspace.nodes[index])
        }
    }

    @discardableResult func activate(_ id: UUID) -> Bool {
        change { library in
            guard let index = library.spaces.firstIndex(where: { $0.id == id }) else { return false }
            library.active = id
            let path = library.spaces[index].path(to: library.spaces[index].selection)
            library.spaces[index].expanded.formUnion(path.dropLast().map(\.id))
            return true
        }
    }
}
