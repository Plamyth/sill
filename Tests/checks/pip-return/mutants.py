"""Mutants of ReturnLivenessPolicy in PictureInPicturePolicy.swift: each changes it in one place and must make
the check (main.swift) fail. usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))
OUT = os.path.join(ROOT, ".build", "checks", "pip-return")
os.makedirs(OUT, exist_ok=True)
SRC = os.path.join(ROOT, "iOSClient/PictureInPicturePolicy.swift")
orig = open(SRC).read()
G = "guard let awayFor, awayFor >= hostDropsAfter else { return limit }"
MUTANTS = [
    ("R-M1 the Mac's drop time 4 s -> 8 s", "static let hostDropsAfter: Double = 4", "static let hostDropsAfter: Double = 8"),
    ("R-M2 the Mac's drop time 4 s -> 1 s", "static let hostDropsAfter: Double = 4", "static let hostDropsAfter: Double = 1"),
    ("R-M3 the grace 2 s -> 6 s", "static let returnGrace: Double = 2", "static let returnGrace: Double = 6"),
    ("R-M4 the grace 2 s -> 0", "static let returnGrace: Double = 2", "static let returnGrace: Double = 0"),
    ("R-M5 the edge is exclusive", "awayFor >= hostDropsAfter", "awayFor > hostDropsAfter"),
    ("R-M6 never the grace (whole window always)", G, "guard let awayFor, awayFor >= hostDropsAfter, false else { return limit }"),
    ("R-M7 a brief stay is cut too", G, "guard let awayFor, awayFor >= 0 else { return limit }"),
    ("R-M8 never away is cut too", G, "let awayFor = awayFor ?? .infinity\n        guard awayFor >= hostDropsAfter else { return limit }"),
    ("R-M9 the grace above a shorter window", "return min(limit, returnGrace)", "return returnGrace"),
    ("R-M10 the grace replaces the window even when longer is needed", "return min(limit, returnGrace)", "return min(limit, returnGrace) + 1"),
    ("R-M11 the grace grows with the stay", "return min(limit, returnGrace)", "return min(limit, returnGrace + awayFor / 1_000)"),
    ("RR-M1 a session that ran stops on the dial's rule", "!sessionRan && dialStops", "dialStops"),
    ("RR-M2 nothing ever stops", "!sessionRan && dialStops", "false"),
    ("RR-M3 a dial never stops", "!sessionRan && dialStops", "sessionRan && dialStops"),
    ("RR-M4 the return re-arms over a live connection", "primary && !connected && !dialing && !reconnectLive && target", "primary && !dialing && !reconnectLive && target"),
    ("RR-M5 the return re-arms over a dial", "primary && !connected && !dialing && !reconnectLive && target", "primary && !connected && !reconnectLive && target"),
    ("RR-M6 the return re-arms over a live reconnect", "primary && !connected && !dialing && !reconnectLive && target", "primary && !connected && !dialing && target"),
    ("RR-M7 the return re-arms with no Mac to dial", "primary && !connected && !dialing && !reconnectLive && target", "primary && !connected && !dialing && !reconnectLive"),
    ("RR-M8 a second window re-arms", "primary && !connected && !dialing && !reconnectLive && target", "!connected && !dialing && !reconnectLive && target"),
    ("RR-M9 the return never re-arms", "primary && !connected && !dialing && !reconnectLive && target", "false"),
]
base = os.path.join(OUT, "unmutated")
c = subprocess.run(["swiftc", "-O", SRC, os.path.join(SP, "main.swift"), "-o", base], capture_output=True, text=True)
if c.returncode != 0 or subprocess.run([base], capture_output=True, text=True, timeout=600).returncode != 0:
    print("the check fails on the rule as it is: no mutant can be judged"); print(f"0 of {len(MUTANTS)} mutants caught"); sys.exit(1)
caught = 0
for name, old, new in MUTANTS:
    if orig.count(old) != 1:
        print(f"{name}: pattern found {orig.count(old)} times; fix the mutant"); continue
    mutated = os.path.join(OUT, "mutated.swift")
    open(mutated, "w").write(orig.replace(old, new))
    exe = os.path.join(OUT, "mutant")
    c = subprocess.run(["swiftc", "-O", mutated, os.path.join(SP, "main.swift"), "-o", exe], capture_output=True, text=True)
    if c.returncode != 0:
        print(f"{name}: does not compile (not counted)\n{c.stderr[:300]}"); continue
    r = subprocess.run([exe], capture_output=True, text=True, timeout=600)
    if r.returncode != 0:
        caught += 1; print(f"caught   {name}")
    else:
        print(f"SURVIVED {name}")
print(f"{caught} of {len(MUTANTS)} mutants caught")
sys.exit(0 if caught == len(MUTANTS) else 1)
