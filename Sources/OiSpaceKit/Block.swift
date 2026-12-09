import Foundation

public struct Block: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var kind: Kind
    public var text: String
    public var checked = false
    public var styles: [InlineStyle]? = nil
    public var codeLanguage: String? = nil
    public var codeWrap: Bool? = nil
    public var headingLevel: Int? = nil
    public var embed: DocumentEmbed? = nil
    public var table: DocumentTable? = nil
    public static let embedCharacter = "\u{FFFC}"

    public struct InlineStyle: Codable, Equatable, Sendable {
        public var start: Int
        public var length: Int
        public var format: Format
        public var rgb: UInt32?
        public var url: URL?
        public init(start: Int, length: Int, format: Format, rgb: UInt32? = nil, url: URL? = nil) {
            self.start = start; self.length = length; self.format = format; self.rgb = rgb; self.url = url
        }
    }
    public enum Format: String, Codable, CaseIterable, Sendable { case bold, italic, underline, strike, inlineCode, textColor, highlight, link }

    public enum Kind: String, Codable, CaseIterable, Sendable {
        case paragraph, heading, bullet, numbered, todo, quote, code, divider, embed, table
        public var hasEditableText: Bool { !isAtomic && self != .divider }
        public var isAtomic: Bool { self == .embed || self == .table }
    }

    public init(_ text: String = "", kind: Kind = .paragraph) {
        self.kind = kind
        self.text = text
    }

    public init(table: DocumentTable) {
        self.init(Self.embedCharacter, kind: .table)
        self.table = table
    }

    public init(embed: DocumentEmbed) {
        self.init(Self.embedCharacter, kind: .embed)
        self.embed = embed
    }
}
