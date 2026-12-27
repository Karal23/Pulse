import Foundation
import Testing
@testable import PulseCore

@Suite struct ThemeTests {
    @Test func shippedThemes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let document = try Data(contentsOf: root.appendingPathComponent("Themes/Lagoon.pulsetheme"))
        #expect(try PulseTheme.read(document) == .lagoon)
        let orbit = try Data(contentsOf: root.appendingPathComponent("Themes/Orbit.pulsetheme"))
        #expect(try PulseTheme.read(orbit) == .orbit)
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

    @Test func drawingPackagesValidateGeometryAndKeepOlderFormatsUnchanged() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Themes/Pulse-Prism.pulsetheme"))
        var theme = try PulseTheme.read(data)
        #expect(theme.version == 3)
        #expect(theme.design.skin?.font == .handwritten)
        #expect(theme.design.skin?.banner?.drift == 2)
        #expect(try PulseTheme.read(theme.document()) == theme)
        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var style = try #require(fields["style"] as? [String: Any])
        let ink = try #require(style["skin"] as? [String: Any])
        for (key, change, error): (String, Any, PulseTheme.Issue) in [
            ("palette", [], .artwork), ("ink", ["no", "no"], .appearance),
            ("secondary", ["#FFFFFF", "#000000"], .appearance),
            ("mark", [[0, 0], [1, 1, 1]], .artwork), ("frame", [[0, 0], [0, 1000]], .artwork),
            ("tile", ["width": 0, "height": 16, "paths": []], .artwork),
            ("tile", ["width": 18, "height": 18, "paths": [["path": [[0, 0], [1, 1]], "stroke": "0", "floats": true]]], .artwork),
            ("ring", [[0, 0], [0, 0, 0, 0, 0, 1, 0, 0]], .artwork),
            ("badge", ["width": 9, "height": 16, "url": "https://example.test"], .format),
            ("banner", ["width": 128, "height": 80, "paths": [["path": [[0, 0], [1, 1]], "stroke": "99"]]], .artwork),
            ("scene", "image.png", .format), ("handwriting", "file", .format), ("binding", "remote", .format),
            ("script", "untrusted", .format), ("url", "https://example.test", .format)
        ] {
            style["skin"] = ink.merging([key: change]) { _, value in value }
            fields["style"] = style
            #expect(throws: error) { try PulseTheme.read(JSONSerialization.data(withJSONObject: fields)) }
        }
        style["skin"] = ink
        fields["style"] = style
        fields["version"] = 2
        #expect(throws: PulseTheme.Issue.format) { try PulseTheme.read(JSONSerialization.data(withJSONObject: fields)) }
        theme.design.skin = nil
        #expect(theme.version == 2)
        #expect(try PulseTheme.read(theme.document()) == theme)
    }

    @Test func extendedStyleRoundTrip() throws {
        var theme = PulseTheme.lagoon
        #expect(theme.version == 1)
        theme.design.metrics = [.quota, .swap, .utilization]
        theme.design.rows = [.lines]
        theme.design.history = .step
        theme.design.gauge = .value
        theme.design.surface = .outline
        theme.design.backdrop = .flat
        theme.design.comparison = .numbers
        #expect(theme.version == 2)
        #expect(try PulseTheme.read(theme.document()) == theme)
        theme.design.rows = []
        #expect(try PulseTheme.read(theme.document()) == theme)
        theme.design = .init()
        #expect(try theme.document() == PulseTheme.lagoon.document())
    }

    @Test func strictDesignSchema() throws {
        let document = try PulseTheme.orbit.document()
        var root = try #require(JSONSerialization.jsonObject(with: document) as? [String: Any])
        let style = try #require(root["style"] as? [String: Any])
        for (key, change, error): (String, Any, PulseTheme.Issue) in [
            ("metrics", [], .layout), ("metrics", ["cpu", "cpu"], .layout),
            ("metrics", ["cpu", "disk", "memory", "swap"], .layout), ("metrics", ["latency"], .format),
            ("rows", ["lines", "plan", "lines"], .layout), ("rows", ["identity"], .format),
            ("gauge", "html", .format), ("surface", 2, .format), ("layout", "web", .format),
            ("history", "unrecognized", .format), ("backdrop", "remote", .format), ("url", "file", .format)
        ] {
            root["style"] = style.merging([key: change]) { _, updated in updated }
            let data = try JSONSerialization.data(withJSONObject: root)
            #expect(throws: error) { try PulseTheme.read(data) }
        }
        root.removeValue(forKey: "style")
        #expect(throws: PulseTheme.Issue.format) { try PulseTheme.read(JSONSerialization.data(withJSONObject: root)) }
        root["style"] = style
        root["version"] = 1
        #expect(throws: PulseTheme.Issue.format) { try PulseTheme.read(JSONSerialization.data(withJSONObject: root)) }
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

extension ThemeTests {
    @Test func libraryRetainsImportedThemesAndOnlyReplacesAnExplicitSelection() throws {
        var shelf = ThemeLibrary()
        var theme = PulseTheme.orbit
        for number in 1...10 {
            theme.name = "星图 \(number)"
            try shelf.save(theme)
        }
        let current = theme
        theme.radius = 18
        let copy = try shelf.save(theme)
        #expect(copy.name == "星图 10 2")
        #expect(try shelf.save(theme) == copy)
        #expect(shelf.items.count == 11)
        #expect(shelf.items.contains(current))
        var edited = copy
        edited.compact.toggle()
        #expect(try shelf.save(edited, replacing: copy) == edited)
        #expect(!shelf.items.contains(copy))
        var restored = ThemeLibrary(archive: try shelf.archive())
        #expect(restored.items == shelf.items)
        restored.remove(edited)
        #expect(restored.items.first == current)
        #expect(restored.items.last?.name == "星图 1")
    }

    @Test func libraryKeepsValidLegacyEntriesAndHandlesReservedAndLongNames() throws {
        var legacy = PulseTheme.twilight
        legacy.name = "自定义"
        let archive = try JSONEncoder().encode([Data(), legacy.document()])
        var shelf = ThemeLibrary(archive: archive)
        #expect(shelf.items == [legacy])
        #expect(try shelf.save(.standard).name == "Pulse 2")
        var item = PulseTheme.standard
        item.name = String(repeating: "星", count: 32)
        try shelf.save(item)
        item.radius -= 1
        let copy = try shelf.save(item)
        #expect(copy.name.unicodeScalars.count == 32)
        #expect(copy.name.hasSuffix(" 2"))
        let before = shelf.items
        item.name = "   "
        #expect(throws: PulseTheme.Issue.appearance) { try shelf.save(item) }
        #expect(shelf.items == before)
    }
}
