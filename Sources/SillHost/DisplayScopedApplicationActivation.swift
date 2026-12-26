import Foundation
import CoreGraphics
import StreamProtocol

@MainActor
struct DisplayScopedApplicationActivation<Element> {
    enum Placement { case preserve, moveToSelectedDisplay }

    struct Window {
        let id: UInt32
        let pid: Int32
        let frame: CGRect
        var isVisible = true
        var isApplicationWindow = true
        var sourceBounds: CGRect? = nil
        var frontRank: Int? = nil
        var isFrontmostForApplication: Bool? = nil
        var dormant = false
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
    var reopenIDs: () -> Set<UInt32> = { [] }
    var restore: (Window) async -> Bool = { _ in false }
    var frameInDisplay: ((CGRect) -> Bool)? = nil
    var resize: (Element, CGSize) -> Bool = { _, _ in false }

    static func valid(_ frame: CGRect) -> Bool {
        frame.origin.x.isFinite && frame.origin.y.isFinite && frame.width.isFinite && frame.height.isFinite &&
            frame.width > 0 && frame.height > 0 && frame.maxX.isFinite && frame.maxY.isFinite
    }

    static func placement(of frame: CGRect, from source: CGRect, to target: CGRect) -> CGRect? {
        guard valid(frame), valid(source), valid(target) else { return nil }
        let size = CGSize(width: min(frame.width, target.width), height: min(frame.height, target.height))
        let x = min(max(target.minX + frame.minX - source.minX, target.minX), target.maxX - size.width)
        let y = min(max(target.minY + frame.minY - source.minY, target.minY), target.maxY - size.height)
        let result = CGRect(origin: CGPoint(x: x, y: y), size: size)
        return valid(result) && target.contains(result) ? result : nil
    }

