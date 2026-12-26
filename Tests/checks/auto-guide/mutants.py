"""Mutants of iOSClient/AutoGuide.swift and the tour's guard (iOSClient/TourPolicy.swift): each must compile and fail
the auto-guide check (main.swift).
usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))
OUT = os.path.join(ROOT, ".build", "checks", "auto-guide")
os.makedirs(OUT, exist_ok=True)
FILES = ["iOSClient/AutoGuide.swift", "iOSClient/TourPolicy.swift", "iOSClient/PhonePortraitLayout.swift", "iOSClient/DuoPosture.swift",
         "iOSClient/FullScreenPolicy.swift", "iOSClient/AppIconChoice.swift", "iOSClient/AwayCopy.swift", "Sources/StreamProtocol/HostSettings.swift"]
MUTANTS = [
    ("G1 every guide on an iPad too", "iOSClient/AutoGuide.swift", "-> Bool { !onIPad }", "-> Bool { true }"),
    ("G2 no guide on an iPhone either", "iOSClient/AutoGuide.swift", "-> Bool { !onIPad }", "-> Bool { false }"),
    ("G3 the tour by itself on an iPad", "iOSClient/TourPolicy.swift", "guard m.enabled, AutoGuide.shows(.tour, onIPad: m.onIPad) else", "guard m.enabled else"),
]
caught = 0
for name, rel, old, new in MUTANTS:
    orig = open(os.path.join(ROOT, rel)).read()
    if orig.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {orig.count(old)} times)"); continue
    path = os.path.join(OUT, os.path.basename(rel))
    open(path, "w").write(orig.replace(old, new))
    srcs = [path if f == rel else os.path.join(ROOT, f) for f in FILES]
    b = subprocess.run(["swiftc", "-O", *srcs, os.path.join(SP, "main.swift"), "-o", os.path.join(OUT, "mutant")], capture_output=True, text=True)
    if b.returncode != 0:
        print(f"{name}: DOES NOT COMPILE\n{b.stderr[:600]}"); continue
    r = subprocess.run([os.path.join(OUT, "mutant")], capture_output=True, text=True, timeout=120)
    if r.returncode != 0:
        caught += 1; print(f"{name}: caught")
    else:
        print(f"{name}: SURVIVED")
print(f"{caught} of {len(MUTANTS)} mutants caught")
sys.exit(0 if caught == len(MUTANTS) else 1)
