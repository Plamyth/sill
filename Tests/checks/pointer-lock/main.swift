import CoreGraphics
import Foundation

var failures = 0, checks = 0
func check(_ ok: @autoclosure () -> Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok() { failures += 1; print("FAIL \(what())") }
}
func near(_ a: Double, _ b: Double, _ eps: Double = 1e-9) -> Bool { abs(a - b) <= eps }
typealias S = PointerLockPolicy.Situation

// MARK: - When the iPad asks for the lock

check(PointerLockPolicy.wants(S()), "the iPad's main scene, streaming, the menu away: locked")
check(!PointerLockPolicy.wants(S(onIPad: false)), "an iPhone keeps iPadOS's pointer")
check(!PointerLockPolicy.wants(S(mainScene: false)), "a second scene or the external display's: not locked")
check(!PointerLockPolicy.wants(S(streaming: false)), "nothing streams: not locked")
check(!PointerLockPolicy.wants(S(menuHidden: false)), "Sill's menu shows: its controls need the pointer")
check(!PointerLockPolicy.wants(S(somethingOpen: true)), "Settings, a drawer, the tour, the canvas: not locked")
// Every one of the five alone unlocks it.
for bits in 0..<32 {
    let s = S(onIPad: bits & 1 != 0, mainScene: bits & 2 != 0, streaming: bits & 4 != 0, menuHidden: bits & 8 != 0,
              somethingOpen: bits & 16 != 0)
    check(PointerLockPolicy.wants(s) == (bits == 15), "situation \(bits)")
}

// MARK: - A move and a scroll as frame fractions

let picture = CGSize(width: 1366, height: 1024)
typealias A = PointerLockPolicy.Acceleration
/// 1:1 at the default speed: the gain divided back out, so the step's geometry is checked on its own.
func plain(_ dx: Double, _ dy: Double, dt: Double? = nil, speed: Double = A.defaultSpeed) -> CGVector? {
    PointerLockPolicy.step(dx: dx, dy: dy, dt: dt, speed: speed, picture: picture)
}
if let v = plain(13.66, 10.24) {
    let g = A.gain(velocity: 0, speed: A.defaultSpeed)
    check(near(Double(v.dx), 0.01 * g) && near(Double(v.dy), -0.01 * g), "a point of travel is a gain's points of the drawn picture; GCMouse's up is the frame's up: \(v)")
} else { check(false, "a step over a picture") }
check(PointerLockPolicy.step(dx: 5, dy: 5, dt: 0.01, picture: .zero) == nil, "no picture: no step")
check(PointerLockPolicy.step(dx: 5, dy: 5, dt: 0.01, picture: CGSize(width: 0, height: 100)) == nil, "no width: no step")

// MARK: - The acceleration (build 114)

// The curve at the default: precise when slow, about 2× at a sweep, 4× at a flick, flat beyond.
check(near(A.gain(velocity: 0, speed: 0.5), 0.8) && near(A.gain(velocity: 50, speed: 0.5), 0.8) && near(A.gain(velocity: A.slow, speed: 0.5), 0.8),
      "slow moves: 0.8×, for precision")
check(abs(A.gain(velocity: 600, speed: 0.5) - 1.943) < 0.01, "a 600 pt/s sweep: about 2×: \(A.gain(velocity: 600, speed: 0.5))")
check(near(A.gain(velocity: A.fast, speed: 0.5), 4) && near(A.gain(velocity: 50_000, speed: 0.5), 4), "a flick: 4×, no more")
// Monotonic: faster never goes less far, in gain and in travel.
var lastGain = 0.0, lastTravel = 0.0
for v in stride(from: 0.0, through: 5000, by: 5) {
    let g = A.gain(velocity: v, speed: 0.5)
    check(g >= lastGain && g * v >= lastTravel, "faster goes no less far at \(v) pt/s")
    lastGain = g; lastTravel = g * v
}
// The slider: 0.5× at its left end, 1× at the default, 2× at its right end, clamped.
check(near(A.factor(speed: 0), 0.5) && near(A.factor(speed: 0.5), 1) && near(A.factor(speed: 1), 2), "the slider's factor")
check(near(A.factor(speed: -3), 0.5) && near(A.factor(speed: 9), 2), "the slider's factor clamped")
for speed in stride(from: 0.0, through: 1, by: 0.1) {
    check(A.factor(speed: speed + 0.1) > A.factor(speed: speed) || speed >= 0.95, "the slider goes faster to the right at \(speed)")
}
// The speed of a move: its length over the gap; a pause or no gap is slow; a burst's gap floored.
check(near(A.velocity(dx: 3, dy: 4, dt: 0.01), 500), "5 pt in 10 ms: 500 pt/s")
check(A.velocity(dx: 3, dy: 4, dt: nil) == 0 && A.velocity(dx: 3, dy: 4, dt: 0) == 0 && A.velocity(dx: 3, dy: 4, dt: 0.5) == 0,
      "the first move, a zero gap, a move after a pause: slow")
