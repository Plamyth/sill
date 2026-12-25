import CoreGraphics
import Foundation

// DockKeeper (H1): the Dock stays shown while a device is connected and comes back as the user had it. A fake
// Mac: the Dock's autohide, the record, and writes that can fail. Every case also repeats its last call, which
// must change nothing (idempotent), and a "crash" is a new keeper over the same world.

var failures = 0, checks = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL (line \(line)): \(what())") }
}

final class World {
    var autohide: Bool? = true
    var record: DockKeeper.Record?
    var dockWrites: [Bool] = []
    var failDockWrite = false, failRecordStore = false, failRecordClear = false, failRead = false
    /// A write that reports failure although the Dock took it (a read-back that came too late).
    var dockTakesFailedWrite = false
    func keeper() -> DockKeeper {
        DockKeeper(
            readAutohide: { self.failRead ? nil : self.autohide },
            writeAutohide: { on in
                self.dockWrites.append(on)
                if self.failDockWrite { if self.dockTakesFailedWrite { self.autohide = on }; return false }
                self.autohide = on; return true
            },
            loadRecord: { self.record },
            storeRecord: { r in
                if r == nil ? self.failRecordClear : self.failRecordStore { return false }
                self.record = r; return true
            })
    }
}

// A Dock that hides itself: shown while connected, back at the last device's leaving.
do {
    let w = World(); let k = w.keeper()
    check(k.apply(clients: 1) == .holding, "first device holds the Dock")
    check(w.autohide == false && w.record == .init(originalAutohide: true), "autohide off, original kept: \(String(describing: w.autohide))")
    check(k.apply(clients: 1) == .unchanged && k.apply(clients: 2) == .unchanged, "more devices change nothing")
    check(w.dockWrites == [false], "one write while connected: \(w.dockWrites)")
    check(k.apply(clients: 0) == .restored, "last device restores")
    check(w.autohide == true && w.record == nil, "autohide back on, record gone")
    check(k.apply(clients: 0) == .unchanged && w.dockWrites == [false, true], "a repeat of the restore writes nothing")
}

// A Dock already shown: nothing written, nothing recorded, nothing restored.
do {
    let w = World(); w.autohide = false; let k = w.keeper()
    check(k.apply(clients: 1) == .unchanged && w.record == nil && w.dockWrites.isEmpty, "shown Dock left alone")
    check(k.apply(clients: 0) == .unchanged && w.autohide == false && w.dockWrites.isEmpty, "restore without a record does not touch the Dock")
}

// 2026-12-18 user decision: while a device is connected the Dock is shown, whatever hides it meanwhile. A Dock that
// was shown at the start and is hidden later is held from then on, and comes back hidden, as it was last.
do {
    let w = World(); w.autohide = false; let k = w.keeper()
    _ = k.apply(clients: 1)
    w.autohide = true
    check(k.apply(clients: 1) == .holding && w.autohide == false && w.record == .init(originalAutohide: true), "hidden later: held")
    check(k.apply(clients: 0) == .restored && w.autohide == true && w.record == nil, "and back hidden at the end")
}

// Hidden again while holding (the user, System Settings, the OS): the next call, another device or the host's
// two-second look, shows it again; the record keeps the value from before the first device.
do {
    let w = World(); let k = w.keeper(); _ = k.apply(clients: 1)
    w.autohide = true
    check(k.apply(clients: 2) == .reshown && w.autohide == false && w.dockWrites == [false, false], "a hidden Dock is shown again: \(w.dockWrites)")
    check(w.record == .init(originalAutohide: true), "the original is the one from before the first device")
    check(k.apply(clients: 2) == .unchanged && w.dockWrites == [false, false], "a repeat writes nothing")
    w.autohide = true; w.failDockWrite = true
    if case .failed = k.apply(clients: 1) {} else { check(false, "a re-show that does not take is a failure") }
    check(w.record == .init(originalAutohide: true), "a failed re-show keeps the record")
    w.failDockWrite = false
    check(k.apply(clients: 1) == .reshown && w.autohide == false, "the next look shows it")
    check(k.apply(clients: 0) == .restored && w.autohide == true && w.record == nil, "the last device puts the user's value back")
}

// The Dock's read-back came too late: the write says it failed, yet the Dock reads shown. The record stays, so
// the Dock still comes back hidden at the end.
do {
    let w = World(); w.failDockWrite = true; w.dockTakesFailedWrite = true; let k = w.keeper()
    if case .failed = k.apply(clients: 1) {} else { check(false, "a write that says it failed is a failure") }
    check(w.autohide == false && w.record == .init(originalAutohide: true), "a Dock that changed keeps its record")
    w.failDockWrite = false; w.dockTakesFailedWrite = false
    check(k.apply(clients: 0) == .restored && w.autohide == true, "and comes back hidden")
}

// A crash or a quit with a device connected: the record survives, the next launch (no clients) restores.
do {
    let w = World(); _ = w.keeper().apply(clients: 1)
    let after = w.keeper()                     // a new process over the same world
    check(after.apply(clients: 0) == .restored && w.autohide == true && w.record == nil, "restart restores the Dock")
    check(w.dockWrites == [false, true], "exactly one write each way: \(w.dockWrites)")
}

// A restart while the device reconnects first: still holding, no second record or write.
do {
    let w = World(); _ = w.keeper().apply(clients: 1)
    check(w.keeper().apply(clients: 1) == .unchanged && w.dockWrites == [false], "reconnect after a crash holds once")
}