    func perform(windowID: UInt32?, bounds: CGRect, placement: Placement = .preserve,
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
        let moving = placement == .moveToSelectedDisplay
        guard let pids = runningPIDs(), pids.count <= 1, pids.allSatisfy({ $0 > 0 }) else { return failed("pid") }
        guard let before = await windows() else { return failed("sc-snapshot") }
        guard current() else { return .refused }
        let pid: Int32
        let launched: Bool
        if let existing = pids.first {
            guard runningPIDs() == pids else { return failed("pid") }
            pid = existing
            if windowID == nil, !before.contains(where: { $0.pid == existing && $0.isApplicationWindow }) {
                var count = axWindowCount(existing)
                if moving, count == nil {
                    await pause()
                    guard current(), runningPIDs() == pids else { return .refused }
                    count = axWindowCount(existing)
                }
                guard count == 0 else { return failed(count == nil ? "ax-window-state" : "ax-window-present") }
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
        // An app can keep a closed panel in WindowServer and reuse its ID on Dock reopen.
        let reusable = moving && launched && pids == [pid]
            ? reopenIDs().intersection(before.filter { $0.pid == pid && $0.dormant }.map(\.id)) : []
        var restoringID: UInt32?
        var restoringFrame: CGRect?
        var restoringSource: CGRect?
        var resolving: Window?
        var resolveRetries = 2
        var lastAttempt = moving && launched ? 39 : 15
        var attempt = -1
        while attempt < lastAttempt {
            attempt += 1
            guard current() else { return .refused }
            guard runningPIDs() == [pid] else { return failed("pid") }
            guard let snapshot = await windows() else { return failed("sc-snapshot") }
            guard current() else { return .refused }
            guard runningPIDs() == [pid] else { return failed("pid") }
            // WindowServer may not yet have bounds for a second panel that just appeared.
            if !reusable.isEmpty, snapshot.contains(where: {
                $0.pid == pid && $0.isVisible && reusable.contains($0.id)
            }), snapshot.filter({ $0.pid == pid && $0.isApplicationWindow }).count != 1 {
                return failed("reopen-ambiguous")
            }
            let owned = snapshot.filter { $0.pid == pid && $0.isVisible && Self.valid($0.frame) }
            let minimizedWindows = snapshot.filter {
                $0.pid == pid && $0.isApplicationWindow && !$0.isVisible && Self.valid($0.frame) &&
                    (!launched || !oldIDs.contains($0.id))
            }
            var candidates = owned.filter { window in
                let eligible = belongs(window.frame) || (moving && window.sourceBounds.map(Self.valid) == true)
                if let restoringID { return window.id == restoringID && eligible }
                if let windowID { return window.id == windowID && eligible }
                if launched, oldIDs.contains(window.id) {
                    return eligible && reusable.contains(window.id) && window.isFrontmostForApplication == true &&
                        axWindowCount(pid) == 1
                }
                return launched || eligible
            }
            if moving, windowID == nil, restoringID == nil {
                let local = candidates.filter { belongs($0.frame) }
                if !local.isEmpty { candidates = local }
                else if minimizedWindows.contains(where: { belongs($0.frame) }) { candidates = [] }
                if candidates.count > 1 {
                    guard candidates.allSatisfy({ $0.frontRank != nil }), Set(candidates.compactMap(\.frontRank)).count == candidates.count else { return failed("window-order-unconfirmed") }
                    candidates.sort { $0.frontRank! < $1.frontRank! }
                }
                if let first = candidates.first {
                    guard first.frontRank != nil || (first.isFrontmostForApplication == true && candidates.count == 1) else { return failed("window-order-unconfirmed") }
                }
                if let first = candidates.first, local.isEmpty {
                    guard first.isFrontmostForApplication == true else { return failed("window-order-unconfirmed") }
                }
            } else {
                candidates.sort { a, b in
                    let aInside = bounds.contains(a.frame), bInside = bounds.contains(b.frame)
                    return aInside == bInside ? a.id < b.id : aInside
                }
            }
            if let resolving {
                guard let first = candidates.first, first.id == resolving.id, first.frame == resolving.frame,
                      first.sourceBounds == resolving.sourceBounds else { return failed("resolve-target-changed") }
            }
            if let window = candidates.first {
                if moving, let restoringFrame {
                    guard window.frame == restoringFrame, window.sourceBounds == restoringSource else { return failed("restore-frame-changed") }
                }
                guard let element = resolve(window) else {
                    if moving, restoringID == nil, resolveRetries > 0, attempt < lastAttempt {
                        guard current(), runningPIDs() == [pid] else { return .refused }
                        resolving = window
                        resolveRetries -= 1
                        await pause()
                        continue
                    }
                    guard restoringID == window.id else { return failed("resolve") }
                    guard current() else { return .refused }
                    guard runningPIDs() == [pid] else { return failed("pid") }
                    if attempt < lastAttempt { await pause(); continue }
                    return failed("restore-unconfirmed")
                }
                guard current() else { return failed("current-state") }
                guard runningPIDs() == [pid] else { return failed("pid") }
                guard let initial = frame(window, element), Self.valid(initial) else {
                    guard restoringID == window.id else { return failed("frame") }
                    guard current() else { return .refused }
                    guard runningPIDs() == [pid] else { return failed("pid") }
                    if attempt < lastAttempt { await pause(); continue }
                    return failed("restore-unconfirmed")
                }
                guard current() else { return .refused }
                var verifiedFrame: CGRect?
                if moving {
                    guard let source = window.sourceBounds, Self.valid(source), initial == window.frame,
                          let desired = Self.placement(of: initial, from: belongs(initial) ? bounds : source, to: bounds) else { return failed("placement-source") }
                    var expected = initial
                    func unchanged(_ stage: String) async -> Bool {
                        for read in 0..<6 {
                            guard current() else { reportFailure(stage + "-current"); return false }
                            guard runningPIDs() == [pid] else { reportFailure(stage + "-pid"); return false }
                            let live = frame(window, element)
                            guard current() else { reportFailure(stage + "-current"); return false }
                            guard runningPIDs() == [pid] else { reportFailure(stage + "-pid"); return false }
                            if let live {
                                guard Self.valid(live), live == expected else { reportFailure(stage + "-frame-changed"); return false }
                                return true
                            }
                            if read < 5 { await pause() }
                        }
                        reportFailure(stage + "-frame-unavailable")
                        return false
                    }
                    if desired.size != initial.size {
                        guard await unchanged("preresize") else { return .refused }
                        guard resize(element, desired.size) else { return failed("resize") }
                        var settled: CGRect?
                        for read in 0..<6 {
                            guard current(), runningPIDs() == [pid] else { return .refused }
                            let live = frame(window, element)
                            guard current(), runningPIDs() == [pid] else { return .refused }
                            if let live {
                                guard Self.valid(live) else { return failed("resize-frame") }
                                guard live.origin == initial.origin else { return failed("window-moved-during-resize") }
                                if live.size == desired.size { settled = live; break }
                            }
                            if read < 5 { await pause() }
                        }
                        guard let settled else { return failed("resize-unconfirmed") }
                        expected = settled
                    }
                    if expected.origin != desired.origin {
                        guard await unchanged("premove") else { return .refused }
                        guard move(element, desired.origin) else { return failed("placement") }
                        var settled = false
                        for read in 0..<6 {
                            guard current(), runningPIDs() == [pid] else { return .refused }
                            let live = frame(window, element)
                            guard current(), runningPIDs() == [pid] else { return .refused }
                            if let live {
                                guard Self.valid(live) else { return failed("placement-frame") }
                                guard live == expected || live == desired else { return failed("window-moved-during-placement") }
                                if live == desired { settled = true; break }
                            }
                            if read < 5 { await pause() }
                        }
                        guard settled else { return failed("placement-unconfirmed") }
                    }
                    guard bounds.contains(desired) else { return failed("placement") }
                    verifiedFrame = desired
                }
                if !moving && launched && !bounds.contains(initial) {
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
                    guard belongs(live), verifiedFrame.map({ live == $0 && bounds.contains(live) }) ?? true else { return false }
                    targetFailure = "current-state"
                    return current() && (!moving || runningPIDs() == [pid])
                }
                guard targetIsCurrent() else {
                    guard restoringID == window.id, targetFailure == "frame" else { return current() ? failed(targetFailure) : .refused }
                    guard current() else { return .refused }
                    guard runningPIDs() == [pid] else { return failed("pid") }
                    if attempt < lastAttempt { await pause(); continue }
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
                // Some Dock targets do not implement AXRaise. Only an app-level Dock request
                // may continue, with the same live window verified before every effect and after focus.
                guard raise(element) || (moving && windowID == nil) else { return failed("raise") }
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
            if restoringID == nil, !launched || (moving && !minimizedWindows.isEmpty) {
                var minimized = minimizedWindows.filter { window in
                    (belongs(window.frame) || (moving && window.sourceBounds.map(Self.valid) == true)) && (windowID == nil || window.id == windowID)
                }.sorted { $0.id < $1.id }
                if moving, windowID == nil {
                    let local = minimized.filter { belongs($0.frame) }
                    if !local.isEmpty { minimized = local }
                    if local.isEmpty, let first = minimized.first {
                        guard first.isFrontmostForApplication == true else { return failed("window-order-unconfirmed") }
                    }
                    if minimized.count > 1 {
                        guard minimized.allSatisfy({ $0.frontRank != nil }), Set(minimized.compactMap(\.frontRank)).count == minimized.count else { return failed("window-order-unconfirmed") }
                        minimized.sort { $0.frontRank! < $1.frontRank! }
                    }
                }
                guard let window = minimized.first else {
                    guard let windowID else { return failed("app-no-window-in-display") }
                    guard let target = snapshot.first(where: { $0.id == windowID && $0.pid == pid }) else { return failed("window-not-found") }
                    return failed(Self.valid(target.frame) ? "window-outside-or-unconfirmed-display" : "window-frame-unavailable")
                }
                guard current(), runningPIDs() == [pid] else { return .refused }
                restoringID = window.id
                restoringFrame = window.frame
                restoringSource = window.sourceBounds
                let restored = await restore(window)
                guard current() else { return .refused }
                guard runningPIDs() == [pid] else { return failed("pid") }
                guard restored else { reportFailure("restore-unconfirmed"); return .refused }
                // A new window may first appear minimized on the last discovery read.
                // Only the pinned restoration can use these settlement reads.
                if launched { lastAttempt = max(lastAttempt, attempt + 6) }
            }
            if attempt < lastAttempt { await pause() }
        }
        if moving, launched, restoringID == nil {
            return failed(pids.isEmpty ? "launch-no-new-window" : "reopen-no-new-window")
        }
        return failed(restoringID == nil ? "no-target-window" : "restore-unconfirmed")
    }
}
