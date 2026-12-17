"""Mutants of TouchHold.swift and PinchRouting.swift (iOSClient) and of the touch reference's Sill 구현 column: each changes one place and must
make the check fail (main.swift for the code, reference.py for the table). usage: mutants.py"""
import os, shutil, subprocess, sys
SP = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SP, "..", "..", ".."))
OUT = os.path.join(ROOT, ".build", "checks", "touch-judge")
os.makedirs(OUT, exist_ok=True)
SRC = os.path.join(ROOT, "iOSClient/TouchHold.swift")
PSRC = os.path.join(ROOT, "iOSClient/PinchRouting.swift")
porig = open(PSRC).read()
TABLE = os.path.join(ROOT, "docs/macos27-touch-reference.md")
orig = open(SRC).read()
table = open(TABLE).read()
CODE = [
    ("T1 the hold waits 0.45 s, as before", "static let press: TimeInterval = 0.5", "static let press: TimeInterval = 0.45"),
    ("T2 a scroll from 8 pt", "static let moveSlop: CGFloat = 10", "static let moveSlop: CGFloat = 8"),
    ("T3 a scroll judged after the hold", "        if travel > moveSlop { return .scroll }\n        if elapsed >= press { return .hold }",
     "        if elapsed >= press { return .hold }\n        if travel > moveSlop { return .scroll }"),
    ("T4 a long lift is a tap", "if elapsed >= press { return .hold }", "if elapsed >= press && !lifted { return .hold }"),
    ("T5 no drop move before the button comes up", "return isDragging ? [.move(point), .leftUp(point)] : [.rightClick(start)]",
     "return isDragging ? [.leftUp(point)] : [.rightClick(start)]"),
    ("T6 the right click where it lifted, not where it was pressed", "[.move(point), .leftUp(point)] : [.rightClick(start)]",
     "[.move(point), .leftUp(point)] : [.rightClick(point)]"),
    ("T7 no ring", "var ringShown: Bool { start != nil }", "var ringShown: Bool { false }"),
    ("T8 the switch off holds anyway", "guard drags else { return [.rightClick(point)] }", "guard drags || true else { return [.rightClick(point)] }"),
    ("T9 the old coast", "static let momentumDecayPerMillisecond = 0.998", "static let momentumDecayPerMillisecond = 0.99755"),
    ("T20 Control Center without the Globe key", "return controlCenter && start.x >= size.width * (1 - controlCenterFraction) ? .controlCenter : .menuBar", "return start.x >= size.width * (1 - controlCenterFraction) ? .controlCenter : .menuBar"),
    ("T21 Control Center across the top", "return controlCenter && start.x >= size.width * (1 - controlCenterFraction) ? .controlCenter : .menuBar", "return controlCenter ? .controlCenter : .menuBar"),
    ("T22 Control Center from the left quarter", "start.x >= size.width * (1 - controlCenterFraction)", "start.x <= size.width * controlCenterFraction"),
    ("T23 the quarter a third", "static let controlCenterFraction: CGFloat = 0.25", "static let controlCenterFraction: CGFloat = 0.34"),
    ("T24 the new screenshot's notice without the Mac's Desktop", "Mac 데스크탑에 저장하고 이 iPad로도", "이 iPad로"),
    ("T10 no snap", "            self.last = (last.point, time)\n            return last.point", "            self.last = (point, time)\n            return point"),
    ("T11 a snap of any distance", "hypot(point.x - last.point.x, point.y - last.point.y) <= Self.snap", "true"),
    ("T12 the snap's window 0.5 s", "static let interval: TimeInterval = 0.35", "static let interval: TimeInterval = 0.5"),
    ("T13 the smart zoom never comes back", "let total = zoomedIn ? -0.5 : 1.0", "let total = 1.0"),
    ("F1 a second pinch copies", "time - last <= Self.doublePinch { lastPinch = nil; return .keys(Self.cut) }", "time - last <= Self.doublePinch { lastPinch = nil; return row.action }"),
    ("F2 cut after cut", "            lastPinch = time\n            return row.action", "            lastPinch = time\n            return row.action".replace("lastPinch = time", "lastPinch = lastPinch ?? time")),
    ("F3 left redoes", "(3, .swipeLeft, .keys(undo))", "(3, .swipeLeft, .keys(redo))"),
    ("F4 three up is Mission Control", "(4, .swipeUp, .mac(.swipeUp))", "(3, .swipeUp, .mac(.swipeUp))"),
    ("F5 redo without shift", "modifiers: SystemShortcuts.command | SystemShortcuts.shift, usage: 0x1D", "modifiers: SystemShortcuts.command, usage: 0x1D"),
    ("F6 one tap undoes", "{ count == 2 ? undo : nil }", "{ count >= 1 ? undo : nil }"),
    ("C1 any angle", "        guard x >= 0.5 * y, y >= 0.5 * x else { return nil }\n", ""),
    ("C2 the corners swapped", "return left ? .screenshot : .screenshotTool", "return left ? .screenshotTool : .screenshot"),
    ("C3 any start", "guard inCorner(start, in: size), hypot", "guard hypot"),
    ("C4 no travel", "static let travel: CGFloat = 24", "static let travel: CGFloat = 0"),
    ("C5 the corner itself again (the resize handle's)", "static let handle: CGFloat = 44", "static let handle: CGFloat = 0"),
    ("C6 the left square from the edge", "return (point.x >= handle && point.x <= handle + band)", "return (point.x <= handle + band)"),
    ("C7 the right square to the edge", "|| (point.x <= size.width - handle && point.x >= size.width - handle - band)", "|| (point.x >= size.width - handle - band)"),
    ("T17 the top band any depth", "if start.y <= band, travel.dy > 0", "if travel.dy > 0"),
    ("T18 the right edge any way", "if start.x >= size.width - band, travel.dx < 0, -travel.dx > abs(travel.dy)",
     "if start.x >= size.width - band, travel.dx != 0"),
    ("T19 the clock at the left", "return (Double(1 - 30 / videoSize.width), Double(12 / videoSize.height))",
     "return (Double(30 / videoSize.width), Double(12 / videoSize.height))"),
]
PINCH = [
    ("P1 the magnifier's pinch the app's", "if magnifierOn { return .macZoomKeys }", "if magnifierOn && macTakesPinch { return .macZoomKeys }"),
    ("P2 the magnifier's keys the app's", "case .macZoomKeys: return zoomIn ? SystemShortcuts.macZoomIn : SystemShortcuts.macZoomOut", "case .macZoomKeys: return zoomIn ? SystemShortcuts.appZoomIn : SystemShortcuts.appZoomOut"),
    ("P3 a key every change", "let due = Int((total / Self.step).rounded(.towardZero))", "let due = Int(total.sign == .minus ? -1 : 1) * (sent + 1)"),
    ("P4 the guide left out of Settings' footnote", "조절합니다. \" + guide", "조절합니다.\""),
    ("P5 another toggle", "static let toggle = SystemShortcuts.macZoomToggle", "static let toggle = SystemShortcuts.macZoomIn"),
    ("P7 the button flips after the Mac reports", "mutating func toggle() { if !reported { on.toggle() } }", "mutating func toggle() { on.toggle() }"),
    ("P8 the Mac's word not kept", "        reported = true\n        on = zoomOn", "        on = zoomOn"),
    ("P9 a report without zoomOn turns it off", "guard let zoomOn else { return }", "let zoomOn = zoomOn ?? false"),
    ("P10 the shortcuts line for an unknown Mac", "zoomHotkeys == false ? \"Mac의", "zoomHotkeys != true ? \"Mac의"),
    ("P6 an iPad's pinch the picture's again", "        onIPad || on(stored:", "        on(stored:"),
]
TABLE_MUTANTS = [
    ("R1 a possible row with an empty cell", "| `handleTap`: 포인터를 옮긴 뒤 누르고 뗀다 |", "|  |"),
    ("R2 a row naming what is not in the sources", "`SmartZoom`, `handleTwoFingerDoubleTap`", "`SmartZoomNowhere`"),
    ("R3 미구현 without its reason", "미구현(탭마다 커서를 옮기면 hover로 열린 하위 메뉴가 닫히고, 화면 구석이면 핫 코너가 켜진다)", "미구현()"),
    ("R4 an approximate row with prose only", "`MacEdgeSwipe`(`clock`): 오른쪽", "오른쪽"),
]
caught = 0
total = len(CODE) + len(PINCH) + len(TABLE_MUTANTS)
for name, old, new, base in [(*m, orig) for m in CODE] + [(*m, porig) for m in PINCH]:
    if base.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {base.count(old)} times)"); continue
    pinch = base is porig
    src = os.path.join(OUT, "PinchRouting.swift" if pinch else "TouchHold.swift")
    open(src, "w").write(base.replace(old, new, 1))
    other = os.path.join(ROOT, "iOSClient/TouchHold.swift" if pinch else "iOSClient/PinchRouting.swift")
    exe = os.path.join(OUT, "mutant")
    if os.path.exists(exe): os.remove(exe)
    c = subprocess.run(["swiftc", "-O", src, other, os.path.join(ROOT, "iOSClient/TrackpadGestures.swift"), os.path.join(ROOT, "iOSClient/SystemShortcuts.swift"), os.path.join(ROOT, "iOSClient/DockScrub.swift"), os.path.join(SP, "main.swift"), "-o", exe],
                       capture_output=True, text=True)
    if c.returncode != 0:
        print(f"{name}: did not compile: {c.stderr.strip().splitlines()[0] if c.stderr.strip() else ''}"); continue
    r = subprocess.run([exe], capture_output=True, text=True, timeout=600)
    failed = [l for l in r.stdout.splitlines() if l.startswith("FAIL")]
    if r.returncode != 0:
        caught += 1; print(f"{name}: caught ({len(failed)} FAIL lines; first: {failed[0][:150] if failed else ''})")
    else:
        print(f"{name}: SURVIVED")
mroot = os.path.join(OUT, "refroot")
shutil.rmtree(mroot, ignore_errors=True)
os.makedirs(os.path.join(mroot, "docs"))
for d in ["iOSClient", "Sources"]: os.symlink(os.path.join(ROOT, d), os.path.join(mroot, d))
for name, old, new in TABLE_MUTANTS:
    if table.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {table.count(old)} times)"); continue
    open(os.path.join(mroot, "docs", "macos27-touch-reference.md"), "w").write(table.replace(old, new, 1))
    r = subprocess.run([sys.executable, os.path.join(SP, "reference.py"), mroot], capture_output=True, text=True)
    failed = [l for l in r.stdout.splitlines() if l.startswith("FAIL")]
    if r.returncode != 0:
        caught += 1; print(f"{name}: caught ({len(failed)} FAIL lines; first: {failed[0][:150] if failed else ''})")
    else:
        print(f"{name}: SURVIVED")
print(f"{caught} of {total} mutants caught")
sys.exit(0 if caught == total else 1)
