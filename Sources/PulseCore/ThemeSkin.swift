import Foundation

/// Optional v3 visual tokens. Shapes, illustration paths and both color schemes
/// travel with the document. The client only supplies the native view slots.
package struct ThemeSkin: Codable, Equatable, Sendable {
    package enum Typeface: String, Codable, Sendable { case system, rounded, serif, handwritten }
    package typealias Curve = [[Double]]

    package struct Drawing: Codable, Equatable, Sendable {
        package let width: Double
        package let height: Double
        package let paths: [Stroke]
        package let tilt: Double?
        package let drift: Double?
    }

    package struct Stroke: Codable, Equatable, Sendable {
        package let path: Curve
        package let fill: String?
        package let stroke: String?
        package let width: Double?
        package let opacity: Double?
        package let dark: Bool?
        package let floats: Bool?
    }

    package var font: Typeface
    package var illustrations: Bool
    package let page: [String]
    package let card: [String]
    package let ink: [String]
    package let secondary: [String]
    package let palette: [[String]]
    package let tint: Double
    package var border: Double
    package let shadow: Double
    package let frame: Curve?
    package let mark: Curve?
    package let ring: Curve?
    package let tile: Drawing?
    package let banner: Drawing?
    package let badge: Drawing?
    package let offline: Drawing?

    package var header: Drawing? { illustrations ? banner : nil }

    static func checkKeys(_ raw: Any?) throws {
        let slots: Set<String> = ["tile", "banner", "badge", "offline"]
        let allowed = slots.union(["font", "illustrations", "page", "card", "ink", "secondary",
                                   "palette", "tint", "border", "shadow", "frame", "mark", "ring"])
        guard let object = raw as? [String: Any], Set(object.keys).isSubset(of: allowed) else {
            throw PulseTheme.Issue.format
        }
        for name in slots where object[name] != nil {
            guard let drawing = object[name] as? [String: Any],
                  Set(drawing.keys).isSubset(of: ["width", "height", "paths", "drift", "tilt"]),
                  let paths = drawing["paths"] as? [[String: Any]],
                  paths.allSatisfy({ Set($0.keys).isSubset(of: ["path", "stroke", "width", "fill",
                                                               "opacity", "dark", "floats"]) })
            else { throw PulseTheme.Issue.format }
        }
    }

    func validate() throws {
        let error = PulseTheme.Issue.artwork
        guard (1...8).contains(palette.count), (0...0.28).contains(tint),
              (0...3).contains(border), (0...4).contains(shadow) else { throw error }
        let colors = [page, card, ink, secondary] + palette
        guard colors.allSatisfy({ $0.count == 2 && $0.allSatisfy { PulseTheme.luminance($0) != nil } }) else {
            throw PulseTheme.Issue.appearance
        }
        for index in 0...1 {
            for surface in [page, card] {
                let bg = PulseTheme.luminance(surface[index])!
                let primary = PulseTheme.luminance(ink[index])!
                let muted = PulseTheme.luminance(secondary[index])!
                let contrast = { (a: Double, b: Double) in (max(a, b) + 0.05) / (min(a, b) + 0.05) }
                guard (index == 0 ? bg >= 0.70 : bg <= 0.095),
                      contrast(bg, primary) >= 4.5, contrast(bg, muted) >= 3 else {
                    throw PulseTheme.Issue.appearance
                }
            }
        }
        for curve in [frame, mark, ring].compactMap({ $0 }) {
            guard Self.valid(curve, width: 1, height: 1, count: 24) else { throw error }
        }
        let keys = Set(["ink", "secondary", "page", "card", "accent", "tint"] + palette.indices.map(String.init))
        func check(_ drawing: Drawing?, width: ClosedRange<Double>, height: ClosedRange<Double>,
                   maxPaths: Int, animated: Bool = false) throws {
            guard let drawing else { return }
            guard width.contains(drawing.width), height.contains(drawing.height),
                  abs(drawing.tilt ?? 0) <= 12, (0...4).contains(drawing.drift ?? 0),
                  animated || (drawing.drift == nil && !drawing.paths.contains { $0.floats == true }),
                  (1...maxPaths).contains(drawing.paths.count) else { throw error }
            for item in drawing.paths {
                let paints = [item.fill, item.stroke].compactMap { $0 }
                guard !paints.isEmpty, paints.allSatisfy(keys.contains),
                      (0.25...6).contains(item.width ?? 1), (0...1).contains(item.opacity ?? 1),
                      Self.valid(item.path, width: drawing.width, height: drawing.height,
                                 count: maxPaths == 4 ? 10 : 48) else { throw error }
            }
        }
        guard tile?.tilt == nil else { throw error }
        try check(tile, width: 14...128, height: 14...128, maxPaths: 4)
        try check(banner, width: 64...320, height: 32...190, maxPaths: 100, animated: true)
        try check(offline, width: 32...240, height: 16...128, maxPaths: 64)
        try check(badge, width: 10...68, height: 4...18, maxPaths: 20)
    }

    // A move followed by straight, quadratic or cubic segments. Endpoints
    // stay in the viewport. Control points may overshoot for smooth curves.
    private static func valid(_ path: Curve, width: Double, height: Double, count: Int) -> Bool {
        guard path.first?.count == 2, (2...count).contains(path.count) else { return false }
        for segment in path {
            guard [2, 4, 6].contains(segment.count) else { return false }
            for (i, value) in segment.enumerated() {
                let dimension = i.isMultiple(of: 2) ? width : height
                let margin = i < segment.count - 2 ? 0.35 : 0.0
                guard (-margin...(1 + margin)).contains(value / dimension) else { return false }
            }
        }
        return true
    }
}
