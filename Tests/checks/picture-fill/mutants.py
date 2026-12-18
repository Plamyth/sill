"""Mutants of EdgeFit, the fit-aware fill rect (build 115) and which screens fill (build 117; iOSClient/PictureFit.swift): each must compile and fail the
picture-fill check (main.swift).
usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))
OUT = os.path.join(ROOT, ".build", "checks", "picture-fill")
os.makedirs(OUT, exist_ok=True)
SRC = os.path.join(ROOT, "iOSClient/PictureFit.swift")
orig = open(SRC).read()
MUTANTS = [
    ("E1 no way back (no hysteresis)", "wantsFit = wantsFit ? (y < Self.topLeave || y > Self.bottomLeave) : (", "wantsFit = (y <= Self.topEnter || y >= Self.bottomEnter) || false ? false : ("),
    ("E2 the top band ignored", "(y <= Self.topEnter || y >= Self.bottomEnter)", "(y >= Self.bottomEnter)"),
    ("E3 the bottom band ignored", "(y <= Self.topEnter || y >= Self.bottomEnter)", "(y <= Self.topEnter)"),
    ("E4 a wider Dock band", "static let bottomEnter = 1 - 0.09", "static let bottomEnter = 1 - 0.12"),
    ("E5 the change under a press", "guard !held, amount != target", "guard amount != target"),
    ("E6 a slower change", "static let duration = 0.2", "static let duration = 0.4"),
    ("E7 a reset that keeps the fit", "mutating func reset() { wantsFit = false; amount = 0 }", "mutating func reset() { wantsFit = false }"),
    ("E8 fit 1 still fills", "guard t > 0 else { return fill }", "guard t > 0, t < 0 else { return fill }"),
    ("E9 fitted at the top, not the middle", "y: bounds.minY + (bounds.height - videoSize.height * scale) / 2,", "y: bounds.minY,"),
    ("F1 nothing fills", "onIPad && mainScene && desktop && !onExternalDisplay\n", "onIPad && mainScene && desktop && !onExternalDisplay && false\n"),
    ("F2 an iPhone fills", "onIPad && mainScene && desktop && !onExternalDisplay\n", "mainScene && desktop && !onExternalDisplay\n"),
    ("F3 the second scene fills", "onIPad && mainScene && desktop && !onExternalDisplay\n", "onIPad && desktop && !onExternalDisplay\n"),
    ("F4 a window fills", "onIPad && mainScene && desktop && !onExternalDisplay\n", "onIPad && mainScene && !onExternalDisplay\n"),
    ("F5 an external display fills", "onIPad && mainScene && desktop && !onExternalDisplay\n", "onIPad && mainScene && desktop\n"),
    ("E10 the shape lost on the way", "width: mix(fill.width, fitted.width), height: mix(fill.height, fitted.height))", "width: mix(fill.width, fitted.width), height: fill.height)"),
]
caught = 0
for name, old, new in MUTANTS:
    if orig.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {orig.count(old)} times)"); continue
    path = os.path.join(OUT, "PictureFit.swift")
    open(path, "w").write(orig.replace(old, new))
    b = subprocess.run(["swiftc", "-O", path, os.path.join(ROOT, "iOSClient/DockScrub.swift"), os.path.join(SP, "main.swift"),
                        "-o", os.path.join(OUT, "mutant")], capture_output=True, text=True)
    if b.returncode != 0:
        print(f"{name}: DOES NOT COMPILE\n{b.stderr[:600]}"); continue
    r = subprocess.run([os.path.join(OUT, "mutant")], capture_output=True, text=True, timeout=300)
    if r.returncode != 0:
        caught += 1; print(f"{name}: caught")
    else:
        print(f"{name}: SURVIVED")
print(f"{caught} of {len(MUTANTS)} mutants caught")
sys.exit(0 if caught == len(MUTANTS) else 1)
