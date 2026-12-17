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
    func keeper() -> DockKeeper {
        DockKeeper(
            readAutohide: { self.failRead ? nil : self.autohide },
            writeAutohide: { on in
                self.dockWrites.append(on)
                if self.failDockWrite { return false }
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

// A Dock already shown: nothing written, nothing recorded, nothing restored (the user may turn autohide on meanwhile).
do {
    let w = World(); w.autohide = false; let k = w.keeper()
    check(k.apply(clients: 1) == .unchanged && w.record == nil && w.dockWrites.isEmpty, "shown Dock left alone")
    w.autohide = true      // the user hides it while connected: not ours to undo at the end
    check(k.apply(clients: 0) == .unchanged && w.autohide == true, "restore without a record does not touch the Dock")
}

// The user shows the Dock again while connected, then another device joins: their choice is not undone.
do {
    let w = World(); let k = w.keeper(); _ = k.apply(clients: 1)
    w.autohide = true
    check(k.apply(clients: 2) == .unchanged && w.autohide == true && w.dockWrites == [false], "a second device does not undo the user's choice")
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

print("dock-keeper: \(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
