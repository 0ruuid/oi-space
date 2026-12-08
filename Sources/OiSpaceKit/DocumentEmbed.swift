import Foundation

public struct DocumentEmbed: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case image, video, bilibili, youtube, bookmark
    }
    public var kind: Kind
    public var source: URL?
    public var file: String?
    public var title: String?

    public init(_ kind: Kind, source: URL? = nil, file: String? = nil, title: String? = nil) {
        self.kind = kind; self.source = source; self.file = file; self.title = title
    }

    public static func attachmentURL(named name: String, in directory: URL) -> URL? {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { return nil }
        return directory.appendingPathComponent(name, isDirectory: false)
    }

    public static func webURL(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace),
              let url = URL(string: text.contains("://") ? text : "https://" + text),
              ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }

    /// Identify the provider without treating an invalid provider link as a direct video file.
    public static func videoProvider(for url: URL) -> Kind? {
        guard let host = url.host?.lowercased() else { return nil }
        if ["youtu.be", "youtube.com", "www.youtube.com", "m.youtube.com", "youtube-nocookie.com", "www.youtube-nocookie.com"].contains(host) { return .youtube }
        if host == "b23.tv" || host == "bilibili.com" || host.hasSuffix(".bilibili.com") { return .bilibili }
        return nil
    }

    public static func videoLink(_ url: URL) -> Self? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false,
              url.user == nil, url.password == nil else { return nil }
        let kind = videoProvider(for: url) ?? .video
        let embed = Self(kind, source: url)
        return kind == .video || embed.playerURL != nil ? embed : nil
    }

    public var playerURL: URL? {
        guard let source, Self.videoProvider(for: source) == kind, let host = source.host?.lowercased(),
              let parts = URLComponents(url: source, resolvingAgainstBaseURL: false) else { return nil }
        let path = source.path.split(separator: "/").map(String.init)
        let query = parts.queryItems ?? []
        func parameter(_ key: String) -> String? { query.first { $0.name == key }?.value }
        let idCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        func valid(_ id: String) -> Bool { !id.isEmpty && id.unicodeScalars.allSatisfy { idCharacters.contains($0) } }
        switch kind {
        case .youtube:
            let id = host == "youtu.be" ? path.first : path.first == "watch" ? parameter("v")
                : ["embed", "shorts", "live"].contains(path.first ?? "") ? path.dropFirst().first : nil
            guard let id, id.count == 11, valid(id) else { return nil }
            return URL(string: "https://www.youtube.com/embed/\(id)")
        case .bilibili:
            guard host != "b23.tv" else { return nil }
            var player = URLComponents(string: "https://player.bilibili.com/player.html")!
            if let id = parameter("bvid") ?? path.first(where: { $0.hasPrefix("BV") }), id.hasPrefix("BV"), valid(id), id.count == 12 {
                player.queryItems = [URLQueryItem(name: "bvid", value: id)]
            } else if let id = parameter("aid") ?? path.first(where: { $0.hasPrefix("av") }).map({ String($0.dropFirst(2)) }), UInt64(id) != nil {
                player.queryItems = [URLQueryItem(name: "aid", value: id)]
            } else if let id = parameter("episodeId") ?? path.first(where: { $0.hasPrefix("ep") }).map({ String($0.dropFirst(2)) }), UInt64(id) != nil {
                player.queryItems = [URLQueryItem(name: "episodeId", value: id)]
            } else { return nil }
            player.queryItems?.append(URLQueryItem(name: "autoplay", value: "0"))
            if let page = parameter("p") ?? parameter("page"), UInt64(page) != nil {
                player.queryItems?.append(URLQueryItem(name: "p", value: page))
            }
            return player.url
        default: return nil
        }
    }
}
