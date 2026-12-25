"""Each mutant changes WorkScreenGrace.swift in one place and must fail the check (main.swift). usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))
OUT = os.path.join(ROOT, ".build", "checks", "work-screen-grace")
os.makedirs(OUT, exist_ok=True)
SRC = os.path.join(ROOT, "Sources/SillHost/WorkScreenGrace.swift")
orig = open(SRC).read()
MUTANTS = {
    "M1 every display kept": ("ready && holdsWork ? .keep : .retire", ".keep"),
    "M2 an extra display kept": ("ready && holdsWork ? .keep : .retire", "ready ? .keep : .retire"),
    "M3 one being made kept": ("ready && holdsWork ? .keep : .retire", "holdsWork ? .keep : .retire"),
    "M4 nothing kept": ("ready && holdsWork ? .keep : .retire", ".retire"),
    "M5 any size reused": ("askedWork && kept == asked ? .reuse : .rebuild", "askedWork ? .reuse : .rebuild"),
    "M6 reused without the work screen": ("askedWork && kept == asked ? .reuse : .rebuild", "kept == asked ? .reuse : .rebuild"),
    "M7 never reused": ("askedWork && kept == asked ? .reuse : .rebuild", ".rebuild"),
    "M8 the Mac never gets its screen back": ("workDevices ? .work : anyDevice ? .extra : .rest", "workDevices || !anyDevice ? .work : .extra"),
    "M9 every display the work screen": ("workDevices ? .work : anyDevice ? .extra : .rest", ".work"),
    "M15 an extra screen nobody sees": ("workDevices ? .work : anyDevice ? .extra : .rest", "workDevices ? .work : .extra"),
    "M16 back only after a minute": (".seconds(5)", ".seconds(60)"),
    "M10 a device's display stands again": ("!anyDevice && tries < standAgainLimit", "tries < standAgainLimit"),
    "M11 stands again forever": ("!anyDevice && tries < standAgainLimit", "!anyDevice"),
    "M12 never stands again": ("!anyDevice && tries < standAgainLimit", "false"),
    "M13 any remembered size": ("(320...2048).contains(width), (240...2048).contains(height)", "width > 0, height > 0"),
    "M14 nothing remembered": ("guard let parts = text?.split(separator: \"x\"), parts.count == 2,", "guard let parts = text?.split(separator: \"x\"), parts.count == 3,"),
}
caught = 0
for name, (old, new) in MUTANTS.items():
    if orig.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {orig.count(old)} times)"); continue
    path = os.path.join(OUT, "mutant.swift")
    open(path, "w").write(orig.replace(old, new))
    b = subprocess.run(["swiftc", "-O", "-package-name", "sill", path, os.path.join(SP, "main.swift"), "-o", os.path.join(OUT, "mutant")],
                       capture_output=True, text=True)
    if b.returncode != 0:
        print(f"{name}: DOES NOT COMPILE\n{b.stderr[:600]}"); continue
    r = subprocess.run([os.path.join(OUT, "mutant")], capture_output=True, text=True, timeout=300)
    failed = [l[5:] for l in r.stdout.splitlines() if l.startswith("FAIL")]
    ok = r.returncode != 0
    caught += ok
    print(f"{'caught' if ok else 'MISSED'} {name}: {len(failed)} failing, e.g. {[f[:100] for f in failed[:2]]}")
print(f"{caught} of {len(MUTANTS)} mutants caught")
sys.exit(0 if caught == len(MUTANTS) else 1)
