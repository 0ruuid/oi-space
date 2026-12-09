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

    /// Changing a field's type is not an in-place edit: existing cards may store a different value type.
    @discardableResult public mutating func updateField(_ field: Field, renamingOptions: [String: String] = [:]) -> Bool {
        guard let index = fields.firstIndex(where: { $0.id == field.id }), fields[index].kind == field.kind else { return false }
        fields[index] = field
        guard field.kind.hasOptions, !renamingOptions.isEmpty else { return true }
        for c in columns.indices {
            for i in columns[c].cards.indices {
                switch columns[c].cards[i].values[field.id] {
                case .choice(let title):
                    if let replacement = renamingOptions[title] { columns[c].cards[i].values[field.id] = .choice(replacement) }
                case .multiChoice(let titles):
                    var seen: Set<String> = []
                    let updated = titles.map { renamingOptions[$0] ?? $0 }.filter { seen.insert($0).inserted }
                    columns[c].cards[i].values[field.id] = .multiChoice(updated)
                default: break
                }
            }
        }
        return true
    }

    /// Removes the definition and only that field's values and progress-color overrides.
    @discardableResult public mutating func removeField(_ id: UUID) -> Bool {
        guard let index = fields.firstIndex(where: { $0.id == id }) else { return false }
        fields.remove(at: index)
        for c in columns.indices {
            for i in columns[c].cards.indices {
                columns[c].cards[i].values[id] = nil
                columns[c].cards[i].progressColors?[id] = nil
                if columns[c].cards[i].progressColors?.isEmpty == true { columns[c].cards[i].progressColors = nil }
            }
        }
        return true
    }

    public func location(of card: UUID) -> (column: Int, card: Int)? {
        for (column, list) in columns.enumerated() {
            if let index = list.cards.firstIndex(where: { $0.id == card }) { return (column, index) }
        }
        return nil
    }

    @discardableResult public mutating func removeCard(_ id: UUID) -> Bool {
        guard let location = location(of: id) else { return false }
        columns[location.column].cards.remove(at: location.card)
        return true
    }

    /// Cards are owned by their column and are deleted with it.
    @discardableResult public mutating func removeColumn(_ id: UUID) -> Bool {
        guard let index = columns.firstIndex(where: { $0.id == id }) else { return false }
        columns.remove(at: index)
        return true
    }
}
