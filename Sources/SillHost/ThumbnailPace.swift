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
/// A cap of 4 a pass left about 110 captures a minute, and refusals went on under load, some of them in the middle of
/// a run of captures (2026-12-25). So a window is shot once, and its thumbnail kept for the next device too. A pass
/// takes one capture at most: a window never shot first; else, at most every `reshootInterval`, one whose thumbnail is
/// out of date. After a capture that failed none is taken for a while.
///
/// Pure: Foundation only, checked on its own with swiftc (Tests/checks/thumbnail-pace).
enum ThumbnailPace {
    struct Window: Equatable {
        let id: UInt32
        /// Seconds since its last capture was tried; nil when none was.
        let age: TimeInterval?
        /// Its title, app or size changed since.
        let changed: Bool
    }

    /// Between two captures of windows that have a thumbnail already.
    static let reshootInterval: TimeInterval = 10
    /// A window that changed, or is streamed, is shot again after this many seconds.
    static let changedInterval: TimeInterval = 60
    /// Any other, whose content may have changed under the same title.
    static let staticInterval: TimeInterval = 600
    /// No capture after one that failed; and after one macOS refused, which may have put its alert up.
    static let failedRest: TimeInterval = 60, refusedRest: TimeInterval = 600
    /// Nor just after a device connected, while its picture starts.
    static let connectRest: TimeInterval = 10

    /// The window to shoot now, if any. `windows` in the catalog's order; `active`: the streamed window's ID;
    /// `sinceLast`: seconds since the last capture of any window, nil when there was none.
    static func pick(_ windows: [Window], active: UInt32?, sinceLast: TimeInterval?) -> UInt32? {
        if let new = windows.first(where: { $0.age == nil }) { return new.id }
        guard (sinceLast ?? .infinity) >= reshootInterval else { return nil }
        /// How long past due, at least 0 when due.
        func late(_ w: Window) -> TimeInterval {
            (w.age ?? 0) - (w.id == active || w.changed ? changedInterval : staticInterval)
        }
        return windows.filter { late($0) >= 0 }.max { late($0) < late($1) }?.id
    }
}
