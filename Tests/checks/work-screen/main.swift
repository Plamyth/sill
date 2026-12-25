import CoreGraphics
import Foundation

// WorkScreen: the virtual display the iPad shows becomes the Mac's main display with the built-in panel mirroring it, and every
// other display keeps its place around it. A fake Mac holds the displays and a record that can fail; every case also repeats
// its last call, which must change nothing, and a "crash" is a new keeper over the same world.

var failures = 0, checks = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL (line \(line)): \(what())") }
}

typealias S = WorkScreen.Screen
func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
let panel = S(key: "panel", frame: rect(0, 0, 1512, 982), builtIn: true)
let virtual = WorkScreen.Virtual(key: "ipad", size: CGSize(width: 1366, height: 1024))

func origin(_ plan: WorkScreen.Plan, _ key: String) -> CGPoint? {
    plan.origins.first { $0.key == key }.map { CGPoint(x: $0.x, y: $0.y) }
}

// The user's setup: the MacBook, a 4K monitor to its right and a portrait one to its left (the portrait one taller).
do {
    let right = S(key: "4k", frame: rect(1512, -200, 3840, 2160))
    let left = S(key: "portrait", frame: rect(-1440, -300, 1440, 2560))
    guard let plan = WorkScreen.plan(screens: [panel, right, left], virtualSize: virtual.size) else { fatalError("plan") }
    check(plan.mirrors == ["panel"], "the panel mirrors the virtual display: \(plan.mirrors)")
    check(origin(plan, "4k") == CGPoint(x: 1366, y: -200), "the monitor on the right keeps touching it: \(String(describing: origin(plan, "4k")))")
    check(origin(plan, "portrait") == CGPoint(x: -1440, y: -300), "the monitor on the left does not move: \(String(describing: origin(plan, "portrait")))")
    check(WorkScreen.plan(screens: [panel, right, left], virtualSize: virtual.size) == plan, "the same screens give the same plan")
}

// A monitor below the panel moves down by the difference in height, so it neither overlaps nor floats.
do {
    let below = S(key: "below", frame: rect(0, 982, 1920, 1080))
    let plan = WorkScreen.plan(screens: [panel, below], virtualSize: virtual.size)
    check(plan.flatMap { origin($0, "below") } == CGPoint(x: 0, y: 1024), "below: \(String(describing: plan))")
    // A virtual display smaller than the panel pulls the monitor in so it still touches.
    let small = WorkScreen.plan(screens: [panel, below], virtualSize: CGSize(width: 1000, height: 800))
    check(small.flatMap { origin($0, "below") } == CGPoint(x: 0, y: 800), "smaller virtual display: \(String(describing: small))")
}

// An external monitor is the main display and the panel sits to its right: the panel's place is taken by the virtual display,
// which becomes the origin; the old main monitor keeps its place relative to it.
do {
    let main = S(key: "main", frame: rect(0, 0, 3840, 2160))
    let p = S(key: "panel", frame: rect(3840, 500, 1512, 982), builtIn: true)
    guard let plan = WorkScreen.plan(screens: [main, p], virtualSize: virtual.size) else { fatalError("plan") }
    check(origin(plan, "main") == CGPoint(x: -3840, y: -500), "the old main display moved off the origin: \(String(describing: origin(plan, "main")))")
}

// Nothing to mirror, or nothing safe: no plan, and the virtual display stays an extra screen.
do {
    check(WorkScreen.plan(screens: [S(key: "4k", frame: rect(0, 0, 3840, 2160))], virtualSize: virtual.size) == nil, "no built-in panel: no plan")
    let mirroring = S(key: "panel", frame: rect(3840, 0, 1512, 982), builtIn: true, mirrors: "4k")
    check(WorkScreen.plan(screens: [S(key: "4k", frame: rect(0, 0, 3840, 2160)), mirroring], virtualSize: virtual.size) == nil,
          "a panel that mirrors another display is not taken over")
    check(WorkScreen.plan(screens: [panel], virtualSize: .zero) == nil, "no size, no plan")
    check(WorkScreen.plan(screens: [panel], virtualSize: CGSize(width: Double.infinity, height: 1024)) == nil, "an infinite size, no plan")
    // Two monitors already on top of each other (a layout the Mac would not have): refuse rather than guess.
    let a = S(key: "a", frame: rect(2000, 0, 1000, 1000)), b = S(key: "b", frame: rect(2500, 0, 1000, 1000))
    check(WorkScreen.plan(screens: [panel, a, b], virtualSize: virtual.size) == nil, "an overlap in the result is no plan")
    let empty = S(key: "e", frame: .zero)
    check(WorkScreen.plan(screens: [panel, empty], virtualSize: virtual.size) == nil, "a display with no area is no plan")
}

