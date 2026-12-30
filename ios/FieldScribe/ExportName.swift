import Foundation

enum ExportName {
    static func stem(_ title: String, fallback: String) -> String {
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/:\\")
            .union(.controlCharacters)).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".")))
        let stem = String(safe.prefix(60))
        return stem.isEmpty || stem.utf8.count > 180 ? fallback : stem
    }
}
