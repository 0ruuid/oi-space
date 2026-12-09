import Foundation
import Testing
import OiSpaceKit

@Test func changingWorkspaceOrderPreservesTheActivePageAfterReload() throws {
    var library = Library()
    var active = Library.Space("项目")
    let doc = Library.Node("说明", kind: .document)
    active.nodes = [doc]
    active.navigate(to: doc.id)
    let other = Library.Space("研究"), third = Library.Space("素材")
    library.active = active.id
    library.spaces = [active, other, third]
    let moved = library.moveSpace(active.id, relativeTo: third.id, after: true)
    let noOp = library.moveSpace(active.id, relativeTo: third.id, after: true)
    let unknown = library.moveSpace(active.id, relativeTo: UUID(), after: true)
    #expect(moved && !noOp && !unknown)
    let saved = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
    #expect(saved.spaces == [other, third, active])
    #expect(saved.active == active.id && saved.spaces.last?.selection == doc.id)
}

@Test func backupIncludesTheLibraryAndReferencedMediaWithoutChangingItsSource() throws {
    let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let attachments = base.appending(path: "Attachments")
    try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
    let original = Data([21, 45, 72])
    try original.write(to: attachments.appending(path: "photo.png"))
    try original.write(to: attachments.appending(path: "orphan.png"))
    var library = Library.example()
    var document = Library.Node("图片", kind: .document)
    document.blocks = [Block(embed: DocumentEmbed(.image, file: "photo.png")), Block(embed: DocumentEmbed(.image, file: "photo.png"))]
    library.nodes.append(document)
    var spaces = Library()
    spaces.spaces = [library]; spaces.active = library.id
    let dest = base.appending(path: "backup.zip")
    try Data([0]).write(to: dest)
    try WorkspaceBackup.write(spaces, attachments: attachments, to: dest)
    let extracted = base.appending(path: "verify")
    let unzip = Process()
    unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    unzip.arguments = ["-x", "-k", dest.path, extracted.path]
    try unzip.run(); unzip.waitUntilExit()
    try #require(unzip.terminationStatus == 0)
    let content = extracted.appending(path: "OiSpace Backup")
    #expect(try LocalFile<Library>(content.appending(path: "Workspace.json")).load() == spaces)
    #expect(try FileManager.default.contentsOfDirectory(atPath: content.appending(path: "Attachments").path) == ["photo.png"])
    #expect(try Data(contentsOf: content.appending(path: "Attachments/photo.png")) == original)
    #expect(try Data(contentsOf: attachments.appending(path: "photo.png")) == original)

    let goodArchive = try Data(contentsOf: dest)
    for name in ["missing.png", "../photo.png", "alias.png"] {
        if name == "alias.png" {
            try FileManager.default.createSymbolicLink(at: attachments.appending(path: name),
                                                       withDestinationURL: attachments.appending(path: "photo.png"))
        }
        var broken = spaces
        broken.spaces[0].nodes[broken.spaces[0].nodes.count - 1].blocks = [Block(embed: DocumentEmbed(.image, file: name))]
        #expect(throws: WorkspaceBackup.Failure.self) { try WorkspaceBackup.write(broken, attachments: attachments, to: dest) }
        #expect(try Data(contentsOf: dest) == goodArchive)
    }
}

@Test func deletingWorkspaceChoosesANeighborAndPersistsAnEmptyLibrary() throws {
    let first = Library.Space("甲"), middle = Library.Space("乙"), last = Library.Space("丙")
    var library = Library()
    library.spaces = [first, middle, last]; library.active = middle.id
    let removedMiddle = library.removeSpace(middle.id)
    #expect(removedMiddle && library.active == last.id)
    let removedMissing = library.removeSpace(middle.id)
    #expect(!removedMissing)
    #expect(library.removeSpace(last.id) && library.active == first.id)
    let removedFirst = library.removeSpace(first.id)
    #expect(removedFirst)
    let saved = try JSONDecoder().decode(Library.self, from: JSONEncoder().encode(library))
    #expect(saved.spaces.isEmpty && saved.active == nil)
}

