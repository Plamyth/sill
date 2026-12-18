"""H6, H7: each mutant changes MacParityHost.swift or MacParity.swift in one place, is compiled with the check by
build.sh and must make it fail. usage: mutants.py WORKTREE"""
import os, subprocess, sys, tempfile
WT = sys.argv[1]; HERE = os.path.dirname(os.path.abspath(__file__))
H = "Sources/SillHost/MacParityHost.swift"
P = "Sources/StreamProtocol/MacParity.swift"
MUTANTS = [
    # Window frames
    ("a window placed from the main display's origin", H, "let origin = display?.rect.origin ?? .zero", "let origin = CGPoint.zero"),
    ("a window across displays on the first display it touches", H, "let display = displays.first { $0.rect.contains(centre) }", "let display = displays.first { $0.rect.intersects(window.rect) }"),
    ("z always the front", H, "z: rank[window.id] ?? (front.count + index))", "z: 0)"),
    ("an unlisted window in front", H, "rank[window.id] ?? (front.count + index)", "rank[window.id] ?? -1"),
    ("the server's order reversed", H, "for (index, id) in front.enumerated() where rank[id] == nil { rank[id] = index }", "for (index, id) in front.enumerated() where rank[id] == nil { rank[id] = front.count - index }"),
    ("size dropped", H, "width: Double(window.rect.width), height: Double(window.rect.height),", "width: 0, height: 0,"),
    # The title bar
    ("the back window wins", P, "under.min(by: { $0.frame.z < $1.frame.z })", "under.max(by: { $0.frame.z < $1.frame.z })"),
    ("the whole window is a bar", P, "guard y - f.y < titleBarHeight, x - f.x >= trafficLightsWidth else { return nil }", "guard x - f.x >= trafficLightsWidth else { return nil }"),
    ("the traffic lights are a bar", P, "guard y - f.y < titleBarHeight, x - f.x >= trafficLightsWidth else { return nil }", "guard y - f.y < titleBarHeight else { return nil }"),
    ("the bar one point too tall", P, "y - f.y < titleBarHeight,", "y - f.y <= titleBarHeight,"),
    ("any display", P, "windows.filter { $0.frame.display == display && $0.frame.contains(x, y) }", "windows.filter { $0.frame.contains(x, y) }"),
    ("the far edge inside", P, "px >= x && px < x + width && py >= y && py < y + height", "px >= x && px <= x + width && py >= y && py <= y + height"),
    ("a bar of a window behind the front one", P, "guard let front = under.min(by: { $0.frame.z < $1.frame.z }) else { return nil }", "guard let front = under.first(where: { $0.frame.y + titleBarHeight > y }) ?? under.first else { return nil }"),
    # Text focus
    ("a read-only text view is text", H, "if editable == false { return false }", ""),
    ("an editable thing of any role is not text", H, "return editable == true\n", "return false\n"),
    ("a search field is not text", H, '"AXTextArea", "AXComboBox", "AXSearchField"]', '"AXTextArea", "AXComboBox"]'),
    ("one sample settles a change", H, "static let settle = 2", "static let settle = 1"),
    ("three samples to settle", H, "static let settle = 2", "static let settle = 3"),
    ("the first reading waits", H, "if seen >= Self.settle || told.textFocus == nil {", "if seen >= Self.settle {"),
    ("unreadable counts as not text", H, "        } else {\n            candidate = nil; seen = 0\n        }", "        } else {\n            candidate = false; seen += 1; if seen >= Self.settle { next.textFocus = false }\n        }"),
    ("unreadable keeps the streak", H, "        } else {\n            candidate = nil; seen = 0\n        }", "        } else {\n        }"),
    ("the same state told again", H, "guard next != told else { return nil }", ""),
    ("zoom never told", H, "if let zoomOn { next.zoomOn = zoomOn }", ""),
    ("the hotkeys never told", H, "if let zoomHotkeys { next.zoomHotkeys = zoomHotkeys }", ""),
    ("a sample without zoom forgets it", H, "        var next = told\n", "        var next = MacState(textFocus: told.textFocus)\n"),
    ("a joining device told nothing new", H, "package mutating func reset() { told = MacState(); candidate = nil; seen = 0 }", "package mutating func reset() { candidate = nil; seen = 0 }"),
    # Names
    ("a name without the second's count", H, "while taken(name) && n < 1000 { n += 1; name = \"\\(base) \\(n).png\" }", ""),
    ("24-hour clock", H, "yyyy-MM-dd 'at' h.mm.ss a", "yyyy-MM-dd 'at' H.mm.ss a"),
    ("colons in the name", H, "h.mm.ss a", "h:mm:ss a"),
    # The wire
    ("a refusal with a picture taken", P, "guard result.ok ? !file.isEmpty : file.isEmpty else { return nil }", "guard result.ok ? !file.isEmpty : true else { return nil }"),
    ("ok with no picture taken", P, "guard result.ok ? !file.isEmpty : file.isEmpty else { return nil }", "guard result.ok ? true : file.isEmpty else { return nil }"),
    ("a header past the payload read", P, "guard length > 0, d.count >= 4 + length,", "guard length > 0,"),
    ("an older host's list names a feature", P, "list?.contains(feature) ?? false", "list?.contains(feature) ?? true"),
]
caught = 0
for name, rel, old, new in MUTANTS:
    src = open(os.path.join(WT, rel)).read()
    if src.count(old) != 1:
        print(f"{name}: NOT APPLIED (pattern found {src.count(old)} times)"); continue
    with tempfile.TemporaryDirectory() as t:
        exe = os.path.join(t, "c")
        mf = os.path.join(t, os.path.basename(rel)); open(mf, "w").write(src.replace(old, new, 1))
        subprocess.run([os.path.join(HERE, "build.sh"), WT, exe, f"{os.path.basename(rel)}={mf}"], capture_output=True, text=True)
        if not os.path.exists(exe): print(f"{name}: did not compile"); continue
        r = subprocess.run([exe], capture_output=True, text=True, timeout=600)
        failed = [l for l in r.stdout.splitlines() if l.startswith("FAIL")]
        if r.returncode != 0:
            caught += 1
            print(f"{name}: caught ({len(failed)} FAIL lines; first: {failed[0][:120] if failed else r.stdout.strip()[-120:]})")
        else:
            print(f"{name}: SURVIVED")
print(f"mutants caught: {caught} of {len(MUTANTS)}")
sys.exit(0 if caught == len(MUTANTS) else 1)
