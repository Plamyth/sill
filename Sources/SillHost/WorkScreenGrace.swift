import CoreGraphics
import Foundation

// The standing work screen (ExtendedDesktop): the iPad's own-size screen is made before any iPad connects and is not
// destroyed when the last one leaves, because making it at connect took 8 to 17 s to the first frame (2026-12-18).
// It has the Mac only while an iPad has it. `restAfter` seconds after the last one leaves it rests: every display goes
// back as the Mac's user had it, the built-in panel at its own shape with no letterbox (the user's decision of
// 2026-12-25), and the resting display touches one of them at a corner only, its windows moved off it, so the pointer
// does not wander onto it. It does not mirror the panel: ScreenCaptureKit leaves a mirroring display out of its list and
// took 6 to 9 s to list it again after it turned back; one that stands apart is captured at once (2026-12-25).
// An iPad that comes back within `restAfter` takes the work screen with no display change; a later one turns it back.
// Sill makes it at launch at the size an iPad last asked for (`sizeKey`), resting, and again when the system takes it
// away; at quit and after a crash (the WorkScreen record) the displays go back as before.
//
// Pure: checked in Tests/checks/work-screen-grace.

package enum WorkScreenGrace {
    /// Where Sill.app keeps the size in points an iPad last asked its work screen at, as "1366x1024".
    package static let sizeKey = "CCRHostWorkScreenSize.v1"
    /// How long the last iPad may be gone before the Mac gets its own screen back: past a dropped connection's own
    /// reconnect, short for someone who sits down at the Mac.
    package static let restAfter: Duration = .seconds(5)
    /// How many times in a row a work screen with no device on it is made again after it went away.
    package static let standAgainLimit = 3

    /// The size `sizeKey` keeps; nil for anything an iPad could not have asked (ExtendedDesktop.Dimensions' bounds).
    package static func remembered(_ text: String?) -> CGSize? {
        guard let parts = text?.split(separator: "x"), parts.count == 2,
              let width = Int(parts[0]), let height = Int(parts[1]),
              (320...2048).contains(width), (240...2048).contains(height) else { return nil }
        return CGSize(width: width, height: height)
    }

    package static func record(_ size: CGSize) -> String { "\(Int(size.width))x\(Int(size.height))" }

    package enum Leave: Equatable {
        /// Keep the display: as it is for `restAfter`, then resting.
        case keep
        /// Put the displays back and remove the display now.
        case retire
    }

    /// The last device left. Kept only for a display that is ready and is the work screen: an extra display, one still
    /// being made or a failed one goes at once.
    package static func onLastLeave(ready: Bool, holdsWork: Bool) -> Leave {
        ready && holdsWork ? .keep : .retire
    }

    package enum Return: Equatable {
        /// The device takes the kept display.
        case reuse
        /// The kept display goes (the displays back first) and one is made for what the device asks.
        case rebuild
    }

    /// A device asked for a display while one is kept: reused when it asks the same size in points and the work screen,
    /// else rebuilt.
    package static func onReturn(kept: CGSize, asked: CGSize, askedWork: Bool) -> Return {
        askedWork && kept == asked ? .reuse : .rebuild
    }

    package enum Place: Equatable {
        /// The Mac's main display, the built-in panel mirroring it.
        case work
        /// A screen of its own beside the Mac's.
        case extra
        /// Out of the way at a corner; the Mac's own displays are as its user had them.
        case rest
    }

    /// Where the display belongs for who is connected.
    package static func place(workDevices: Bool, anyDevice: Bool) -> Place {
        workDevices ? .work : anyDevice ? .extra : .rest
    }

    /// A display with no device on it went away (the system took it, or it could not be made or arranged): made again
    /// at the same size, a few times in a row at most. With a device on it, it fails as before.
    package static func standsAgain(anyDevice: Bool, tries: Int) -> Bool {
        !anyDevice && tries < standAgainLimit
    }
}
