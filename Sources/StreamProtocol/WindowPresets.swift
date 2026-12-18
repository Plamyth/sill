import Foundation

// Window presets: screen-split templates a device asks its Mac to apply (kind 54, `ArrangeWindows`;
// MacParity.windowPresets). The host places the most recently fronted windows of the display the device streams
// into the preset's cells through Accessibility; this file is only the arithmetic and the choice of windows, so
// both ends (the device draws the same cells as thumbnails) and the check share one source.
//
// Pure: Foundation only, checked in Tests/checks/window-presets.

/// A rectangle in whole points; the display's visible frame going in, a window's frame coming out.
public struct PresetRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
}

public enum WindowPreset: String, CaseIterable, Sendable {
    case full, leftRight, topBottom, quarters, bigLeft

    /// A cell as fractions of the area: left, top, right, bottom.
    public struct Cell: Equatable, Sendable {
        public var x0: Double, y0: Double, x1: Double, y1: Double
    }

    /// The label under the preset's thumbnail.
    public var title: String {
        switch self {
        case .full: return "전체"
        case .leftRight: return "좌우 반반"
        case .topBottom: return "위아래 반반"
        case .quarters: return "4분할"
        case .bigLeft: return "왼쪽 크게"
        }
    }

    /// Cells in the order windows fill them: the front window takes the first (left, top, the big one).
    public var cells: [Cell] {
        let h = 0.5, t = 2.0 / 3.0
        switch self {
        case .full: return [Cell(x0: 0, y0: 0, x1: 1, y1: 1)]
        case .leftRight: return [Cell(x0: 0, y0: 0, x1: h, y1: 1), Cell(x0: h, y0: 0, x1: 1, y1: 1)]
        case .topBottom: return [Cell(x0: 0, y0: 0, x1: 1, y1: h), Cell(x0: 0, y0: h, x1: 1, y1: 1)]
        case .quarters:
            return [Cell(x0: 0, y0: 0, x1: h, y1: h), Cell(x0: h, y0: 0, x1: 1, y1: h),
                    Cell(x0: 0, y0: h, x1: h, y1: 1), Cell(x0: h, y0: h, x1: 1, y1: 1)]
        case .bigLeft:
            return [Cell(x0: 0, y0: 0, x1: t, y1: 1), Cell(x0: t, y0: 0, x1: 1, y1: h), Cell(x0: t, y0: h, x1: 1, y1: 1)]
        }
    }

    /// How many windows the preset places.
    public var slots: Int { cells.count }

    /// The first `count` cells laid on `area`, in whole points. The area's own edges are rounded first and every
    /// inner edge is one rounded value that both neighbours use, so cells touch exactly, never overlap, and
    /// together cover the area.
    public func tiles(in area: PresetRect, count: Int? = nil) -> [PresetRect] {
        let left = area.x.rounded(), top = area.y.rounded()
        let width = (area.x + area.width).rounded() - left, height = (area.y + area.height).rounded() - top
        func edge(_ origin: Double, _ length: Double, _ f: Double) -> Double { origin + (length * f).rounded() }
        return cells.prefix(max(0, count ?? slots)).map { c in
            let x0 = edge(left, width, c.x0), x1 = edge(left, width, c.x1)
            let y0 = edge(top, height, c.y0), y1 = edge(top, height, c.y1)
            return PresetRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
    }
}

extension WindowPreset {
    /// The cells on a thumbnail screen of `size`, each pulled in by half a `gap` on every side so that neighbours show a gap:
    /// the cells the Mac will use (`tiles`), drawn small, so a thumbnail shows what the Mac does.
    public func thumbnailCells(in size: CGSize, gap: CGFloat) -> [CGRect] {
        tiles(in: PresetRect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))).map {
            CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height).insetBy(dx: gap / 2, dy: gap / 2)
        }
    }
}

/// Kind 54, device → host: apply a preset to the display it streams, or put the windows back as they were just
/// before the last one. `action` is a `WindowPreset.rawValue` or `undo`; a word this host does not know is
/// ignored, so a later device may send more. Only to a host whose list names `MacParity.windowPresets`.
public struct ArrangeWindows: Codable, Equatable, Sendable {
    public static let undo = "undo"
    public static let maximumPayload = 256

    public var action: String
    /// The display's id from `WindowList.activeDisplayID`; nil is the main display.
    public var displayID: UInt32?
    public init(action: String, displayID: UInt32?) { self.action = action; self.displayID = displayID }
}

public enum WindowPresetPlan {
    public struct Move: Equatable, Sendable {
        public var id: UInt32
        public var rect: PresetRect
    }

    /// The windows a preset takes, front to back: those whose frame says they are on `display`. A window with
    /// no frame (an older host's list) or on no display is left out.
    public static func order(_ windows: [(id: UInt32, frame: WindowFrame?)], on display: UInt32) -> [UInt32] {
        windows.compactMap { w -> (UInt32, Int)? in
            guard let f = w.frame, f.display == display else { return nil }
            return (w.id, f.z)
        }
        .sorted { ($0.1, $0.0) < ($1.1, $1.0) }
        .map(\.0)
    }

    /// Where each of the front windows goes. `usable` is asked in front-to-back order, only until the preset's
    /// cells are filled, and says whether the host can move that window (found through Accessibility, not
    /// minimized, not full screen); one that cannot is skipped and the next window takes its cell. Fewer windows
    /// than cells fill the first cells and leave the rest empty.
    public static func plan(_ preset: WindowPreset, windows: [(id: UInt32, frame: WindowFrame?)], on display: UInt32,
                            area: PresetRect, usable: (UInt32) -> Bool) -> [Move] {
        var chosen: [UInt32] = []
        for id in order(windows, on: display) where chosen.count < preset.slots {
            if usable(id) { chosen.append(id) }
        }
        return zip(chosen, preset.tiles(in: area, count: chosen.count)).map { Move(id: $0, rect: $1) }
    }
}
