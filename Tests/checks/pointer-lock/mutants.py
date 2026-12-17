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
    "A7 the slider ignored": ("return factor(speed: speed) * (low + (top - low) * ramp)", "return (low + (top - low) * ramp)"),
    "A8 the slider unclamped": ("pow(2, (min(max(speed, 0), 1) - defaultSpeed) * 2)", "pow(2, (speed - defaultSpeed) * 2)"),
    "A9 the slider backwards": ("pow(2, (min(max(speed, 0), 1) - defaultSpeed) * 2)", "pow(2, (defaultSpeed - min(max(speed, 0), 1)) * 2)"),
    "A10 a pause counted fast": ("guard let dt, dt > 0, dt <= longestGap else { return 0 }", "guard let dt, dt > 0 else { return 0 }"),
    "A11 no floor on a burst's gap": ("/ max(dt, shortestGap)", "/ dt"),
    "A12 speed by x alone": ("(dx * dx + dy * dy).squareRoot()", "abs(dx)"),
    "A13 the speed never used": ("let g = Acceleration.gain(velocity: Acceleration.velocity(dx: dx, dy: dy, dt: dt), speed: speed)",
                                "let g = Acceleration.gain(velocity: 0, speed: speed)"),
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