@Test func backupImportRestoresTabsAndMediaWithoutOverwritingExistingFiles() throws {
    let files = FileManager.default
    let base = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: base) }
    let assets = base.appending(path: "Attachments")
    try files.createDirectory(at: assets, withIntermediateDirectories: true)
    let content = Data([1, 2, 3])
    try content.write(to: assets.appending(path: "photo.png"))
    var space = Library.Space("项目")
    let root = Library.Node("目录", kind: .folder)
    let board = Library.Node("看板", kind: .board, parent: root.id)
    var doc = Library.Node("文档", kind: .document, parent: root.id)
    doc.blocks = [Block("正文"), Block(embed: DocumentEmbed(.image, file: "photo.png")),
                  Block(embed: DocumentEmbed(.image, file: "photo.png"))]
    space.nodes = [root, doc, board]
    space.openTab(to: doc.id); space.navigate(to: board.id)
    var library = Library()
    library.spaces = [space]; library.active = space.id
    let zip = base.appending(path: "backup.zip")
    try WorkspaceBackup.write(library, attachments: assets, to: zip)

    let backup = try WorkspaceBackup.prepareImport(from: zip)
    defer { backup.discard() }
    var restored = try #require(backup.library.spaces.first)
    #expect(restored.id != space.id && backup.library.active == restored.id)
    #expect(restored.nodes.map(\.title) == space.nodes.map(\.title))
    #expect(Set(restored.nodes.map(\.id)).isDisjoint(with: space.nodes.map(\.id)))
    #expect(restored.nodes[2].parent == restored.nodes[0].id)
    #expect(restored.selection == restored.nodes[2].id)
    #expect(restored.travel(-1) && restored.selection == restored.nodes[1].id)
    let name = try #require(restored.nodes[1].blocks?[1].embed?.file)
    #expect(name != "photo.png" && name == restored.nodes[1].blocks?[2].embed?.file)
    let existing = Data([60, 61])
    try existing.write(to: assets.appending(path: "photo.png"))
    let installed = try backup.installAttachments(in: assets)
    #expect(installed.map(\.lastPathComponent) == [name])
    #expect(try Data(contentsOf: assets.appending(path: name)) == content)
    #expect(try Data(contentsOf: assets.appending(path: "photo.png")) == existing)

    let second = try WorkspaceBackup.prepareImport(from: zip)
    defer { second.discard() }
    #expect(second.library.active != backup.library.active)
    let secondName = try #require(second.library.spaces.first?.nodes[1].blocks?[1].embed?.file)
    let occupied = assets.appending(path: secondName)
    try existing.write(to: occupied)
    #expect(throws: (any Error).self) { try second.installAttachments(in: assets) }
    #expect(try Data(contentsOf: occupied) == existing)
}

@Test func importRejectsInvalidZipsAndIncompleteBackupContents() throws {
    let files = FileManager.default
    let base = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: base) }
    let assembled = base.appending(path: "OiSpace Backup")
    let archive = base.appending(path: "broken.zip")
    try files.createDirectory(at: assembled, withIntermediateDirectories: true)
    try Data("not a zip".utf8).write(to: archive)
    #expect(throws: WorkspaceBackup.Failure.self) { try WorkspaceBackup.prepareImport(from: archive) }
    try files.removeItem(at: archive)

    var doc = Library.Node("附件", kind: .document)
    doc.blocks = [Block(embed: DocumentEmbed(.video, file: "missing.mp4"))]
    var space = Library.Space("缺文件"); space.nodes = [doc]
    var library = Library(); library.spaces = [space]
    try LocalFile<Library>(assembled.appending(path: "Workspace.json")).save(library)
    let zip = Process()
    zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    zip.arguments = ["-c", "-k", "--norsrc", "--keepParent", assembled.path, archive.path]
    try zip.run(); zip.waitUntilExit()
    try #require(zip.terminationStatus == 0)
    #expect(throws: WorkspaceBackup.Failure.self) { try WorkspaceBackup.prepareImport(from: archive) }
}
