import AppKit

var checks = 0, failures = 0
func check(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }
func spin(_ seconds: Double, until done: () -> Bool = { false }) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
}
let out = URL(fileURLWithPath: CommandLine.arguments[1])
func script(_ name: String, _ body: String) -> URL {
    let url = out.appendingPathComponent(name)
    try! ("#!/bin/bash\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
    try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}
func lines(_ name: String) -> [String] {
    ((try? String(contentsOf: out.appendingPathComponent(name), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
}
for f in ["starts.txt", "looks.txt"] { try? FileManager.default.removeItem(at: out.appendingPathComponent(f)) }

let look = MenuIconLook(glyph: "streaming", toolTip: "한 줄\n두 줄", label: "Sill")
check(look.line.filter { $0 == 10 }.count == 1, "a look is one line, whatever its text")
check((try? JSONDecoder().decode(MenuIconLook.self, from: look.line)) == look, "and reads back")
check(MenuIconLook.click("12.5 -40.0") == CGPoint(x: 12.5, y: -40), "a click's point")
check(["", "1", "1 2 3", "a b", "nan 1"].allSatisfy { MenuIconLook.click($0) == nil }, "what is no point is no click")

MainActor.assumeIsolated {
    var clicks: [CGPoint] = [], gaveUp = 0
    // Clicks arrive, split or together; the looks go in, the last one again to a process started anew, equal ones once.
    let talker = script("talker", "echo x >> '\(out.path)/starts.txt'; printf '10 2'; sleep 0.2; printf '0\\nnoise\\n30 40\\n'; while read -r l; do echo \"$l\" >> '\(out.path)/looks.txt'; done")
    let icon = MenuIconProcess(executable: talker, onClick: { clicks.append($0) }, onGivenUp: { gaveUp += 1 })
    icon.show(look); icon.show(look)
    spin(4) { clicks.count == 2 && lines("looks.txt").count == 1 }
    spin(0.3)
    check(clicks == [CGPoint(x: 10, y: 20), CGPoint(x: 30, y: 40)], "both clicks, whole: \(clicks)")
    check(lines("looks.txt").count == 1 && lines("starts.txt").count == 1 && gaveUp == 0, "an equal look is not sent again")

    var given = 0
    let bad = script("bad", "echo x >> '\(out.path)/bad.txt'; exit 1")
    try? FileManager.default.removeItem(at: out.appendingPathComponent("bad.txt"))
    let ending = MenuIconProcess(executable: bad, onClick: { _ in }, onGivenUp: { given += 1 })
    spin(6) { given > 0 }; spin(0.5)
    check(given == 1 && lines("bad.txt").count == 3, "started three times, then given up once: \(lines("bad.txt").count), \(given)")
    var missing = 0
    let none = MenuIconProcess(executable: out.appendingPathComponent("none"), onClick: { _ in }, onGivenUp: { missing += 1 })
    check(missing == 1, "one that cannot start is given up at once")
    withExtendedLifetime((icon, ending, none)) {}
}

// The icon itself.
let real = Process(), pipe = Pipe()
real.executableURL = out.appendingPathComponent("SillMenuIcon")
real.standardInput = pipe
try! real.run()
pipe.fileHandleForWriting.write(Data("garbage\n".utf8) + look.line + MenuIconLook(glyph: "unknown", toolTip: "", label: "", menuOpen: true).line)
spin(2)
check(real.isRunning, "it runs on past a line it cannot read and a glyph it does not know")
try! pipe.fileHandleForWriting.close()
spin(3) { !real.isRunning }
check(!real.isRunning, "it ends when the app's end of its input closes")
if real.isRunning { real.terminate() }

print("menu-icon: \(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
