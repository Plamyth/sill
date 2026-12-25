import Foundation

/// What the menu bar shows of Sill, one JSON line a change from the app to its icon's process (SillMenuIcon). The icon's
/// process answers a click with a line too: the screen point the menu hangs from, "x y".
struct MenuIconLook: Codable, Equatable {
    var glyph: String
    var toolTip: String
    var label: String
    var menuOpen = false

    var line: Data { ((try? JSONEncoder().encode(self)) ?? Data()) + Data([10]) }

    static func click(_ line: String) -> CGPoint? {
        let parts = line.split(separator: " ").compactMap { Double($0) }
        guard parts.count == 2, parts.allSatisfy(\.isFinite) else { return nil }
        return CGPoint(x: parts[0], y: parts[1])
    }
}
