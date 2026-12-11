import Foundation
import CoreGraphics
import StreamProtocol

@MainActor
struct DisplayScopedApplicationActivation<Element> {
    struct Window {
        let id: UInt32
        let pid: Int32
        let frame: CGRect
        var isVisible = true
        var isApplicationWindow = true
    }

    var runningPIDs: () -> [Int32]?
    var windows: () async -> [Window]?
    var axWindowCount: (Int32) -> Int? = { _ in nil }
    var launch: () async -> Int32?
    var resolve: (Window) -> Element?
    var frame: (Window, Element) -> CGRect?
    var move: (Element, CGPoint) -> Bool
    var raise: (Element) -> Bool
    var makeKey: (Element) -> Void
    var activate: (Int32) -> Bool
    var focused: (Element, Int32) -> Bool
    var pause: () async -> Void
    var reportFailure: (String) -> Void = { _ in }
    var preDispatchWindowIDs: () -> Set<UInt32> = { [] }
    var restore: (Window) async -> Bool = { _ in false }
    var frameInDisplay: ((CGRect) -> Bool)? = nil

    static func valid(_ frame: CGRect) -> Bool {
        frame.origin.x.isFinite && frame.origin.y.isFinite && frame.width.isFinite && frame.height.isFinite &&
            frame.width > 0 && frame.height > 0 && frame.maxX.isFinite && frame.maxY.isFinite
    }

