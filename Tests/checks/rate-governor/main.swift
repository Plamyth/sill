// H8 (docs/ccr-ipad-mac-parity-plan.md): Sources/SillHost/RateGovernor.swift on its own, by build.sh:
//
//   Tests/checks/rate-governor/build.sh . .build/checks/rate-governor/check && .build/checks/rate-governor/check
//
// What it checks: the encoder's running bitrate under the user's quality, one device's link at a time,
// then across devices; the numbers are the stream's bits a second (Extreme at 120 fps is 300 Mbps).
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
var failures = 0
func check(_ ok: Bool, _ what: String) {
    print("\(ok ? "ok" : "FAIL") \(what)")
    if !ok { failures += 1 }
}
func eq<T: Equatable>(_ a: T, _ b: T, _ what: String) { check(a == b, "\(what): \(a)" + (a == b ? "" : " (want \(b))")) }

typealias S = RateGovernor.Second
let cap = 300_000_000
/// A clean second, a short one (frames withheld) with and without a measure, a dead one, one frame
/// withheld (not short), and a second with only a frame age.
let clean = S(short: false, withheld: 0, dead: false, carriedKbps: nil, frameAgeMs: nil)
func short(_ carried: Int?) -> S { S(short: true, withheld: 30, dead: false, carriedKbps: carried, frameAgeMs: nil) }
let dead = S(short: false, withheld: 0, dead: true, carriedKbps: nil, frameAgeMs: nil)
let oneDrop = S(short: false, withheld: 1, dead: false, carriedKbps: nil, frameAgeMs: nil)
func aged(_ ms: Int) -> S { S(short: false, withheld: 0, dead: false, carriedKbps: nil, frameAgeMs: ms) }

func run(_ seconds: [S], from start: Int = Int.max, cap: Int = cap) -> RateGovernor {
    var g = RateGovernor(start: start)
    for s in seconds { g.close(s, cap: cap) }
    return g
}
func repeated(_ s: S, _ n: Int) -> [S] { Array(repeating: s, count: n) }

var plans: [RateGovernor.Plan] = []
var tablet = RateGovernor.Tablet(cap: 150_000_000, fps: 60, start: 8_000_000) { plans.append($0) }
var other = RateGovernor.Tablet(cap: 4_000_000, fps: 60, start: 8_000_000) { _ in }
tablet.start()
tablet.close(short(3200))
tablet.close(short(3200))
eq(plans.map(\.bitrate), [8_000_000, 2_240_000], "isolated tablet encoder takes its measured link budget")
eq(other.plan.bitrate, 4_000_000, "other tablet stays under its own cap")
for _ in 0..<5 { tablet.close(clean) }
eq(plans.last?.bitrate, 3_360_000, "a recovered link starts sharpening again")
check(plans.allSatisfy { $0.fps == 60 }, "tablet touch keeps its frame rate")

// MARK: One device

eq(run([clean]).target, cap, "a first device starts at the cap")
eq(run([clean], from: 40_000_000).target, 40_000_000, "a joining device starts at the running target")

// Cut: two congested seconds in a row, to 70 % of what the link carried.
eq(run([short(20_000)]).target, cap, "one short second never cuts (a keyframe on a slow link)")
eq(run([short(20_000), short(20_000)]).target, 14_000_000, "two short seconds cut to 70 % of the carried 20 Mbps")
eq(run([short(nil), short(nil)]).target, 150_000_000, "without a measure a cut halves")
eq(run([short(1_000_000), short(1_000_000)]).target, 255_000_000, "a link that carried more still loses 15 %")
eq(run([short(300), short(300)]).target, 1_000_000, "the 0.3 Mbps link of 2026-12-17: the 1 Mbps floor")
eq(run([dead, dead]).target, 150_000_000, "two dead seconds cut")
eq(run([oneDrop, clean, oneDrop, clean, oneDrop]).target, cap, "a frame withheld now and then never cuts")
eq(run([oneDrop, oneDrop]).target, cap, "two seconds with a drop: the first is noise, so no cut yet")
eq(run([oneDrop, oneDrop, oneDrop]).target, cap / 2, "a frame withheld 3 seconds running cuts (2 congested seconds after the first)")
eq(run([short(20_000), clean, short(20_000)]).target, cap, "short, clean, short: no cut")
eq(run([short(20_000), short(20_000), short(20_000)]).target, 14_000_000, "a third short second after a cut waits for a fourth")
eq(run(repeated(short(nil), 4)).target, 75_000_000, "four short seconds without a measure: two cuts")
eq(run([short(2_000), short(2_000)], cap: 800_000).target, 800_000, "a cap under the floor is its own floor")

