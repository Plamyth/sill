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
    private var windowsByID: [UInt32: SCWindow] = [:]
    private var application: NSRunningApplication?

    init(bundleID: String, sizer: WindowSizer, displayMembership: ((CGRect, CGRect) -> Bool)? = nil) {
        self.bundleID = bundleID
        self.sizer = sizer
        self.displayMembership = displayMembership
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

    private func snapshot() async -> [Operation.Window]? {
        guard let content = await WindowCatalog.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: false, timeout: 0.6) else { return nil }
        let windows = content.windows
        guard Set(windows.map(\.windowID)).count == windows.count else { return nil }
        windowsByID = Dictionary(uniqueKeysWithValues: windows.map { ($0.windowID, $0) })
        return windows.map { window in
            let appWindow = WindowCatalog.isShareableWindow(window)
            let visible = appWindow && window.isOnScreen && window.windowLayer == 0
            return Operation.Window(id: window.windowID, pid: window.owningApplication?.processID ?? 0,
                                    frame: visible ? (WindowSizer.liveBounds(of: window.windowID) ?? .null) : (appWindow ? window.frame : .null),
                                    isVisible: visible, isApplicationWindow: appWindow)
        }
    }

    private func axWindowCount(_ pid: Int32) -> Int? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.05)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        return windows.count
    }

    private func restore(_ window: Operation.Window, bounds: CGRect,
                         current: @escaping @MainActor () -> Bool) async -> Bool {
        guard current(), AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(), runningPIDs() == [window.pid],
              application?.isHidden == false, let first = await snapshot() else { return false }
        guard current(), runningPIDs() == [window.pid],
              let candidate = first.first(where: { $0.id == window.id && $0.pid == window.pid }),
              candidate.isApplicationWindow, !candidate.isVisible, Operation.valid(candidate.frame), inDisplay(candidate.frame, bounds: bounds),
              let sc = windowsByID[window.id], let element = sizer.minimizedElement(for: sc), current(),
              let second = await snapshot() else { return false }
        guard current(), AXIsProcessTrusted(), CGPreflightScreenCaptureAccess(), runningPIDs() == [window.pid],
              application?.isHidden == false,
              let fresh = second.first(where: { $0.id == window.id && $0.pid == window.pid }),
              fresh.isApplicationWindow, !fresh.isVisible, Operation.valid(fresh.frame), inDisplay(fresh.frame, bounds: bounds),
              let latest = windowsByID[window.id], let matched = sizer.minimizedElement(for: latest), CFEqual(element, matched),
              let frame = WindowSizer.frame(of: element), Operation.valid(frame), inDisplay(frame, bounds: bounds), current() else { return false }
        return WindowSizer.restoreMinimized(element)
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
        let current: @MainActor () -> Bool = {
            isCurrent() && AXIsProcessTrusted() && CGPreflightScreenCaptureAccess()
        }
        guard current() else { return .refused }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
        if apps.count == 1 { application = apps[0] }
        var observedPreDispatchIDs: Set<UInt32> = []
        let operation = Operation(runningPIDs: { self.runningPIDs() }, windows: { await self.snapshot() },
        axWindowCount: { self.axWindowCount($0) }, launch: { [self] in
            guard current(), let expected = self.runningPIDs(), expected.count <= 1 else { return nil }
            if let pid = expected.first {
                guard request.windowID == nil, let beforeOpen = await self.snapshot() else { return nil }
                observedPreDispatchIDs.formUnion(beforeOpen.map(\.id))
                guard !beforeOpen.contains(where: { $0.pid == pid && $0.isApplicationWindow }), self.axWindowCount(pid) == 0 else { return nil }
            }
            guard current(), self.runningPIDs() == expected,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: self.bundleID), current() else { return nil }
            let options = NSWorkspace.OpenConfiguration()
            options.activates = false
            options.createsNewApplicationInstance = false
            let opened: NSRunningApplication? = await withCheckedContinuation { continuation in
                var pending: CheckedContinuation<NSRunningApplication?, Never>? = continuation
                let timer = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    let reply = pending; pending = nil
                    reply?.resume(returning: nil)
                }
                guard current() else {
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
            return self.sizer.element(for: sc, input: true, allowTitleMismatch: true)
        }, frame: { self.liveFrame($0, $1) }, move: { WindowSizer.setPosition($0, $1) == .success },
        raise: { WindowSizer.raise($0) }, makeKey: { WindowSizer.makeKey($0) }, activate: { pid in
            guard let app = self.application, !app.isTerminated, app.processIdentifier == pid else { return false }
            guard current(), AXIsProcessTrusted(), self.runningPIDs() == [pid] else { return false }
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element, 0.05)
            return AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success
        }, focused: { WindowSizer.hasKeyboardFocus($0, pid: $1) }, pause: { try? await Task.sleep(for: .milliseconds(100)) }, reportFailure: { reason in
            print("[AppActivation] requestID=\(request.requestID.uuidString) reason=\(reason) scope=\(request.windowID == nil ? "app" : "window") displayScoped=\(request.displayID != nil && request.displayInventoryID != nil) windowID=\(request.windowID.map(String.init) ?? "-") displayID=\(request.displayID.map(String.init) ?? "-")")
        }, preDispatchWindowIDs: { observedPreDispatchIDs }, restore: { window in
            await self.restore(window, bounds: bounds, current: current)
        }, frameInDisplay: { self.inDisplay($0, bounds: bounds) })
        return await operation.perform(windowID: request.windowID, bounds: bounds, current: current)
    }
}
