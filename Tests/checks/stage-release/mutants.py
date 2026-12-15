"""Mutants of StageRelease.swift (Sources/SillHost) and of the way out's wiring (VirtualStage.swift, StreamCoordinator.swift):
each changes one file in one place, is compiled with the check (main.swift) and must make it fail. A mutant that does not
compile is not counted as caught. All source variants and builds are confined to an isolated temporary directory.
usage: mutants.py [--wiring-only]"""
import subprocess, sys, tempfile
from pathlib import Path
SP = Path(__file__).resolve().parent
ROOT = SP.parents[2]
RULE = "Sources/SillHost/StageRelease.swift"
STAGE = "Sources/SillHost/VirtualStage.swift"
COORD = "Sources/SillHost/StreamCoordinator.swift"
LEFT_NIL = "        guard let listed else { return true }\n        if same(listed, home) { return true }\n"
OVERLAP = "        return overlap.isNull || overlap.width <= 0 || overlap.height <= 0\n"
DECIDE = "        if leftStage(listed: listed, home: home, stage: stage) { return .remove(left: true) }\n        return elapsed >= commitDeadline ? .remove(left: false) : .wait\n"
AFTER = "        guard let listed else { return .gone }\n        return same(listed, settled ?? home) ? .stay : .putBack\n"
MUTANTS = [
    # The rule
    (RULE, "S1 the display removed at once (the order before 2026-11-12)", "    static let commitDeadline: Double = 1.0\n", "    static let commitDeadline: Double = 0\n"),
    (RULE, "S2 a 5 s deadline", "    static let commitDeadline: Double = 1.0\n", "    static let commitDeadline: Double = 5\n"),
    (RULE, "S3 the list read every 50 ms", "    static let pollInterval: Double = 0.01\n", "    static let pollInterval: Double = 0.05\n"),
    (RULE, "S4 a closed window waited for", LEFT_NIL, "        guard let listed else { return false }\n        if same(listed, home) { return true }\n"),
    (RULE, "S5 home not enough when the home reaches over the display", LEFT_NIL, "        guard let listed else { return true }\n"),
    (RULE, "S6 an edge touching the display counted as on it", OVERLAP, "        return overlap.isNull\n"),
    (RULE, "S7 any frame but home counted as on the display", OVERLAP, "        return false\n"),
    (RULE, "S8 the window never waited for (removed whatever it shows)", DECIDE, "        return .remove(left: leftStage(listed: listed, home: home, stage: stage))\n"),
    (RULE, "S9 the deadline always waited out", DECIDE, "        return elapsed >= commitDeadline ? .remove(left: leftStage(listed: listed, home: home, stage: stage)) : .wait\n"),
    (RULE, "S10 the deadline taken for the window's leaving", DECIDE,
     "        if leftStage(listed: listed, home: home, stage: stage) { return .remove(left: true) }\n        return elapsed >= commitDeadline ? .remove(left: true) : .wait\n"),
    (RULE, "S11 a deadline missed by a hair", DECIDE,
     "        if leftStage(listed: listed, home: home, stage: stage) { return .remove(left: true) }\n        return elapsed > commitDeadline ? .remove(left: false) : .wait\n"),
    (RULE, "S12 a closed window after the removal watched on", AFTER, "        guard let listed else { return .stay }\n        return same(listed, settled ?? home) ? .stay : .putBack\n"),
    (RULE, "S13 expected at its home even when kept elsewhere", AFTER, "        guard let listed else { return .gone }\n        return same(listed, home) ? .stay : .putBack\n"),
    (RULE, "S14 never put back", AFTER, "        guard let listed else { return .gone }\n        return .stay\n"),
    (RULE, "S15 always put back", AFTER, "        guard let listed else { return .gone }\n        return .putBack\n"),
    (RULE, "S16 no look after the removal", "    static let afterLook: Double = 1.5\n", "    static let afterLook: Double = 0\n"),
    (RULE, "S17 a 10 s look after", "    static let afterLook: Double = 1.5\n", "    static let afterLook: Double = 10\n"),
    (RULE, "S18 exact frames only", "    static let tolerance: CGFloat = 2\n", "    static let tolerance: CGFloat = 0\n"),
    (RULE, "S19 a 3 pt tolerance", "    static let tolerance: CGFloat = 2\n", "    static let tolerance: CGFloat = 3\n"),
    (RULE, "S20 height ignored in the same place", "            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance\n",
     "            && abs(a.width - b.width) <= tolerance\n"),
    # Wiring: the runtime binary reads these files as text, so no recompilation is required.
    (COORD, "W1 Desktop removes the display before the window settles",
     "                guard current() else { return }\n                await stage.releaseHome()\n            }\n        }\n        // In regular mode",
     "                guard current() else { return }\n                stage.release()\n            }\n        }\n        // In regular mode"),
    (COORD, "W2 Virtual Display off removes the display too early",
     "                guard current() else { return }\n                await stage.releaseHome()\n                if case .window = source",
     "                guard current() else { return }\n                stage.release()\n                if case .window = source"),
    (COORD, "W3 Quit no longer releases synchronously",
     "        restoreFits(keeping: nil)\n        stage.release()\n", "        restoreFits(keeping: nil)\n        Task { await stage.releaseHome() }\n"),
    (COORD, "W4 picking another window removes the display",
     "                    stage.releaseWindow()\n                }\n            } else {",
     "                    await stage.releaseHome()\n                }\n            } else {"),
    (STAGE, "W5 releaseWindow forgets the display it left",
     "            homeward = (p, display?.displayID)", "            homeward = (p, nil)"),
    (COORD, "W6 shutdown mid-switch omits release",
     "guard current() else { stage.release(); active = .none; broadcastList(); return }",
     "guard current() else { active = .none; broadcastList(); return }"),
]

