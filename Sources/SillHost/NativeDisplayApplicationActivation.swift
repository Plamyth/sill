import AppKit
import ApplicationServices
import ScreenCaptureKit
import StreamProtocol

@MainActor
final class NativeDisplayApplicationActivation {
    private typealias Operation = DisplayScopedApplicationActivation<AXUIElement>
    private let bundleID: String
    private let sizer: WindowSizer
    private let displayMembership: ((CGRect, CGRect) -> Bool)?
    private let displayFrames: (() -> [UInt32: CGRect]?)?
    private var windowsByID: [UInt32: SCWindow] = [:]
    private var needsWindowOrder = false
    private var application: NSRunningApplication?
    private var snapshotFailure = "sc-snapshot"
    private var revealed: (id: UInt32, element: AXUIElement)?
    private var restoredElement: (id: UInt32, pid: Int32, element: AXUIElement)?

    init(bundleID: String, sizer: WindowSizer, displayMembership: ((CGRect, CGRect) -> Bool)? = nil, displayFrames: (() -> [UInt32: CGRect]?)? = nil) {
        self.bundleID = bundleID
        self.sizer = sizer
        self.displayMembership = displayMembership
        self.displayFrames = displayFrames
    }

    private func inDisplay(_ frame: CGRect, bounds: CGRect) -> Bool {
        displayMembership?(frame, bounds) ?? bounds.contains(frame)
    }

