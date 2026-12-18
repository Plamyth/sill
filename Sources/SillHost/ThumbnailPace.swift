import Foundation

/// Which windows the catalog screenshots for their thumbnails in one pass (WindowCatalog.refreshThumbnails).
///
/// Found 2026-12-18 on Host 481 with an iPad on the work screen: macOS showed its "CCR Sill.app would like
/// to record this computer's screen and audio" alert (universalAccessAuthWarn) although Sill holds Screen
/// Recording. Every thumbnail is one SCScreenshotManager capture, and replayd asks tccd about Sill for each,
/// and tccd checks Sill's code signature on disk each time. A pass took every due window back to back: about
/// 30 captures in a second, every 6 s. tccd's log at 17:33:16 listed hundreds of descriptors open on
/// `CCR Sill.app/Contents/MacOS/Sill`, then "Failed to match existing code requirement … <Nil requirement
/// data>", "Auth Right: Unknown", "Notifying for access kTCCServiceScreenCapture … responsiblePath: /Applications/CCR
/// Sill.app", and replayd's "TCC Disallow". Every capture after that in the pass was refused the same way,
/// and each refusal went to the alert.
///
/// So a pass takes at most `perPass` windows: the streamed window first, then any never shot or changed
/// since its last thumbnail, then the longest unshot. The rest wait for a later pass (2 s apart). The
/// catalog also ends a pass at the first capture that fails (WindowCatalog).
///
/// Pure: Foundation only, checked on its own with swiftc (Tests/checks/thumbnail-pace).
enum ThumbnailPace {
    struct Window: Equatable {
        let id: UInt32
        /// Seconds since its last thumbnail; nil when it has none.
        let age: TimeInterval?
        /// Its title, app or size changed since its last thumbnail.
        let changed: Bool
    }

    /// Captures in one pass, at most.
    static let perPass = 4
    /// A window that has not changed, and is not streamed, is shot again only after this many seconds.
    static let staticInterval: TimeInterval = 6

    /// The windows to shoot now, in order, at most `perPass`. `windows` in the catalog's order; `active`:
    /// the streamed window's ID.
    static func pick(_ windows: [Window], active: UInt32?) -> [UInt32] {
        func rank(_ w: Window) -> Int {
            if w.id == active { return 0 }
            if w.age == nil { return 1 }
            return w.changed ? 2 : 3
        }
        let due = windows.enumerated().filter { _, w in
            w.id == active || w.changed || (w.age ?? .infinity) >= staticInterval
        }
        let ordered = due.sorted { a, b in
            let (ra, rb) = (rank(a.element), rank(b.element))
            if ra != rb { return ra < rb }
            if ra == 3, a.element.age != b.element.age { return a.element.age! > b.element.age! }
            return a.offset < b.offset
        }
        return ordered.prefix(perPass).map(\.element.id)
    }
}