// Frame age: relative to the device's best, so a clock offset never counts.
eq(run([aged(45), aged(600), aged(600)]).target, cap / 2, "45 ms then 600 ms twice (2026-12-17's 493–593): a cut")
eq(run([aged(45), aged(200), aged(200)]).target, cap, "200 ms over a best of 45 is no cut")
eq(run(repeated(aged(900), 10)).target, cap, "a steady 900 ms (a clock offset) never cuts")
eq(run([aged(900), aged(1_160), aged(1_160)]).target, cap / 2, "…but 260 ms over that offset does")

// Climb: 5 clean seconds, ×1.5, never past the cap.
let low = run([short(20_000), short(20_000)])
var g = low
for _ in 0..<4 { g.close(clean, cap: cap) }
eq(g.target, 14_000_000, "4 clean seconds after a cut: no climb yet")
g.close(clean, cap: cap)
eq(g.target, 21_000_000, "the 5th: ×1.5")
var climbs = 1, seconds = 5
while g.target < cap && seconds < 600 {
    let was = g.target
    g.close(clean, cap: cap); seconds += 1
    if g.target != was { climbs += 1; check(g.target <= cap && g.target > was, "climb \(climbs) to \(g.target) is up and within the cap") }
}
eq(g.target, cap, "a clean link climbs back to the cap")
check(seconds <= 60, "from 14 Mbps to the cap in at most 60 s: \(seconds) s")
for _ in 0..<30 { g.close(clean, cap: cap) }
eq(g.target, cap, "never past the cap")
var held = low
for s in [clean, clean, oneDrop, clean, clean, clean, clean] { held.close(s, cap: cap) }
eq(held.target, 14_000_000, "a withheld frame restarts the clean run")
held.close(clean, cap: cap)
eq(held.target, 21_000_000, "…5 clean seconds after it, the climb")
var late = low
for s in [aged(45), aged(45), aged(250), aged(45), aged(45), aged(45), aged(45)] { late.close(s, cap: cap) }
eq(late.target, 14_000_000, "a second 205 ms late restarts the clean run, without a cut")

// No sawing on a wavering link.
var waver = run([], from: 40_000_000)
for i in 0..<300 { waver.close(i % 2 == 0 ? short(50_000) : clean, cap: cap) }
eq(waver.target, 40_000_000, "300 s of short and clean in turn at 40 Mbps: neither cut nor climbed")
var wv = run([clean], from: 40_000_000)
var changes = 0
for i in 0..<300 {
    let was = wv.target
    wv.close(i % 2 == 0 ? short(50_000) : clean, cap: cap)
    if wv.target != was { changes += 1 }
}
eq(changes, 0, "…and nothing moves")
// Climb, relapse at once, climb...: the wait doubles to 60 s.
var saw = run([short(20_000), short(20_000)])
var waits: [Int] = []
var cleanSince = 0
for _ in 0..<400 {
    let was = saw.target
    saw.close(clean, cap: cap); cleanSince += 1
    if saw.target > was {
        waits.append(cleanSince); cleanSince = 0
        saw.close(short(20_000), cap: cap); saw.close(short(20_000), cap: cap)
    }
}
eq(Array(waits.prefix(6)), [5, 10, 20, 40, 60, 60], "a climb that relapses at once doubles the wait")
eq(saw.cleanNeeded, 60, "…up to 60 s")
var forgiven = saw
for _ in 0..<60 { forgiven.close(clean, cap: cap) }
check(forgiven.target > saw.target, "60 clean seconds climb once more")
for _ in 0..<61 { forgiven.close(clean, cap: cap) }
eq(forgiven.cleanNeeded, 5, "60 steady seconds after a climb forgive the wait back to 5 s")

