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
if let v = PointerLockPolicy.step(dx: 13.66, dy: 10.24, picture: picture) {
    check(near(Double(v.dx), 0.01) && near(Double(v.dy), -0.01), "a point of travel is a point of the drawn picture; GCMouse's up is the frame's up: \(v)")
} else { check(false, "a step over a picture") }
check(PointerLockPolicy.step(dx: 5, dy: 5, picture: .zero) == nil, "no picture: no step")
check(PointerLockPolicy.step(dx: 5, dy: 5, picture: CGSize(width: 0, height: 100)) == nil, "no width: no step")
if let d = PointerLockPolicy.scroll(x: 0, y: 102.4, picture: picture) {
    check(near(Double(d.dx), 0) && near(Double(d.dy), 0.1), "a scroll's points over the picture: \(d)")
} else { check(false, "a scroll over a picture") }
check(PointerLockPolicy.scroll(x: 0, y: 0, picture: picture) == nil, "nothing moved: no scroll")
check(PointerLockPolicy.scroll(x: 1, y: 1, picture: .zero) == nil, "no picture: no scroll")

// MARK: - The cursor carries the travel and stops at the edges (PadCursor, the on-screen trackpad's)

do {
    var pad = PadCursor()
    pad.adopt(anchor: CGPoint(x: 0.2, y: 0.3), reseeds: 4)
    check(pad.cursor == CGPoint(x: 0.2, y: 0.3), "the lock starts from where the Mac's pointer is")
    for _ in 0..<10 {
        let v = PointerLockPolicy.step(dx: 13.66, dy: 0, picture: picture)!
        pad.move(dx: Double(v.dx), dy: Double(v.dy))
    }
    check(near(Double(pad.cursor.x), 0.3, 1e-6) && near(Double(pad.cursor.y), 0.3), "ten moves add up: \(pad.cursor)")
    let down = PointerLockPolicy.step(dx: 0, dy: -10_000, picture: picture)!
    pad.move(dx: Double(down.dx), dy: Double(down.dy))
    check(pad.cursor.y == 1, "pushed past the bottom it stops at the Mac's bottom edge (the Mac's Dock), never past it")
    let back = PointerLockPolicy.step(dx: 0, dy: 102.4, picture: picture)!
    pad.move(dx: Double(back.dx), dy: Double(back.dy))
    check(near(Double(pad.cursor.y), 0.9, 1e-6), "and the first move back comes off it at once: \(pad.cursor.y)")
    let left = PointerLockPolicy.step(dx: -99_999, dy: 0, picture: picture)!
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
                                       picture: picture)!
        pad.move(dx: Double(v.dx), dy: Double(v.dy))
        check((0...1).contains(pad.cursor.x) && (0...1).contains(pad.cursor.y), "the cursor stays in the frame")
    }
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
