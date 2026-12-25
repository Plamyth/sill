"""Mutants of CatalogGlance.swift (Sources/SillHost): each changes it in one place, is compiled with the check
(main.swift) and must make it fail. A mutant that does not compile is not counted as caught.
usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))   # the repository
OUT = os.path.join(ROOT, ".build", "checks", "catalog-glance")
os.makedirs(OUT, exist_ok=True)
orig = open(os.path.join(ROOT, "Sources/SillHost/CatalogGlance.swift")).read()
MUTANTS = [
    ('no longest', 'age < longest else', 'age < .infinity else'),
    ("the longest's edge", 'age < longest else', 'age <= longest else'),
    ('places not compared', '        if now.map(place) != last.map(place) { return true }\n', ''),
    ('titles never', 'return now != last && age >= titleInterval', 'return false'),
    ('titles at once', 'now != last && age >= titleInterval', 'now != last'),
    ("titles' edge", 'age >= titleInterval', 'age > titleInterval'),
    ('the app not compared', 'Row(id: r.id, pid: r.pid,', 'Row(id: r.id, pid: 0,'),
    ('the frame not compared', 'frame: r.frame, title: nil', 'frame: .zero, title: nil'),
]
caught = 0
src, exe = os.path.join(OUT, "CatalogGlance.swift"), os.path.join(OUT, "mutant")
for name, old, new in MUTANTS:
    if orig.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {orig.count(old)} times)"); continue
    open(src, "w").write(orig.replace(old, new, 1))
    if os.path.exists(exe): os.remove(exe)
    c = subprocess.run(["swiftc", src, os.path.join(SP, "main.swift"), "-o", exe], capture_output=True, text=True)
    if c.returncode != 0:
        print(f"{name}: did not compile: {c.stderr.strip().splitlines()[:1]}"); continue
    failed = subprocess.run([exe], capture_output=True, text=True, timeout=60).returncode != 0
    caught += failed
    print(f"{name}: {'caught' if failed else 'NOT CAUGHT'}")
os.remove(src)
print(f"{caught} of {len(MUTANTS)} mutants caught")
sys.exit(0 if caught == len(MUTANTS) else 1)
