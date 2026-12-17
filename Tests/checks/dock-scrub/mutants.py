"""Mutants of DockScrub.swift (iOSClient): each changes one place and must fail main.swift. usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))
OUT = os.path.join(ROOT, ".build", "checks", "dock-scrub")
os.makedirs(OUT, exist_ok=True)
orig = open(os.path.join(ROOT, "iOSClient/DockScrub.swift")).read()
MUTANTS = [
    ("D1 no menu", "if held >= Self.holdPress, !wandered {", "if false {"),
    ("D2 a menu after wandering", "if held >= Self.holdPress, !wandered {", "if held >= Self.holdPress {"),
    ("D3 the hold 1 s", "static let holdPress: Double = 0.5", "static let holdPress: Double = 1"),
    ("D4 never wanders", "if hypot(x - landingX, y - landingY) > Self.holdSlop { wandered = true }", ""),
    ("D5 a click after giving up", "        if givenUp { return [] }\n", ""),
]
caught = 0
for name, old, new in MUTANTS:
    if orig.count(old) != 1:
        print(f"{name}: NOT APPLIED"); continue
    src = os.path.join(OUT, "DockScrub.swift"); open(src, "w").write(orig.replace(old, new, 1))
    exe = os.path.join(OUT, "mutant")
    if os.path.exists(exe): os.remove(exe)
    c = subprocess.run(["swiftc", "-O", src, os.path.join(SP, "main.swift"), "-o", exe], capture_output=True, text=True)
    if c.returncode != 0:
        print(f"{name}: did not compile"); continue
    r = subprocess.run([exe], capture_output=True, text=True, timeout=600)
    if r.returncode != 0: caught += 1; print(f"{name}: caught")
    else: print(f"{name}: SURVIVED")
print(f"{caught} of {len(MUTANTS)} mutants caught")
sys.exit(0 if caught == len(MUTANTS) else 1)
