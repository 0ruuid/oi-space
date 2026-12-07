import Foundation

public struct LocalFile<Value: Codable & Sendable>: Sendable {
    public let url: URL
    public init(_ url: URL) { self.url = url }

    public func load() throws -> Value? {
        do { return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url)) }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile { return nil }
    }
    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}