if sys.argv[1:] not in ([], ["--wiring-only"]):
    sys.exit("usage: mutants.py [--wiring-only]")
selected = [case for case in MUTANTS if not sys.argv[1:] or case[0] != RULE]
originals = {name: (ROOT / name).read_text() for name in (RULE, STAGE, COORD)}
caught = 0
with tempfile.TemporaryDirectory(prefix="sill-stage-release-") as tmp:
    work = Path(tmp)
    main = work / SP.relative_to(ROOT) / "main.swift"
    main.parent.mkdir(parents=True)
    main.write_text((SP / "main.swift").read_text())
    for name, source in originals.items():
        dst = work / name
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_text(source)

    def compile_check(exe):
        return subprocess.run(
            ["swiftc", "-O", "-module-cache-path", work / "cache", work / RULE, main, "-o", exe],
            cwd=work, capture_output=True, text=True, timeout=120,
        )

    def check(exe):
        return subprocess.run([exe], cwd=work, capture_output=True, text=True, timeout=120)

    baseline = work / "baseline"
    compiled = compile_check(baseline)
    if compiled.returncode != 0:
        sys.exit(compiled.stderr)
    initial = check(baseline)
    if initial.returncode != 0:
        sys.exit(initial.stdout + initial.stderr)
    for path, name, old, new in selected:
        original = originals[path]
        if original.count(old) != 1:
            print(f"{name}: NOT APPLIED (pattern found {original.count(old)} times)")
            continue
        target = work / path
        target.write_text(original.replace(old, new, 1))
        try:
            exe = baseline
            if path == RULE:
                exe = work / "variant"
                compiled = compile_check(exe)
                if compiled.returncode != 0:
                    print(f"{name}: did not compile")
                    continue
            result = check(exe)
        finally:
            target.write_text(original)
        failures = [line for line in result.stdout.splitlines() if line.startswith("FAIL")]
        if result.returncode == 1 and failures:
            caught += 1
            print(f"{name}: caught ({failures[0][:110]})")
        else:
            print(f"{name}: NOT CAUGHT")
    if check(baseline).returncode != 0:
        sys.exit("baseline no longer passes after fixture restoration")

print(f"{caught} of {len(selected)} mutants caught")
sys.exit(0 if caught == len(selected) else 1)
