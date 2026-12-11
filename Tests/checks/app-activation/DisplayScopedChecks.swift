import Foundation
import CoreGraphics
import StreamProtocol

@main struct DisplayScopedChecks {
    typealias Operation = DisplayScopedApplicationActivation<Int>
    @MainActor final class Desktop {
        var allowed = true, pids: [Int32] = [42]
        var windows: [Operation.Window] = [.init(id: 1, pid: 42, frame: CGRect(x: -800, y: 30, width: 400, height: 300)),
                                         .init(id: 2, pid: 42, frame: CGRect(x: 30, y: 30, width: 400, height: 300))]
        var live: [UInt32: CGRect] = [:]
        var effects: [String] = [], pauses = 0, reads = 0
        var focusOK = true, moveOK = true, raiseOK = true, activateOK = true, resolveOK = true
        var launchPID: Int32? = 51, onLaunch: (() -> Void)?, onRead: (() -> Void)?, onFrame: (() -> Void)?
        var onMove: (() -> Void)?, onRaise: (() -> Void)?, onKey: (() -> Void)?, onActivate: (() -> Void)?, onPause: (() -> Void)?
        var snapshotOK = true, frameOK = true
        var failures: [String] = []
        var axCount: Int? = nil
        var ignoreMove = false, replaceElement = false
        let target = CGRect(x: -1000, y: 0, width: 1000, height: 800)
        func operation() -> Operation {
            Operation(runningPIDs: { self.pids }, windows: {
                self.reads += 1; self.onRead?(); return self.snapshotOK ? self.windows : nil
            }, axWindowCount: { _ in self.axCount }, launch: {
                self.effects.append("launch"); self.onLaunch?()
                if let pid = self.launchPID { self.pids = [pid] }
                return self.launchPID
            }, resolve: { self.resolveOK ? Int($0.id) : nil }, frame: { window, token in
                self.onFrame?()
                guard self.frameOK, !self.replaceElement, self.windows.contains(where: { $0.id == window.id && $0.pid == window.pid }), token == Int(window.id) else { return nil }
                return self.live[window.id] ?? self.windows.first(where: { $0.id == window.id })?.frame
            }, move: { token, point in
                self.effects.append("move:\(token)"); self.onMove?()
                if self.moveOK && !self.ignoreMove, let i = self.windows.firstIndex(where: { Int($0.id) == token }) {
                    self.live[UInt32(token)] = CGRect(origin: point, size: self.windows[i].frame.size)
                }
                return self.moveOK
            }, raise: { token in self.effects.append("raise:\(token)"); self.onRaise?(); return self.raiseOK },
            makeKey: { token in self.effects.append("key:\(token)"); self.onKey?() },
            activate: { pid in self.effects.append("activate:\(pid)"); self.onActivate?(); return self.activateOK },
            focused: { _, _ in self.focusOK }, pause: { self.pauses += 1; self.onPause?(); await Task.yield() }, reportFailure: { self.failures.append($0) })
        }
        func perform(_ id: UInt32? = nil) async -> ApplicationActivationResult.Status {
            await operation().perform(windowID: id, bounds: target, current: { self.allowed })
        }
    }
    @MainActor static func main() async {
        var checks = 0
        func check(_ value: Bool, _ label: String) { checks += 1; precondition(value, label) }
        let diagnosticsOnly = CommandLine.arguments.contains("--diagnostics-only")
        if diagnosticsOnly {
            for reason in ["sc-snapshot", "pid", "no-target-window", "resolve", "frame", "placement", "raise", "activate", "focus-timeout"] {
                let d = Desktop()
                switch reason {
                case "sc-snapshot": d.snapshotOK = false
                case "pid": d.pids = [42, 43]
                case "no-target-window": d.windows.removeFirst()
                case "resolve": d.resolveOK = false
                case "frame": d.frameOK = false
                case "placement": d.onFrame = { d.live[1] = CGRect(x: 20, y: 20, width: 400, height: 300) }
                case "raise": d.raiseOK = false
                case "activate": d.activateOK = false
                case "focus-timeout": d.focusOK = false
                default: preconditionFailure()
                }
                check(await d.perform() == .failed && d.failures == [reason], "one precise fixed failure code " + reason)
            }
            let success = Desktop()
            check(await success.perform(1) == .activated && success.failures.isEmpty, "exact same-display success emits no failure")
            let revoked = Desktop(); revoked.onRead = { revoked.allowed = false }
            check(await revoked.perform(1) == .refused && revoked.failures.isEmpty && revoked.effects.isEmpty, "revocation preserves refused and zero diagnostic/effect")
            let noop = Desktop(); noop.windows.removeFirst()
            var operation = noop.operation(); operation.reportFailure = { _ in }
            check(await operation.perform(windowID: 2, bounds: noop.target, current: { true }) == .failed, "noop callback does not change exact other-display rejection")
        }
        if !diagnosticsOnly {
        do {
            let d = Desktop(); let status = await d.perform()
            check(status == .activated && d.effects == ["raise:1", "key:1", "activate:42"], "same target window wins; no launch/move or foreign window effect")
        }
        for exact in [UInt32(2), 99] {
            let d = Desktop(); check(await d.perform(exact) == .failed && d.effects.isEmpty, "exact foreign/missing never substitutes another target window")
        }
        for state in ["other monitor", "no window", "duplicate PID", "AX missing", "AX identity replaced", "focus failed", "raise failed", "activate failed"] {
            let d = Desktop()
            switch state {
            case "other monitor": d.windows.removeFirst()
            case "no window": d.windows = []
            case "duplicate PID": d.pids = [42, 43]
            case "AX missing": d.resolveOK = false
            case "AX identity replaced": d.replaceElement = true
            case "focus failed": d.focusOK = false
            case "raise failed": d.raiseOK = false
            case "activate failed": d.activateOK = false
            default: break
            }
            check(await d.perform() == .failed, state)
            check(!d.effects.contains(where: { $0.hasPrefix("move") || $0 == "launch" }), "existing windows never moved/reopened")
        }
        for cut in ["read", "frame", "raise", "key", "activate"] {
            let d = Desktop()
            let revoke = { d.allowed = false }
            switch cut {
            case "read": d.onRead = revoke
            case "frame": d.onFrame = revoke
            case "raise": d.onRaise = revoke
            case "key": d.onKey = revoke
            default: d.onActivate = revoke
            }
            check(await d.perform() != .activated, "revocation at " + cut)
            if cut == "read" || cut == "frame" { check(d.effects.isEmpty, "pre-effect revocation") }
            if cut == "raise" { check(d.effects == ["raise:1"], "raise revocation prevents key/activate") }
            if cut == "key" { check(d.effects == ["raise:1", "key:1"], "key revocation prevents activate") }
        }
        for state in ["move new", "already target", "too big", "move failed", "move ignored", "no window", "wrong PID", "reused ID", "revoked launch", "revoked move", "replaced after move", "delayed window"] {
            let d = Desktop(); d.pids = []; d.windows = [.init(id: 8, pid: 70, frame: CGRect(x: 30, y: 30, width: 400, height: 300))]
            d.onLaunch = {
                if state != "no window" && state != "delayed window" {
                    d.windows.append(.init(id: state == "reused ID" ? 8 : 3, pid: state == "wrong PID" ? 52 : 51,
                        frame: CGRect(x: state == "already target" ? -800 : 30, y: 50, width: state == "too big" ? 1100 : 400, height: 300)))
                }
                if state == "revoked launch" { d.allowed = false }
            }
            if state == "move failed" { d.moveOK = false }
            if state == "move ignored" { d.ignoreMove = true }
            if state == "revoked move" { d.onMove = { d.allowed = false } }
            if state == "replaced after move" { d.onMove = { d.replaceElement = true } }
            if state == "delayed window" { d.onPause = { if d.pauses == 2 { d.windows.append(.init(id: 3, pid: 51, frame: CGRect(x: 30, y: 50, width: 400, height: 300))) } } }
            let status = await d.perform()
            let success = ["move new", "already target", "delayed window"].contains(state)
            check((status == .activated) == success, state)
            check(d.effects.filter { $0 == "launch" }.count == 1, "one launch only " + state)
            check(!d.effects.contains("move:8"), "pre-launch window untouched")
            check(d.pauses <= 15, "bounded polls " + state)
            if success { check(d.target.contains(d.live[3] ?? d.windows.last!.frame), "readback frame contained") }
            if state == "move ignored" || state == "revoked move" || state == "replaced after move" {
                check(!d.effects.contains("raise:3"), "no focus before verified placement")
            }
        }
        }
        for state in ["closed", "helper only", "helper reused ID", "AX unknown", "AX existing", "exact request", "hidden", "minimized", "other Space", "other monitor", "multiple PID", "wrong PID", "old ID", "no new window", "cancelled", "late window"] {
            let d = Desktop(); d.windows = [.init(id: 8, pid: 70, frame: .null, isVisible: false)]
            d.axCount = 0; d.launchPID = 42
            switch state {
            case "helper only", "helper reused ID": d.windows.append(.init(id: 9, pid: 42, frame: .null, isVisible: false, isApplicationWindow: false))
            case "AX unknown": d.axCount = nil
            case "AX existing": d.axCount = 1
            case "hidden", "minimized", "other Space": d.windows.append(.init(id: 1, pid: 42, frame: .null, isVisible: false))
            case "other monitor": d.windows.append(.init(id: 1, pid: 42, frame: CGRect(x: 20, y: 20, width: 400, height: 300)))
            case "multiple PID": d.pids = [42, 43]
            case "wrong PID": d.launchPID = 43
            default: break
            }
            d.onLaunch = {
                if state == "cancelled" { d.allowed = false }
                if state != "no new window" && state != "late window" {
                    d.windows.append(.init(id: state == "old ID" ? 8 : (state == "helper reused ID" ? 9 : 3), pid: 42, frame: CGRect(x: 20, y: 30, width: 400, height: 300)))
                }
            }
            if state == "late window" { d.onPause = { if d.pauses == 2 { d.windows.append(.init(id: 3, pid: 42, frame: CGRect(x: 20, y: 30, width: 400, height: 300))) } } }
            let result = await d.perform(state == "exact request" ? 99 : nil)
            let success = ["closed", "helper only", "late window"].contains(state)
            check((result == .activated) == success, "closed-running " + state)
            let mayOpen = ["closed", "helper only", "helper reused ID", "wrong PID", "old ID", "no new window", "cancelled", "late window"].contains(state)
            check(d.effects.filter { $0 == "launch" }.count == (mayOpen ? 1 : 0), "closed-running one reopen or no effect " + state)
            check(!d.effects.contains("move:8") && !d.effects.contains("move:9") && !d.effects.contains("move:1"), "full old identity inventory retained " + state)
            if !success { check(!d.effects.contains(where: { $0.hasPrefix("move") || $0.hasPrefix("raise") }), "closed-running failure never moves/focuses " + state) }
        }
        do {
            let d = Desktop(); d.pids = []; d.windows = []
            check(await d.perform(1) == .failed && d.effects.isEmpty, "exact absent window does not launch replacement")
        }
        print("PASS \(checks) production scoped helper checks; diagnosticsOnly=\(diagnosticsOnly); inert desktop adapter; OS/AX effects 0")
    }
}
