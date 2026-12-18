"""Mutants of ThumbnailPace.swift (Sources/SillHost): each changes it in one place, is compiled with the check
(main.swift) and must make it fail. A mutant that does not compile is not counted as caught.
usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))   # the repository
OUT = os.path.join(ROOT, ".build", "checks", "thumbnail-pace")
os.makedirs(OUT, exist_ok=True)
SRC = os.path.join(ROOT, "Sources/SillHost/ThumbnailPace.swift")
orig = open(SRC).read()
DUE = "            w.id == active || w.changed || (w.age ?? .infinity) >= staticInterval\n"
TIE = "            if ra == 3, a.element.age != b.element.age { return a.element.age! > b.element.age! }\n"
MUTANTS = [
    ("T1 no cap (every due window, the burst of 2026-12-18)", "        return ordered.prefix(perPass).map(\\.element.id)\n", "        return ordered.map(\\.element.id)\n"),
    ("T2 thirty a pass", "    static let perPass = 4\n", "    static let perPass = 30\n"),
    ("T3 one a pass", "    static let perPass = 4\n", "    static let perPass = 1\n"),
    ("T4 every window due every pass", DUE, "            true\n"),
    ("T5 the streamed window not always due", DUE, "            w.changed || (w.age ?? .infinity) >= staticInterval\n"),
    ("T6 a changed window waits for the interval", DUE, "            w.id == active || (w.age ?? .infinity) >= staticInterval\n"),
    ("T7 a never-shot window never due", DUE, "            w.id == active || w.changed || (w.age ?? 0) >= staticInterval\n"),
    ("T8 the interval's edge not due", DUE, "            w.id == active || w.changed || (w.age ?? .infinity) > staticInterval\n"),
    ("T9 a 2 s interval", "    static let staticInterval: TimeInterval = 6\n", "    static let staticInterval: TimeInterval = 2\n"),
    ("T10 the streamed window not first", "            if w.id == active { return 0 }\n", ""),
    ("T11 never shot not before changed", "            if w.age == nil { return 1 }\n", "            if w.age == nil { return 2 }\n"),
    ("T12 changed not before static", "            return w.changed ? 2 : 3\n", "            return 2\n"),
    ("T13 the shortest unshot first", TIE, "            if ra == 3, a.element.age != b.element.age { return a.element.age! < b.element.age! }\n"),
    ("T14 static ones in the catalog's order", TIE, ""),
    ("T15 equals in reverse catalog order", "            return a.offset < b.offset\n", "            return a.offset > b.offset\n"),
    ("T16 the ranks reversed", "            if ra != rb { return ra < rb }\n", "            if ra != rb { return ra > rb }\n"),
]
caught = 0
for name, old, new in MUTANTS:
    if orig.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {orig.count(old)} times)"); continue
    src = os.path.join(OUT, "ThumbnailPace.swift")
    open(src, "w").write(orig.replace(old, new, 1))
    exe = os.path.join(OUT, "mutant")
    if os.path.exists(exe): os.remove(exe)
    c = subprocess.run(["swiftc", "-O", src, os.path.join(SP, "main.swift"), "-o", exe], capture_output=True, text=True)
    if c.returncode != 0:
        print(f"{name}: did not compile: {c.stderr.strip().splitlines()[0] if c.stderr.strip() else ''}"); continue
    r = subprocess.run([exe], capture_output=True, text=True, timeout=600)
    failed = [l for l in r.stdout.splitlines() if l.startswith("FAIL")]
    if r.returncode != 0:
        caught += 1
        print(f"{name}: caught ({failed[0][:110] if failed else f'exit {r.returncode}'})")
    else:
        print(f"{name}: NOT CAUGHT")
os.remove(os.path.join(OUT, "ThumbnailPace.swift"))
print(f"{caught} of {len(MUTANTS)} mutants caught")
sys.exit(0 if caught == len(MUTANTS) else 1)
