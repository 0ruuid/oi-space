import Darwin
import Foundation

public enum WorkspaceBackup {
    public enum Failure: Error, LocalizedError {
        case missingAttachment(String)
        case archiveFailed

        public var errorDescription: String? {
            switch self {
            case .missingAttachment(let name): "找不到本地附件「\(name)」，未生成不完整的备份。"
            case .archiveFailed: "无法生成备份压缩包。"
            }
        }
    }

    /// Package the saved library plus its referenced local media. Call off the main thread.
    public static func write(_ library: Library, attachments: URL, to destination: URL) throws {
        let files = FileManager.default
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: work) }
        let contents = work.appending(path: "OiSpace Backup", directoryHint: .isDirectory)
        let output = work.appending(path: "backup.zip", directoryHint: .notDirectory)
        try LocalFile<Library>(contents.appending(path: "Workspace.json")).save(library)
        let copied = contents.appending(path: "Attachments", directoryHint: .isDirectory)
        try files.createDirectory(at: copied, withIntermediateDirectories: true)
        var names = Set<String>()
        for space in library.spaces {
            for node in space.nodes {
                for block in node.blocks ?? [] {
                    guard let embed = block.embed, let name = embed.file, names.insert(name).inserted else { continue }
                    guard let source = DocumentEmbed.attachmentURL(named: name, in: attachments),
                          let attributes = try? source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                          attributes.isRegularFile == true, attributes.isSymbolicLink == false else {
                        throw Failure.missingAttachment(embed.title ?? name)
                    }
                    try files.copyItem(at: source, to: copied.appending(path: name, directoryHint: .notDirectory))
                }
            }
        }
        let archive = Process()
        archive.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        archive.arguments = ["-c", "-k", "--norsrc", "--keepParent", contents.path, output.path]
        archive.standardError = FileHandle.nullDevice
        try archive.run()
        archive.waitUntilExit()
        guard archive.terminationStatus == 0 else { throw Failure.archiveFailed }
        // The replacement directory is on the destination volume; rename publishes the completed ZIP atomically.
        if rename(output.path, destination.path) != 0 {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}
