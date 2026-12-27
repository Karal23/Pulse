import Foundation

/// Saved documents and the currently applied snapshot have separate lifetimes.
/// Keep the original array-of-documents archive so existing installations upgrade in place.
package struct ThemeLibrary: Sendable {
    package private(set) var items: [PulseTheme]

    package init(archive: Data = Data()) {
        let files = (try? JSONDecoder().decode([Data].self, from: archive)) ?? []
        items = files.compactMap { try? PulseTheme.read($0) }
    }

    package func archive() throws -> Data {
        try JSONEncoder().encode(items.map { try $0.document() })
    }

    package mutating func remove(_ theme: PulseTheme) {
        items.removeAll { $0 == theme }
    }

    /// Updating an inactive document is explicit. Imports and copies never
    /// overwrite a different document, even if a repository reuses its name.
    @discardableResult
    package mutating func save(_ incoming: PulseTheme, replacing original: PulseTheme? = nil) throws -> PulseTheme {
        var item = incoming
        item.name = item.name.trimmingCharacters(in: .whitespaces)
        _ = try item.document()
        let base = item.name
        let occupied = Dictionary(items.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var suffix = 1
        while true {
            if let other = occupied[item.name] {
                if other == item || other == original { break }
            } else if !PulseTheme.presets.contains(where: { $0.name == item.name }) {
                break
            }
            suffix += 1
            let end = " \(suffix)"
            item.name = String(base.unicodeScalars.prefix(32 - end.count)) + end
        }
        _ = try item.document()
        items.removeAll { $0.name == item.name }
        items.insert(item, at: 0)
        return item
    }
}
