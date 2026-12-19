"""Each mutant changes iOSClient/PointerLockPolicy.swift in one place and must fail the check (main.swift).
usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))
OUT = os.path.join(ROOT, ".build", "checks", "pointer-lock")
os.makedirs(OUT, exist_ok=True)
SRC = os.path.join(ROOT, "iOSClient/PointerLockPolicy.swift")
orig = open(SRC).read()
MUTANTS = {
    "A1 no acceleration": ("return CGVector(dx: g * dx / Double(picture.width), dy: -g * dy / Double(picture.height))",
                           "return CGVector(dx: dx / Double(picture.width), dy: -dy / Double(picture.height))"),
    "A2 GCMouse's up taken as down": ("dy: -g * dy / Double(picture.height))", "dy: g * dy / Double(picture.height))"),
    "A3 the ramp never ends": ("let ramp = min(max((velocity - slow) / (fast - slow), 0), 1)", "let ramp = max((velocity - slow) / (fast - slow), 0)"),
    "A4 slow moves sped up too": ("let ramp = min(max((velocity - slow) / (fast - slow), 0), 1)", "let ramp = min(max(velocity / fast, 0), 1)"),
    "A5 a lower top": ("        static let top = 4.0\n", "        static let top = 2.0\n"),
    "A6 no precision when slow": ("        static let low = 0.8\n", "        static let low = 1.0\n"),
    "A7 the slider ignored": ("return factor(speed: speed) * (low + (top - low) * ramp)\n        }\n    }\n\n    /// Settings", "return (low + (top - low) * ramp)\n        }\n    }\n\n    /// Settings"),
    "A8 the slider unclamped": ("pow(2, (min(max(speed, 0), 1) - defaultSpeed) * 2)", "pow(2, (speed - defaultSpeed) * 2)"),
    "A9 the slider backwards": ("pow(2, (min(max(speed, 0), 1) - defaultSpeed) * 2)", "pow(2, (defaultSpeed - min(max(speed, 0), 1)) * 2)"),
    "A10 a pause counted fast": ("guard let dt, dt > 0, dt <= longestGap else { return 0 }", "guard let dt, dt > 0 else { return 0 }"),
    "A11 no floor on a burst's gap": ("/ max(dt, shortestGap)", "/ dt"),
    "A12 speed by x alone": ("(dx * dx + dy * dy).squareRoot()", "abs(dx)"),
    "A13 the speed never used": ("let g = Acceleration.gain(velocity: Acceleration.velocity(dx: dx, dy: dy, dt: dt), speed: speed)",
                                "let g = Acceleration.gain(velocity: 0, speed: speed)"),
    "S1 no scroll acceleration": ("return factor(speed: speed) * (low + (top - low) * ramp)\n        }\n    }\n\n    /// Where", "return factor(speed: speed) * low\n        }\n    }\n\n    /// Where"),
    "S2 the scroll slider ignored": ("static func factor(speed: Double) -> Double { Acceleration.factor(speed: speed) }", "static func factor(speed: Double) -> Double { 1 }"),
    "S3 a slow scroll as slow as before": ("        static let low = 1.5\n", "        static let low = 1.0\n"),
    "S4 Scroll Speed stored as Pointer Speed": ('static let key = "Sill.scrollSpeed"', 'static let key = "Sill.pointerSpeed"'),
    "S5 never ends": ("guard open, now - last >= Self.quiet else { return nil }", "guard open, now - last >= 1e9 else { return nil }"),
    "S6 ends at once": ("guard open, now - last >= Self.quiet else { return nil }", "guard open else { return nil }"),
    "S7 no coast": ("return close(velocity: velocity)", "return close(velocity: .zero)"),
    "S8 cancel coasts": ("return close(velocity: .zero)", "return close(velocity: velocity)"),
    "S9 a late report without an end": ("if let end = idle(now: now) { steps.append(end) }", ""),
    "S10 changes not added up": ("total = CGPoint(x: total.x + d.x, y: total.y + d.y)", "total = d"),
    "S11 GCMouse after UIKit": ("var takesGCMouse: Bool { !uikitDelivers }", "var takesGCMouse: Bool { true }"),
    "S12 logged every gesture": ("guard logged != path else { return false }", ""),
    "S13 zero report begins": ("guard x != 0 || y != 0, x.isFinite, y.isFinite else { return [] }", "guard x.isFinite, y.isFinite else { return [] }"),
    "L1 a finger's scroll at the locked pointer (builds 116 and 117)": ("if locked, !finger, let pointer { return pointer }", "if locked, let pointer { return pointer }"),
    "L2 the trackpad's at the pointer unlocked too": ("if locked, !finger, let pointer { return pointer }", "if !finger, let pointer { return pointer }"),
    "L3 the trackpad's under its own location while locked": ("if locked, !finger, let pointer { return pointer }", "if locked, finger, let pointer { return pointer }"),
    "W1 locked with the menu shown": ("s.onIPad && s.mainScene && s.streaming && s.menuHidden && !s.somethingOpen", "s.onIPad && s.mainScene && s.streaming && !s.somethingOpen"),
}
caught = 0
for name, (old, new) in MUTANTS.items():
    if orig.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {orig.count(old)} times)"); continue
    path = os.path.join(OUT, "mutant.swift")
    open(path, "w").write(orig.replace(old, new))
    b = subprocess.run(["swiftc", "-O", path, os.path.join(ROOT, "iOSClient/PointerPresence.swift"), os.path.join(SP, "main.swift"),
                        "-o", os.path.join(OUT, "mutant")], capture_output=True, text=True)
    if b.returncode != 0:
        print(f"{name}: DOES NOT COMPILE\n{b.stderr[:600]}"); continue
    r = subprocess.run([os.path.join(OUT, "mutant")], capture_output=True, text=True, timeout=300)
    failed = [l[5:] for l in r.stdout.splitlines() if l.startswith("FAIL")]
    ok = r.returncode != 0
    caught += ok
    print(f"{'caught' if ok else 'MISSED'} {name}: {len(failed)} failing, e.g. {[f[:100] for f in failed[:2]]}")
print(f"{caught} of {len(MUTANTS)} mutants caught")
sys.exit(0 if caught == len(MUTANTS) else 1)