// What mirrored the panel mirrors the virtual display now; what mirrors another display is left to it.
do {
    let followsPanel = S(key: "tv", frame: rect(0, 0, 1512, 982), mirrors: "panel")
    let other = S(key: "m1", frame: rect(1512, 0, 1920, 1080)), copy = S(key: "m2", frame: rect(1512, 0, 1920, 1080), mirrors: "m1")
    let plan = WorkScreen.plan(screens: [panel, followsPanel, other, copy], virtualSize: virtual.size)
    check(plan?.mirrors == ["panel", "tv"], "the panel's mirror joins: \(String(describing: plan?.mirrors))")
    check(plan?.origins.map(\.key) == ["m1"], "a display in another set is not placed: \(String(describing: plan?.origins))")
}

// Displays that only touch do not overlap; a hair of overlap is none, a real one is.
do {
    check(!WorkScreen.overlaps(rect(0, 0, 100, 100), rect(100, 0, 100, 100)), "touching is not overlapping")
    check(WorkScreen.overlaps(rect(0, 0, 100, 100), rect(99, 0, 100, 100)), "a point of overlap is overlapping")
    check(!WorkScreen.overlaps(rect(0, 0, 100, 100), rect(300, 300, 5, 5)), "apart")
}

// A fake Mac: the displays, the record, and calls that can fail.
final class World {
    var screens: [S]
    var record: WorkScreen.Record?
    var plans: [WorkScreen.Plan] = []
    var restores = 0
    var resting: String?
    var recordSeenByApply: Bool?
    var failApply = false, failRestore = false, failStore = false, failClear = false
    let original: [S]
    init(_ screens: [S]) { self.screens = screens; original = screens }

    func keeper() -> WorkScreen {
        WorkScreen(
            readScreens: { _ in self.screens },
            applyPlan: { plan, v in
                self.plans.append(plan)
                self.recordSeenByApply = self.record != nil
                if self.failApply { return false }
                for i in self.screens.indices {
                    let key = self.screens[i].key
                    if plan.mirrors.contains(key) { self.screens[i].mirrors = v.key }
                    if let o = plan.origins.first(where: { $0.key == key }) { self.screens[i].frame.origin = CGPoint(x: o.x, y: o.y) }
                }
                return true
            },
            restore: { record in
                self.restores += 1
                if self.failRestore { return false }
                for p in record.placed {
                    guard let i = self.screens.firstIndex(where: { $0.key == p.key }) else { continue }
                    self.screens[i].mirrors = p.mirrors
                    self.screens[i].frame.origin = CGPoint(x: p.x, y: p.y)
                }
                return true
            },
            restoreResting: { record, key in
                self.restores += 1
                if self.failRestore { return false }
                for p in record?.placed ?? [] {
                    guard let i = self.screens.firstIndex(where: { $0.key == p.key }) else { continue }
                    self.screens[i].mirrors = p.mirrors
                    self.screens[i].frame.origin = CGPoint(x: p.x, y: p.y)
                }
                self.resting = key
                return true
            },
            loadRecord: { self.record },
            storeRecord: { r in
                if r == nil ? self.failClear : self.failStore { return false }
                self.record = r; return true
            })
    }
    var isOriginal: Bool { screens == original }
}

let user = [panel, S(key: "4k", frame: rect(1512, -200, 3840, 2160)), S(key: "portrait", frame: rect(-1440, -300, 1440, 2560))]

// A device that asked comes and goes.
do {
    let w = World(user); let k = w.keeper()
    check(k.apply(virtual: virtual) == .holding, "the first device takes the work screen")
    check(w.recordSeenByApply == true, "the record is written before any display moves")
    check(w.record == WorkScreen.record(of: user), "the record holds every display as it was")
    check(w.screens.first { $0.key == "panel" }?.mirrors == "ipad", "the panel mirrors the virtual display")
    check(k.apply(virtual: virtual) == .unchanged && w.plans.count == 1, "a repeat arranges nothing again")
    check(k.apply(virtual: nil) == .restored, "the last device puts the displays back")
    check(w.isOriginal && w.record == nil, "back as they were, record gone")
    check(k.apply(virtual: nil) == .unchanged && w.restores == 1, "a repeat of the restore does nothing")
}

