import Foundation
import Observation
import OiSpaceKit

@MainActor @Observable final class WorkspaceStore {
    private(set) var data = Library()
    var error: String?
    private let file: LocalFile<Library>
    let attachments: URL

    func attachmentURL(_ name: String) -> URL? {
        DocumentEmbed.attachmentURL(named: name, in: attachments)
    }
    private(set) var canWrite = true

    init(url: URL, seed: () -> Library = { Library() }) {
        file = LocalFile(url)
        attachments = url.deletingLastPathComponent().appendingPathComponent("Attachments", isDirectory: true)
        do {
            var initial = try file.load() ?? seed()
            for index in initial.spaces.indices { initial.spaces[index].removeFolderVisits() }
            migrateMarkdown(in: &initial)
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

    func restore(_ backup: WorkspaceBackup.Import) throws -> Int {
        guard canWrite else { throw CocoaError(.fileWriteNoPermission) }
        let incoming = backup.library
        guard !incoming.spaces.isEmpty else { return 0 }
        let installed = try backup.installAttachments(in: attachments)
        var next = data
        next.spaces.append(contentsOf: incoming.spaces)
        if next.active == nil { next.active = incoming.active }
        migrateMarkdown(in: &next)
        do { try file.save(next) }
        catch {
            for url in installed { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        data = next
        return incoming.spaces.count
    }

    private func migrateMarkdown(in library: inout Library) {
        for i in library.spaces.indices {
            for j in library.spaces[i].nodes.indices {
                guard library.spaces[i].nodes[j].kind == .document, let source = library.spaces[i].nodes[j].markdownSource else { continue }
                let original = library.spaces[i].nodes[j].blocks ?? []
                let localEmbeds = original.compactMap(\.embed)
                var blocks = MarkdownDocument.blocks(source) { url in
                    localEmbeds.first { $0.file == url.lastPathComponent }
                }
                if blocks.last?.kind.isAtomic == true || blocks.last?.kind == .divider { blocks.append(Block()) }
                library.spaces[i].nodes[j].blocks = blocks
                library.spaces[i].nodes[j].markdownSource = nil
            }
        }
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
