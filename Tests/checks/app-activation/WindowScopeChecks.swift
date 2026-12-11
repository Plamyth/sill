import Foundation
import CoreGraphics
import StreamProtocol

@main struct WindowScopeChecks {
    @MainActor static func main() async {
        typealias Op = DisplayScopedApplicationActivation<Int>
        let displayA = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let displayB = CGRect(x: 1512, y: 0, width: 1440, height: 2560)
        let displays: [UInt32: CGRect] = [1: displayA, 2: displayB]
        var failures = 0, checks = 0
        func check(_ value: Bool, _ name: String) {
            checks += 1
            if !value { failures += 1; print("FAIL \(name)") }
        }
        for exact in [false, true] {
            for (name, frame, target, allowed) in [
                ("inside", CGRect(x: 601, y: 104, width: 573, height: 707), UInt32(1), true),
                ("four-point-edge", CGRect(x: 1000, y: 104, width: 516, height: 707), UInt32(1), true),
                ("other-monitor", CGRect(x: 601, y: 104, width: 573, height: 707), UInt32(2), false)
            ] {
                var actions: [String] = []
                var key = false, front = false
                let window = Op.Window(id: 7, pid: 42, frame: frame)
                var op = Op(runningPIDs: { [42] }, windows: { [window] },
                    launch: { actions.append("launch"); return 42 }, resolve: { _ in 7 },
                    frame: { _, _ in frame }, move: { _, _ in actions.append("move"); return true },
                    raise: { _ in actions.append("raise"); return true },
                    makeKey: { _ in actions.append("key"); key = true },
                    activate: { _ in actions.append("activate"); front = true; return true },
                    focused: { _, _ in key && front }, pause: {})
                #if FRAME_SCOPE
                op.frameInDisplay = { WindowDisplayScope.owner(of: $0, displays: displays) == target }
                #endif
                let result = await op.perform(windowID: exact ? 7 : nil, bounds: displays[target]!, current: { true })
                let label = "\(exact ? "window" : "app") \(name)"
                check(result == (allowed ? .activated : .failed), label + " result")
                check(actions == (allowed ? ["raise", "key", "activate"] : []), label + " exact effects without moving")
            }
        }
        #if FRAME_SCOPE
        let geometry: [(String, CGRect, [UInt32: CGRect], UInt32?)] = [
            ("four-point-external-edge", CGRect(x: 1512, y: 1264, width: 1444, height: 1296), displays, 2),
            ("majority-A", CGRect(x: 1400, y: 40, width: 200, height: 300), displays, 1),
            ("majority-B", CGRect(x: 1450, y: 40, width: 200, height: 300), displays, 2),
            ("equal-span", CGRect(x: 1412, y: 40, width: 200, height: 300), displays, nil),
            ("off-all-displays", CGRect(x: 8000, y: 40, width: 200, height: 300), displays, nil),
            ("mirrored-ambiguous", CGRect(x: 40, y: 40, width: 200, height: 300), [1: displayA, 2: displayA], nil),
            ("unknown-inventory", CGRect(x: 40, y: 40, width: 200, height: 300), [:], nil),
            ("invalid-frame", .null, displays, nil)
        ]
        for (name, frame, screens, owner) in geometry {
            check(WindowDisplayScope.owner(of: frame, displays: screens) == owner, name)
        }
        #endif
        print("\(checks - failures) passed, \(failures) failed; window/app display scope, inert effects only")
        if failures > 0 { exit(1) }
    }
}