// The cap: the user's quality.
var atCap = run([clean])
atCap.close(clean, cap: 160_000_000)
eq(atCap.target, 160_000_000, "a lower cap clamps a target at the cap")
atCap.close(clean, cap: cap)
eq(atCap.target, cap, "a target at the cap follows a higher one at once (the user picked more)")
var below = run([short(20_000), short(20_000)])
below.close(clean, cap: 160_000_000)
eq(below.target, 14_000_000, "a target held below the cap stays when the cap moves")
below.close(clean, cap: 8_000_000)
eq(below.target, 8_000_000, "…and is clamped by a cap under it")
below.close(clean, cap: cap)
eq(below.target, cap, "…then, at that cap, follows the next one")

// Retina: the governor holds a bitrate and nothing of the picture's size.
let fields = Mirror(reflecting: RateGovernor(start: cap)).children.compactMap(\.label).map { $0.lowercased() }
check(!fields.contains { $0.contains("scale") || $0.contains("width") || $0.contains("height") || $0.contains("resolution") },
      "no resolution in the governor: \(fields)")
typealias P = RateGovernor.Plan
eq(RateGovernor.line(from: P(fps: 120, bitrate: 300_000_000), to: P(fps: 30, bitrate: 75_000_000), cap: 300_000_000),
   "Encoder 120 fps at 300 Mbps → 30 fps at 75 Mbps, of 300 (a link carries less); resolution kept.", "the cut's line")
eq(RateGovernor.line(from: P(fps: 30, bitrate: 75_000_000), to: P(fps: 60, bitrate: 150_000_000), cap: 300_000_000),
   "Encoder 30 fps at 75 Mbps → 60 fps at 150 Mbps, of 300 (the link keeps up); resolution kept.", "the climb's line")
eq(RateGovernor.mbps(1_500_000), "1.5", "1.5 Mbps")

// MARK: The picture first (prioritizeSpeed off, the default): the frame rate goes before the bits

func plan(_ t: Int, fps: Int = 120, speed: Bool = false) -> P { RateGovernor.plan(target: t, cap: cap, fps: fps, prioritizeSpeed: speed) }
let full = Double(cap) / 120     // each frame's share at Extreme, 120 fps: 2.5 Mb
func perFrame(_ p: P) -> Double { Double(p.bitrate) / Double(p.fps) }
eq(plan(cap), P(fps: 120, bitrate: cap), "the cap: the stream's own rate")
eq(plan(299_000_000), P(fps: 60, bitrate: 150_000_000), "just under it: 60 fps, every frame its full share")
eq(plan(100_000_000), P(fps: 30, bitrate: 75_000_000), "100 Mbps: 30 fps at 75")
eq(plan(60_000_000), P(fps: 20, bitrate: 50_000_000), "60 Mbps: 20 fps at 50")
eq(plan(14_000_000), P(fps: 20, bitrate: 14_000_000), "under 20 fps' share: 20 fps, and only now fewer bits a frame")
eq(plan(1_000_000), P(fps: 20, bitrate: 1_000_000), "the floor: 20 fps")
for t in stride(from: 50_000_000, through: cap, by: 7_000_000) {
    let p = plan(t)
    check(abs(perFrame(p) - full) < 1 && p.bitrate <= t, "\(t / 1_000_000) Mbps: \(p.fps) fps, a frame's share kept, within the budget")
}
eq(RateGovernor.plan(target: 40_000_000, cap: 150_000_000, fps: 60, prioritizeSpeed: false), P(fps: 20, bitrate: 40_000_000),
   "at 60 fps the ladder is 60, 30, 20")
