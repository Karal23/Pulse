import Foundation
import Testing
@testable import PulseCore

@Suite struct ThemeTests {
    @Test func shippedThemes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let document = try Data(contentsOf: root.appendingPathComponent("Themes/Lagoon.pulsetheme"))
        #expect(try PulseTheme.read(document) == .lagoon)
        for preset in PulseTheme.presets {
            #expect(try PulseTheme.read(preset.document()) == preset)
        }
        for pair in PulseTheme.accents {
            var theme = PulseTheme.standard
            theme.light = pair.light
            theme.dark = pair.dark
            #expect(try PulseTheme.read(theme.document()) == theme)
        }
    }

    @Test func filesRoundTrip() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        var theme = PulseTheme.lagoon
        let original = try theme.save(in: folder)
        theme.home = ["status"]
        let edited = try theme.save(in: folder)
        #expect(original != edited)
        #expect(try PulseTheme.read(file: original) == .lagoon)
        #expect(try PulseTheme.read(file: edited) == theme)
        try Data(count: PulseTheme.byteLimit + 2).write(to: edited)
        #expect(throws: PulseTheme.Issue.size) { try PulseTheme.read(file: edited) }
        #expect(throws: PulseTheme.Issue.format) { try PulseTheme.read(file: folder) }
        let link = folder.appendingPathComponent("link.pulsetheme")
        try fm.createSymbolicLink(at: link, withDestinationURL: original)
        #expect(throws: PulseTheme.Issue.format) { try PulseTheme.read(file: link) }
    }

    @Test func rejectsUntrustedData() throws {
        let base = try PulseTheme.standard.document()
        let original = try #require(JSONSerialization.jsonObject(with: base) as? [String: Any])
        for (key, change, error): (String, Any, PulseTheme.Issue) in [
            ("version", 9, .version), ("name", "x\nx", .appearance), ("radius", 300, .appearance),
            ("name", "  ", .appearance), ("name", "X\u{202E}X", .appearance),
            ("light", "#FFFFF0", .appearance), ("dark", "#080808", .appearance),
            ("light", "#GG670A", .appearance), ("compact", 1, .format),
            ("home", ["status","plans","plans"], .layout), ("home", ["plans"], .layout),
            ("detail", ["resources","lines","panel","machine"], .layout),
            ("comparison", ["network"], .layout), ("script", "text", .format),
            ("panel", "example.test", .format), ("credential", "unused", .format)
        ] {
            var object = original
            object[key] = change
            let json = try JSONSerialization.data(withJSONObject: object)
            #expect(throws: error) { try PulseTheme.read(json) }
        }
        #expect(throws: PulseTheme.Issue.size) { try PulseTheme.read(Data(count: PulseTheme.byteLimit + 1)) }
        #expect(throws: PulseTheme.Issue.format) { try PulseTheme.read(Data([0xFF, 0xFF])) }
    }

    @Test func localEditing() throws {
        var theme = PulseTheme.standard
        theme.name = "我的布局"
        theme.home = ["status"]
        theme.detail.reverse()
        theme.comparison.reverse()
        #expect(try PulseTheme.read(theme.document()) == theme)
        theme.detail.append("agent")
        #expect(throws: PulseTheme.Issue.layout) { try theme.document() }
    }
}
