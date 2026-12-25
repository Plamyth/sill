import CoreGraphics
import Foundation

/// Whether a poll of the catalog asks ScreenCaptureKit for the windows, or its last look still holds.
///
/// macOS checks Sill's Screen Recording for every look, and now and then refuses one and shows its alert though Sill
/// holds it (ThumbnailPace). The catalog looked every 2 s; the windows had changed in 1 of 25 polls (2026-12-25). The
/// window server's own list, which asks for no such check, says whether they did.
///
/// Pure: CoreGraphics and Foundation only, checked on its own with swiftc (Tests/checks/catalog-glance).
enum CatalogGlance {
    /// One window on screen, in the list's order, front to back.
    struct Row: Equatable {
        let id: UInt32
        let pid: Int32
        let frame: CGRect
        let title: String?
    }

    /// Titles alone changed: some apps' change without end, so they are looked at no more often than this.
    static let titleInterval: TimeInterval = 10
    /// A look is made at least this often, whatever the list says.
    static let longest: TimeInterval = 60

    /// `last`: the list at the last look that landed, nil when there is none to go by; `age`: seconds since that look.
    static func asks(_ now: [Row], last: [Row]?, age: TimeInterval?) -> Bool {
        guard let last, let age, age < longest else { return true }
        func place(_ r: Row) -> Row { Row(id: r.id, pid: r.pid, frame: r.frame, title: nil) }
        if now.map(place) != last.map(place) { return true }
        return now != last && age >= titleInterval
    }
}
