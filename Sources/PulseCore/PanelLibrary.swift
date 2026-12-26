import Foundation

package struct SavedPanel: Codable, Equatable, Sendable, Identifiable {
    package var panel: Panel
    package var pins: Set<String>
    package var group: String?
    package var fullReadings: Bool?
    package var id: URL { panel.url }

    package init(panel: Panel, pins: Set<String> = [], group: String? = nil) {
        self.panel = panel
        self.pins = pins
        self.group = group
    }
}

// The whole book is one atomic Keychain value. An interrupted edit can't pair
// a new host with the previous host's credentials, pins or group selection.
package struct PanelLibrary: Codable, Equatable, Sendable {
    package private(set) var entries: [SavedPanel] = []
    package private(set) var selected: URL?
    package private(set) var combined = false

    package init() {}

    package init(data: Data) throws {
        let decoder = JSONDecoder()
        if let book = try? decoder.decode(Self.self, from: data) {
            guard Set(book.entries.map(\.id)).count == book.entries.count,
                  book.active != nil, !book.combined || book.entries.count > 1 else {
                throw PanelError.storage
            }
            self = book
        } else if let old = try? decoder.decode(SavedPanel.self, from: data) {
            entries = [old]
            selected = old.id
        } else {
            throw PanelError.storage
        }
    }

    package var active: SavedPanel? { entries.first { $0.id == selected } }
    package var visible: [SavedPanel] { combined ? entries : entries.filter { $0.id == selected } }

    package mutating func select(_ id: URL?) throws {
        if let id {
            guard entries.contains(where: { $0.id == id }) else { throw PanelError.storage }
            selected = id
        }
        combined = id == nil && entries.count > 1
    }

    package mutating func connect(_ panel: Panel, replacing old: URL?) throws {
        if entries.contains(where: { $0.id == panel.url && $0.id != old }) { throw PanelError.duplicate }
        if let old {
            guard let index = entries.firstIndex(where: { $0.id == old }) else { throw PanelError.storage }
            if old == panel.url && entries[index].panel.backend == panel.backend {
                entries[index].panel = panel
            } else {
                entries[index] = SavedPanel(panel: panel)
            }
        } else {
            entries.append(SavedPanel(panel: panel))
        }
        try select(panel.url)
    }

    package mutating func remove(_ id: URL) {
        entries.removeAll { $0.id == id }
        if id == selected { selected = entries.first?.id }
        if entries.count < 2 { combined = false }
    }

    package mutating func signOut(_ panel: Panel) {
        guard let index = entries.firstIndex(where: { $0.panel == panel }) else { return }
        entries[index].panel = panel.signedOut()
    }

    package mutating func togglePin(_ id: String, on url: URL) {
        guard let index = entries.firstIndex(where: { $0.id == url }) else { return }
        if !entries[index].pins.insert(id).inserted { entries[index].pins.remove(id) }
    }

    package mutating func selectGroup(_ key: String?) {
        guard !combined, let index = entries.firstIndex(where: { $0.id == selected }) else { return }
        entries[index].group = key
    }

    package mutating func setFullReadings(_ enabled: Bool) {
        guard !combined, let index = entries.firstIndex(where: { $0.id == selected }) else { return }
        entries[index].fullReadings = enabled
    }
}