// The last iPad has gone: the displays are back as the user had them, the virtual display mirroring the panel; an iPad later
// takes the work screen again and the arrangement recorded is the user's own.
do {
    let w = World(user); let k = w.keeper()
    _ = k.apply(virtual: virtual)
    check(k.rest(key: virtual.key) == .resting, "it rests")
    check(w.isOriginal && w.record == nil && w.resting == "ipad", "the user's arrangement is back and the record gone")
    check(k.rest(key: virtual.key) == .resting && w.isOriginal, "a repeat leaves it so")
    check(k.apply(virtual: virtual) == .holding && w.record == WorkScreen.record(of: user), "an iPad later takes it, the user's own arrangement recorded")
    w.failRestore = true
    check(k.rest(key: virtual.key) != .resting && w.record != nil, "a refused rest keeps the record")
    w.failRestore = false
    check(k.rest(key: virtual.key) == .resting && w.isOriginal, "and the next try puts them back")
    let launch = World(user)
    check(launch.keeper().rest(key: virtual.key) == .resting && launch.isOriginal && launch.resting == "ipad", "at launch, with nothing recorded, it only rests")
    let clear = World(user); _ = clear.keeper().apply(virtual: virtual); clear.failClear = true
    check(clear.keeper().rest(key: virtual.key) != .resting, "a record that stays is not a rest")
}

// A crash or a quit with the work screen on: the record survives, the next launch puts every display back.
do {
    let w = World(user); _ = w.keeper().apply(virtual: virtual)
    let after = w.keeper()                         // a new process over the same world
    check(after.apply(virtual: nil) == .restored && w.isOriginal && w.record == nil, "a restart restores the arrangement")
    check(w.restores == 1, "exactly one restore: \(w.restores)")
}

// A device reconnects before anything restored it (the same arrangement is still in force): holding, no second record.
do {
    let w = World(user); _ = w.keeper().apply(virtual: virtual)
    let recorded = w.record
    check(w.keeper().apply(virtual: virtual) == .unchanged && w.plans.count == 1 && w.record == recorded, "holding once")
}

// A record nothing changed for (the displays are where it says): it goes, and the work screen is made afresh.
do {
    let w = World(user); w.record = WorkScreen.record(of: user)
    check(w.keeper().apply(virtual: virtual) == .holding && w.plans.count == 1, "a stale record does not stop the work screen")
    let stale = World(user); stale.record = WorkScreen.record(of: user)
    check(stale.keeper().apply(virtual: nil) == .unchanged && stale.restores == 0 && stale.record == nil, "a stale record is cleared, nothing restored")
}

// Nothing to take over: nothing recorded, nothing moved.
do {
    let w = World([S(key: "4k", frame: rect(0, 0, 3840, 2160))]); let k = w.keeper()
    if case .unavailable = k.apply(virtual: virtual) {} else { check(false, "no built-in panel is unavailable") }
    check(w.record == nil && w.plans.isEmpty && w.isOriginal, "unavailable changes nothing")
}

// A record that will not take: no display moves.
do {
    let w = World(user); w.failStore = true
    if case .failed = w.keeper().apply(virtual: virtual) {} else { check(false, "a record that does not take is a failure") }
    check(w.plans.isEmpty && w.isOriginal, "no record, no change to the displays")
}

// The system refuses the arrangement: put back, record cleared; and when even that fails the record stays for the next try.
do {
    let w = World(user); w.failApply = true; let k = w.keeper()
    if case .failed = k.apply(virtual: virtual) {} else { check(false, "a refused arrangement is a failure") }
    check(w.record == nil && w.isOriginal && w.restores == 1, "refused: restored and the record cleared")
    let stuck = World(user); stuck.failApply = true; stuck.failRestore = true
    _ = stuck.keeper().apply(virtual: virtual)
    check(stuck.record != nil, "a failed restore keeps the record")
    stuck.failApply = false; stuck.failRestore = false
    check(stuck.keeper().apply(virtual: nil) == .unchanged && stuck.record == nil, "the next call clears a record nothing changed for")
}

