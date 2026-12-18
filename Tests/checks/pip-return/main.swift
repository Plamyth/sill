// ReturnLivenessPolicy (iOSClient/PictureInPicturePolicy.swift): how much silence a connection may show right
// after Sill comes back. Run with run.sh.
//   R1 never longer than the liveness window in force, never negative;
//   R2 never away, or away less than the Mac's own drop time (4 s): the whole window, as before;
//   R3 away at least that long (iOS suspended Sill, no Picture in Picture): returnGrace, but never above the window;
//   R4 the edge: exactly 4 s counts as away, just under does not;
//   R5 a slow link's long window (4x its round trip) is cut to the grace, a window shorter than the grace is kept;
//   R6 more time away never allows more silence.
import Foundation

var fails = 0, passes = 0
func check(_ what: String, _ ok: Bool) {
    if ok { passes += 1; print("ok   \(what)") } else { fails += 1; print("FAIL \(what)") }
}
func eq<T: Equatable>(_ a: T, _ b: T, _ what: String) { check("\(what): \(a)" + (a == b ? "" : " (want \(b))"), a == b) }

typealias R = ReturnLivenessPolicy

eq(R.hostDropsAfter, 4, "the Mac drops a device that reads nothing after 4 s")
eq(R.returnGrace, 2, "two seconds of silence after such a return")
eq(R.silenceAllowed(awayFor: nil, limit: 6), 6, "never away: the whole window")
eq(R.silenceAllowed(awayFor: 0, limit: 6), 6, "just left: the whole window")
eq(R.silenceAllowed(awayFor: 3.99, limit: 6), 6, "away under 4 s: the Mac still holds the session")
eq(R.silenceAllowed(awayFor: 4, limit: 6), 2, "away exactly 4 s: the grace")
eq(R.silenceAllowed(awayFor: 30, limit: 6), 2, "away 30 s: the grace")
eq(R.silenceAllowed(awayFor: 3_600, limit: 6), 2, "away an hour: the grace")
eq(R.silenceAllowed(awayFor: 30, limit: 12), 2, "a slow link's long window is cut to the grace")
eq(R.silenceAllowed(awayFor: 30, limit: 1.5), 1.5, "a window shorter than the grace is kept")
eq(R.silenceAllowed(awayFor: 3, limit: 12), 12, "a slow link's window, away briefly: whole")

var rng = SystemRandomNumberGenerator()
var cases = 0
for _ in 0..<20_000 {
    let limit = Double.random(in: 0.1...60, using: &rng)
    let away: Double? = Bool.random(using: &rng) ? nil : Double.random(in: 0...7_200, using: &rng)
    let a = R.silenceAllowed(awayFor: away, limit: limit)
    guard a > 0, a <= limit else { check("R1 \(String(describing: away)) \(limit) -> \(a)", false); break }
    if away == nil || away! < R.hostDropsAfter { guard a == limit else { check("R2 \(String(describing: away)) \(limit) -> \(a)", false); break } }
    else { guard a == min(limit, R.returnGrace) else { check("R3 \(String(describing: away)) \(limit) -> \(a)", false); break } }
    if let away { let more = R.silenceAllowed(awayFor: away + Double.random(in: 0...100, using: &rng), limit: limit)
        guard more <= a else { check("R6 \(away) \(limit) -> \(a) then \(more)", false); break } }
    cases += 1
}
check("20,000 random returns: R1, R2, R3, R6 (\(cases) run)", cases == 20_000)

print("\(passes) passed, \(fails) failed")
exit(fails == 0 ? 0 : 1)
