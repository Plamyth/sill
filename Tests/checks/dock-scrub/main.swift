import Foundation

var checks = 0, failures = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok { failures += 1; print("FAIL " + what()) }
}
typealias E = DockScrub.Event

// In the band: hover at once.
if let (_, first) = DockScrub.begin(applies: true, x: 0.4, y: 0.95) {
    check(first == [.move(x: 0.4, y: 0.95)], "a landing in the band moves the pointer there at once")
} else { check(false, "a landing in the band is the Dock's") }
check(DockScrub.lands(applies: true, y: 1 - DockScrub.bandFraction), "the band's top edge is in it")
check(!DockScrub.lands(applies: true, y: 1 - DockScrub.bandFraction - 0.001), "just above the band: the old rules")
check(DockScrub.begin(applies: true, x: 0.5, y: 0.5) == nil, "a landing outside the band follows the old rules")
check(DockScrub.begin(applies: false, x: 0.5, y: 0.97) == nil, "with the menu shown (or not the iPad's main screen): the old rules")
check(DockScrub.bandFraction == 0.09, "the band is 9% of the Mac's height")

// A short tap: one click where it landed.
if var (s, _) = DockScrub.begin(applies: true, x: 0.3, y: 0.96) {
    check(s.ended() == [.leftDown(x: 0.3, y: 0.96), .leftUp(x: 0.3, y: 0.96)], "a tap is one click")
    // Scrub: continuous moves, then one click at the last place.
    var moves: [E] = []
    for i in 1...20 { moves += s.moved(x: 0.3 + Double(i) * 0.02, y: 0.96) }
    check(moves.count == 20 && moves.allSatisfy { if case .move = $0 { return true } else { return false } }, "a slide sends a move for each step, never a scroll")
    check(moves.last == .move(x: 0.7, y: 0.96), "the pointer follows the finger")
    let lift = s.ended()
    check(lift == [.leftDown(x: 0.7, y: 0.96), .leftUp(x: 0.7, y: 0.96)], "the lift clicks once at the last place")
    check(lift.filter { $0 == .leftDown(x: 0.7, y: 0.96) }.count == 1, "exactly one click")
}

// Up a little, then back: still a click. Far up out of the band: no click, even if it comes back.
if var (s, _) = DockScrub.begin(applies: true, x: 0.5, y: 0.97) {
    _ = s.moved(x: 0.5, y: 1 - DockScrub.bandFraction - DockScrub.leaveFraction + 0.001)
    check(!s.givenUp && s.ended().count == 2, "a little above the band still clicks")
    _ = s.moved(x: 0.5, y: 0.5)
    check(s.givenUp && s.ended().isEmpty, "far up out of the band: the lift sends no click")
    _ = s.moved(x: 0.5, y: 0.97)
    check(s.ended().isEmpty, "back in the band after leaving it: still no click")
}

// Moves past the screen's edges are clamped.
if var (s, _) = DockScrub.begin(applies: true, x: 0.5, y: 1) {
    check(s.moved(x: 1.4, y: 1.2) == [.move(x: 1, y: 1)] && s.moved(x: -0.3, y: 0.95) == [.move(x: 0, y: 0.95)], "moves stay on the Mac's screen")
}

// Random strokes: a click at the lift exactly when the finger never went far up; every event on the screen.
var rng = SystemRandomNumberGenerator()
var bad = 0
for _ in 0..<20_000 {
    let x0 = Double.random(in: 0...1, using: &rng), y0 = Double.random(in: (1 - DockScrub.bandFraction)...1, using: &rng)
    guard case (var s, let first)? = DockScrub.begin(applies: true, x: x0, y: y0) else { bad += 1; continue }
    var events = first
    var minY = y0
    for _ in 0..<Int.random(in: 0...12, using: &rng) {
        let x = Double.random(in: -0.2...1.2, using: &rng), y = Double.random(in: 0.5...1.2, using: &rng)
        minY = min(minY, min(max(y, 0), 1))
        events += s.moved(x: x, y: y)
    }
    let lift = s.ended()
    let shouldClick = minY >= 1 - DockScrub.bandFraction - DockScrub.leaveFraction
    if (lift.count == 2) != shouldClick { bad += 1 }
    for e in events + lift {
        switch e {
        case .move(let x, let y), .leftDown(let x, let y), .leftUp(let x, let y), .rightDown(let x, let y), .rightUp(let x, let y):
            if !(0...1).contains(x) || !(0...1).contains(y) { bad += 1 }
        }
    }
}
check(bad == 0, "20,000 random strokes: a click exactly when the finger stayed near the Dock, every event on the screen (\(bad) bad)")

// Held on an icon (build 113, the reference's row 35): its menu at the lift, a right click; wandering off, a click.
do {
    let (s0, _) = DockScrub.begin(applies: true, x: 0.5, y: 0.96)!
    var s = s0
    check(s.ended(held: 0.6) == [.rightDown(x: 0.5, y: 0.96), .rightUp(x: 0.5, y: 0.96)], "held 0.5 s in place: the icon's menu")
    check(s.ended(held: 0.3) == [.leftDown(x: 0.5, y: 0.96), .leftUp(x: 0.5, y: 0.96)], "lifted sooner: a click")
    _ = s.moved(x: 0.505, y: 0.962)
    check(s.ended(held: 0.9) == [.rightDown(x: 0.505, y: 0.962), .rightUp(x: 0.505, y: 0.962)], "a wobble within the slop is still held")
    _ = s.moved(x: 0.6, y: 0.96)
    check(s.wandered && s.ended(held: 0.9) == [.leftDown(x: 0.6, y: 0.96), .leftUp(x: 0.6, y: 0.96)], "slid along: a click where it lifted, no menu")
    _ = s.moved(x: 0.6, y: 0.5)
    check(s.ended(held: 0.9).isEmpty, "given up: nothing, held or not")
    check(DockScrub.holdPress == 0.5, "the picture's own hold")
}

print(failures == 0 ? "dock-scrub: \(checks) checks, 0 failed" : "dock-scrub: \(failures) of \(checks) failed")
exit(failures == 0 ? 0 : 1)
