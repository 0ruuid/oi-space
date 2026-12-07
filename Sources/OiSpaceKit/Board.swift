import Foundation

public struct Board: Codable, Equatable, Sendable {
    public struct Column: Codable, Identifiable, Equatable, Sendable {
        public var id = UUID()
        public var title: String
        public var colorRGB: UInt32? = nil
        public var cards: [Card] = [] // Membership and order are the status; no duplicate status field.
        public init(_ title: String) { self.title = title }
    }

    public struct Card: Codable, Identifiable, Equatable, Sendable {
        public var id = UUID()
        public var title: String
        public var progressColors: [UUID: UInt32]? = nil
        public var values: [UUID: Value] = [:]
        public init(_ title: String) { self.title = title }
    }

    public struct Field: Codable, Identifiable, Equatable, Sendable {
        public var id = UUID()
        public var title: String
        public var kind: Kind
        public var visible: Bool
        public var progressColorRGB: UInt32? = nil
        public var options: [String]
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case text, choice, number, date, checkbox, progress
            case multiChoice, url, email, phone, currency, percent, duration, rating, dateRange, checklist
            public var hasOptions: Bool { self == .choice || self == .multiChoice }
        }
        public init(_ title: String, _ kind: Kind, visible: Bool = true, options: [String] = []) {
            self.title = title; self.kind = kind; self.visible = visible; self.options = options
        }
    }
    public enum Value: Codable, Equatable, Sendable {
        case text(String), choice(String), number(Double), date(Date), checkbox(Bool), progress(Int)
        case multiChoice([String]), dateRange(DateSpan), checklist([CheckItem])
    }

    public struct DateSpan: Codable, Equatable, Sendable {
        public var start: Date
        public var end: Date
        public init(start: Date, end: Date) { self.start = start; self.end = end }
    }
    public struct CheckItem: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public var title: String
        public var checked = false
        public init(_ title: String) { self.title = title }
    }

    public var columns: [Column] = []
    public var fields: [Field] = []
    public init() {}

    @discardableResult public mutating func move(_ card: UUID, to target: UUID, before anchor: UUID?) -> Bool {
        guard let source = columns.firstIndex(where: { $0.cards.contains(where: { $0.id == card }) }),
              let index = columns[source].cards.firstIndex(where: { $0.id == card }),
              let destination = columns.firstIndex(where: { $0.id == target }),
              anchor == nil || columns[destination].cards.contains(where: { $0.id == anchor }) else { return false }
        if anchor == card { return true }
        let item = columns[source].cards.remove(at: index)
        let insertion = columns[destination].cards.firstIndex(where: { $0.id == anchor }) ?? columns[destination].cards.count
        columns[destination].cards.insert(item, at: insertion)
        return true
    }

    @discardableResult public mutating func moveField(_ id: UUID, relativeTo target: UUID, after: Bool) -> Bool {
        guard id != target, let from = fields.firstIndex(where: { $0.id == id }),
              let to = fields.firstIndex(where: { $0.id == target }) else { return false }
        let destination = to + (after ? 1 : 0) - (from < to ? 1 : 0)
        guard from != destination else { return false }
        fields.insert(fields.remove(at: from), at: destination)
        return true
    }

    public func location(of card: UUID) -> (column: Int, card: Int)? {
        for (column, list) in columns.enumerated() {
            if let index = list.cards.firstIndex(where: { $0.id == card }) { return (column, index) }
        }
        return nil
    }

    @discardableResult public mutating func removeColumn(_ id: UUID, migratingTo target: UUID?) -> Bool {
        guard let index = columns.firstIndex(where: { $0.id == id }) else { return false }
        if !columns[index].cards.isEmpty {
            guard let target, target != id, let destination = columns.firstIndex(where: { $0.id == target }) else { return false }
            let cards = columns[index].cards
            columns[destination].cards.append(contentsOf: cards)
        }
        columns.remove(at: index)
        return true
    }
}
