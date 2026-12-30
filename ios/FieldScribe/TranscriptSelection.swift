import Foundation

// Freeze selectable text when the sheet opens. A recognition job finishing
// later cannot add a new transcript or change the document someone picked.
struct TranscriptSelection: Identifiable, Sendable {
    struct Item: Identifiable, Sendable {
        let id: UUID
        let title: String
        let text: String
        let date: Date
    }

    let id = UUID()
    let items: [Item]
    private let lookup: [UUID: Int]
    private(set) var order: [UUID] = []

    init(_ entries: [Entry]) {
        var available = [Item]()
        var offsets = [UUID: Int]()
        for entry in entries where entry.hasText && offsets[entry.id] == nil {
            let title = entry.displayTitle.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            offsets[entry.id] = available.count
            available.append(Item(id: entry.id, title: title, text: entry.exportText(), date: entry.created))
        }
        items = available
        lookup = offsets
    }

    mutating func toggle(_ id: UUID) {
        guard lookup[id] != nil else { return }
        if let index = order.firstIndex(of: id) { order.remove(at: index) }
        else { order.append(id) }
    }

    var combined: String? {
        guard order.count >= 2 else { return nil }
        var result = ""
        for (index, id) in order.enumerated() {
            guard let i = lookup[id] else { return nil }
            let item = items[i]
            if index > 0 { result += "\n\n\n" }
            result += "\(index + 1). \(item.title)\n\n"
            result += item.text
        }
        return result
    }
}
