import Foundation

// What a Mac gives an iPad so that the iPad feels like the Mac's own screen (docs/ccr-ipad-mac-parity-plan.md,
// H6 and H7; docs/macos27-touch-reference.md rows 18, 30, 38 and 60). Every part is advertised in the window
// list (`WindowList.macParity`, one name each), and a device uses a part only when the host named it: a host
// from before this sends nothing of it, ignores nothing it was not sent, and a device falls back to what it did.
//
// Pure: Foundation only, checked in Tests/checks/mac-parity.

public enum MacParity {
    /// `WindowInfo.frame` is in every window of the list.
    public static let windowFrames = "windowFrames"
    /// The host takes `InputEvent.globe`.
    public static let globeKey = "globeKey"
    /// The host sends kind 51 with `MacState.textFocus`.
    public static let textFocus = "textFocus"
    /// The host sends kind 51 with `MacState.zoomOn` and `zoomHotkeys`.
    public static let zoomState = "zoomState"
    /// The host takes kind 52 and answers with kind 53.
    public static let screenshot = "screenshot"
    /// The host makes the screen the iPad's own pixels (`Viewport.extendedDesktop`) the Mac's main display, with the
    /// built-in panel mirroring it, for a viewport that says `workScreen`. A device asks for it only of a host that
    /// names this; the host that does not (Host 256) shows the Mac's own screen as before.
    public static let workScreen = "workScreen"
    /// The host takes kind 54 (`ArrangeWindows`): it places the front windows of the streamed display into a
    /// preset's cells (WindowPresets.swift) through Accessibility, and puts them back. A device shows its
    /// "창 배치" button only for a host that names this; Host 256 and the hosts before it do not.
    public static let windowPresets = "windowPresets"

    /// Every name this build takes, in the order a host lists them.
    public static let all = [windowFrames, globeKey, textFocus, zoomState, screenshot, workScreen, windowPresets]

    /// Whether a window list's `macParity` names `feature`; nil (every host before) names none.
    public static func has(_ feature: String, in list: [String]?) -> Bool { list?.contains(feature) ?? false }
}

/// Where a window is, for a device that shows a whole display and wants to know what its finger is on (row 38:
/// a finger on a title bar drags the window at once). Points, `x` and `y` from the top left of the display the
/// window is on (`display`, the one holding the window's centre), not of the main display, so a device that
/// streams display D needs no display origin: it keeps the windows whose `display` is D. `z` is the window's
/// place front to back among the listed windows, 0 the front one (windows of other apps the list leaves out,
/// a menu or Sill's own, are not in it).
public struct WindowFrame: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var display: UInt32?
    public var z: Int

    public init(x: Double, y: Double, width: Double, height: Double, display: UInt32?, z: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height; self.display = display; self.z = z
    }

    /// How tall a title bar is taken to be, from the window's top edge, in points: macOS 26's own windows
    /// have one of 28 (a toolbar's window has a taller strip that drags as well, so this is the safe part).
    public static let titleBarHeight = 28.0
    /// The traffic lights' end: a finger left of this on the title bar is on a button, whose tap stays a tap.
    public static let trafficLightsWidth = 76.0

    /// The window whose title bar a finger at (`x`, `y`) on display `display` is on: the front-most window
    /// there under the finger, and only when the finger is in its top `titleBarHeight` and past the traffic
    /// lights (a window in front of the title bar, whatever its part, takes the finger first). Nil is no title bar.
    public static func titleBar(at x: Double, _ y: Double, display: UInt32?, in windows: [(id: UInt32, frame: WindowFrame)]) -> UInt32? {
        let under = windows.filter { $0.frame.display == display && $0.frame.contains(x, y) }
        guard let front = under.min(by: { $0.frame.z < $1.frame.z }) else { return nil }
        let f = front.frame
        guard y - f.y < titleBarHeight, x - f.x >= trafficLightsWidth else { return nil }
        return front.id
    }

    func contains(_ px: Double, _ py: Double) -> Bool {
        px >= x && px < x + width && py >= y && py < y + height
    }
}