// A restore that fails converges on the next call.
do {
    let w = World(user); let k = w.keeper(); _ = k.apply(virtual: virtual)
    w.failRestore = true
    if case .failed = k.apply(virtual: nil) {} else { check(false, "a restore that fails is a failure") }
    check(w.record != nil && !w.isOriginal, "the record is kept while the displays are not back")
    w.failRestore = false
    check(k.apply(virtual: nil) == .restored && w.isOriginal && w.record == nil, "the next call restores")
    w.failClear = false
}

// The record that will not clear: the displays are back, and the next call clears it without touching them.
do {
    let w = World(user); let k = w.keeper(); _ = k.apply(virtual: virtual)
    w.failClear = true
    if case .failed = k.apply(virtual: nil) {} else { check(false, "a record that stays is a failure") }
    check(w.isOriginal && w.record != nil, "back, record still there")
    w.failClear = false
    check(k.apply(virtual: nil) == .unchanged && w.restores == 1 && w.record == nil, "cleared, nothing restored twice")
}

// A monitor unplugged while the work screen was on is not an error: the others still go back.
do {
    let w = World(user); let k = w.keeper(); _ = k.apply(virtual: virtual)
    w.screens.removeAll { $0.key == "4k" }
    check(k.apply(virtual: nil) == .restored, "restores what is there")
    check(w.screens.map(\.key) == ["panel", "portrait"] && w.screens.first?.mirrors == nil && w.screens.first?.frame.origin == .zero, "panel back at the origin, alone")
    check(WorkScreen.misplaced(WorkScreen.record(of: user), now: w.screens).isEmpty, "nothing misplaced")
}

// The user's own monitors are only moved as the plan says: the left one is never touched.
do {
    let w = World(user); _ = w.keeper().apply(virtual: virtual)
    check(w.screens.first { $0.key == "portrait" } == user[2], "a monitor the plan does not move is not moved")
}

// The pointer when the work screen is made (pointerHome): left on another monitor, it comes to the work screen's middle;
// on it already, it stays. The left and top edges are the work screen's, the right and bottom ones the next display's.
do {
    let work = rect(0, 0, 1366, 1024)
    check(WorkScreen.pointerHome(pointer: CGPoint(x: -700, y: 300), screen: work) == CGPoint(x: 683, y: 512), "from the GX320 to the middle")
    check(WorkScreen.pointerHome(pointer: CGPoint(x: -3000, y: -900), screen: work) == CGPoint(x: 683, y: 512), "from the SAMSUNG to the middle")
    check(WorkScreen.pointerHome(pointer: CGPoint(x: 754.7, y: 407.4), screen: work) == nil, "on it already: stays")
    check(WorkScreen.pointerHome(pointer: CGPoint(x: 0, y: 0), screen: work) == nil, "its top-left corner is its own (hot corner)")
    check(WorkScreen.pointerHome(pointer: CGPoint(x: 1365.5, y: 1023.5), screen: work) == nil, "its last pixel is its own")
    check(WorkScreen.pointerHome(pointer: CGPoint(x: 1366, y: 500), screen: work) != nil, "the column past its right edge is not")
    check(WorkScreen.pointerHome(pointer: CGPoint(x: 500, y: 1024), screen: work) != nil, "the row past its bottom is not")
    check(WorkScreen.pointerHome(pointer: CGPoint(x: -0.25, y: 500), screen: work) != nil, "a quarter point left of it is not")
    check(WorkScreen.pointerHome(pointer: nil, screen: work) == nil, "an unread pointer is not moved")
    check(WorkScreen.pointerHome(pointer: CGPoint(x: -700, y: 300), screen: .null) == nil, "no screen: nothing")
    let off = rect(1512, -200, 1366, 1024)
    check(WorkScreen.pointerHome(pointer: CGPoint(x: 10, y: 10), screen: off) == CGPoint(x: 2195, y: 312), "a screen not at the origin: its own middle")
    check(WorkScreen.pointerHome(pointer: WorkScreen.pointerHome(pointer: CGPoint(x: -700, y: 300), screen: work), screen: work) == nil, "a repeat moves nothing")
}

print("work-screen: \(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
