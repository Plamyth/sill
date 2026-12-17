import Foundation

/// A finger along the Mac's Dock on an iPad (build 112, Noah: "살짝 쓸어내면 마우스 이동처럼 … 독이 살짝 커져"): while
/// Sill's menu is away on the main screen (the same moments the pointer locks, PointerLockPolicy.wants), one finger
/// that lands in the band along the bottom of the Mac's screen is the Mac's pointer, not a scroll: it moves there at
/// once, so the Dock magnifies under it, moves with it while it slides along, and clicks where it lifts. A short tap
/// is the one click it always was. A finger that slides up out of the band, past `leaveFraction` above it, lifts
/// without clicking: the stroke was given up. A finger landing anywhere else follows the old rules (a tap, a
/// scroll, a hold).
///
/// Points are fractions of the Mac's screen (x right, y down, 0…1), as InputOverlayView's `normalized` gives them
/// for the picture's rect (PictureFit, the same rect the fill and the follow use). Pure: checked in
/// Tests/checks/dock-scrub.
struct DockScrub: Equatable {
    /// The band along the bottom of the Mac's screen: about the Dock's height on a Mac at its usual size.
    static let bandFraction = 0.09
    /// How far above the band a finger may slide and still click at its lift.
    static let leaveFraction = 0.1

    enum Event: Equatable {
        case move(x: Double, y: Double)
        case leftDown(x: Double, y: Double)
        case leftUp(x: Double, y: Double)
    }

    /// Where the finger is now, on the Mac.
    private(set) var x: Double
    private(set) var y: Double
    /// It went far up out of the band: no click at the lift.
    private(set) var givenUp = false

    /// Whether a finger landing at `y` is the Dock's while `applies`.
    static func lands(applies: Bool, y: Double) -> Bool { applies && y >= 1 - bandFraction && y <= 1 }

    /// A finger landing at (`x`, `y`): the stroke and its first move, or nil when it is not the Dock's.
    static func begin(applies: Bool, x: Double, y: Double) -> (DockScrub, [Event])? {
        guard lands(applies: applies, y: y) else { return nil }
        let s = DockScrub(x: x, y: y)
        return (s, [.move(x: x, y: y)])
    }

    /// The finger moved to (`x`, `y`), clamped to the screen: the pointer follows it.
    mutating func moved(x newX: Double, y newY: Double) -> [Event] {
        x = min(max(newX, 0), 1)
        y = min(max(newY, 0), 1)
        if y < 1 - Self.bandFraction - Self.leaveFraction { givenUp = true }
        return [.move(x: x, y: y)]
    }

    /// The finger lifted: a click where it is, unless it was given up.
    func ended() -> [Event] {
        givenUp ? [] : [.leftDown(x: x, y: y), .leftUp(x: x, y: y)]
    }
}