    private func runningPIDs() -> [Int32]? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
        guard apps.allSatisfy({ $0.processIdentifier > 0 && $0.processIdentifier != WindowCatalog.ownPID }) else { return nil }
        if let application {
            guard !application.isTerminated else { return nil }
            if apps.isEmpty {
                let pid = application.processIdentifier
                guard pid > 0, pid != WindowCatalog.ownPID,
                      application.bundleIdentifier == bundleID,
                      let live = NSRunningApplication(processIdentifier: pid), !live.isTerminated,
                      live.processIdentifier == pid, live.bundleIdentifier == bundleID,
                      application.isEqual(live) else { return nil }
                return [pid]
            }
            guard apps.contains(where: { application.isEqual($0) }) else { return nil }
        }
        return apps.map(\.processIdentifier).sorted()
    }

    private func snapshot(current: @MainActor () -> Bool) async -> [Operation.Window]? {
        guard let expected = runningPIDs(), current() else { return nil }
        if let result = await readSnapshot() { return result }
        guard needsWindowOrder, snapshotFailure == "sc-snapshot" || snapshotFailure == "ax-minimized-unknown",
              current(), runningPIDs() == expected else { return nil }
        try? await Task.sleep(for: .milliseconds(100))
        guard current(), runningPIDs() == expected else { return nil }
        return await readSnapshot()
    }

    private func readSnapshot() async -> [Operation.Window]? {
        snapshotFailure = "sc-snapshot"
        guard let content = await WindowCatalog.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: false, timeout: 0.6) else { return nil }
        let windows = content.windows
        guard Set(windows.map(\.windowID)).count == windows.count else { snapshotFailure = "sc-duplicate-id"; return nil }
        windowsByID = Dictionary(uniqueKeysWithValues: windows.map { ($0.windowID, $0) })
        var minimizedStates: [UInt32: Bool] = [:]
        var unknown = Set<UInt32>()
        if needsWindowOrder, let pid = application?.processIdentifier {
            for window in windows where window.owningApplication?.processID == pid &&
                !window.isOnScreen && WindowCatalog.isShareableWindow(window) {
                guard let state = sizer.minimizedState(for: window) else { unknown.insert(window.windowID); continue }
                minimizedStates[window.windowID] = state
            }
        }
        let frames = displayFrames?()
        let front = needsWindowOrder ? CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] : nil
        var ranks: [UInt32: (pid: Int32, rank: Int)] = [:]
        var frontByPID: [Int32: UInt32] = [:]
        var incompleteOrder = false
        var duplicates: Set<UInt32> = []
        for (rank, info) in (front ?? []).enumerated() {
            guard let layer = info[kCGWindowLayer as String] as? Int else { incompleteOrder = true; continue }
            if layer != 0 { continue }
            guard let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  (info[kCGWindowIsOnscreen as String] as? Bool) == true else { incompleteOrder = true; continue }
            if frontByPID[pid] == nil { frontByPID[pid] = id }
            if ranks[id] != nil { duplicates.insert(id) }
            ranks[id] = (pid, rank)
        }
        let soleMinimized = minimizedStates.count == 1 && minimizedStates.values.first == true &&
            application.map { app in
                frontByPID[app.processIdentifier] == nil && !windows.contains {
                    $0.owningApplication?.processID == app.processIdentifier && $0.isOnScreen && WindowCatalog.isShareableWindow($0)
                }
            } == true
        let all = needsWindowOrder && (front == nil || soleMinimized) ? CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] : nil
        var allByPID: [Int32: Set<UInt32>] = [:]
        var completeAll = all != nil
        for info in all ?? [] {
            guard let layer = info[kCGWindowLayer as String] as? Int else { completeAll = false; continue }
            if layer != 0 { continue }
            guard let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  allByPID[pid, default: []].insert(id).inserted else { completeAll = false; continue }
        }
        let result = windows.map { window in
            let appWindow = !unknown.contains(window.windowID) && WindowCatalog.isShareableWindow(window) && minimizedStates[window.windowID] != false
            let visible = appWindow && window.isOnScreen && window.windowLayer == 0
            let frame = visible ? (WindowSizer.liveBounds(of: window.windowID) ?? .null) : (appWindow ? window.frame : .null)
            let source = frames.flatMap { frames in WindowDisplayScope.owner(of: frame, displays: frames).flatMap { frames[$0] } }
            let rank = ranks[window.windowID]
            let pid = window.owningApplication?.processID ?? 0
            let uniqueMinimized = soleMinimized && minimizedStates[window.windowID] == true && !incompleteOrder &&
                completeAll && (allByPID[pid] == nil || allByPID[pid] == [window.windowID]) &&
                window.owningApplication?.bundleIdentifier == bundleID && axWindowCount(pid) == 1
            let uniqueVisible = front == nil && completeAll && visible && window.owningApplication?.bundleIdentifier == bundleID &&
                allByPID[pid] == [window.windowID] && axWindowCount(pid) == 1
            let isFirst = !incompleteOrder && !duplicates.contains(window.windowID) &&
                rank?.pid == pid && frontByPID[pid] == window.windowID
            return Operation.Window(id: window.windowID, pid: window.owningApplication?.processID ?? 0,
                                    frame: frame, isVisible: visible, isApplicationWindow: appWindow, sourceBounds: source,
                                    frontRank: !incompleteOrder && !duplicates.contains(window.windowID) && rank?.pid == window.owningApplication?.processID ? rank?.rank : nil,
                                    isFrontmostForApplication: uniqueMinimized || uniqueVisible || isFirst,
                                    dormant: minimizedStates[window.windowID] == false && !window.isOnScreen &&
                                        window.owningApplication?.bundleIdentifier == bundleID && !incompleteOrder &&
                                        front != nil && frontByPID[pid] == nil)
        }
        // A hidden inspector must not prevent raising the verified visible app window.
        // Unknown windows are never candidates for restore or reopen.
        if !unknown.isEmpty {
            guard let pid = application?.processIdentifier, let first = frontByPID[pid],
                  result.contains(where: { $0.pid == pid && $0.id == first && $0.isVisible &&
                      $0.isFrontmostForApplication == true && $0.sourceBounds != nil && Operation.valid($0.frame) })
            else { snapshotFailure = "ax-minimized-unknown"; return nil }
        }
        if let revealed, let app = application {
            let owned = windows.filter { $0.owningApplication?.processID == app.processIdentifier && WindowCatalog.isShareableWindow($0) }
            guard owned.count == 1, owned[0].windowID == revealed.id,
                  let live = axWindows(app.processIdentifier), live.count == 1, CFEqual(live[0], revealed.element) else {
                snapshotFailure = "unhide-target-changed"; return nil
            }
        }
        return result.map { window in
            var verified = window
            if let rank = window.frontRank, ranks.contains(where: { id, entry in
                entry.pid == window.pid && entry.rank < rank &&
                    !result.contains(where: { $0.id == id && $0.pid == window.pid && $0.isVisible &&
                        $0.isApplicationWindow && Operation.valid($0.frame) && (frames == nil || $0.sourceBounds != nil) })
            }) {
                verified.frontRank = nil
                verified.isFrontmostForApplication = false
            }
            return verified
        }
    }

    private func axWindowCount(_ pid: Int32) -> Int? { axWindows(pid)?.count }

    private func axWindows(_ pid: Int32) -> [AXUIElement]? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.05)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        return windows
    }

    private func restore(_ window: Operation.Window, bounds: CGRect, moving: Bool,
                         current: @escaping @MainActor () -> Bool) async -> Bool {
        func belongs(_ frame: CGRect) -> Bool {
            if !moving { return inDisplay(frame, bounds: bounds) }
            guard frame == window.frame, let source = window.sourceBounds, let frames = displayFrames?(),
                  let id = WindowDisplayScope.owner(of: frame, displays: frames) else { return false }
            return frames[id] == source
        }
        func stillSelected(in snapshot: [Operation.Window]) -> Bool {
            guard let match = snapshot.first(where: { $0.id == window.id && $0.pid == window.pid }),
                  match.isApplicationWindow, !match.isVisible, Operation.valid(match.frame), belongs(match.frame) else { return false }
            guard needsWindowOrder else { return true }
            guard inDisplay(match.frame, bounds: bounds) else { return match.isFrontmostForApplication == true }
            return !snapshot.contains {
                $0.pid == window.pid && $0.id != window.id && $0.isApplicationWindow &&
                    ($0.sourceBounds == nil || inDisplay($0.frame, bounds: bounds))
            }
        }
        guard current(), AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(), runningPIDs() == [window.pid],
              application?.isHidden == false, let first = await snapshot(current: current) else { return false }
        guard current(), runningPIDs() == [window.pid], stillSelected(in: first),
              let sc = windowsByID[window.id], let element = sizer.minimizedElement(for: sc),
              revealed.map({ CFEqual($0.element, element) }) ?? true, current(),
              let second = await snapshot(current: current) else { return false }
        guard current(), AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(), runningPIDs() == [window.pid],
              application?.isHidden == false, stillSelected(in: second),
              let latest = windowsByID[window.id], let matched = sizer.minimizedElement(for: latest), CFEqual(element, matched),
              let frame = WindowSizer.frame(of: element), Operation.valid(frame), belongs(frame), current(),
              runningPIDs() == [window.pid] else { return false }
        guard WindowSizer.restoreMinimized(element) else { return false }
        if moving { restoredElement = (window.id, window.pid, element) }
        return true
    }

    private func liveFrame(_ window: Operation.Window, _ element: AXUIElement) -> CGRect? {
        guard runningPIDs() == [window.pid], let sc = windowsByID[window.id],
              sc.owningApplication?.processID == window.pid,
              let infos = CGWindowListCopyWindowInfo([.optionIncludingWindow], window.id) as? [[String: Any]],
              infos.count == 1, let info = infos.first,
              (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value == window.id,
              (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == window.pid,
              (info[kCGWindowIsOnscreen as String] as? Bool) == true,
              (info[kCGWindowLayer as String] as? Int) == 0,
              let matched = sizer.element(for: sc, input: true, allowTitleMismatch: true), CFEqual(matched, element),
              let frame = WindowSizer.frame(of: element) else { return nil }
        return frame
    }

    func perform(_ request: ActivateApplication, bounds: CGRect,
                 current isCurrent: @escaping @MainActor () -> Bool) async -> ApplicationActivationResult.Status {
        func report(_ code: String) {
            let reason = code == "sc-snapshot" ? self.snapshotFailure : code
            print("[AppActivation] requestID=\(request.requestID.uuidString) reason=\(reason) scope=\(request.windowID == nil ? "app" : "window") displayScoped=\(request.displayID != nil && request.displayInventoryID != nil) windowID=\(request.windowID.map(String.init) ?? "-") displayID=\(request.displayID.map(String.init) ?? "-")")
        }
        let physicalFrames = request.moveWindowToSelectedDisplay == true ? displayFrames?() : nil
        let current: @MainActor () -> Bool = {
            guard isCurrent() else { report("native-current"); return false }
            guard AXIsProcessTrusted() else { report("native-accessibility"); return false }
            guard CGPreflightScreenCaptureAccess() else { report("native-screen-access"); return false }
            guard request.moveWindowToSelectedDisplay != true || (physicalFrames != nil && self.displayFrames?() == physicalFrames) else {
                report("native-display-inventory"); return false
            }
            return true
        }
        guard request.hasValidDisplayScope else { report("native-display-scope"); return .refused }
        guard current() else { return .refused }
        if request.moveWindowToSelectedDisplay == true {
            guard let id = request.displayID, physicalFrames?[id] == bounds else { report("native-display-bounds"); return .refused }
        }
        needsWindowOrder = request.moveWindowToSelectedDisplay == true && request.windowID == nil
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
        if apps.count == 1 { application = apps[0] }
        if needsWindowOrder, let app = application, app.isHidden {
            let pid = app.processIdentifier
            guard let initial = axWindows(pid) else { report("ax-window-state"); return .failed }
            if !initial.isEmpty {
                guard initial.count == 1, await snapshot(current: current) != nil else { report("unhide-inventory"); return .failed }
                let owned = windowsByID.values.filter { $0.owningApplication?.processID == pid && WindowCatalog.isShareableWindow($0) }
                guard owned.count == 1, let window = owned.first, !window.isOnScreen,
                      window.owningApplication?.bundleIdentifier == bundleID, let physicalFrames,
                      WindowDisplayScope.owner(of: window.frame, displays: physicalFrames) != nil else {
                    report("unhide-target-unconfirmed"); return .failed
                }
                let element = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(element, 0.05)
                guard current(), app.isHidden, runningPIDs() == [pid] else { return .refused }
                guard let live = axWindows(pid), live.count == 1, CFEqual(initial[0], live[0]) else {
                    report("unhide-identity"); return .failed
                }
                AXUIElementSetMessagingTimeout(live[0], 0.05)
                guard let frame = WindowSizer.frame(of: live[0]), Operation.valid(frame), frame == window.frame else {
                    report("unhide-frame"); return .failed
                }
                guard app.isHidden, runningPIDs() == [pid], current() else { return .refused }
                guard AXUIElementSetAttributeValue(element, kAXHiddenAttribute as CFString, kCFBooleanFalse) == .success else {
                    report("unhide"); return .failed
                }
                revealed = (window.windowID, live[0])
                var ready = false
                for _ in 0..<6 {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard current(), runningPIDs() == [pid] else { return .refused }
                    guard !app.isHidden else { continue }
                    guard let fresh = await snapshot(current: current) else { report(snapshotFailure); return .failed }
                    if fresh.contains(where: { $0.id == window.windowID && $0.pid == pid && $0.isApplicationWindow }) {
                        ready = true
                        break
                    }
                }
                guard ready else { report("unhide-unconfirmed"); return .failed }
            }
        }
        var observedPreDispatchIDs: Set<UInt32> = []
        var reopenIDs: Set<UInt32> = []
        let operation = Operation(runningPIDs: {
            let pids = self.runningPIDs()
            if let app = self.application, pids != [app.processIdentifier] { report("native-pid-identity") }
            return pids
        }, windows: { await self.snapshot(current: current) },
        axWindowCount: { self.axWindowCount($0) }, launch: { [self] in
            guard current(), let expected = self.runningPIDs(), expected.count <= 1 else { return nil }
            if let pid = expected.first {
                guard request.windowID == nil, self.revealed == nil, self.application?.processIdentifier == pid,
                      let beforeOpen = await self.snapshot(current: current) else { return nil }
                observedPreDispatchIDs.formUnion(beforeOpen.map(\.id))
                if self.needsWindowOrder, self.application?.isHidden == false {
                    reopenIDs = Set(beforeOpen.filter { $0.pid == pid && $0.dormant }.map(\.id))
                }
                guard !beforeOpen.contains(where: { $0.pid == pid && $0.isApplicationWindow }), self.axWindowCount(pid) == 0 else { return nil }
            }
            guard current(), self.runningPIDs() == expected,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: self.bundleID), current() else { return nil }
            let options = NSWorkspace.OpenConfiguration()
            if !reopenIDs.isEmpty {
                guard self.application?.bundleURL == url, self.application?.isHidden == false else { return nil }
            }
            options.activates = !reopenIDs.isEmpty
            options.createsNewApplicationInstance = false
            let opened: NSRunningApplication? = await withCheckedContinuation { continuation in
                var pending: CheckedContinuation<NSRunningApplication?, Never>? = continuation
                let timer = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    let reply = pending; pending = nil
                    reply?.resume(returning: nil)
                }
                guard current(), self.runningPIDs() == expected,
                      reopenIDs.isEmpty || (self.application?.isHidden == false && self.application?.bundleURL == url),
                      expected.isEmpty || expected.first.map({ self.axWindowCount($0) == 0 }) == true,
                      current() else {
                    pending = nil; timer.cancel(); continuation.resume(returning: nil); return
                }
                NSWorkspace.shared.openApplication(at: url, configuration: options) { [weak self] app, error in
                    Task { @MainActor in
                        guard let reply = pending else { return }
                        pending = nil; timer.cancel()
                        guard let self, current(), error == nil, let app, !app.isTerminated,
                              app.bundleIdentifier == self.bundleID, app.processIdentifier > 0,
                              app.processIdentifier != WindowCatalog.ownPID,
                              expected.isEmpty || (self.runningPIDs() == expected && app.processIdentifier == expected.first &&
                                                   self.application?.isEqual(app) == true) else {
                            reply.resume(returning: nil); return
                        }
                        reply.resume(returning: app)
                    }
                }
            }
            guard let opened else { return nil }
            for attempt in 0..<8 {
                guard current(), !opened.isTerminated else { return nil }
                let observed = self.runningPIDs()
                if observed == [opened.processIdentifier] {
                    let matches = NSRunningApplication.runningApplications(withBundleIdentifier: self.bundleID)
                        .filter { !$0.isTerminated }
                    guard matches.count == 1, opened.isEqual(matches[0]), current() else { return nil }
                    self.application = matches[0]
                    return opened.processIdentifier
                }
                guard expected.isEmpty, observed == [], attempt < 7 else { return nil }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return nil
        }, resolve: { window in
            guard let sc = self.windowsByID[window.id], sc.owningApplication?.processID == window.pid else { return nil }
            guard let element = self.sizer.element(for: sc, input: true, allowTitleMismatch: true) else { return nil }
            if reopenIDs.contains(window.id) {
                guard sc.owningApplication?.bundleIdentifier == self.bundleID,
                      let live = self.axWindows(window.pid), live.count == 1, CFEqual(live[0], element) else { return nil }
            }
            if let revealed = self.revealed, !CFEqual(revealed.element, element) { return nil }
            if let restored = self.restoredElement {
                guard restored.id == window.id, restored.pid == window.pid, CFEqual(restored.element, element) else { return nil }
            }
            return element
        }, frame: { self.liveFrame($0, $1) }, move: { WindowSizer.setPosition($0, $1) == .success },
        raise: { window in
            if self.needsWindowOrder { AXUIElementSetMessagingTimeout(window, 0.25) }
            return WindowSizer.raise(window)
        }, makeKey: { WindowSizer.makeKey($0) }, activate: { pid in
            guard let app = self.application, !app.isTerminated, app.processIdentifier == pid else { return false }
            guard current(), AXIsProcessTrusted(), self.runningPIDs() == [pid] else { return false }
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, self.needsWindowOrder ? 0.25 : 0.05)
            if AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success { return true }
            guard self.needsWindowOrder, current(), self.runningPIDs() == [pid] else { return false }
            return app.activate(options: [])
        }, focused: { WindowSizer.hasKeyboardFocus($0, pid: $1) }, pause: { try? await Task.sleep(for: .milliseconds(100)) }, reportFailure: report,
        preDispatchWindowIDs: { observedPreDispatchIDs }, reopenIDs: { reopenIDs }, restore: { window in
            await self.restore(window, bounds: bounds, moving: request.moveWindowToSelectedDisplay == true, current: current)
        }, frameInDisplay: { self.inDisplay($0, bounds: bounds) },
        resize: { WindowSizer.setSize($0, $1) == .success })
        return await operation.perform(windowID: request.windowID, bounds: bounds,
            placement: request.moveWindowToSelectedDisplay == true ? .moveToSelectedDisplay : .preserve, current: current)
    }
}