// Failures converge on the next call.
do {
    let w = World(); w.failRecordStore = true; let k = w.keeper()
    check(k.apply(clients: 1) != .holding && w.autohide == true && w.dockWrites.isEmpty, "no record, no change to the Dock")
    w.failRecordStore = false; w.failDockWrite = true
    if case .failed = k.apply(clients: 1) {} else { check(false, "a Dock that refuses is a failure") }
    check(w.record == nil && w.autohide == true, "a write that did not take leaves no record of a change")
    w.failDockWrite = false
    check(k.apply(clients: 1) == .holding, "the next call succeeds")
    w.failDockWrite = true
    if case .failed = k.apply(clients: 0) {} else { check(false, "a restore that does not take is a failure") }
    check(w.record != nil, "the record stays until the Dock is back")
    w.failDockWrite = false; w.failRecordClear = true
    if case .failed = k.apply(clients: 0) {} else { check(false, "a record that stays is a failure") }
    check(w.autohide == true, "the Dock is back even so")
    w.failRecordClear = false
    check(k.apply(clients: 0) == .restored && w.record == nil && w.autohide == true, "and the record goes next time")
    let r = World(); r.failRead = true
    if case .failed = r.keeper().apply(clients: 1) {} else { check(false, "an unreadable Dock is a failure") }
    check(r.record == nil && r.dockWrites.isEmpty, "unreadable: nothing written")
}

// The Dock's display (needsMove): restarted only when it is read on a display that is not the main one, and not again
// within the gap. The field's arrangement on 2026-12-18: the work screen (1366x1024) main at the origin, the GX320 left
// of it, the SAMSUNG left of that; the Dock's window is the frame of the display it is on.
do {
    let work = CGRect(x: 0, y: 0, width: 1366, height: 1024)
    let gx = CGRect(x: -1440, y: -1139, width: 1440, height: 2560)
    let samsung = CGRect(x: -5280, y: -1139, width: 3840, height: 2160)
    check(DockKeeper.needsMove(dock: [gx], main: work, sinceRestart: nil), "a Dock on the GX320 is moved")
    check(DockKeeper.needsMove(dock: [samsung], main: work, sinceRestart: nil), "a Dock on the SAMSUNG is moved")
    check(!DockKeeper.needsMove(dock: [work], main: work, sinceRestart: nil), "a Dock on the work screen is left alone")
    check(!DockKeeper.needsMove(dock: [gx, work], main: work, sinceRestart: nil), "one of its windows on the main display: left alone")
    check(!DockKeeper.needsMove(dock: [], main: work, sinceRestart: nil), "a Dock that cannot be read is not restarted")
    check(!DockKeeper.needsMove(dock: [.null, .zero, .infinite], main: work, sinceRestart: nil), "frames that are not frames are not read")
    check(!DockKeeper.needsMove(dock: [gx], main: .null, sinceRestart: nil), "no main display: nothing")
    check(!DockKeeper.needsMove(dock: [.zero, .null], main: CGRect(x: 1512, y: 0, width: 1366, height: 1024), sinceRestart: nil),
          "an empty frame away from the main display is still not a Dock read")
    check(!DockKeeper.needsMove(dock: [gx], main: work, sinceRestart: 0), "no second restart at once")
    check(!DockKeeper.needsMove(dock: [gx], main: work, sinceRestart: DockKeeper.restartGap - 0.1), "nor within the gap")
    check(DockKeeper.needsMove(dock: [gx], main: work, sinceRestart: DockKeeper.restartGap), "after the gap, once more")
    // The arrangement put back: the panel main again, the Dock left on the iPad's screen now right of everything.
    let panel = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let ipad = CGRect(x: 1512, y: 0, width: 1366, height: 1024)
    check(DockKeeper.needsMove(dock: [ipad], main: panel, sinceRestart: 30), "after the restore the Dock follows the main display")
    check(!DockKeeper.needsMove(dock: [panel], main: panel, sinceRestart: nil), "already there after the restore: nothing")
    // A Dock on the left or right side: its window is still its display's frame, whose middle decides.
    check(!DockKeeper.needsMove(dock: [CGRect(x: 0, y: 0, width: 80, height: 1024)], main: work, sinceRestart: nil), "a narrow window on the main display")
    // Repeats: with a restart counted, a model of calls every second for a minute restarts at most once per gap.
    var restarted: [Double] = []
    for t in stride(from: 0.0, through: 60, by: 1) where DockKeeper.needsMove(dock: [gx], main: work, sinceRestart: restarted.last.map { t - $0 }) {
        restarted.append(t)
    }
    check(restarted.count == 7 && zip(restarted, restarted.dropFirst()).allSatisfy { $1 - $0 >= DockKeeper.restartGap }, "at most one per gap: \(restarted)")
}

// Off the main thread, in the order asked: `applyNow` waits for a call the Dock is slow to answer, and `applyLater` does not.
do {
    let slow = DispatchSemaphore(value: 0)
    var log: [String] = [], hidden = true, record: DockKeeper.Record?
    let keeper = DockKeeper(readAutohide: { hidden },
                            writeAutohide: { on in if !on { _ = slow.wait(timeout: .now() + 2) }; hidden = on; log.append("autohide \(on)"); return true },
                            loadRecord: { record }, storeRecord: { record = $0; return true })
    keeper.applyLater(clients: 1)
    check(log.isEmpty, "applyLater does not wait for the Dock")
    slow.signal()
    keeper.applyNow(clients: 0)
    check(log == ["autohide false", "autohide true"] && hidden && record == nil, "the last call wins, after the one before it: \(log)")
}

print("dock-keeper: \(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
