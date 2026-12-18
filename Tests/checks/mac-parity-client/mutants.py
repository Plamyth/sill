"""Mutants of MacParityClient.swift (iOSClient) and MacParity.swift (StreamProtocol): each changes one place, is compiled with
the check (main.swift) and must make it fail. usage: mutants.py"""
import os, subprocess, sys, glob
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))
OUT = os.path.join(ROOT, ".build", "checks", "mac-parity-client")
os.makedirs(OUT, exist_ok=True)
CLIENT = "iOSClient/MacParityClient.swift"
PROTO = "Sources/StreamProtocol/MacParity.swift"
M = [
    ("C1 a host without frames still has title bars", CLIENT, "guard capable, let display", "guard let display"),
    ("C2 any display", CLIENT, "display: display.id, in: framed", "display: nil, in: framed"),
    ("C3 fractions not scaled by the width", CLIENT, "x * Double(display.width)", "x"),
    ("C4 fractions not scaled by the height", CLIENT, "y * Double(display.height)", "y"),
    ("C5 a focus in always shows", CLIENT, "guard !hardwareKeyboard, !keyboardShown else { return .none }", "guard !keyboardShown else { return .none }"),
    ("C6 a focus in shows over a keyboard", CLIENT, "guard !hardwareKeyboard, !keyboardShown else { return .none }", "guard !hardwareKeyboard else { return .none }"),
    ("C7 every focus out hides", CLIENT, "return shownByFocus && keyboardShown && !hardwareKeyboard ? .hide : .none", "return keyboardShown && !hardwareKeyboard ? .hide : .none"),
    ("C8 a hide with a hardware keyboard", CLIENT, "return shownByFocus && keyboardShown && !hardwareKeyboard ? .hide : .none", "return shownByFocus && keyboardShown ? .hide : .none"),
    ("C9 the same focus acts again", CLIENT, "guard focus != focused else { return .none }", "guard true else { return .none }"),
    ("C10 the shown mark outlives the focus", CLIENT, "defer { shownByFocus = false }", "defer { }"),
    ("C11 a reset forgets nothing", CLIENT, "mutating func reset() { self = TextFocusKeyboard() }", "mutating func reset() { }"),
    ("C12 the focus not remembered", CLIENT, "        focused = focus\n", ""),
    ("C13 an answer settles many times", CLIENT, "guard let sent = open.removeValue(forKey: id) else { return false }", "guard let sent = open[id] else { return false }"),
    ("C14 a late answer settles", CLIENT, "return now.timeIntervalSince(sent) <= Self.timeout", "return true"),
    ("C15 any answer settles", CLIENT, "guard let sent = open.removeValue(forKey: id) else { return false }", "let sent = open.removeValue(forKey: id) ?? now"),
    ("C16 expiry forgets nothing", CLIENT, "for id in late { open[id] = nil }", ""),
    ("C17 expiry takes the young too", CLIENT, "let late = open.filter { now.timeIntervalSince($0.value) > Self.timeout }.keys", "let late = open.keys"),
    ("C18 a timeout of 60 s", CLIENT, "static let timeout: TimeInterval = 20", "static let timeout: TimeInterval = 60"),
    ("C19 a reset keeps the requests", CLIENT, "mutating func reset() { open = [:] }", "mutating func reset() { }"),
    ("C20 a refusal says nothing", CLIENT, "result.ok ? nil : \"Mac 스크린샷을 받지 못했습니다\"", "nil ?? \"\""),
    ("C21 the reason not cleaned", CLIENT, "SafeText.label($0, limit: 80)", "$0"),
    ("C22 the switch ignored", CLIENT, "pad && primary && switchOn && !personPicked", "pad && primary && !personPicked"),
    ("C23 a person's pick ignored", CLIENT, "pad && primary && switchOn && !personPicked", "pad && primary && switchOn"),
    ("C24 a second window asks too", CLIENT, "pad && primary && switchOn && !personPicked", "pad && switchOn && !personPicked"),
    ("C25 a phone asks too", CLIENT, "pad && primary && switchOn && !personPicked", "primary && switchOn && !personPicked"),
    ("C26 a listed work screen alone is not enough", CLIENT, "(hostNames || listed)", "hostNames"),
    ("C27 a Mac naming nothing and listing nothing asks", CLIENT, "(hostNames || listed)", "true"),
    ("C28 the main monitor never held", CLIENT, "wanted && listed && !asked", "false"),
    ("C29 the main monitor held after the ask", CLIENT, "wanted && listed && !asked", "wanted && listed"),
    ("C30 the main monitor held before the work screen is listed", CLIENT, "wanted && listed && !asked", "wanted && !asked"),
    ("C31 the wanted work screen not first", CLIENT, "if wanted, let workScreen { return workScreen }", ""),
    ("C32 a role-less main loses to the work screen", CLIENT, "if main.count == 1 { return main.first }", ""),
    ("C33 no fallback: nothing picked", CLIENT, "return workScreen ?? (anyMain.count == 1 ? anyMain.first : nil) ?? displays.first", "return nil"),
    ("C34 no first-listed fallback", CLIENT, "return workScreen ?? (anyMain.count == 1 ? anyMain.first : nil) ?? displays.first", "return workScreen ?? (anyMain.count == 1 ? anyMain.first : nil)"),
    ("C35 the work screen not a fallback", CLIENT, "return workScreen ?? (anyMain.count == 1 ? anyMain.first : nil) ?? displays.first", "return (anyMain.count == 1 ? anyMain.first : nil) ?? displays.first"),
    ("C36 two work screens taken", CLIENT, "let workScreen = work.count == 1 ? work.first : nil", "let workScreen = work.first"),
    ("C37 the role misspelled", CLIENT, "static let role = \"ipadExtendedDesktop\"", "static let role = \"ipadExtendedDisplay\""),
    ("P1 a part had when the host named none", PROTO, "list?.contains(feature) ?? false", "list?.contains(feature) ?? true"),
    ("P2 a title bar of 40 pt", PROTO, "public static let titleBarHeight = 28.0", "public static let titleBarHeight = 40.0"),
    ("P3 the lights not skipped", PROTO, "x - f.x >= trafficLightsWidth", "true"),
    ("P4 the back window wins", PROTO, "under.min(by: { $0.frame.z < $1.frame.z })", "under.max(by: { $0.frame.z < $1.frame.z })"),
    ("P5 the title bar tested for any window under the finger", PROTO, "guard y - f.y < titleBarHeight", "guard y - f.y < titleBarHeight || true"),
    ("P6 an ok answer without a picture", PROTO, "guard result.ok ? !file.isEmpty : file.isEmpty else { return nil }", "guard true else { return nil }"),
    ("P7 the header's length ignored", PROTO, "guard length > 0, d.count >= 4 + length,", "guard d.count >= 4,"),
]
caught = 0
for name, rel, old, new in M:
    src = open(os.path.join(ROOT, rel)).read()
    if src.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {src.count(old)} times)"); continue
    mutated = os.path.join(OUT, os.path.basename(rel))
    open(mutated, "w").write(src.replace(old, new, 1))
    files = [mutated if f.endswith("/" + rel) or f == os.path.join(ROOT, rel) else f
             for f in sorted(glob.glob(os.path.join(ROOT, "Sources/StreamProtocol/*.swift"))) + [os.path.join(ROOT, CLIENT)]]
    exe = os.path.join(OUT, "mutant")
    if os.path.exists(exe): os.remove(exe)
    c = subprocess.run(["swiftc", "-O", *files, os.path.join(SP, "main.swift"), "-o", exe], capture_output=True, text=True)
    if c.returncode != 0:
        print(f"{name}: did not compile: {c.stderr.strip().splitlines()[0] if c.stderr.strip() else ''}"); continue
    r = subprocess.run([exe], capture_output=True, text=True, timeout=600)
    failed = [l for l in r.stdout.splitlines() if l.startswith("FAIL")]
    if r.returncode != 0:
        caught += 1; print(f"{name}: caught ({len(failed)} FAIL lines; first: {failed[0][:120] if failed else ''})")
    else:
        print(f"{name}: SURVIVED")
print(f"{caught} of {len(M)} mutants caught")
sys.exit(0 if caught == len(M) else 1)
