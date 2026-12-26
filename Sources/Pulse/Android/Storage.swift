#if os(Android)
import Foundation
import PulseCore

// Kotlin keeps the encrypted file and the Android Keystore key. Only the
// private storage field crosses this boundary, never a theme or screen.
@MonitorActor enum PanelKeychain {
    static var restored = PanelLibrary()
    static var pending: Data?

    static func load() throws -> PanelLibrary { restored }

    static func save(_ book: PanelLibrary) throws {
        pending = book.entries.isEmpty ? Data() : try JSONEncoder().encode(book)
    }
}
#endif