    func perform(windowID: UInt32?, bounds: CGRect,
                 current: @escaping @MainActor () -> Bool) async -> ApplicationActivationResult.Status {
        func failed(_ code: String) -> ApplicationActivationResult.Status {
            reportFailure(code)
            return .failed
        }
        func belongs(_ frame: CGRect) -> Bool {
            Self.valid(frame) && (frameInDisplay?(frame) ?? bounds.contains(frame))
        }
        guard current() else { return .refused }
        guard Self.valid(bounds) else { return failed("bounds") }
        guard let pids = runningPIDs(), pids.count <= 1, pids.allSatisfy({ $0 > 0 }) else { return failed("pid") }
        guard let before = await windows() else { return failed("sc-snapshot") }
        guard current() else { return .refused }
        let pid: Int32
        let launched: Bool
        if let existing = pids.first {
            guard runningPIDs() == pids else { return failed("pid") }
            pid = existing
            if windowID == nil, !before.contains(where: { $0.pid == existing && $0.isApplicationWindow }) {
                guard axWindowCount(existing) == 0 else { return failed("ax-window-state") }
                guard current() else { return failed("current-state") }
                guard runningPIDs() == pids else { return failed("pid") }
                guard let opened = await launch() else { return failed("open-unconfirmed") }
                guard current() else { return .refused }
                guard opened == existing, runningPIDs() == pids else { return failed("pid") }
                launched = true
            } else {
                launched = false
            }
        } else {
            guard windowID == nil else { return failed("no-target-window") }
            guard runningPIDs() == [] else { return failed("pid") }
            guard current() else { return failed("current-state") }
            guard let opened = await launch() else { return failed("open-unconfirmed") }
            guard current() else { return .refused }
            guard opened > 0, runningPIDs() == [opened] else { return failed("pid") }
            guard !before.contains(where: { $0.pid == opened }) else { return failed("window-identity") }
            pid = opened
            launched = true
        }
        var oldIDs = Set(before.map(\.id))
        if launched { oldIDs.formUnion(preDispatchWindowIDs()) }
        var restoringID: UInt32?
        for attempt in 0..<16 {
            guard current() else { return .refused }
            guard runningPIDs() == [pid] else { return failed("pid") }
            guard let snapshot = await windows() else { return failed("sc-snapshot") }
            guard current() else { return .refused }
            let owned = snapshot.filter { $0.pid == pid && $0.isVisible && Self.valid($0.frame) }
            let candidates = owned.filter { window in
                if let restoringID { return window.id == restoringID && belongs(window.frame) }
                if let windowID { return window.id == windowID && belongs(window.frame) }
                return launched ? !oldIDs.contains(window.id) : belongs(window.frame)
            }.sorted { a, b in
                let aInside = bounds.contains(a.frame), bInside = bounds.contains(b.frame)
                return aInside == bInside ? a.id < b.id : aInside
            }
            if let window = candidates.first {
                guard let element = resolve(window) else {
                    guard restoringID == window.id else { return failed("resolve") }
                    guard current() else { return .refused }
                    guard runningPIDs() == [pid] else { return failed("pid") }
                    if attempt < 15 { await pause(); continue }
                    return failed("restore-unconfirmed")
                }
                guard current() else { return failed("current-state") }
                guard runningPIDs() == [pid] else { return failed("pid") }
                guard let initial = frame(window, element), Self.valid(initial) else {
                    guard restoringID == window.id else { return failed("frame") }
                    guard current() else { return .refused }
                    guard runningPIDs() == [pid] else { return failed("pid") }
                    if attempt < 15 { await pause(); continue }
                    return failed("restore-unconfirmed")
                }
                guard current() else { return .refused }
                if launched && !bounds.contains(initial) {
                    guard launched, !oldIDs.contains(window.id), initial.width <= bounds.width, initial.height <= bounds.height else { return failed("placement") }
                    let origin = CGPoint(x: bounds.midX - initial.width / 2, y: bounds.midY - initial.height / 2)
                    guard current(), runningPIDs() == [pid], frame(window, element) == initial, current() else { return .refused }
                    guard move(element, origin) else { return failed("placement") }
                    for _ in 0..<6 {
                        guard current() else { return .refused }
                        if let live = frame(window, element), Self.valid(live), bounds.contains(live) { break }
                        await pause()
                    }
                }
                var targetFailure = "current-state"
                func targetIsCurrent() -> Bool {
                    targetFailure = "current-state"
                    guard current() else { return false }
                    targetFailure = "pid"
                    guard runningPIDs() == [pid] else { return false }
                    targetFailure = "frame"
                    guard let live = frame(window, element), Self.valid(live) else { return false }
                    targetFailure = "placement"
                    guard belongs(live) else { return false }
                    targetFailure = "current-state"
                    return current()
                }
                guard targetIsCurrent() else {
                    guard restoringID == window.id, targetFailure == "frame" else { return current() ? failed(targetFailure) : .refused }
                    guard current() else { return .refused }
                    guard runningPIDs() == [pid] else { return failed("pid") }
                    if attempt < 15 { await pause(); continue }
                    return failed("restore-unconfirmed")
                }
                var confirmationPauses = 6
                func targetAfterEffectIsCurrent() async -> Bool {
                    while !targetIsCurrent() {
                        guard targetFailure == "frame" else { return false }
                        guard current() else { targetFailure = "current-state"; return false }
                        guard runningPIDs() == [pid] else { targetFailure = "pid"; return false }
                        guard confirmationPauses > 0 else { return false }
                        confirmationPauses -= 1
                        await pause()
                    }
                    return true
                }
                guard raise(element) else { return failed("raise") }
                guard await targetAfterEffectIsCurrent() else { return current() ? failed(targetFailure) : .refused }
                makeKey(element)
                guard await targetAfterEffectIsCurrent() else { return current() ? failed(targetFailure) : .refused }
                guard activate(pid) else { return failed("activate") }
                var focusFailure = "focus-timeout"
                for _ in 0..<6 {
                    guard await targetAfterEffectIsCurrent() else { return current() ? failed(targetFailure) : .refused }
                    focusFailure = "focus-timeout"
                    if focused(element, pid) {
                        if targetIsCurrent() { return .activated }
                        guard targetFailure == "frame" else { return current() ? failed(targetFailure) : .refused }
                        guard current() else { return .refused }
                        guard runningPIDs() == [pid] else { return failed("pid") }
                        focusFailure = "frame"
                    }
                    guard confirmationPauses > 0 else { break }
                    confirmationPauses -= 1
                    await pause()
                }
                return current() ? failed(focusFailure) : .refused
            }
            if !launched, restoringID == nil {
                let minimized = snapshot.filter { window in
                    window.pid == pid && window.isApplicationWindow && !window.isVisible && Self.valid(window.frame) &&
                        belongs(window.frame) && (windowID == nil || window.id == windowID)
                }.sorted { $0.id < $1.id }
                guard let window = minimized.first else {
                    guard let windowID else { return failed("app-no-window-in-display") }
                    guard let target = snapshot.first(where: { $0.id == windowID && $0.pid == pid }) else { return failed("window-not-found") }
                    return failed(Self.valid(target.frame) ? "window-outside-or-unconfirmed-display" : "window-frame-unavailable")
                }
                guard current(), runningPIDs() == [pid] else { return .refused }
                restoringID = window.id
                let restored = await restore(window)
                guard current() else { return .refused }
                guard runningPIDs() == [pid] else { return failed("pid") }
                guard restored else { return .refused }
            }
            if attempt < 15 { await pause() }
        }
        return failed(restoringID == nil ? "no-target-window" : "restore-unconfirmed")
    }
}
