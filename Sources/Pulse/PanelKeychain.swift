#if os(iOS)
import Foundation
import PulseCore
import Security

enum PanelKeychain {
    private static var key: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier!,
            kSecAttrAccount as String: "panel"
        ]
    }

    static func load() throws -> PanelLibrary {
        var query = key
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return PanelLibrary() }
        guard status == errSecSuccess, let data = item as? Data else { throw PanelError.storage }
        return try PanelLibrary(data: data)
    }

    static func save(_ panel: PanelLibrary) throws {
        if panel.entries.isEmpty { try remove(); return }
        let fields: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(panel),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(key as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(key.merging(fields) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw PanelError.storage }
    }

    static func remove() throws {
        let status = SecItemDelete(key as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw PanelError.storage }
    }
}
#endif