/// Kind 51, host → device: what the Mac's accessibility says, once on connect and then each time it changes.
/// Every field is optional so a later one adds without a new kind; a device keeps the last it was told.
public struct MacState: Codable, Equatable, Sendable {
    /// The Mac's keyboard focus is in a text field, a text area, a search field or a combo box (a secure
    /// field as well): a device without a hardware keyboard shows its own (row 18). False when it left.
    public var textFocus: Bool?
    /// Accessibility Zoom is zoomed in now.
    public var zoomOn: Bool?
    /// System Settings › Accessibility › Zoom › "Use keyboard shortcuts to zoom" is on
    /// (`com.apple.universalaccess closeViewHotkeysEnabled`, read only). Off, ⌥⌘8, ⌥⌘= and ⌥⌘- do nothing.
    public var zoomHotkeys: Bool?

    public init(textFocus: Bool? = nil, zoomOn: Bool? = nil, zoomHotkeys: Bool? = nil) {
        self.textFocus = textFocus; self.zoomOn = zoomOn; self.zoomHotkeys = zoomHotkeys
    }
}

/// Kind 52, device → host: a screenshot of the display the device streams, at the display's own pixels.
public struct ScreenshotRequest: Codable, Equatable, Sendable {
    public var requestID: UUID
    /// The display's id from `WindowList.activeDisplayID`; nil is the main display.
    public var displayID: UInt32?

    public init(requestID: UUID, displayID: UInt32?) { self.requestID = requestID; self.displayID = displayID }
}

/// Kind 53, host → device: the answer to a `ScreenshotRequest`. On `ok` the picture follows the header in the
/// same message (`ScreenshotWire`); otherwise `reason` says why in a few words and there are no bytes.
public struct ScreenshotResult: Codable, Equatable, Sendable {
    public var requestID: UUID
    public var ok: Bool
    /// The file's name, as the Mac saved it ("Screenshot 2026-12-18 at 3.04.05 PM.png").
    public var name: String?
    public var width: Int?
    public var height: Int?
    /// The Mac saved the file too (its screenshot folder, the Desktop by default). False when it could not.
    public var savedOnMac: Bool?
    public var reason: String?

    public init(requestID: UUID, ok: Bool, name: String? = nil, width: Int? = nil, height: Int? = nil,
                savedOnMac: Bool? = nil, reason: String? = nil) {
        self.requestID = requestID; self.ok = ok; self.name = name; self.width = width; self.height = height
        self.savedOnMac = savedOnMac; self.reason = reason
    }
}

/// Kind 53's payload: the JSON header's length (4 bytes, big endian), the header, then the picture's bytes.
public enum ScreenshotWire {
    /// What a device takes in one picture: kind 53's cap. A 6K display's PNG is about 20 MB.
    public static let maxPayload = 48 << 20

    public static func encode(_ result: ScreenshotResult, file: Data = Data()) -> Data {
        let header = Wire.encode(result)
        var d = Data(capacity: 4 + header.count + file.count)
        d.appendBigEndian(UInt32(header.count))
        d.append(header)
        d.append(file)
        return d
    }

    public static func decode(_ d: Data) -> (result: ScreenshotResult, file: Data)? {
        guard d.count >= 4 else { return nil }
        let length = Int(d.readBigEndian(UInt32.self, at: 0))
        guard length > 0, d.count >= 4 + length,
              let result = Wire.decode(ScreenshotResult.self, from: d.subdata(in: (d.startIndex + 4)..<(d.startIndex + 4 + length))) else { return nil }
        let file = d.subdata(in: (d.startIndex + 4 + length)..<d.endIndex)
        guard result.ok ? !file.isEmpty : file.isEmpty else { return nil }
        return (result, file)
    }
}
