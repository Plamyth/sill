// ThumbnailPace (Sources/SillHost/ThumbnailPace.swift) on its own: which window, if any, one catalog pass screenshots for
// its thumbnail (2026-12-18 and 2026-12-25: every capture has macOS check Sill's Screen Recording, and some are refused
// with an alert).
//
//   Tests/checks/thumbnail-pace/run.sh
//
// Then an hour of 2 s passes over 17 windows, as the catalog keeps the stamps: how many captures it takes.
import Foundation

var failures = 0, passes = 0
func eq<T: Equatable>(_ a: T, _ b: T, _ what: String) {
    if a == b { passes += 1; print("ok   \(what): \(a)") } else { failures += 1; print("FAIL \(what): \(a) (want \(b))") }
}
typealias W = ThumbnailPace.Window
func w(_ id: UInt32, _ age: TimeInterval?, changed: Bool = false) -> W { W(id: id, age: age, changed: changed) }
func pick(_ ws: [W], active: UInt32? = nil, sinceLast: TimeInterval? = 1000) -> UInt32? { ThumbnailPace.pick(ws, active: active, sinceLast: sinceLast) }

eq(pick([]), nil, "no windows")
eq(pick([w(1, 5), w(2, nil), w(3, nil)], sinceLast: 0), 2, "a window never shot, at once, in the catalog's order")
eq(pick([w(1, 5000, changed: true), w(2, nil)], active: 1), 2, "never shot before any other")
eq(pick([w(1, nil)], sinceLast: nil), 1, "the first capture of all")
eq(pick([w(1, 599.9)]), nil, "unchanged: not before 10 min")
eq(pick([w(1, 600)]), 1, "unchanged: at 10 min")
eq(pick([w(1, 59.9, changed: true)]), nil, "changed: not before a minute")
eq(pick([w(1, 60, changed: true)]), 1, "changed: at a minute")
eq(pick([w(1, 59.9)], active: 1), nil, "streamed: not before a minute")
eq(pick([w(1, 60)], active: 1), 1, "streamed: at a minute")
eq(pick([w(1, 60)], active: 9), nil, "another window streamed")
eq(pick([w(1, 5000)], sinceLast: 9.9), nil, "10 s between two that have a thumbnail")
eq(pick([w(1, 5000)], sinceLast: 10), 1, "and at 10 s")
eq(pick([w(1, 610), w(2, 90, changed: true), w(3, 700)]), 3, "the longest past due first")
eq(pick([w(1, 610), w(2, 90, changed: true), w(3, 605)]), 2, "a changed one by its own minute")
eq(ThumbnailPace.failedRest, 60, "a minute's rest after a failure")
eq(ThumbnailPace.refusedRest, 600, "ten after a refusal")
eq(ThumbnailPace.connectRest, 10, "10 s after a device connected")

/// Captures in the first minute, and in the hour after it. `changing`: windows whose title changes all the time.
func hour(windows n: Int, changing: Int, active: UInt32?) -> (Int, Int) {
    var shot: [UInt32: Double] = [:], last: Double?, first = 0, rest = 0
    for t in stride(from: 0.0, to: 3660, by: 2) {
        let ws = (1...UInt32(n)).map { id in w(id, shot[id].map { t - $0 }, changed: Int(id) <= changing) }
        guard let id = ThumbnailPace.pick(ws, active: active, sinceLast: last.map { t - $0 }) else { continue }
        shot[id] = t; last = t
        if t < 60 { first += 1 } else { rest += 1 }
    }
    return (first, rest)
}
let quiet = hour(windows: 17, changing: 0, active: 5)
eq(quiet.0, 17, "17 windows: each once in the first minute")
eq(quiet.1 <= 170, true, "then under 3 a minute (\(quiet.1) in an hour)")
let busy = hour(windows: 17, changing: 17, active: 5)
eq(busy.1 <= 360, true, "every title changing: 6 a minute at most (\(busy.1) in an hour)")

print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
