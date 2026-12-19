import Foundation

/// A finger along the Mac's Dock on an iPad (build 112, Noah: "살짝 쓸어내면 마우스 이동처럼 … 독이 살짝 커져"): while
/// Sill's menu is away on the main screen (the same moments the pointer locks, PointerLockPolicy.wants), one finger
/// that lands in the band along the bottom of the Mac's screen is the Mac's pointer, not a scroll: it moves there at
/// once, so the Dock magnifies under it, moves with it while it slides along, and clicks where it lifts. A short tap
/// is the one click it always was. A finger that slides up out of the band, past `leaveFraction` above it, lifts
/// without clicking: the stroke was given up. A finger held `holdPress` where it landed (within `holdSlop`) opens the
/// icon's menu at its lift, as a long press on a MacBook Pro's Dock does (build 113, docs/macos27-touch-reference.md
/// row 35): a right click there. A finger landing anywhere else follows the old rules (a tap, a scroll, a hold).
///
/// Points are fractions of the Mac's screen (x right, y down, 0…1), as InputOverlayView's `normalized` gives them
/// for the picture's rect (PictureFit, the same rect the fill and the follow use). Pure: checked in
/// Tests/checks/dock-scrub.
struct DockScrub: Equatable {
    /// The band along the bottom of the Mac's screen: about the Dock's height on a Mac at its usual size.
    static let bandFraction = 0.09
    /// How far above the band a finger may slide and still click at its lift.
    static let leaveFraction = 0.1
    /// How long a finger stays put for the icon's menu: the picture's own hold (TouchHold.press).
    static let holdPress: Double = 0.5
    /// How far, as a fraction of the Mac's screen, a held finger may wander and still be held where it landed.
    static let holdSlop = 0.01

    enum Event: Equatable {
        case move(x: Double, y: Double)
        case leftDown(x: Double, y: Double)
        case leftUp(x: Double, y: Double)
        case rightDown(x: Double, y: Double)
        case rightUp(x: Double, y: Double)
    }

    /// Where the finger is now, on the Mac.
    private(set) var x: Double
    private(set) var y: Double
    /// It went far up out of the band: no click at the lift.
    private(set) var givenUp = false
    /// Where it landed, and whether it has left that spot since (no menu then).
    private var landingX = 0.0, landingY = 0.0
    private(set) var wandered = false

    /// Whether a finger landing at `y` is the Dock's while `applies`.
    static func lands(applies: Bool, y: Double) -> Bool { applies && y >= 1 - bandFraction && y <= 1 }

    /// A finger landing at (`x`, `y`): the stroke and its first move, or nil when it is not the Dock's.
    static func begin(applies: Bool, x: Double, y: Double) -> (DockScrub, [Event])? {
        guard lands(applies: applies, y: y) else { return nil }
        var s = DockScrub(x: x, y: y)
        s.landingX = x; s.landingY = y
        return (s, [.move(x: x, y: y)])
    }

    /// The finger moved to (`x`, `y`), clamped to the screen: the pointer follows it.
    mutating func moved(x newX: Double, y newY: Double) -> [Event] {
        x = min(max(newX, 0), 1)
        y = min(max(newY, 0), 1)
        if y < 1 - Self.bandFraction - Self.leaveFraction { givenUp = true }
        if hypot(x - landingX, y - landingY) > Self.holdSlop { wandered = true }
        return [.move(x: x, y: y)]
    }

    /// The finger lifted `held` seconds after it landed: a click where it is, unless it was given up; the icon's menu
    /// (a right click) when it was held there.
    func ended(held: Double = 0) -> [Event] {
        if givenUp { return [] }
        if held >= Self.holdPress, !wandered { return [.rightDown(x: x, y: y), .rightUp(x: x, y: y)] }
        return [.leftDown(x: x, y: y), .leftUp(x: x, y: y)]
    }
}
