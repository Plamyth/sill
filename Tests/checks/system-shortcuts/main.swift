import Foundation

var checks = 0, failures = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok { failures += 1; print("FAIL " + what()) }
}
typealias S = SystemShortcuts
let cmd = S.command, shift = S.shift, opt = S.option, caps: UInt64 = 1 << 16

// What is asked for.
for name in ["⌘Space", "⌘Tab", "⌘⇧Tab", "⌘H", "⌘⌥D"] {
    check(S.all.contains { $0.name == name }, "\(name) is asked for")
}
check(S.shortcut(input: " ", modifiers: cmd)?.usage == 0x2C, "⌘Space goes as Space with ⌘")
check(S.shortcut(input: " ", modifiers: cmd | caps)?.name == "⌘Space", "Caps Lock on does not change the chord")
check(S.shortcut(input: " ", modifiers: S.control) == nil, "⌃Space stays iPadOS's keyboard switch (never claimed)")
check(S.shortcut(input: "\t", modifiers: cmd | shift)?.name == "⌘⇧Tab" && S.shortcut(input: "\t", modifiers: cmd)?.name == "⌘Tab", "⌘Tab and ⌘⇧Tab apart")
check(S.shortcut(input: "H", modifiers: cmd)?.usage == 0x0B, "an uppercase input still names ⌘H")
check(S.shortcut(input: "d", modifiers: cmd) == nil && S.shortcut(input: "d", modifiers: cmd | opt)?.usage == 0x07, "⌘D is not ⌘⌥D")
check(S.shortcut(usage: 0x2C, modifiers: cmd)?.name == "⌘Space" && S.shortcut(usage: 0x2C, modifiers: 0) == nil, "GameController's Space is a shortcut only with ⌘")
check(S.all.allSatisfy { $0.modifiers & cmd != 0 }, "every one is a ⌘ chord")
check(!S.all.contains { $0.input == "q" }, "never ⌘Q")
check(Set(S.all.map(\.name)).count == S.all.count, "no shortcut twice")
// The Mac's Accessibility Zoom (build 113): asked for over iPadOS's own Zoom, by both channels.
check(S.shortcut(input: "8", modifiers: cmd | opt)?.usage == 0x25 && S.shortcut(usage: 0x25, modifiers: cmd | opt)?.name == "⌥⌘8", "⌥⌘8, zoom on and off")
check(S.shortcut(input: "=", modifiers: cmd | opt)?.usage == 0x2E && S.shortcut(usage: 0x2E, modifiers: cmd | opt)?.name == "⌥⌘=", "⌥⌘=, zoom in")
check(S.shortcut(input: "-", modifiers: cmd | opt)?.usage == 0x2D && S.shortcut(usage: 0x2D, modifiers: cmd | opt)?.name == "⌥⌘-", "⌥⌘-, zoom out")
check(S.shortcut(input: "\\", modifiers: cmd | opt)?.usage == 0x31, "⌥⌘\\, smooth images")
check(S.shortcut(input: "=", modifiers: cmd) == nil && S.shortcut(input: "-", modifiers: cmd) == nil, "an app's ⌘= and ⌘- stay the app's own, not claimed")
check(S.all.contains(S.macZoomToggle) && S.all.contains(S.macZoomIn) && S.all.contains(S.macZoomOut), "the magnifier's and the pinch's keys are the keyboard's")

// No stuck key: each press is its key down and up, together, with the same modifiers.
for s in S.all {
    let p = S.press(s)
    check(p.count == 2 && p[0].down && !p[1].down && p[0].usage == p[1].usage && p[0].modifiers == p[1].modifiers,
          "\(s.name): down and up at once")
}

// The gate: one press heard twice goes once.
let space = S.all[0], tab = S.all[1]
do {
    var g = S.Gate()
    check(g.fire(space, via: .gameController, at: 1.0), "the first channel's press goes")
    check(!g.fire(space, via: .uikit, at: 1.05), "the other channel's echo does not")
    check(g.fire(space, via: .uikit, at: 2.0), "a later press goes")
    check(!g.fire(space, via: .gameController, at: 2.1), "and its echo does not")
    check(g.fire(space, via: .uikit, at: 3.0) && g.fire(space, via: .uikit, at: 3.1), "one channel alone: every press goes")
    var h = S.Gate()
    check(h.fire(space, via: .uikit, at: 1.0) && h.fire(space, via: .gameController, at: 1.0 + S.Gate.window + 0.01),
          "past the window it is another press")
    var k = S.Gate()
    check(k.fire(space, via: .uikit, at: 1.0) && k.fire(tab, via: .gameController, at: 1.01), "another shortcut is never an echo")
}
// ⌘Tab Tab Tab, each heard by both channels in either order: three tabs.
var rng = SystemRandomNumberGenerator()
var bad = 0
for _ in 0..<10_000 {
    var g = S.Gate()
    let presses = Int.random(in: 1...6, using: &rng)
    var t = 0.0, sent = 0
    for _ in 0..<presses {
        t += Double.random(in: 0.3...0.8, using: &rng)
        let both = Bool.random(using: &rng)
        let first: S.Channel = Bool.random(using: &rng) ? .uikit : .gameController
        if g.fire(tab, via: first, at: t) { sent += 1 }
        if both, g.fire(tab, via: first == .uikit ? .gameController : .uikit, at: t + Double.random(in: 0...0.2, using: &rng)) { sent += 1 }
    }
    if sent != presses { bad += 1 }
}
check(bad == 0, "10,000 runs of ⌘Tab presses, heard once or twice: each press goes exactly once (\(bad) bad)")

print(failures == 0 ? "system-shortcuts: \(checks) checks, 0 failed" : "system-shortcuts: \(failures) of \(checks) failed")
exit(failures == 0 ? 0 : 1)
