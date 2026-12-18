"""Each mutant changes WindowPresets.swift, MacParity.swift or StreamMessage.swift in one place, is compiled with the
rest of Sources/StreamProtocol and the check's main.swift, and must make the check fail. usage: mutants.py WORKTREE"""
import os, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
WT = sys.argv[1]; HERE = os.path.dirname(os.path.abspath(__file__))
W = "WindowPresets.swift"; P = "MacParity.swift"; S = "StreamMessage.swift"
MUTANTS = [
    ("halves not halves", W, "let h = 0.5, t = 2.0 / 3.0", "let h = 0.4, t = 2.0 / 3.0"),
    ("the big cell not two thirds", W, "let h = 0.5, t = 2.0 / 3.0", "let h = 0.5, t = 0.6"),
    ("full is not the whole area", W, "case .full: return [Cell(x0: 0, y0: 0, x1: 1, y1: 1)]", "case .full: return [Cell(x0: 0, y0: 0, x1: 0.9, y1: 1)]"),
    ("left and right swapped", W, "case .leftRight: return [Cell(x0: 0, y0: 0, x1: h, y1: 1), Cell(x0: h, y0: 0, x1: 1, y1: 1)]",
     "case .leftRight: return [Cell(x0: h, y0: 0, x1: 1, y1: 1), Cell(x0: 0, y0: 0, x1: h, y1: 1)]"),
    ("top and bottom swapped", W, "case .topBottom: return [Cell(x0: 0, y0: 0, x1: 1, y1: h), Cell(x0: 0, y0: h, x1: 1, y1: 1)]",
     "case .topBottom: return [Cell(x0: 0, y0: h, x1: 1, y1: 1), Cell(x0: 0, y0: 0, x1: 1, y1: h)]"),
    ("the quarters' rows swapped", W, "return [Cell(x0: 0, y0: 0, x1: h, y1: h), Cell(x0: h, y0: 0, x1: 1, y1: h),\n                    Cell(x0: 0, y0: h, x1: h, y1: 1), Cell(x0: h, y0: h, x1: 1, y1: 1)]",
     "return [Cell(x0: 0, y0: h, x1: h, y1: 1), Cell(x0: h, y0: h, x1: 1, y1: 1),\n                    Cell(x0: 0, y0: 0, x1: h, y1: h), Cell(x0: h, y0: 0, x1: 1, y1: h)]"),
    ("the big cell on the right", W, "return [Cell(x0: 0, y0: 0, x1: t, y1: 1), Cell(x0: t, y0: 0, x1: 1, y1: h), Cell(x0: t, y0: h, x1: 1, y1: 1)]",
     "return [Cell(x0: t, y0: 0, x1: 1, y1: 1), Cell(x0: 0, y0: 0, x1: t, y1: h), Cell(x0: 0, y0: h, x1: t, y1: 1)]"),
    ("the small cells' gap", W, "Cell(x0: t, y0: h, x1: 1, y1: 1)]", "Cell(x0: t, y0: 0.6, x1: 1, y1: 1)]"),
    ("the origin not rounded", W, "let left = area.x.rounded(), top = area.y.rounded()", "let left = area.x, top = area.y"),
    ("the width rounded alone", W, "let width = (area.x + area.width).rounded() - left", "let width = area.width.rounded()"),
    ("the height rounded alone", W, "height = (area.y + area.height).rounded() - top", "height = area.height.rounded()"),
    ("a thumbnail with no gap", W, "insetBy(dx: gap / 2, dy: gap / 2)", "insetBy(dx: 0, dy: 0)"),
    ("a thumbnail's gap on one side", W, "insetBy(dx: gap / 2, dy: gap / 2)", "insetBy(dx: gap, dy: gap)"),
    ("a count is ignored", W, ".prefix(max(0, count ?? slots))", ".prefix(slots)"),
    ("a negative count", W, ".prefix(max(0, count ?? slots))", ".prefix(count ?? slots)"),
    ("every display's windows", W, "guard let f = w.frame, f.display == display else { return nil }", "guard let f = w.frame else { return nil }"),
    ("a window with no frame", W, "guard let f = w.frame, f.display == display else { return nil }", "let f = w.frame ?? WindowFrame(x: 0, y: 0, width: 0, height: 0, display: display, z: 9)\n            guard f.display == display else { return nil }"),
    ("back to front", W, ".sorted { ($0.1, $0.0) < ($1.1, $1.0) }", ".sorted { ($0.1, $0.0) > ($1.1, $1.0) }"),
    ("a tie by arrival", W, ".sorted { ($0.1, $0.0) < ($1.1, $1.0) }", ".sorted { $0.1 < $1.1 }"),
    ("more windows than cells asked", W, "for id in order(windows, on: display) where chosen.count < preset.slots {", "for id in order(windows, on: display) {"),
    ("a window the host cannot move taken", W, "if usable(id) { chosen.append(id) }", "chosen.append(id); _ = usable(id)"),
    ("undo is a preset's word", W, 'public static let undo = "undo"', 'public static let undo = "full"'),
    ("a small payload limit", W, "public static let maximumPayload = 256", "public static let maximumPayload = 16"),
    ("a label changed", W, 'case .quarters: return "4분할"', 'case .quarters: return "사분할"'),
    ("the host does not name it", P, "screenshot, workScreen, windowPresets]", "screenshot, workScreen]"),
    ("a different word", P, 'public static let windowPresets = "windowPresets"', 'public static let windowPresets = "presets"'),
    ("an older host names it", P, "list?.contains(feature) ?? false", "list?.contains(feature) ?? true"),
    ("another number", S, "case arrangeWindows = 54", "case arrangeWindows = 55"),
    ("a device may not send it", S, "case .arrangeWindows: return ArrangeWindows.maximumPayload", "case .arrangeWindows: return 0"),
    ("a host may send it", S, "case .screenshotRequest, .arrangeWindows: return -1", "case .screenshotRequest: return -1"),
]
def judge(m):
    name, f, old, new = m
    src = open(os.path.join(WT, "Sources/StreamProtocol", f)).read()
    if src.count(old) != 1:
        return False, f"{name}: NOT APPLIED (pattern found {src.count(old)} times)"
    with tempfile.TemporaryDirectory() as t:
        for n in os.listdir(os.path.join(WT, "Sources/StreamProtocol")):
            if n.endswith(".swift"): shutil.copy(os.path.join(WT, "Sources/StreamProtocol", n), t)
        open(os.path.join(t, f), "w").write(src.replace(old, new))
        shutil.copy(os.path.join(HERE, "main.swift"), os.path.join(t, "main.swift"))
        b = subprocess.run("swiftc -package-name sill *.swift -o mutant", shell=True, cwd=t, capture_output=True, text=True)
        if b.returncode != 0:
            return False, f"{name}: DOES NOT COMPILE\n{b.stderr[:600]}"
        r = subprocess.run([os.path.join(t, "mutant")], capture_output=True, text=True, timeout=300)
    failed = [l[5:] for l in r.stdout.splitlines() if l.startswith("FAIL")]
    ok = r.returncode != 0
    return ok, f"{'caught' if ok else 'MISSED'} {name}: {len(failed)} failing, e.g. {[x[:90] for x in failed[:2]]}"

# the compiles are independent: a few at a time
with ThreadPoolExecutor(max_workers=6) as pool:
    results = list(pool.map(judge, MUTANTS))
for ok, line in results: print(line)
caught = sum(ok for ok, _ in results)
print(f"{caught} of {len(MUTANTS)} mutants caught")
sys.exit(0 if caught == len(MUTANTS) else 1)
