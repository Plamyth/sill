import CoreGraphics
import Foundation

// WorkScreenGrace: the work screen waits for its iPad after the last one leaves, and a model of an ExtendedDesktop's
// display life (kept, reused, rebuilt, expired) counts the display changes a quick reconnect makes.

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

// The grace ends.
check(WorkScreenGrace.expires(stillKept: true, keptToken: 7, generation: 7), "no iPad came back: the displays go back")
check(!WorkScreenGrace.expires(stillKept: false, keptToken: 7, generation: 7), "taken back: nothing")
check(!WorkScreenGrace.expires(stillKept: true, keptToken: 7, generation: 8), "a later display is not the one this grace kept")
check(WorkScreenGrace.seconds >= 30 && WorkScreenGrace.seconds <= 300, "a grace of a minute or so: \(WorkScreenGrace.seconds)")

// A model of the display's life: count the display changes (make, work, restore) per scenario.
struct Life {
    var generation: UInt64 = 0
    var ready = false, work = false
    var keptAt: UInt64?
    var size: CGSize?
    var changes = 0
    mutating func connect(_ s: CGSize, work wants: Bool) {
        if keptAt != nil, let k = size {
            if WorkScreenGrace.onReturn(kept: k, asked: s, askedWork: wants) == .reuse { keptAt = nil; return }
            retire()
        }
        generation += 1; ready = true; size = s; changes += 1           // made
        if wants { work = true; changes += 1 }                           // the arrangement
    }
    mutating func leave() {
        if WorkScreenGrace.onLastLeave(ready: ready, holdsWork: work) == .keep { keptAt = generation; return }
        retire()
    }
    mutating func tick(firedFor token: UInt64) {
        if WorkScreenGrace.expires(stillKept: keptAt != nil, keptToken: token, generation: generation) { retire() }
    }
    mutating func retire() {
        if work { changes += 1 }                                         // restored
        generation += 1; ready = false; work = false; keptAt = nil; size = nil
    }
}

do {
    var l = Life(); l.connect(ipad, work: true); let before = l.changes
    l.leave(); let token = l.generation; l.connect(ipad, work: true)
    check(l.changes == before, "a reconnect within the grace changes no display: \(l.changes - before)")
    l.tick(firedFor: token)
    check(l.ready && l.work, "the old grace's timer does not take the work screen from the iPad that came back")
}
do {
    var l = Life(); l.connect(ipad, work: true); l.leave(); let token = l.generation
    l.tick(firedFor: token)
    check(!l.ready && !l.work, "no reconnect: the displays go back at the grace's end")
    check(l.changes == 3, "made, arranged, restored: \(l.changes)")
}
do {
    var l = Life(); l.connect(ipad, work: false); l.leave()
    check(!l.ready && l.keptAt == nil, "an extra display is not kept")
}
do {
    var l = Life(); l.connect(ipad, work: true); l.leave(); let token = l.generation
    l.connect(CGSize(width: 1180, height: 820), work: true)
    check(l.size == CGSize(width: 1180, height: 820) && l.changes == 5, "another size: restored and made again: \(l.changes)")
    l.tick(firedFor: token)
    check(l.ready, "the first grace's timer does not end the new display")
}

print("work-screen-grace: \(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
