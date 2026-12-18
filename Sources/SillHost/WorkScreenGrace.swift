import CoreGraphics
import Foundation

// The work screen's grace (ExtendedDesktop): when the last iPad leaves while its screen is the Mac's work screen, the
// display and the arrangement stay for `seconds`, so an iPad that comes back at once finds the work screen as it was and
// the host changes no display (476 on 2026-12-18: a reconnect put the displays back, made them again 7 s later and
// captured the built-in panel before the work screen). At the end of the grace, at quit and after a crash (the
// WorkScreen record) the displays go back as before.
//
// Pure: checked in Tests/checks/work-screen-grace.

package enum WorkScreenGrace {
    /// How long the work screen waits for an iPad to come back.
    package static let seconds: Double = 60

    package enum Leave: Equatable {
        /// Keep the display and the arrangement for the grace.
        case keep
        /// Put the displays back and remove the display now, as before the grace.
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

    /// The grace's timer fired: the kept display goes when it is still the one kept (`keptToken` is the generation the
    /// grace began at) and no device took it back meanwhile.
    package static func expires(stillKept: Bool, keptToken: UInt64, generation: UInt64) -> Bool {
        stillKept && keptToken == generation
    }
}
