"""Mutants of ThumbnailPace.swift (Sources/SillHost): each changes it in one place, is compiled with the check
(main.swift) and must make it fail. A mutant that does not compile is not counted as caught.
usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))   # the repository
OUT = os.path.join(ROOT, ".build", "checks", "thumbnail-pace")
os.makedirs(OUT, exist_ok=True)
orig = open(os.path.join(ROOT, "Sources/SillHost/ThumbnailPace.swift")).read()
MUTANTS = [
    ('never shot not first', '        if let new = windows.first(where: { $0.age == nil }) { return new.id }\n', ''),
    ('no gap between captures', '        guard (sinceLast ?? .infinity) >= reshootInterval else { return nil }\n', ''),
    ("the gap's edge", '        guard (sinceLast ?? .infinity) >= reshootInterval else { return nil }\n', '        guard (sinceLast ?? .infinity) > reshootInterval else { return nil }\n'),
    ('a 6 s static interval', 'staticInterval: TimeInterval = 600', 'staticInterval: TimeInterval = 6'),
    ('a 2 s changed interval', 'changedInterval: TimeInterval = 60', 'changedInterval: TimeInterval = 2'),
    ('streamed as any other', 'w.id == active || w.changed', 'w.changed'),
    ('changed as any other', 'w.id == active || w.changed', 'w.id == active'),
    ('due only past the edge', 'late($0) >= 0', 'late($0) > 0'),
    ('all due', 'late($0) >= 0', 'late($0) > -.infinity'),
    ('the least late first', '.max { late($0) < late($1) }', '.min { late($0) < late($1) }'),
    ('no rest after a failure', 'failedRest: TimeInterval = 60', 'failedRest: TimeInterval = 0'),
    ('no rest after a connect', 'connectRest: TimeInterval = 10', 'connectRest: TimeInterval = 0'),
    ('no rest after a refusal', 'refusedRest: TimeInterval = 600', 'refusedRest: TimeInterval = 0'),
]
caught = 0
src, exe = os.path.join(OUT, "ThumbnailPace.swift"), os.path.join(OUT, "mutant")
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