check(near(A.velocity(dx: 3, dy: 4, dt: 0.000_01), 5000), "two reports in one frame: the gap floored at 1 ms")
// A fast move goes further than the same travel slowly.
let slowStep = plain(10, 0, dt: 0.1)!, fastStep = plain(10, 0, dt: 0.004)!
check(fastStep.dx > 2 * slowStep.dx, "10 pt in 4 ms goes more than twice as far as in 100 ms: \(fastStep.dx) vs \(slowStep.dx)")
check(plain(10, 0, dt: 0.004, speed: 1)!.dx > plain(10, 0, dt: 0.004, speed: 0)!.dx * 3.9, "the slider scales the step")

// MARK: - The locked scroll (build 116)

typealias SS = PointerLockPolicy.ScrollSpeed
// Scroll Speed's curve: faster than the pointer's floor, a flick 6×, the slider its own.
check(near(SS.gain(velocity: 0, speed: 0.5), 1.5) && near(SS.gain(velocity: A.slow, speed: 0.5), 1.5), "a slow scroll: 1.5×")
check(abs(SS.gain(velocity: 600, speed: 0.5) - 3.107) < 0.01, "a 600 pt/s scroll: about 3.1×: \(SS.gain(velocity: 600, speed: 0.5))")
check(near(SS.gain(velocity: A.fast, speed: 0.5), 6) && near(SS.gain(velocity: 1e9, speed: 0.5), 6), "a flick: 6×, no more")
check(near(SS.gain(velocity: 0, speed: 0), 0.75) && near(SS.gain(velocity: 0, speed: 1), 3), "the slider: 0.5× to 2×")
check(near(SS.factor(speed: 0.5), 1) && near(SS.factor(speed: 0), 0.5) && near(SS.factor(speed: 1), 2), "UIKit's scroll: the slider alone, 1× at the default")
check(SS.key != A.key, "Scroll Speed is stored apart from Pointer Speed")
for v in stride(from: 0.0, through: 3000, by: 10) {
    check(SS.gain(velocity: v + 10, speed: 0.5) >= SS.gain(velocity: v, speed: 0.5), "a faster scroll is never slower at \(v)")
}

