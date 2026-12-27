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
    package static let orbit: Self = {
        var theme = PulseTheme(name: "星轨", light: "#3744B9", dark: "#ABB5FF", radius: 20, compact: true)
        theme.design = Design(layout: .grid, gauge: .ring, comparison: .bars, history: .area,
                              surface: .tinted, backdrop: .aurora)
        return theme
    }()
    package static let presets = [standard, lagoon, twilight, orbit]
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

    // Leave v1 themes in their original format unless an extended option is used.
    // The same encoder is used for files, saved settings and the Android bridge.
    private var style: Design?
    package var design: Design {
        get { style ?? Design() }
        set {
            style = newValue == Design() ? nil : newValue
            version = newValue.skin != nil ? 3 : (style == nil ? 1 : 2)
        }
    }

    package struct Design: Codable, Equatable, Sendable {
        package enum Layout: String, Codable, Sendable { case list, grid }
        package enum Gauge: String, Codable, Sendable { case meter, ring, value }
        package enum Column: String, Codable, CaseIterable, Sendable {
            case cpu, memory, disk, swap, quota, utilization
        }
        package enum Row: String, Codable, CaseIterable, Sendable { case speed, lines, plan }
        package enum Comparison: String, Codable, Sendable { case heat, bars, numbers }
        package enum History: String, Codable, Sendable { case line, area, step }
        package enum Surface: String, Codable, Sendable { case plain, tinted, outline }
        package enum Backdrop: String, Codable, Sendable { case glow, flat, aurora }

        package var layout = Layout.list
        package var gauge = Gauge.meter
        package var metrics: [Column] = [.cpu, .memory, .disk]
        package var rows: [Row] = [.speed, .plan]
        package var comparison = Comparison.heat
        package var history = History.line
        package var surface = Surface.plain
        package var backdrop = Backdrop.glow
        package var skin: ThemeSkin?
    }

    package enum Issue: LocalizedError, Equatable {
        case size, format, version, layout, appearance, artwork

        package var errorDescription: String? {
            switch self {
            case .size: "主题文件不能超过 32 KB。"
            case .format: "无法识别主题。请选择完整的 Pulse 主题文件。"
            case .version: "此版本的 Pulse 不支持该主题版本。"
            case .layout: "布局有重复、缺失或不支持的卡片。"
            case .artwork: "图案超出绘制范围，请检查路径、尺寸和颜色引用。"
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
        guard let version = object["version"] as? Int, [1, 2, 3].contains(version) else { throw Issue.version }
        var keys: Set<String> = ["version", "name", "light", "dark", "radius", "compact",
                                 "home", "comparison", "detail"]
        if version >= 2 {
            keys.insert("style")
            guard let style = object["style"] as? [String: Any] else { throw Issue.format }
            var fields: Set<String> = ["layout", "gauge", "metrics", "rows", "comparison",
                                       "history", "surface", "backdrop"]
            if version == 3 {
                fields.insert("skin")
                try ThemeSkin.checkKeys(style["skin"])
            }
            guard Set(style.keys) == fields else { throw Issue.format }
        }
        guard Set(object.keys) == keys,
              var theme = try? JSONDecoder().decode(Self.self, from: data) else { throw Issue.format }
        try theme.validate()
        if let design = theme.style { theme.design = design }
        return theme
    }

    package func document() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = version == 3 ? [.sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(self)
        guard data.count <= Self.byteLimit else { throw Issue.size }
        return data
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
        try design.skin?.validate()
        guard (1...3).contains(design.metrics.count), Set(design.metrics).count == design.metrics.count,
              Set(design.rows).count == design.rows.count,
              home.contains("status"), Set(home).count == home.count, Set(home).isSubset(of: Self.standard.home),
              comparison.sorted() == Self.standard.comparison.sorted(),
              detail.sorted() == Self.standard.detail.sorted() else { throw Issue.layout }
    }

    static func luminance(_ hex: String) -> Double? {
        guard hex.utf8.count == 7, hex.first == "#", hex.dropFirst().allSatisfy(\.isHexDigit),
              let rgb = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        func linear(_ shift: Int) -> Double {
            let value = Double((rgb >> shift) & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }
}
