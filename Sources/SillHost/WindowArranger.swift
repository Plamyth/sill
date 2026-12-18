import AppKit
import ApplicationServices
import ScreenCaptureKit
import StreamProtocol

/// A device's window preset (kind 54, WindowPresets.swift) done through Accessibility: the front windows of the
/// streamed display go into the preset's cells inside the display's visible frame (below the menu bar, above the
/// Dock), and `undo` puts them back where they were just before the last preset. Language-independent: no menu
/// is read, only each window's own position and size are written (WindowSizer). The choice and the arithmetic are
/// WindowPresetPlan's and WindowPreset's; this is the part that needs a Mac with Accessibility and real windows.
@MainActor
final class WindowArranger {
    /// The windows the last preset moved, with the frame each had before it (live from Accessibility).
    private var before: [(id: UInt32, frame: CGRect)] = []
    private var lastAt: CFAbsoluteTime = 0

    /// Does what `request` asks and says in a line what came of it, for the log. At most two a second.
    func apply(_ request: ArrangeWindows, windows: [WindowInfo], window: (UInt32) -> SCWindow?, sizer: WindowSizer) -> String {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastAt >= 0.5 else { return "too soon after the last one; ignored" }
        lastAt = now
        guard AXIsProcessTrusted() else { return "needs Accessibility permission" }
        if request.action == ArrangeWindows.undo { return undo(window: window, sizer: sizer) }
        guard let preset = WindowPreset(rawValue: request.action) else { return "unknown preset \"\(request.action.prefix(32))\"; ignored" }
        let display = request.displayID ?? CGMainDisplayID()
        guard let visible = Self.visibleArea(of: display) else { return "display \(display) is not there" }
        var placements: [UInt32: WindowSizer.Placement] = [:]
        let moves = WindowPresetPlan.plan(preset, windows: windows.map { ($0.id, $0.frame) }, on: display,
                                          area: PresetRect(x: visible.minX, y: visible.minY, width: visible.width, height: visible.height)) { id in
            guard let w = window(id), w.isOnScreen, let p = sizer.placement(for: w), !WindowSizer.isFullScreen(p.element) else { return false }
            placements[id] = p
            return true
        }
        guard !moves.isEmpty else { return "\(preset.rawValue): no window to place on display \(display)" }
        before = moves.compactMap { m in placements[m.id].map { (m.id, $0.originalFrame) } }
        for m in moves {
            guard let p = placements[m.id] else { continue }
            sizer.move(p, to: CGRect(x: m.rect.x, y: m.rect.y, width: m.rect.width, height: m.rect.height))
        }
        return "\(preset.rawValue): \(moves.count) window(s) on display \(display)"
    }

    private func undo(window: (UInt32) -> SCWindow?, sizer: WindowSizer) -> String {
        let saved = before
        before = []
        var back = 0
        for s in saved {
            guard let w = window(s.id), let p = sizer.placement(for: w) else { continue }     // closed since: nothing to put back
            sizer.move(p, to: s.frame)
            back += 1
        }
        return "undo: \(back) of \(saved.count) window(s) back"
    }

    /// The display's visible frame (menu bar and Dock excluded) in CG global points, top left origin.
    private static func visibleArea(of display: CGDirectDisplayID) -> CGRect? {
        guard let primaryHeight = NSScreen.screens.first?.frame.height,
              let screen = NSScreen.screens.first(where: {
                  ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display
              }) else { return nil }
        let v = screen.visibleFrame
        return CGRect(x: v.minX, y: primaryHeight - v.maxY, width: v.width, height: v.height)
    }
}
