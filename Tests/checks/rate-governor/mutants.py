"""Mutants of Sources/SillHost/RateGovernor.swift (H8): each changes it in one place, is compiled with the
check by build.sh and must make it fail. usage: mutants.py ROOT"""
import os, subprocess, sys, tempfile
ROOT = sys.argv[1]; HERE = os.path.dirname(os.path.abspath(__file__))
F = os.path.join(ROOT, "Sources/SillHost/RateGovernor.swift")
MUTANTS = [
    ("RG1 floor at 0.5 Mbps", "static let floor = 1_000_000", "static let floor = 500_000"),
    ("RG2 headroom 0.8", "static let headroom = 0.7", "static let headroom = 0.8"),
    ("RG3 a blind cut of a quarter", "static let blindCut = 0.5", "static let blindCut = 0.75"),
    ("RG4 no least cut", "let cut = max(min(fit, Int(Double(target) * Self.leastCut)), lowest)", "let cut = max(fit, lowest)"),
    ("RG5 one congested second cuts", "static let congestedToCut = 2", "static let congestedToCut = 1"),
    ("RG6 frame age absolute", "aboveBest = age - (ageFloor ?? age)", "aboveBest = age"),
    ("RG7 frame age ignored", "let congested = s.short || s.dead || late", "let congested = s.short || s.dead"),
    ("RG8 dead seconds ignored", "let congested = s.short || s.dead || late", "let congested = s.short || late"),
    ("RG9 a climb past the cap", "target = min(cap, Int(Double(target) * Self.raise))", "target = Int(Double(target) * Self.raise)"),
    ("RG10 climb after 4 clean", "static let cleanToRaise = 5", "static let cleanToRaise = 4"),
    ("RG11 no backoff after a relapse", "cleanNeeded = min(cleanNeeded * 2, Self.longestWait)", "cleanNeeded = Self.cleanToRaise"),
    ("RG12 never forgiven", "if let since = sinceRaise, since >= Self.longestWait { cleanNeeded = Self.cleanToRaise }", ""),
    ("RG13 a held target follows the cap", "if let last = lastCap, target >= last { target = cap }", "target = cap"),
    ("RG14 the cap never followed", "if let last = lastCap, target >= last { target = cap }", ""),
    ("RG15 the slowest device wins", "min(targets.max() ?? cap, cap)", "min(targets.min() ?? cap, cap)"),
    ("RG16 a withheld frame still clean", "cleanRun = s.withheld == 0 && (aboveBest ?? 0) < Self.ageClean ? cleanRun + 1 : 0", "cleanRun = (aboveBest ?? 0) < Self.ageClean ? cleanRun + 1 : 0"),
    ("RG17 a clean second keeps the congested run", "        congestedRun = 0\n        cleanRun = s.withheld", "        cleanRun = s.withheld"),
    ("RG18 a climb of 2x", "static let raise = 1.5", "static let raise = 2.0"),
    ("RG19 the cap ignored on a cut", "        target = min(max(target, lowest), cap)\n", "        target = max(target, lowest)\n"),
    ("RG20 the bits before the rate", "guard !prioritizeSpeed, fps > 0 else", "guard prioritizeSpeed || true, fps > 0 else"),
    ("RG21 speed first ignored", "guard !prioritizeSpeed, fps > 0 else", "guard fps > 0 else"),
    ("RG22 no 30 fps rung", "static let fpsLadder = [60, 30, 20]", "static let fpsLadder = [60, 20]"),
    ("RG23 a rung below its share", "if budget >= full { return Plan(fps: f, bitrate: full) }", "if budget >= full / 2 { return Plan(fps: f, bitrate: min(full, budget)) }"),
    ("RG24 the last rung at its share", "return Plan(fps: rungs.last!, bitrate: budget)", "return Plan(fps: rungs.last!, bitrate: max(budget, Int(Double(cap) * 20 / Double(fps))))"),
    ("RG25 a still picture never refined", "guard short, done < Self.passes,", "guard short, done < 0,"),
    ("RG26 refined for ever", "guard short, done < Self.passes,", "guard short,"),
    ("RG27 refined while it moves", "now - lastRepaint >= Self.after, now - lastPassAt", "now - lastPassAt"),
    ("RG28 a repaint keeps the count", "mutating func repainted() { done = 0 }", "mutating func repainted() { }"),
    ("RG29 refined at full share", "guard short, done", "guard done"),
    ("RG30 the backlog fixed at the floor", "var backlog = frame * backlogFrames", "var backlog = 0.0"),
    ("RG31 one frame of backlog", "static let backlogFrames = 2.0, slackFrames = 1.0", "static let backlogFrames = 1.0, slackFrames = 1.0"),
    ("RG32 the measure ignored", "            backlog = min(backlog, carriedBytes * backlogSecondsCarried)\n", ""),
    ("RG33 no floor", "return Pacing(backlog: max(Int(backlog), pacingFloor.backlog)", "return Pacing(backlog: Int(backlog)"),
    ("RG34 a second behind a keyframe", "static let holdSeconds = 0.25", "static let holdSeconds = 1.0"),
    ("RG35 the hold unmeasured", "            hold = min(hold, carriedBytes * Double(ageOver) / 1000)\n", ""),
    ("RG36 drops two seconds running ignored", "let congested = s.short || s.dead || late || dropping", "let congested = s.short || s.dead || late"),
    ("RG37 one second's drop congests", "let dropping = s.withheld > 0 && withheldBefore", "let dropping = s.withheld > 0"),
]
caught = 0
for name, old, new in MUTANTS:
    src = open(F).read()
    if src.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {src.count(old)} times)"); continue
    with tempfile.TemporaryDirectory() as t:
        mf = os.path.join(t, "RateGovernor.swift"); open(mf, "w").write(src.replace(old, new, 1))
        exe = os.path.join(t, "c")
        subprocess.run([os.path.join(HERE, "build.sh"), ROOT, exe, mf], capture_output=True, text=True)
        if not os.path.exists(exe): print(f"{name}: did not compile"); continue
        r = subprocess.run([exe], capture_output=True, text=True, timeout=300)
        failed = [l for l in r.stdout.splitlines() if l.startswith("FAIL")]
        if r.returncode != 0:
            caught += 1
            print(f"{name}: caught ({failed[0][:100] if failed else f'exit status {r.returncode}'})")
        else:
            print(f"{name}: NOT CAUGHT")
print(f"mutants caught: {caught} of {len(MUTANTS)}")
sys.exit(0 if caught == len(MUTANTS) else 1)
