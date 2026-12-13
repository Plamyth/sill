import Foundation
import CoreGraphics
import StreamProtocol

@main struct SelectedDisplayMoveChecks {
    typealias Operation = DisplayScopedApplicationActivation<Int>
    @MainActor final class Desktop {
        let source = CGRect(x: -1600, y: -900, width: 1600, height: 900)
        let target = CGRect(x: 200, y: 50, width: 1000, height: 800)
        var windows: [Operation.Window] = []
        var live: [UInt32: CGRect] = [:], effects: [String] = []
        var allowed = true, pids: [Int32]? = [42], paused = 0
        var moveOK = true, resizeOK = true, ignoredMove = false, ignoredResize = false, focusOK = true
        var onResize: (() -> Void)?, onMove: (() -> Void)?, onFrame: (() -> Void)?, onRaise: (() -> Void)?, onRestore: (() -> Void)?
        var reasons: [String] = []
        func add(_ id: UInt32 = 9, frame: CGRect? = nil, rank: Int? = nil, local: Bool = false, visible: Bool = true) {
            let f = frame ?? CGRect(x: local ? 250 : -1500, y: local ? 80 : -800, width: 400, height: 300)
            windows.append(.init(id: id, pid: 42, frame: f, isVisible: visible, sourceBounds: local ? target : source, frontRank: rank, isFrontmostForApplication: rank.map { $0 == 0 } ?? true))
            live[id] = f
        }
        func operation() -> Operation {
            Operation(runningPIDs: { self.pids }, windows: { self.windows }, axWindowCount: { _ in self.windows.count }, launch: { nil },
                resolve: { Int($0.id) }, frame: { w, token in
                    self.onFrame?()
                    return token == Int(w.id) && self.windows.contains(where: { $0.id == w.id && $0.pid == w.pid }) ? self.live[w.id] : nil
                }, move: { token, point in
                    self.effects.append("move:\(token)"); self.onMove?()
                    if self.moveOK && !self.ignoredMove, let f = self.live[UInt32(token)] { self.live[UInt32(token)] = CGRect(origin: point, size: f.size) }
                    return self.moveOK
                }, raise: { token in self.effects.append("raise:\(token)"); self.onRaise?(); return true },
                makeKey: { self.effects.append("key:\($0)") }, activate: { self.effects.append("activate:\($0)"); return true },
                focused: { _, _ in self.focusOK }, pause: { self.paused += 1 }, reportFailure: { self.reasons.append($0) },
                restore: { w in
                    self.effects.append("restore:\(w.id)"); self.onRestore?()
                    if let i = self.windows.firstIndex(where: { $0.id == w.id }) { self.windows[i].isVisible = true }
                    return true
                }, resize: { token, size in
                    self.effects.append("resize:\(token)"); self.onResize?()
                    if self.resizeOK && !self.ignoredResize, let f = self.live[UInt32(token)] { self.live[UInt32(token)] = CGRect(origin: f.origin, size: size) }
                    return self.resizeOK
                })
        }
        func run(_ id: UInt32? = nil, moving: Bool = true) async -> ApplicationActivationResult.Status {
            await operation().perform(windowID: id, bounds: target, placement: moving ? .moveToSelectedDisplay : .preserve, current: { self.allowed })
        }
    }
    @MainActor static func main() async {
        var checks = 0
        func check(_ value: Bool, _ label: String) { checks += 1; precondition(value, label) }
        for exact in [false, true] {
            let d = Desktop(); d.add()
            check(await d.run(exact ? 9 : nil) == .activated, "exact or unique needs no rank")
            check(d.effects == ["move:9", "raise:9", "key:9", "activate:42"], "one exact element only")
            check(d.live[9] == CGRect(x: 300, y: 150, width: 400, height: 300), "negative source relative offset preserved")
        }
        do {
            let d = Desktop(); d.add(99, rank: 0); d.add(1, rank: 1)
            check(await d.run() == .activated && d.effects.first == "move:99", "CG rank beats SC/ID order")
            check(d.live[1] == d.windows[1].frame, "other window unchanged")
        }
        for proof in [Bool?.none, false] {
            let d = Desktop(); d.add(); d.windows[0].isFrontmostForApplication = proof
            check(await d.run() == .failed && d.effects.isEmpty, "SC count alone is not unique proof")
        }
        for ranks in [[Int?](arrayLiteral: nil, 1), [0, 0], [nil, nil]] {
            let d = Desktop(); d.add(99, rank: ranks[0]); d.add(1, rank: ranks[1])
            check(await d.run() == .failed && d.effects.isEmpty, "ambiguous order never guessed")
        }
        do {
            let d = Desktop(); d.add(99, rank: 0); d.add(1, rank: 1, local: true)
            check(await d.run() == .activated && d.effects == ["raise:1", "key:1", "activate:42"], "local preferred, no size or move")
        }
        do {
            let d = Desktop(); d.add(99, rank: 0); d.add(1, local: true, visible: false)
            check(await d.run() == .activated && d.effects == ["restore:1", "raise:1", "key:1", "activate:42"], "local minimized preferred over remote visible")
        }
        for scenario in ["normal", "resize failed", "minimum size", "move failed", "move ignored", "resize revoked", "move revoked", "PID replaced", "moved externally", "focus failed", "source unknown", "source changed"] {
            let d = Desktop(); d.add(frame: CGRect(x: -1500, y: -800, width: 1400, height: 850)); d.add(2, rank: 1)
            switch scenario {
            case "resize failed": d.resizeOK = false
            case "minimum size": d.ignoredResize = true
            case "move failed": d.moveOK = false
            case "move ignored": d.ignoredMove = true
            case "resize revoked": d.onResize = { d.allowed = false }
            case "move revoked": d.onMove = { d.allowed = false }
            case "PID replaced": d.onResize = { d.pids = [43] }
            case "moved externally": d.onRaise = { d.live[9]!.origin.x += 1 }
            case "focus failed": d.focusOK = false
            case "source unknown": d.windows[0].sourceBounds = nil
            case "source changed": d.onFrame = { d.live[9]!.origin.x += 1; d.onFrame = nil }
            default: break
            }
            let result = await d.run(9)
            check((result == .activated) == (scenario == "normal"), "placement result " + scenario)
            check(!d.effects.contains(where: { $0.hasSuffix(":2") }), "no reselection " + scenario)
            if scenario == "normal" { check(d.live[9] == d.target, "resize only axes beyond bounds and clamp") }
            if ["resize failed", "minimum size", "resize revoked", "PID replaced"].contains(scenario) { check(d.effects == ["resize:9"], "no later effect after resize rejection " + scenario) }
            if ["move failed", "move ignored", "move revoked"].contains(scenario) { check(d.effects == ["resize:9", "move:9"], "no foreground before placement " + scenario) }
            if scenario == "moved externally" { check(!d.effects.contains("key:9"), "external movement stops next effect") }
        }
        for minimized in [false, true] {
            let d = Desktop(); d.add(9, visible: !minimized)
            check(await d.run(9) == .activated && d.target.contains(d.live[9]!), "remote exact minimize restore and move")
            check(d.effects.filter { $0 == "move:9" }.count == 1, "one move")
        }
        do {
            let d = Desktop(); d.add(9, visible: false); d.add(1, rank: 1, local: true)
            d.onRestore = { d.allowed = false }
            check(await d.run(9) == .refused && d.effects == ["restore:9"], "restore revocation stops, no substitution")
        }
        do {
            let d = Desktop(); d.add(9, visible: false); d.onRestore = {
                let w = d.windows[0]
                d.windows[0] = .init(id: w.id, pid: w.pid, frame: w.frame.offsetBy(dx: 1, dy: 0), isVisible: w.isVisible, sourceBounds: w.sourceBounds)
            }
            check(await d.run(9) != .activated && d.effects == ["restore:9"], "restore geometry pinned")
        }
        do {
            let d = Desktop(); d.add(9, visible: false); d.windows[0].isFrontmostForApplication = nil
            check(await d.run() == .failed && d.effects.isEmpty, "foreign minimized app is not selected from SC-only uniqueness")
        }
        for target in [CGRect(x: -3000, y: -2000, width: 600, height: 500), CGRect(x: 0, y: 0, width: 1, height: 1)] {
            let original = CGRect(x: 50, y: 50, width: 800, height: 600)
            let source = CGRect(x: 0, y: 0, width: 1000, height: 800)
            check(Operation.placement(of: original, from: source, to: target).map(target.contains) == true, "negative target and minimum geometry")
        }
        do {
            let d = Desktop(); d.add()
            check(await d.run(9, moving: false) == .failed && d.effects.isEmpty, "legacy exact other monitor remains unmoved")
        }
        print("PASS \(checks) selected display move helper checks; fake OS only")
    }
}
