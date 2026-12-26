import Foundation

/// A Pulse theme describes a selection of built-in views. It never contains a
/// panel, a credential, a resource URL or a program to evaluate.
package struct PulseTheme: Codable, Equatable, Sendable {
    package static let byteLimit = 32 * 1024
    package static let standard = PulseTheme(name: "Pulse", light: "#055EE3", dark: "#4DB0FF")
    package static let lagoon = PulseTheme(
        name: "青屿", light: "#006E66", dark: "#53DBC5", radius: 15, compact: true,
        home: ["status", "plans", "totals"], comparison: ["plans", "resources", "network"],
        detail: ["lines", "resources", "plan", "machine"])
    package static let twilight = PulseTheme(
        name: "暮光", light: "#6942C5", dark: "#BFA3FF", radius: 29,
        home: ["status", "totals"], comparison: ["network", "resources", "plans"],
        detail: ["resources", "plan", "lines", "machine"])
    package static let presets = [standard, lagoon, twilight]
    package static let accents: [(name: String, light: String, dark: String)] = [
        ("海蓝", standard.light, standard.dark), ("青绿", lagoon.light, lagoon.dark),
        ("鸢尾", twilight.light, twilight.dark), ("莓红", "#B02461", "#FF91B6"),
        ("琥珀", "#9B4606", "#FFAC60")
    ]

    package private(set) var version = 1
    package var name: String
    package var light: String
    package var dark: String
    package var radius = 22
    package var compact = false
    package var home = ["status", "totals", "plans"]
    package var comparison = ["resources", "plans", "network"]
    package var detail = ["resources", "lines", "plan", "machine"]

    package enum Issue: LocalizedError, Equatable {
        case size, format, version, layout, appearance

        package var errorDescription: String? {
            switch self {
            case .size: "主题文件不能超过 32 KB。"
            case .format: "无法识别主题。请选择完整的 Pulse 主题文件。"
            case .version: "此版本的 Pulse 不支持该主题版本。"
            case .layout: "布局有重复、缺失或不支持的卡片。"
            case .appearance: "请检查名称、卡片圆角和浅色、深色强调色的对比度。"
            }
        }
    }

    package static func read(_ data: Data) throws -> Self {
        guard data.count <= byteLimit else { throw Issue.size }
        guard String(data: data, encoding: .utf8) != nil,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Issue.format
        }
        guard object["version"] as? Int == 1 else { throw Issue.version }
        guard Set(object.keys) == ["version", "name", "light", "dark", "radius", "compact",
                                   "home", "comparison", "detail"],
              let theme = try? JSONDecoder().decode(Self.self, from: data) else { throw Issue.format }
        try theme.validate()
        return theme
    }

    package func document() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }

    package static func read(file url: URL) throws -> Self {
        guard url.isFileURL else { throw Issue.format }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw Issue.format }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try read(handle.read(upToCount: byteLimit + 1) ?? Data())
    }

    /// Documents is reserved for user-visible theme packages. A second save
    /// should never overwrite a package dropped here by Files or AirDrop.
    package func save(in folder: URL) throws -> URL {
        let data = try document()
        let base = "Pulse-" + name
        var url = folder.appendingPathComponent(base + ".pulsetheme")
        var number = 1
        while FileManager.default.fileExists(atPath: url.path) {
            number += 1
            url = folder.appendingPathComponent(base + " (\(number)).pulsetheme")
        }
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    private func validate() throws {
        let nameCharacters = CharacterSet.alphanumerics.union(.nonBaseCharacters)
            .union(CharacterSet(charactersIn: " _-·"))
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, name.unicodeScalars.count <= 32,
              name.unicodeScalars.allSatisfy(nameCharacters.contains),
              (12...30).contains(radius),
              let day = Self.luminance(light), let night = Self.luminance(dark),
              1.05 / (day + 0.05) >= 4.5, (night + 0.05) / 0.062 >= 4.5 else {
            throw Issue.appearance
        }
        guard home.contains("status"), Set(home).count == home.count, Set(home).isSubset(of: Self.standard.home),
              comparison.sorted() == Self.standard.comparison.sorted(),
              detail.sorted() == Self.standard.detail.sorted() else { throw Issue.layout }
    }

    private static func luminance(_ hex: String) -> Double? {
        guard hex.utf8.count == 7, hex.first == "#", hex.dropFirst().allSatisfy(\.isHexDigit),
              let rgb = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        func linear(_ shift: Int) -> Double {
            let value = Double((rgb >> shift) & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }
}
