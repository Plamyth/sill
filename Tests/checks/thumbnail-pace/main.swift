// ThumbnailPace (Sources/SillHost/ThumbnailPace.swift) on its own: which windows one catalog pass
// screenshots for thumbnails (2026-12-18: a burst of about 30 captures a pass made tccd refuse Sill and
// macOS show its Screen Recording alert).
//
//   Tests/checks/thumbnail-pace/run.sh
//
// Then 20,000 random passes against the rule's properties:
//   P1 never more than perPass windows, and none twice;
//   P2 only due windows: the streamed one, one never shot, one changed, or one unshot for staticInterval;
//   P3 as many as perPass whenever that many are due;
//   P4 the streamed window, when due, always first;
//   P5 a due window left out never ranks above one taken (never shot > changed > longest unshot).
import Foundation

var failures = 0, passes = 0
func check(_ ok: Bool, _ what: String) {
    if ok { passes += 1; print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
}
func eq<T: Equatable>(_ a: T, _ b: T, _ what: String) { check(a == b, "\(what): \(a)" + (a == b ? "" : " (want \(b))")) }

typealias P = ThumbnailPace
typealias W = P.Window
func w(_ id: UInt32, _ age: TimeInterval?, changed: Bool = false) -> W { W(id: id, age: age, changed: changed) }

eq(P.perPass, 4, "four captures a pass at most")
eq(P.staticInterval, 6, "a static window every 6 s")

// The 2026-12-18 case: 30 windows, none shot yet (a device just connected).
let fresh = (1...30).map { w(UInt32($0), nil) }
eq(P.pick(fresh, active: nil), [1, 2, 3, 4], "30 new windows: the first four in the catalog's order")
eq(P.pick(fresh, active: 17), [17, 1, 2, 3], "30 new windows, 17 streamed: 17 first")

// Every window shot 2 s ago, nothing changed: nothing due but the streamed one.
let recent = (1...30).map { w(UInt32($0), 2) }
eq(P.pick(recent, active: nil), [], "all shot 2 s ago: none")
eq(P.pick(recent, active: 9), [9], "all shot 2 s ago, 9 streamed: 9 alone")
eq(P.pick(recent, active: 99), [], "the streamed window not in the list: none")

// The static interval's edge.
eq(P.pick([w(1, 5.999), w(2, 6), w(3, 6.001)], active: nil), [3, 2], "5.999 s not due, 6 s due; the longer unshot first")
eq(P.pick([w(1, 0, changed: true)], active: nil), [1], "a changed window due at once")
eq(P.pick([w(1, 0, changed: false)], active: nil), [], "an unchanged window shot just now not due")

// The order: streamed, never shot, changed, longest unshot; the catalog's order among equals.
let mixed = [w(1, 30), w(2, 7), w(3, 1, changed: true), w(4, nil), w(5, 60), w(6, 2), w(7, nil), w(8, 1, changed: true)]
eq(P.pick(mixed, active: 6), [6, 4, 7, 3], "streamed, then the never shot")
eq(P.pick(mixed, active: nil), [4, 7, 3, 8], "never shot, then changed")
eq(P.pick(mixed.filter { $0.age != nil && !$0.changed }, active: nil), [5, 1, 2], "static ones: the longest unshot first")
eq(P.pick([w(1, 10), w(2, 10), w(3, 10)], active: nil), [1, 2, 3], "equal ages: the catalog's order")
eq(P.pick([w(1, 10, changed: true), w(2, nil)], active: nil), [2, 1], "never shot before changed")
eq(P.pick([w(1, 100), w(2, 0.5, changed: true)], active: nil), [2, 1], "changed before static")
eq(P.pick([w(1, nil), w(2, 1)], active: 2), [2, 1], "the streamed window first even when shot just now")
eq(P.pick([], active: 3), [], "no windows: none")

// 20,000 random passes.
var rng = SystemRandomNumberGenerator()
func rank(_ x: W, _ active: UInt32?) -> Int { x.id == active ? 0 : x.age == nil ? 1 : x.changed ? 2 : 3 }
func due(_ x: W, _ active: UInt32?) -> Bool { x.id == active || x.changed || (x.age ?? .infinity) >= P.staticInterval }
var bad = [String: Int]()
for _ in 0..<20_000 {
    let n = Int.random(in: 0...40, using: &rng)
    let ws = (0..<n).map { i -> W in
        let age: TimeInterval? = Bool.random(using: &rng) && Int.random(in: 0...3, using: &rng) == 0 ? nil : Double(Int.random(in: 0...20, using: &rng)) / 2
        return W(id: UInt32(i + 1), age: age, changed: Int.random(in: 0...4, using: &rng) == 0)
    }
    let active: UInt32? = Bool.random(using: &rng) ? UInt32.random(in: 1...45, using: &rng) : nil
    let got = P.pick(ws, active: active)
    let byID = Dictionary(uniqueKeysWithValues: ws.map { ($0.id, $0) })
    let picked = got.compactMap { byID[$0] }
    let dueAll = ws.filter { due($0, active) }
    if got.count > P.perPass || Set(got).count != got.count || picked.count != got.count { bad["P1", default: 0] += 1 }
    if !picked.allSatisfy({ due($0, active) }) { bad["P2", default: 0] += 1 }
    if got.count != min(P.perPass, dueAll.count) { bad["P3", default: 0] += 1 }
    if let a = active, byID[a] != nil, got.first != a { bad["P4", default: 0] += 1 }
    let left = dueAll.filter { !got.contains($0.id) }
    for l in left {
        for p in picked {
            let (rl, rp) = (rank(l, active), rank(p, active))
            if rl < rp || (rl == 3 && rp == 3 && l.age! > p.age!) { bad["P5", default: 0] += 1 }
        }
    }
}
for p in ["P1", "P2", "P3", "P4", "P5"] { check(bad[p] == nil, "20,000 random passes: \(p)" + (bad[p].map { " broken \($0) times" } ?? "")) }

print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