do {
    typealias L = LockedScroll
    var l = L()
    // The first report begins a gesture, with its delta (slow: 1.5×).
    check(l.report(x: 0, y: 10, now: 1, speed: 0.5) == [.began(CGPoint(x: 0, y: 15))], "the first report begins, 1.5× slow")
    check(l.open, "a gesture is open")
    // Each next report changes it, its translation added up and accelerated by its speed.
    let s2 = l.report(x: 0, y: 10, now: 1.01, speed: 0.5)
    if case .changed(let t)? = s2.first, s2.count == 1 {
        let g2 = SS.gain(velocity: A.velocity(dx: 0, dy: 10, dt: 1.01 - 1), speed: 0.5)
        check(g2 > 1.5 && near(Double(t.y), 15 + 10 * g2, 1e-6), "a fast report goes further, added to the first: \(t.y)")
        check(t.x == 0, "no sideways scroll from a vertical one")
    } else { check(false, "the second report changes: \(s2)") }
    check(l.velocity.y > 0, "the gesture's speed follows its direction: \(l.velocity)")
    // Nothing reported: nothing.
    check(l.report(x: 0, y: 0, now: 1.02, speed: 0.5).isEmpty, "a zero report sends nothing")
    check(l.report(x: .nan, y: 1, now: 1.02, speed: 0.5).isEmpty, "a broken report sends nothing")
    // The quiet ends it, with its speed for the coast; not before.
    check(l.idle(now: 1.01 + L.quiet / 2) == nil, "before the quiet: still open")
    let v = l.velocity
    check(l.idle(now: 1.01 + L.quiet) == .ended(velocity: v) && v != .zero, "after the quiet: the end, with its speed")
    check(!l.open && l.idle(now: 9) == nil, "one end only")
    // A report after the quiet with no idle in between: the old gesture ends first, then a new one begins.
    _ = l.report(x: 5, y: 0, now: 10, speed: 0.5)
    _ = l.report(x: 5, y: 0, now: 10.01, speed: 0.5)
    let late = l.report(x: 5, y: 0, now: 10.5, speed: 0.5)
    check(late.count == 2 && { if case .ended = late[0] { return true }; return false }() && late[1] == .began(CGPoint(x: 7.5, y: 0)),
          "a late report: the end, then a new began: \(late)")
    // The lock ends mid-gesture: an end with no coast.
    _ = l.report(x: 0, y: 30, now: 10.51, speed: 0.5)
    check(l.cancel() == .ended(velocity: .zero) && l.cancel() == nil, "cancelled: an end with no speed, once")
    // Any sequence: began first, every changed and ended inside an open gesture, never two begans in a row.
    var r = L(), open = false, t = 0.0
    var rng = SystemRandomNumberGenerator()
    for _ in 0..<20_000 {
        t += Double.random(in: 0...0.2, using: &rng)
        let steps = Bool.random(using: &rng)
            ? r.report(x: Double.random(in: -20...20, using: &rng), y: Double.random(in: -20...20, using: &rng), now: t, speed: 0.5)
            : (r.idle(now: t).map { [$0] } ?? [])
        for step in steps {
            switch step {
            case .began: check(!open, "a began only when none is open"); open = true
            case .changed: check(open, "a change only inside a gesture")
            case .ended: check(open, "an end only of an open gesture"); open = false
            }
        }
        check(open == r.open, "the steps say what is open")
    }
}

do {
    var p = LockedScrollPath()
    check(p.takesGCMouse, "until UIKit hands a scroll over, GCMouse's scroll goes")
    check(p.used(.gcmouse) && !p.used(.gcmouse), "logged once a lock")
    p.uikitScrolled()
    check(!p.takesGCMouse, "once UIKit hands one over, GCMouse's never begins again")
    check(p.used(.uikit) && !p.used(.uikit), "the change of path is logged, once")
    p.lockChanged()
    check(!p.takesGCMouse && p.used(.uikit), "a new lock logs again, and UIKit stays the path")
    check(LockedScrollPath.line(.gcmouse, speed: 0.5).hasPrefix("locked scroll: GCMouse") && LockedScrollPath.line(.uikit, speed: 0.5).hasPrefix("locked scroll: UIKit"),
          "the log line names the path")
}

// MARK: - The cursor carries the travel and stops at the edges (PadCursor, the on-screen trackpad's)

