"""Each mutant changes iOSClient/CanvasBridge/ControlRoomProjection.swift in one place and must fail the check (main.swift).
usage: mutants.py"""
import os, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))
OUT = os.path.join(ROOT, ".build", "checks", "ccr-external-cards")
os.makedirs(OUT, exist_ok=True)
SRC = os.path.join(ROOT, "iOSClient/CanvasBridge/ControlRoomProjection.swift")
orig = open(SRC).read()
MUTANTS = {
    "E1 external cards never shown": ("if let card = availableCard { return card }\n        guard kind",
                                      "if let card = availableCard { return card }\n        return nil\n        guard kind"),
    "E2 a hidden slot shows one": ('guard kind != "hidden", unavailableReason != "hidden", let card', 'guard let card'),
    "E3 another thread's card": ("let card, card.id == threadId, card.isReadOnlyExternal", "let card, card.isReadOnlyExternal"),
    "E4 stale before the reason": ("if let card, card.id == threadId, let readOnly = card.readOnlyLabel { return readOnly }", ""),
    "E5 no general reason": ('(reason.isEmpty ? "이 기기에서 보내거나 이름을 바꿀 수 없는 대화" : reason)', "reason"),
    "E6 hidden externals shown": ("readOnly == true && external != nil && hidden != true", "readOnly == true && external != nil"),
    "E7 read-only alone is external": ("readOnly == true && external != nil && hidden", "readOnly == true && hidden"),
    "E8 filter by Codex's availability": ("case .unavailable: return slot.viewableCard == nil", "case .unavailable: return slot.availableCard == nil"),
    "E9 running only for Codex": ("case .running: return slot.viewableCard?.isRunning == true", "case .running: return slot.availableCard?.isRunning == true"),
    "E10 the detail cannot find it": ("})?.viewableCard", "})?.availableCard"),
    "E11 provider case-sensitive": ("Provider(rawValue:$0.lowercased())", "Provider(rawValue:$0)"),
    "E12 a malformed provider throws": ("provider = (try? c?.decodeIfPresent(String.self,forKey:.provider)) ?? nil",
                                        "provider = try! c!.decodeIfPresent(String.self,forKey:.provider)"),
    "E13 the source label says Codex": ('if let card, card.id == threadId, let external = card.external { return "\\(external.name) 대화 · 읽기 전용" }', ""),
    "E14 Cursor called Claude": ('case .cursor: return "Cursor"', 'case .cursor: return "Claude"'),
}
caught = 0
for name, (old, new) in MUTANTS.items():
    if orig.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {orig.count(old)} times)"); continue
    path = os.path.join(OUT, "ControlRoomProjection.swift")
    open(path, "w").write(orig.replace(old, new))
    b = subprocess.run(["swiftc", "-O", os.path.join(OUT, "VoiceSession.swift"), path, os.path.join(SP, "main.swift"),
                        "-o", os.path.join(OUT, "mutant")], capture_output=True, text=True)
    if b.returncode != 0:
        print(f"{name}: DOES NOT COMPILE\n{b.stderr[:600]}"); continue
    try:
        r = subprocess.run([os.path.join(OUT, "mutant")], capture_output=True, text=True, timeout=120)
        failed = [l[5:] for l in r.stdout.splitlines() if l.startswith("FAIL")]
        ok = r.returncode != 0
    except subprocess.TimeoutExpired:
        failed, ok = ["timed out"], True
    caught += ok
    print(f"{'caught' if ok else 'MISSED'} {name}: {len(failed)} failing, e.g. {[f[:100] for f in failed[:2]]}")
print(f"{caught} of {len(MUTANTS)} mutants caught")
sys.exit(0 if caught == len(MUTANTS) else 1)