eq(RateGovernor.plan(target: 100_000_000, cap: 150_000_000, fps: 60, prioritizeSpeed: false), P(fps: 30, bitrate: 75_000_000),
   "…100 of 150 Mbps at 60 fps: 30 fps")
eq(RateGovernor.plan(target: 10_000_000, cap: 20_000_000, fps: 24, prioritizeSpeed: false), P(fps: 20, bitrate: 10_000_000),
   "a 24 fps stream steps to 20 only")
check(!RateGovernor.perFrameShort(plan(100_000_000), cap: cap, fps: 120), "30 fps at its share is not short a frame")
check(RateGovernor.perFrameShort(plan(14_000_000), cap: cap, fps: 120), "20 fps at 14 Mbps is")
// Speed first (prioritizeSpeed on): the rate stays and the bits go, as before.
eq(plan(100_000_000, speed: true), P(fps: 120, bitrate: 100_000_000), "speed first: 120 fps at 100 Mbps")
check(RateGovernor.perFrameShort(plan(100_000_000, speed: true), cap: cap, fps: 120), "…every frame short")

// A congested link, end to end: the rate falls first; a recovering one raises the rate to 60 and
// then the bits, and never the bits a frame gets before the rate is back.
var link = RateGovernor(start: Int.max)
link.close(clean, cap: cap)
link.close(short(220_000), cap: cap); link.close(short(220_000), cap: cap)   // carried 220 Mbps, 70 %: 154
eq(plan(link.target), P(fps: 60, bitrate: 150_000_000), "a 220 Mbps link: 60 fps first, each frame as sharp")
link.close(short(60_000), cap: cap); link.close(short(60_000), cap: cap)     // carried 60 Mbps
eq(plan(link.target), P(fps: 20, bitrate: 42_000_000), "a 60 Mbps link: down the ladder to 20 before a frame loses bits")
var path: [P] = [plan(link.target)]
for _ in 0..<200 {
    link.close(clean, cap: cap)
    let p = plan(link.target)
    if p != path.last { path.append(p) }
}
let rates = path.map(\.fps).reduce(into: [Int]()) { if $0.last != $1 { $0.append($1) } }
eq(rates, [20, 30, 60, 120], "recovery: 20 → 30 → 60 → 120 fps")
check(path.filter { $0.fps > 20 }.allSatisfy { abs(perFrame($0) - full) < 1 }, "…above 20 fps every step keeps a frame's full share")
check(zip(path, path.dropFirst()).allSatisfy { $0.fps <= $1.fps && $0.bitrate <= $1.bitrate }, "…each step up, never down")
eq(path.last, P(fps: 120, bitrate: cap), "…to the cap")

// MARK: A still picture converges to the top quality

var still = RateGovernor.StillRefine()
var passes = 0
for tick in 0..<100 { if still.due(now: Double(tick) * 0.5, lastRepaint: 0, short: true) { passes += 1 } }
eq(passes, RateGovernor.StillRefine.passes, "a still picture on a short link: 20 passes, then the picture is left alone")
var none = RateGovernor.StillRefine()
check(!(0..<40).contains { none.due(now: Double($0) * 0.5, lastRepaint: 0, short: false) }, "frames at their full share: no pass")
var moving = RateGovernor.StillRefine()
check(!(0..<40).contains { moving.due(now: Double($0) * 0.5, lastRepaint: Double($0) * 0.5 - 0.1, short: true) },
      "a picture that keeps repainting: no pass")
var again = RateGovernor.StillRefine()
for tick in 0..<100 { _ = again.due(now: Double(tick) * 0.5, lastRepaint: 0, short: true) }
again.repainted()
check(again.due(now: 60, lastRepaint: 59, short: true), "a new picture gets its own passes")
var spaced = RateGovernor.StillRefine()
check(spaced.due(now: 1, lastRepaint: 0, short: true) && !spaced.due(now: 1.2, lastRepaint: 0, short: true), "passes 0.5 s apart")
// At the 1 Mbps floor, 20 passes half a second apart hand VideoToolbox's time-based rate control
// 10 s of bits for the one picture: 1.25 MB, a Retina keyframe at the top quality.
eq(Double(RateGovernor.StillRefine.passes) * RateGovernor.StillRefine.every * Double(RateGovernor.floor) / 8, 1_250_000,
   "20 passes at the floor: 1.25 MB for the still picture")

