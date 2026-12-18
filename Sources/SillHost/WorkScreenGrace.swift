import CoreGraphics
import Foundation

// The standing work screen (ExtendedDesktop): the iPad's own-size screen is up before any iPad connects and stays when
// the last one leaves, as the Mac's main display with the built-in panel mirroring it, so a connecting iPad takes it as
// it is and the host changes no display. On 2026-12-18 making it at connect took 8 to 17 s to the first frame, most of
// it ScreenCaptureKit not answering after the displays changed; a display that is already there gives its first frame
// about 1 s after a connect. The person at the Mac sees the same screen on the built-in panel, so no window is left on
// a display nobody sees. Sill makes it at launch at the size an iPad last asked for (`sizeKey`), and again when the
// system takes it away; at quit and after a crash (the WorkScreen record) the displays go back as before.
//
// Pure: checked in Tests/checks/work-screen-grace.

package enum WorkScreenGrace {
    /// Where Sill.app keeps the size in points an iPad last asked its work screen at, as "1366x1024".
    package static let sizeKey = "CCRHostWorkScreenSize.v1"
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
        /// Keep the display and the arrangement until an iPad comes back.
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
        /// The device takes the kept display as it is: nothing on the Mac changes.
        case reuse
        /// The kept display goes (the displays back first) and one is made for what the device asks.
        case rebuild
    }

    /// A device asked for a display while one is kept: reused when it asks the same size in points and the work screen,
    /// else rebuilt.
    package static func onReturn(kept: CGSize, asked: CGSize, askedWork: Bool) -> Return {
        askedWork && kept == asked ? .reuse : .rebuild
    }

    /// Whether a display just made becomes the work screen: a device that asked for it is connected, or none is and the
    /// display stands for the next one.
    package static func wantsWork(workDevices: Bool, anyDevice: Bool) -> Bool {
        workDevices || !anyDevice
    }

    /// A display with no device on it went away (the system took it, or it could not be made or arranged): made again
    /// at the same size, a few times in a row at most. With a device on it, it fails as before.
    package static func standsAgain(anyDevice: Bool, tries: Int) -> Bool {
        !anyDevice && tries < standAgainLimit
    }
}
