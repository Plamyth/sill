import CoreGraphics
import Foundation

// WorkScreenGrace: the work screen stands before and after its iPads, and a model of an ExtendedDesktop's display life
// (stood up, kept, reused, rebuilt) counts the display changes a connect makes.

var failures = 0, checks = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL (line \(line)): \(what())") }
}

let ipad = CGSize(width: 1366, height: 1024)

// The last iPad leaves.
check(WorkScreenGrace.onLastLeave(ready: true, holdsWork: true) == .keep, "a ready work screen is kept")
check(WorkScreenGrace.onLastLeave(ready: true, holdsWork: false) == .retire, "an extra display goes at once, as before")
check(WorkScreenGrace.onLastLeave(ready: false, holdsWork: true) == .retire, "one still being made goes at once")
check(WorkScreenGrace.onLastLeave(ready: false, holdsWork: false) == .retire, "nothing ready, nothing kept")

// An iPad comes back.
check(WorkScreenGrace.onReturn(kept: ipad, asked: ipad, askedWork: true) == .reuse, "the same iPad takes it as it was")
check(WorkScreenGrace.onReturn(kept: ipad, asked: CGSize(width: 1024, height: 1366), askedWork: true) == .rebuild, "turned: rebuilt")
check(WorkScreenGrace.onReturn(kept: ipad, asked: CGSize(width: 1180, height: 820), askedWork: true) == .rebuild, "another iPad: rebuilt")
check(WorkScreenGrace.onReturn(kept: ipad, asked: ipad, askedWork: false) == .rebuild, "an iPad that does not want the work screen gets the displays back")

// The work screen stands with no device.
check(WorkScreenGrace.place(workDevices: true, anyDevice: true) == .work, "an iPad that asked: the work screen")
check(WorkScreenGrace.place(workDevices: false, anyDevice: true) == .extra, "a device that did not ask: an extra screen, as before")
check(WorkScreenGrace.place(workDevices: false, anyDevice: false) == .rest, "no device: the Mac has its own screen")
check(WorkScreenGrace.restAfter >= .seconds(2) && WorkScreenGrace.restAfter <= .seconds(10), "past a dropped connection's reconnect, soon for the person at the Mac")
check(WorkScreenGrace.standsAgain(anyDevice: false, tries: 0), "taken away with no device: made again")
check(!WorkScreenGrace.standsAgain(anyDevice: true, tries: 0), "a device on it: it fails as before")
check(!WorkScreenGrace.standsAgain(anyDevice: false, tries: WorkScreenGrace.standAgainLimit), "not again and again")
check(WorkScreenGrace.standAgainLimit >= 1 && WorkScreenGrace.standAgainLimit <= 5, "a few tries: \(WorkScreenGrace.standAgainLimit)")

// The size kept across launches.
check(WorkScreenGrace.remembered(WorkScreenGrace.record(ipad)) == ipad, "the size reads back: \(WorkScreenGrace.record(ipad))")
check(WorkScreenGrace.remembered(nil) == nil && WorkScreenGrace.remembered("") == nil, "nothing kept: nothing stands")
check(WorkScreenGrace.remembered("4000x1024") == nil && WorkScreenGrace.remembered("1366x100") == nil, "a size no iPad asks: nothing")
check(WorkScreenGrace.remembered("1366x1024x2") == nil && WorkScreenGrace.remembered("axb") == nil, "not a size: nothing")
check(WorkScreenGrace.remembered("2048x2048") == CGSize(width: 2048, height: 2048) && WorkScreenGrace.remembered("320x240") != nil, "the bounds are in")

// A model of the display's life: count the display changes (make, work, rest, restore) per scenario. `rest` is `restAfter`
// passing with no device.
struct Life {
    var ready = false, work = false, kept = false, made = 0
    var size: CGSize?
    var changes = 0
    mutating func standUp(_ s: CGSize) {
        guard !ready else { return }
        ready = true; size = s; changes += 1; made += 1
        kept = true
        if WorkScreenGrace.place(workDevices: false, anyDevice: false) == .work { work = true }
    }
    mutating func connect(_ s: CGSize, work wants: Bool) {
        if kept, let k = size {
            if WorkScreenGrace.onReturn(kept: k, asked: s, askedWork: wants) == .reuse {
                kept = false
                if !work { work = true; changes += 1 }                               // turned back from its rest
                return
            }
            retire()
        }
        ready = true; size = s; changes += 1; made += 1                              // made
        if WorkScreenGrace.place(workDevices: wants, anyDevice: true) == .work { work = true; changes += 1 }   // arranged
    }
    mutating func leave() {
        if WorkScreenGrace.onLastLeave(ready: ready, holdsWork: work) == .keep { kept = true; return }
        let s = size
        retire()
        if let s { standUp(s) }
    }
    mutating func rest() {
        guard kept, work, WorkScreenGrace.place(workDevices: false, anyDevice: false) == .rest else { return }
        work = false; changes += 1
    }
    mutating func retire() {
        if work { changes += 1 }                                                     // restored
        ready = false; work = false; kept = false; size = nil
    }
}

do {
    var l = Life(); l.standUp(ipad); let before = l.changes
    l.connect(ipad, work: true)
    check(!Life().work && l.changes == before + 1 && l.made == 1 && l.work, "the first iPad after launch turns the standing display, none is made: \(l.changes - before) changes")
}
do {
    var l = Life(); l.connect(ipad, work: true); l.leave(); let before = l.changes
    l.connect(ipad, work: true)
    check(l.changes == before && l.ready && l.work, "a reconnect at once changes no display: \(l.changes - before)")
    l.leave(); l.rest(); l.rest()
    check(l.changes == before + 1 && l.ready && !l.work && l.kept, "gone longer: the Mac has its own screen back, once")
    l.connect(ipad, work: true)
    check(l.changes == before + 2 && l.made == 1 && l.work, "a reconnect much later turns the same display")
}
do {
    var l = Life(); l.connect(ipad, work: true); l.leave()
    check(l.ready && l.work && l.kept, "just after the iPad leaves nothing has changed")
}
do {
    var l = Life(); l.standUp(ipad); l.connect(ipad, work: false); l.leave()
    check(l.ready && !l.work && l.kept, "after an extra display it stands again, resting")
}
do {
    var l = Life(); l.standUp(ipad)
    l.connect(CGSize(width: 1180, height: 820), work: true)
    check(l.size == CGSize(width: 1180, height: 820) && l.changes == 3, "another size: made again: \(l.changes)")
}

print("work-screen-grace: \(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
