import Foundation

final class Fake { var started = 0, stopped = 0; var fails = false; var hold: Duration = .zero }
struct Refused: Error {}
var failures = 0, checks = 0
func check(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }

@MainActor func early(_ fake: Fake, life: Duration = .seconds(5)) -> EarlyCapture<Fake> {
    EarlyCapture(fake, shape: shape, life: life, start: { f in
        try? await Task.sleep(for: f.hold)
        if f.fails { throw Refused() }
        f.started += 1
    }, stop: { $0.stopped += 1 })
}
let shape = EarlyCapture<Fake>.Shape(display: 25, width: 2732, height: 2048, fps: 120)

@MainActor func run() async {
    var f = Fake(); f.hold = .milliseconds(50)
    var e = early(f, life: .milliseconds(150))
    check(await e.take(shape) === f && f.started == 1, "a stream takes the capture once it has started")
    check(await e.take(shape) == nil, "it is given once")
    try? await Task.sleep(for: .milliseconds(250))
    check(f.stopped == 0, "a taken capture is not stopped when its life ends")

    for other in [EarlyCapture<Fake>.Shape(display: 1, width: 2732, height: 2048, fps: 120),
                  .init(display: 25, width: 1366, height: 2048, fps: 120), .init(display: 25, width: 2732, height: 1024, fps: 120),
                  .init(display: 25, width: 2732, height: 2048, fps: 60)] {
        f = Fake(); e = early(f)
        check(await e.take(other) == nil && f.stopped == 1, "another shape does not get it, and it is stopped: \(other)")
        check(await e.take(shape) == nil, "nor does its own shape after that")
    }

    f = Fake(); f.fails = true; e = early(f)
    check(await e.take(shape) == nil, "one that did not start is not given")

    f = Fake(); e = early(f, life: .milliseconds(80))
    try? await Task.sleep(for: .milliseconds(250))
    check(f.stopped == 1, "one nobody takes is stopped")
    check(await e.take(shape) == nil, "and not given afterwards")

    let h = CaptureHandoff<Int>(); var got: [Int] = [], gone = 0
    h.frame(1); h.frame(2)
    h.connect(onFrame: { got.append($0) }, onStopped: { gone += 1 })
    check(got == [2], "the last frame before the taking comes first, alone")
    h.frame(3)
    check(got == [2, 3] && gone == 0, "later frames come as they are made")
    h.stop()
    check(gone == 1, "a stop after the taking is told")

    let dead = CaptureHandoff<Int>(); got = []; gone = 0
    dead.frame(1); dead.stop()
    dead.connect(onFrame: { got.append($0) }, onStopped: { gone += 1 })
    check(gone == 1 && got.isEmpty, "a stop before the taking is told at the taking, with no old frame")
    print("early capture: \(checks - failures) of \(checks) passed"); exit(failures == 0 ? 0 : 1)
}
Task { @MainActor in await run() }
dispatchMain()