// MARK: Across devices

eq(RateGovernor.encoderTarget([14_000_000, cap], cap: cap), cap, "a device on a bad link never lowers another's picture")
eq(RateGovernor.encoderTarget([14_000_000, 21_000_000], cap: cap), 21_000_000, "two bad links: the better one")
eq(RateGovernor.encoderTarget([], cap: cap), cap, "no device: the cap")
eq(RateGovernor.encoderTarget([400_000_000], cap: cap), cap, "never past the cap")

// MARK: A remote device's queue, sized to the stream (pacing)

typealias Q = RateGovernor.Pacing
let extreme = P(fps: 120, bitrate: cap)
eq(RateGovernor.pacing(P(fps: 60, bitrate: 4_000_000), carriedKbps: nil), RateGovernor.pacingFloor, "Low at 60 fps: the old 256, 128 and 512 KB")
eq(RateGovernor.pacingFloor, Q(backlog: 262_144, slack: 131_072, hold: 524_288), "the floor is the old fixed sizes")
let top = RateGovernor.pacing(extreme, carriedKbps: nil)
eq(top, Q(backlog: 625_000, slack: 312_500, hold: 9_375_000), "Extreme at 120 fps: 2 frames, 1 frame, a quarter second")
check(top.backlog > 262_144, "…the backlog holds more than one Extreme frame, which the old 256 KB did not")
eq(RateGovernor.pacing(P(fps: 20, bitrate: 50_000_000), carriedKbps: nil).backlog, 625_000, "20 fps at 50 Mbps: the same frame's share, 2 frames")
let measured = RateGovernor.pacing(extreme, carriedKbps: 20_000)
eq(measured, Q(backlog: 262_144, slack: 312_500, hold: 625_000), "a link measured at 20 Mbps: 100 ms of it (floored), 250 ms behind a keyframe")
check(RateGovernor.pacing(extreme, carriedKbps: 1_000_000).backlog == 625_000, "a measure above the stream never widens it")
for (b, f) in [(4_000_000, 20), (40_000_000, 60), (cap, 120), (150_000_000, 60)] {
    let q = RateGovernor.pacing(P(fps: f, bitrate: b), carriedKbps: nil)
    check(q.backlog >= RateGovernor.pacingFloor.backlog && q.slack >= RateGovernor.pacingFloor.slack && q.hold >= RateGovernor.pacingFloor.hold,
          "\(b / 1_000_000) Mbps at \(f) fps: never under the floor")
    let delay = Double(q.backlog) / (Double(b) / 8)
    check(q.backlog == RateGovernor.pacingFloor.backlog || delay <= 2.0 / Double(f) + 0.0001,
          "\(b / 1_000_000) Mbps at \(f) fps: a link that keeps up waits at most 2 frames (\(Int(delay * 1000)) ms)")
}

