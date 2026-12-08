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
