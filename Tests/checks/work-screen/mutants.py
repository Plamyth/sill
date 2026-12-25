"""Each mutant changes WorkScreen.swift in one place and must fail the check (main.swift). usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))
OUT = os.path.join(ROOT, ".build", "checks", "work-screen")
os.makedirs(OUT, exist_ok=True)
SRC = os.path.join(ROOT, "Sources/SillHost/WorkScreen.swift")
orig = open(SRC).read()
MUTANTS = {
    "M1 a monitor on the right does not follow the size": ("if s.frame.minX >= b.maxX { x += dx }", "if s.frame.minX >= b.maxX { }"),
    "M2 a monitor below does not follow the size": ("if s.frame.minY >= b.maxY { y += dy }", "if s.frame.minY >= b.maxY { }"),
    "M3 the virtual display is not the origin": ("            x -= b.minX; y -= b.minY\n", ""),
    "M4 the panel does not mirror": ("var mirrors = [panel.key]", "var mirrors: [String] = []"),
    "M5 what mirrored the panel does not follow": ("{ mirrors.append(s.key); continue }", "{ continue }"),
    "M6 an overlap is accepted": ("where j > i && overlaps(kept[i], kept[j]) { return nil }", "where j > i && overlaps(kept[i], kept[j]) { }"),
    "M7 a panel that mirrors is taken over": ("$0.builtIn && $0.mirrors == nil", "$0.builtIn"),
    "M8 touching displays overlap": ("i.width > 0.5 && i.height > 0.5", "i.width >= 0 && i.height >= 0"),
    "M9 no record before the change": ("            guard storeRecord(original) else { return .failed(\"the record did not take\") }\n", ""),
    "M10 a refused arrangement keeps its record": ("if restore(original) { _ = storeRecord(nil) }", "_ = restore(original)"),
    "M11 a refused arrangement is not put back": ("if restore(original) { _ = storeRecord(nil) }", "_ = storeRecord(nil)"),
    "M12 the record stays after the restore": ("        guard storeRecord(nil) else { return .failed(\"the record was not removed\") }\n        return moved", "        return moved"),
    "M13 a failed restore is reported restored": ("if moved { guard restore(record) else { return .failed(\"the displays did not go back\") } }", "if moved { _ = restore(record) }"),
    "M14 a record is always holding": ("if !Self.misplaced(record, now: screens).isEmpty { return .unchanged }", "return .unchanged"),
    "M15 a second device arranges again": ("if !Self.misplaced(record, now: screens).isEmpty { return .unchanged }", "if false { return .unchanged }"),
    "M16 a stale record is restored": ("let moved = !Self.misplaced(record, now: readScreens(nil)).isEmpty", "let moved = true"),
    "M17 a mirror's undoing is not noticed": ("if s.mirrors != p.mirrors { return true }\n", ""),
    "M18 a display in another set is placed": ("if s.mirrors != nil { continue }                 // in another mirror set: it follows its own master\n", ""),
    "M19 a monitor below does not follow the height": ("dy = virtualSize.height - b.height", "dy = 0.0"),
    "M20 a missing display is a misplaced one": ("guard let s = screens.first(where: { $0.key == p.key }) else { return false }", "guard let s = screens.first(where: { $0.key == p.key }) else { return true }"),
    "M_r1 a rest keeps its record": ("        guard storeRecord(nil) else { return .failed(\"the record was not removed\") }\n        return .resting", "        return .resting"),
    "M_r2 a refused rest is a rest": ("guard restoreResting(loadRecord(), key) else { return .failed(\"the displays did not go back\") }", "_ = restoreResting(loadRecord(), key)"),
    "M_r3 a rest forgets the arrangement": ("restoreResting(loadRecord(), key)", "restoreResting(nil, key)"),
    "M_ph1 a pointer on the work screen moved": ("if p.x >= screen.minX, p.x < screen.maxX, p.y >= screen.minY, p.y < screen.maxY { return nil }", ""),
    "M_ph2 the right edge counted as its own": ("p.x < screen.maxX,", "p.x <= screen.maxX,"),
    "M_ph3 the bottom edge counted as its own": ("p.y < screen.maxY {", "p.y <= screen.maxY {"),
    "M_ph4 the left edge not its own": ("if p.x >= screen.minX,", "if p.x > screen.minX,"),
    "M_ph5 the top edge not its own": ("p.y >= screen.minY,", "p.y > screen.minY,"),
    "M_ph6 to the origin, not the middle": ("return CGPoint(x: screen.midX, y: screen.midY)", "return screen.origin"),
    "M_ph7 an empty screen used": ("guard let p = pointer, !screen.isEmpty, !screen.isNull, !screen.isInfinite else { return nil }", "guard let p = pointer else { return nil }"),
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