/// One remote device's queue at 1 ms steps: the encoder hands it frames of `plan`, the link takes
/// `linkBps`, and a frame that would pass the backlog is withheld (paceRemote's rule, deltas only).
/// Each second is closed into the governor, as the sweep does, with the carried rate measured once
/// the link set the pace. Returns the seconds' withheld counts and the plan after each.
func simulate(seconds: Int, linkBps: Double, pacingOf: (P, Int?) -> Q) -> (withheld: [Int], plans: [P]) {
    var gov = RateGovernor(start: Int.max)
    var pending = 0.0, sinceFrame = 0.0
    var withheld: [Int] = [], plans: [P] = []
    var plan = extreme
    var carried: Int?
    var takenWindow: [Double] = []
    for _ in 0..<seconds {
        var w = 0, sent = 0, taken = 0.0, waitedMost = 0.0
        for _ in 0..<1000 {
            let step = min(pending, linkBps / 8 / 1000)
            pending -= step; taken += step
            sinceFrame += 0.001
            if sinceFrame >= 1 / Double(plan.fps) - 0.0001 {
                sinceFrame = 0
                let frame = Double(plan.bitrate) / 8 / Double(plan.fps)
                if pending + frame > Double(pacingOf(plan, carried).backlog) { w += 1 } else { pending += frame; sent += 1 }
            }
            waitedMost = max(waitedMost, pending)
        }
        if pending >= 16 * 1024 { takenWindow.append(taken) }
        takenWindow = Array(takenWindow.suffix(5))
        carried = takenWindow.count >= 3 ? Int(takenWindow.reduce(0, +) / Double(takenWindow.count) * 8 / 1000) : nil
        let isShort = w >= 3 && 10 * w >= sent + w
        let age = Int(pending / (linkBps / 8) * 1000) + 40
        gov.close(S(short: isShort, withheld: w, dead: false, carriedKbps: carried, frameAgeMs: age), cap: cap)
        plan = RateGovernor.plan(target: gov.target, cap: cap, fps: 120, prioritizeSpeed: false)
        withheld.append(w); plans.append(plan)
    }
    return (withheld, plans)
}
let good = simulate(seconds: 30, linkBps: 400_000_000, pacingOf: RateGovernor.pacing)
eq(good.withheld.reduce(0, +), 0, "a 400 Mbps link at Extreme · 120 fps: no frame withheld")
eq(good.plans.last, extreme, "…and the stream stays at the cap")
let fixed = simulate(seconds: 30, linkBps: 400_000_000, pacingOf: { _, _ in RateGovernor.pacingFloor })
check(fixed.withheld.reduce(0, +) > 0 && fixed.plans.last != extreme,
      "the old fixed 256 KB on the same link: frames withheld, the stream held under the cap (\(fixed.plans.last!))")
let narrow = simulate(seconds: 30, linkBps: 20_000_000, pacingOf: RateGovernor.pacing)
let firstCut = narrow.plans.firstIndex { $0 != extreme }
check(firstCut.map { $0 <= 2 } ?? false, "a 20 Mbps link: the larger queue still lets the governor cut within 3 s (second \(firstCut.map { $0 + 1 } ?? -1))")
check(narrow.plans.suffix(10).allSatisfy { $0.bitrate <= 20_000_000 }, "…and the last 10 s fit the link: \(narrow.plans.last!)")
check(narrow.withheld.suffix(10).reduce(0, +) <= 2, "…with at most 2 frames withheld in them: \(Array(narrow.withheld.suffix(10)))")

// MARK: A model against random runs

var rng = SystemRandomNumberGenerator()
var modelFailures = 0
for _ in 0..<20_000 {
    let runCap = [800_000, 8_000_000, 80_000_000, 300_000_000].randomElement(using: &rng)!
    var m = RateGovernor(start: Bool.random(using: &rng) ? Int.max : Int.random(in: 1...runCap, using: &rng))
    for _ in 0..<40 {
        let pick = Int.random(in: 0..<6, using: &rng)
        let s: S = [clean, short(Int.random(in: 100...400_000, using: &rng)), short(nil), dead, oneDrop,
                    aged(Int.random(in: 0...900, using: &rng))][pick]
        let was = m.target
        let beforeCap = min(max(was, min(RateGovernor.floor, runCap)), runCap)
        m.close(s, cap: runCap)
        let congested = s.short || s.dead
        var ok = m.target >= min(RateGovernor.floor, runCap) && m.target <= runCap
        if m.target < beforeCap { ok = ok && (s.short || s.dead || s.frameAgeMs != nil || s.withheld > 0) }
        if m.target > beforeCap { ok = ok && !congested && m.target <= runCap }
        if !ok { modelFailures += 1; break }
    }
}
eq(modelFailures, 0, "20,000 random runs: always within the floor and the cap, cut only when congested, up only when not")

print(failures == 0 ? "rate-governor: all passed" : "rate-governor: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
