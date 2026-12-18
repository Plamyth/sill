import Foundation
import StreamProtocol

// The host's side of MacParity (docs/ccr-ipad-mac-parity-plan.md, H6 and H7), the parts that are decisions and
// not calls into the Mac: where a window is (`WindowFrames`), what counts as text focus and when a change is
// told (`MacStateTracker`), and what a screenshot is called (`ScreenshotNaming`). The reads themselves (the
// accessibility focus, the Zoom preferences, the screenshot) are MacParityProbes.swift.
//
// Pure: Foundation and StreamProtocol only, checked in Tests/checks/mac-parity-host.

/// A window's `WindowFrame` from the Mac's own numbers (CG global points, top left origin, y down).
package enum WindowFrames {
    package struct Place: Equatable {
        package var id: UInt32
        package var rect: CGRect
        package init(id: UInt32, rect: CGRect) { self.id = id; self.rect = rect }
    }

    /// Each window's frame on the display that holds its centre (the first display in `displays` that does, so
    /// a window across two belongs to the one its middle is on; none holding it, nil), x and y from that display's
    /// top left. `front` is the window ids front to back, as the window server lists them (`CGWindowListCopyWindowInfo`
    /// with `.optionOnScreenOnly`); a window it does not list is behind them all, in the order given.
    package static func frames(of windows: [Place], displays: [(id: UInt32, rect: CGRect)], front: [UInt32]) -> [UInt32: WindowFrame] {
        var rank: [UInt32: Int] = [:]
        for (index, id) in front.enumerated() where rank[id] == nil { rank[id] = index }
        var result: [UInt32: WindowFrame] = [:]
        for (index, window) in windows.enumerated() {
            let centre = CGPoint(x: window.rect.midX, y: window.rect.midY)
            let display = displays.first { $0.rect.contains(centre) }
            let origin = display?.rect.origin ?? .zero
            result[window.id] = WindowFrame(x: Double(window.rect.minX - origin.x), y: Double(window.rect.minY - origin.y),
                                            width: Double(window.rect.width), height: Double(window.rect.height),
                                            display: display?.id, z: rank[window.id] ?? (front.count + index))
        }
        return result
    }
}

/// Which accessibility focus is a place to type, and when the device is told that focus came or went.
package struct MacStateTracker {
    /// AX roles that take typed text. A web page's field is a text field or text area in the page's tree too.
    package static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

    /// Whether the focused element is a place to type: a text role, or an element that says its value is editable
    /// (a web view's rich text), and never a read-only one. A secure field (a password) is a text field here: the
    /// device's keyboard is wanted for it as much as for any.
    package static func isText(role: String?, editable: Bool?) -> Bool {
        if editable == false { return false }
        if let role, textRoles.contains(role) { return true }
        return editable == true
    }

    /// Samples in a row that must agree before a change of focus is told: a field that takes focus for a moment
    /// while a window is raised, or a focus that passes through a toolbar, does not show or hide a keyboard.
    package static let settle = 2

    /// What a device was last told (`told`), and the focus the samples are settling on.
    package private(set) var told = MacState()
    private var candidate: Bool?
    private var seen = 0

    package init() {}

    /// A device just joined: it is told everything again, once.
    package mutating func reset() { told = MacState(); candidate = nil; seen = 0 }

    /// One sample of the Mac. `textFocus` nil is unreadable (no permission, an app that does not answer):
    /// unknown is not "not text", so it settles nothing. Returns the state to tell every device when something
    /// changed since the last told, else nil. Zoom's two fields are told as they are read; text focus after
    /// `settle` samples in a row, the first reading at once.
    package mutating func sample(textFocus: Bool?, zoomOn: Bool?, zoomHotkeys: Bool?) -> MacState? {
        var next = told
        if let textFocus {
            if textFocus == candidate { seen += 1 } else { candidate = textFocus; seen = 1 }
            if seen >= Self.settle || told.textFocus == nil { next.textFocus = textFocus }
        } else {
            candidate = nil; seen = 0
        }
        if let zoomOn { next.zoomOn = zoomOn }
        if let zoomHotkeys { next.zoomHotkeys = zoomHotkeys }
        guard next != told else { return nil }
        told = next
        return next
    }
}

/// The name a screenshot is saved under, as the Mac's own: "Screenshot 2026-12-18 at 3.04.05 PM.png", and the
/// next of the same second "Screenshot 2026-12-18 at 3.04.05 PM 2.png".
package enum ScreenshotNaming {
    package static func name(date: Date, timeZone: TimeZone = .current, taken: (String) -> Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' h.mm.ss a"
        let base = "Screenshot \(formatter.string(from: date))"
        var name = "\(base).png", n = 1
        while taken(name) && n < 1000 { n += 1; name = "\(base) \(n).png" }
        return name
    }
}