do {
    var pad = PadCursor()
    pad.adopt(anchor: CGPoint(x: 0.2, y: 0.3), reseeds: 4)
    check(pad.cursor == CGPoint(x: 0.2, y: 0.3), "the lock starts from where the Mac's pointer is")
    for _ in 0..<10 {
        let v = plain(13.66 / 0.8, 0)!
        pad.move(dx: Double(v.dx), dy: Double(v.dy))
    }
    check(near(Double(pad.cursor.x), 0.3, 1e-6) && near(Double(pad.cursor.y), 0.3), "ten moves add up: \(pad.cursor)")
    // An accelerated flick past the bottom stops on the edge (where the filling picture's follow pans), never past it.
    let down = plain(0, -2_500, dt: 0.01)!
    pad.move(dx: Double(down.dx), dy: Double(down.dy))
    check(pad.cursor.y == 1, "pushed past the bottom it stops at the Mac's bottom edge (the Mac's Dock), never past it")
    let back = plain(0, 102.4 / 0.8)!
    pad.move(dx: Double(back.dx), dy: Double(back.dy))
    check(near(Double(pad.cursor.y), 0.9, 1e-6), "and the first move back comes off it at once: \(pad.cursor.y)")
    let left = plain(-99_999, 0, dt: 0.01)!
    pad.move(dx: Double(left.dx), dy: Double(left.dy))
    check(pad.cursor.x == 0, "the left edge holds it too")
    // The Mac moved the pointer meanwhile: the next move carries on from the Mac's.
    pad.catchUp(anchor: CGPoint(x: 0.7, y: 0.5), reseeds: 5)
    check(pad.cursor == CGPoint(x: 0.7, y: 0.5), "a re-seed carries on from the anchor")
    pad.catchUp(anchor: CGPoint(x: 0.1, y: 0.1), reseeds: 5)
    check(pad.cursor == CGPoint(x: 0.7, y: 0.5), "no new re-seed: the cursor stays its own")
    // Random walks never leave the frame.
    var rng = SystemRandomNumberGenerator()
    for _ in 0..<20_000 {
        let v = PointerLockPolicy.step(dx: Double.random(in: -400...400, using: &rng), dy: Double.random(in: -400...400, using: &rng),
                                       dt: Double.random(in: 0...0.2, using: &rng), speed: Double.random(in: 0...1, using: &rng),
                                       picture: picture)!
        pad.move(dx: Double(v.dx), dy: Double(v.dy))
        check((0...1).contains(pad.cursor.x) && (0...1).contains(pad.cursor.y), "the cursor stays in the frame")
    }
}

// MARK: - Where a scroll goes while locked (build 117 field report)

do {
    // The work screen: a 2732×2048 picture one for one on a 1366×1024 pt pane, so a point is a fraction by the pane.
    let pane = CGSize(width: 1366, height: 1024)
    func fraction(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x / Double(pane.width), y: y / Double(pane.height)) }
    // The locked pad cursor, left by the trackpad on the menu bar; two fingers drag in the middle of the picture.
    let pointer = fraction(40, 10), middle = fraction(683, 512)
    let p = PointerLockPolicy.scrollPlace
    check(p(middle, pointer, true, true) == middle, "locked: a finger's scroll goes under the finger, not at the trackpad's pointer")
    check(p(middle, pointer, false, true) == middle, "unlocked: a finger's scroll under the finger")
    check(p(middle, pointer, true, false) == pointer, "locked: the trackpad's, a wheel's and GCMouse's at the Mac's pointer")
    check(p(middle, pointer, false, false) == middle, "unlocked: the trackpad's at iPadOS's own pointer, its location")
    check(p(middle, nil, true, false) == middle, "locked with no pointer known: its own location, as before")
    check(p(nil, pointer, true, true) == nil, "no picture under the finger: nothing goes")
}

// MARK: - The buttons

do {
    var b = LockedButtons()
    check(!b.dragging, "nothing held")
    check(b.set(.left, pressed: true) == .leftDown, "a press is a down")
    check(b.dragging, "a move now drags")
    check(b.set(.left, pressed: true) == nil, "a second report of the same press sends nothing")
    check(b.set(.left, pressed: false) == .leftUp, "the release is an up")
    check(b.set(.left, pressed: false) == nil, "and only one")
    check(!b.dragging, "a move after it is a move")
    check(b.set(.right, pressed: true) == .rightDown && b.set(.right, pressed: false) == .rightUp, "the right button: a right click")
    // Unlocked while both are held: both come up, once.
    _ = b.set(.left, pressed: true); _ = b.set(.right, pressed: true)
    check(b.releaseAll() == [.leftUp, .rightUp], "the lock ends: every held button comes up")
    check(b.releaseAll().isEmpty && !b.dragging, "nothing left stuck down")
    // Any sequence: downs and ups alternate per button, starting with a down.
    var rng = SystemRandomNumberGenerator()
    var c = LockedButtons(), lastLeft: LockedButtons.Edge? = nil
    for _ in 0..<10_000 {
        if let e = c.set(.left, pressed: Bool.random(using: &rng)) {
            check(e != lastLeft && (lastLeft != nil || e == .leftDown), "left edges alternate")
            lastLeft = e
        }
    }
}

print("pointer-lock: \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
