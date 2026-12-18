"""H1: each mutant changes DockKeeper.swift in one place and must fail the check (main.swift). usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))
OUT = os.path.join(ROOT, ".build", "checks", "dock-keeper")
os.makedirs(OUT, exist_ok=True)
SRC = os.path.join(ROOT, "Sources/SillHost/DockKeeper.swift")
orig = open(SRC).read()
MUTANTS = {
    "M1 no record before the change": ("guard storeRecord(Record(originalAutohide: true)) else { return .failed(\"the record did not take\") }", ""),
    "M2 a record for a Dock already shown": ("guard current else { return .unchanged }    // shown: nothing to change", ""),
    "M3 the Dock written before the record": ("            if record == nil {\n                guard storeRecord(Record(originalAutohide: true)) else { return .failed(\"the record did not take\") }\n            }\n            guard writeAutohide(false) else {",
                                              "            guard writeAutohide(false) else { return .failed(\"x\") }\n            if record == nil {\n                guard storeRecord(Record(originalAutohide: true)) else { return .failed(\"the record did not take\") }\n            }\n            guard writeAutohide(false) else {"),
    "M4 a failed write keeps its record": ("if record == nil, readAutohide() == true { _ = storeRecord(nil) }", ""),
    "M5 a hold never re-shows the Dock": ("guard let current = readAutohide() else", "if record != nil { return .unchanged }\n            guard let current = readAutohide() else"),
    "M18 a re-show overwrites the original": ("            if record == nil {\n                guard storeRecord(Record(originalAutohide: true))", "            if true {\n                guard storeRecord(Record(originalAutohide: false))"),
    "M19 a failed write drops a record the Dock took": ("if record == nil, readAutohide() == true { _ = storeRecord(nil) }", "if record == nil { _ = storeRecord(nil) }"),
    "M20 a re-show reported as the first hold": ("return record == nil ? .holding : .reshown", "return .holding"),
    "M21 a failed re-show drops the record": ("if record == nil, readAutohide() == true { _ = storeRecord(nil) }", "if readAutohide() == true { _ = storeRecord(nil) }"),
    "M6 restore sets autohide off again": ("guard writeAutohide(record.originalAutohide) else", "guard writeAutohide(false) else"),
    "M7 restore without the record sets autohide on": ("guard let record else { return .unchanged }", "guard let record = Optional(record ?? Record(originalAutohide: true)) else { return .unchanged }"),
    "M8 record kept after the restore": ("guard storeRecord(nil) else { return .failed(\"the record was not removed\") }", ""),
    "M9 an unreadable Dock treated as shown": ("guard let current = readAutohide() else { return .failed(\"the Dock's setting cannot be read\") }",
                                               "let current = readAutohide() ?? false"),
    "M10 restored reported when it failed": ("guard writeAutohide(record.originalAutohide) else { return .failed(\"the Dock did not take its setting back\") }",
                                              "_ = writeAutohide(record.originalAutohide)"),
    "M11 the record removed before the Dock is back": ("guard writeAutohide(record.originalAutohide) else { return .failed(\"the Dock did not take its setting back\") }\n        guard storeRecord(nil)",
                                                       "guard storeRecord(nil) else { return .failed(\"x\") }\n        guard writeAutohide(record.originalAutohide) else { return .failed(\"the Dock did not take its setting back\") }\n        guard storeRecord(nil)"),
    "M12 a Dock on the main display restarted": ("if frames.contains(where: { main.contains(CGPoint(x: $0.midX, y: $0.midY)) }) { return false }", ""),
    "M13 no gap between restarts": ("return sinceRestart >= restartGap", "return true"),
    "M14 an unreadable Dock restarted": ("guard !frames.isEmpty, !main.isEmpty", "guard !main.isEmpty"),
    "M15 never restarted": ("guard let sinceRestart else { return true }", "guard let sinceRestart else { return false }"),
    "M16 bad frames read": ("let frames = dock.filter { !$0.isEmpty && !$0.isNull && !$0.isInfinite }", "let frames = dock"),
    "M17 the gap off by its edge": ("return sinceRestart >= restartGap", "return sinceRestart > restartGap"),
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
