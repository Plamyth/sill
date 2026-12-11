import Foundation
import CoreGraphics
import StreamProtocol

typealias AXUIElement = Int
func CFEqual(_ a: Int, _ b: Int) -> Bool { a == b }
enum AXError { case success, failure }
@MainActor enum NativeState {
    static var trusted = true, screenGranted = true, focus = true, resolveOK = true, frameOK = true
    static var windows: [SCWindow] = [], frames: [UInt32: CGRect] = [:], effects: [String] = []
    static var axCount: Int? = 0
    static var onSnapshot: (() -> Void)?, snapshotReads = 0
    static var onOpen: (() -> Void)?
    static var onMove: (() -> Void)?
    static func reset(running: Bool = true) {
        trusted = true; screenGranted = true; focus = true; resolveOK = true; frameOK = true
        windows = []; frames = [:]; effects = []; onMove = nil; onOpen = nil; axCount = 0; onSnapshot = nil; snapshotReads = 0
        NSRunningApplication.apps = running ? [NSRunningApplication()] : []
        NSWorkspace.shared.opens = 0; NSWorkspace.shared.pending = []; NSWorkspace.shared.automatic = true; NSWorkspace.shared.createsWindow = true; NSWorkspace.shared.callbackPID = 42
    }
    static func window(_ id: UInt32 = 1, pid: Int32 = 42, x: Double = -800) {
        windows.append(SCWindow(id: id, pid: pid))
        frames[id] = CGRect(x: x, y: 30, width: 400, height: 300)
    }
}
@MainActor func AXIsProcessTrusted() -> Bool { NativeState.trusted }
@MainActor func CGPreflightScreenCaptureAccess() -> Bool { NativeState.screenGranted }
let kAXWindowsAttribute = "AXWindows"
@MainActor func AXUIElementCreateApplication(_ pid: Int32) -> Int { Int(pid) }
func AXUIElementSetMessagingTimeout(_ app: Int, _ seconds: Float) {}
@MainActor func AXUIElementCopyAttributeValue(_ app: Int, _ attribute: CFString, _ value: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    guard let count = NativeState.axCount else { return .failure }
    value.pointee = Array(repeating: 1, count: count) as NSArray
    return .success
}

@MainActor func inertCGWindowListCopyWindowInfo(_ options: CGWindowListOption, _ id: UInt32) -> Any? {
    guard let window = NativeState.windows.first(where: { $0.windowID == id }) else { return nil }
    return [[kCGWindowNumber as String: NSNumber(value: id),
             kCGWindowOwnerPID as String: NSNumber(value: window.owningApplication!.processID),
             kCGWindowIsOnscreen as String: window.isOnScreen, kCGWindowLayer as String: window.windowLayer]]
}
@MainActor final class NSRunningApplication {
    static var apps: [NSRunningApplication] = []
    var processIdentifier: Int32 = 42
    var bundleIdentifier: String? = "com.example.app"
    var launchDate: Date? = Date(timeIntervalSince1970: 100)
    var isTerminated = false
    func activate(options: [Int]) -> Bool { NativeState.effects.append("activate"); return true }
    static func runningApplications(withBundleIdentifier id: String) -> [NSRunningApplication] {
        apps.filter { $0.bundleIdentifier == id }.map {
            let copy = NSRunningApplication()
            copy.processIdentifier = $0.processIdentifier; copy.launchDate = $0.launchDate
            copy.bundleIdentifier = $0.bundleIdentifier; copy.isTerminated = $0.isTerminated
            return copy
        }
    }
}
@MainActor final class NSWorkspace {
    final class OpenConfiguration { var activates = true; var createsNewApplicationInstance = true }
    static let shared = NSWorkspace()
    var opens = 0, automatic = true, createsWindow = true
    var callbackPID: Int32 = 42
    var pending: [(NSRunningApplication?, Error?) -> Void] = []
    func urlForApplication(withBundleIdentifier id: String) -> URL? { URL(fileURLWithPath: "/inert/app") }
    func openApplication(at url: URL, configuration: OpenConfiguration, completionHandler: @escaping (NSRunningApplication?, Error?) -> Void) {
        precondition(!configuration.activates && !configuration.createsNewApplicationInstance)
        opens += 1
        NativeState.onOpen?()
        if automatic {
            let app = NSRunningApplication(); app.processIdentifier = callbackPID; NSRunningApplication.apps = [app]
            if createsWindow { NativeState.window(3, pid: callbackPID, x: 30) }
            completionHandler(app, nil)
        } else { pending.append(completionHandler) }
    }
}
struct SCOwner { var processID: Int32; var bundleIdentifier = "com.example.app" }
final class SCWindow {
    let windowID: UInt32
    var owningApplication: SCOwner?
    var isOnScreen = true, windowLayer = 0, shareable = true
    init(id: UInt32, pid: Int32) { windowID = id; owningApplication = SCOwner(processID: pid) }
}
struct SCContent { var windows: [SCWindow] }
@MainActor enum WindowCatalog {
    static let ownPID: Int32 = 99
    static func isShareableWindow(_ window: SCWindow) -> Bool { window.shareable }
    static func shareableContent(excludingDesktopWindows: Bool, onScreenWindowsOnly: Bool, timeout: Double) async -> SCContent? {
        precondition(!excludingDesktopWindows && !onScreenWindowsOnly && timeout == 0.6)
        NativeState.snapshotReads += 1; NativeState.onSnapshot?()
        return SCContent(windows: NativeState.windows)
    }
}
@MainActor final class WindowSizer {
    func element(for window: SCWindow, input: Bool) -> Int? { precondition(input); return NativeState.resolveOK ? Int(window.windowID) : nil }
    static func liveBounds(of id: UInt32) -> CGRect? { NativeState.frames[id] }
    static func frame(of element: Int) -> CGRect? { NativeState.frameOK ? NativeState.frames[UInt32(element)] : nil }
    static func setPosition(_ element: Int, _ point: CGPoint) -> AXError {
        NativeState.effects.append("move")
        guard let frame = NativeState.frames[UInt32(element)] else { return .failure }
        NativeState.frames[UInt32(element)] = CGRect(origin: point, size: frame.size)
        NativeState.onMove?()
        return .success
    }
    static func raise(_ element: Int) -> Bool { NativeState.effects.append("raise"); return true }
    static func makeKey(_ element: Int) { NativeState.effects.append("key") }
    static func hasKeyboardFocus(_ element: Int, pid: Int32) -> Bool { NativeState.focus }
}
__PRODUCTION_NATIVE__

@main struct NativeChecks {
    @MainActor static func main() async {
        var checks = 0
        func check(_ b: Bool, _ label: String) { checks += 1; precondition(b, label) }
        let request = ActivateApplication(requestID: UUID(uuidString: "00000000-0000-0000-0000-000000000247")!, bundleID: "com.example.app", generation: "g", videoEpoch: UUID(), displayID: 1, displayInventoryID: UUID())
        let target = CGRect(x: -1000, y: 0, width: 1000, height: 800)
        func run(current: @escaping @MainActor () -> Bool = { true }) async -> ApplicationActivationResult.Status {
            await NativeDisplayApplicationActivation(bundleID: request.bundleID, sizer: WindowSizer()).perform(request, bounds: target, current: current)
        }
        let snapshotOnly = CommandLine.arguments.contains("--snapshot-id-only")
        if snapshotOnly || CommandLine.arguments.contains("--diagnostics-only") {
            for createsWindow in [true, false] {
                NativeState.reset(); NativeState.window(1, x: 30)
                NativeState.windows[0].shareable = false; NativeState.windows[0].isOnScreen = false
                NSWorkspace.shared.createsWindow = createsWindow
                NativeState.onSnapshot = {
                    if NativeState.snapshotReads == 2 {
                        NativeState.window(2, x: 30)
                        NativeState.windows[1].shareable = false; NativeState.windows[1].isOnScreen = false
                    }
                }
                NativeState.onOpen = { for window in NativeState.windows { window.shareable = true; window.isOnScreen = true } }
                let oldFrame = NativeState.frames[1]!
                let status = await run()
                print("snapshot-id createsWindow=\(createsWindow) status=\(status) opens=\(NSWorkspace.shared.opens) old1Preserved=\(NativeState.frames[1] == oldFrame) old2Preserved=\(NativeState.frames[2] == oldFrame)")
                check(NativeState.frames[1] == oldFrame && NativeState.frames[2] == oldFrame, "all first and pre-dispatch helper/hidden IDs stay untouched after becoming ordinary windows")
                check(createsWindow ? (status == .activated && target.contains(NativeState.frames[3]!)) : (status == .failed && NativeState.effects.isEmpty), "only actual post-dispatch ID3 may move/focus; no-new-ID stays failed")
            }
            if snapshotOnly {
                print("PASS \(checks) extracted native pre-dispatch snapshot ID checks; actual OS effects 0")
                return
            }
        }
        if CommandLine.arguments.contains("--diagnostics-only") {
            NativeState.reset(); NativeState.window(x: 30)
            check(await run() == .failed && NSWorkspace.shared.opens == 0 && NativeState.effects.isEmpty, "native no-target diagnostic preserves existing foreign window")
            NativeState.reset(); NativeState.window(); NativeState.resolveOK = false
            check(await run() == .failed && NativeState.effects.isEmpty, "native resolve diagnostic")
            NativeState.reset(); NativeState.window(); NativeState.frameOK = false
            check(await run() == .failed && NativeState.effects.isEmpty, "native frame diagnostic")
            NativeState.reset()
            check(await run() == .activated && NSWorkspace.shared.opens == 1 && NativeState.effects == ["move", "raise", "key", "activate"], "closed running reopen unchanged with diagnostics")
            NativeState.reset(); NativeState.window(); NativeState.windows[0].isOnScreen = false
            check(await run() == .failed && NSWorkspace.shared.opens == 0 && NativeState.effects.isEmpty, "hidden window protection unchanged")
            NativeState.reset()
            let exactDiagnostic = ActivateApplication(requestID: request.requestID, bundleID: request.bundleID, generation: "g", videoEpoch: request.videoEpoch, windowID: 1)
            check(await NativeDisplayApplicationActivation(bundleID: request.bundleID, sizer: WindowSizer()).perform(exactDiagnostic, bounds: target, current: { true }) == .failed && NSWorkspace.shared.opens == 0, "window scope and unscoped diagnostic preserve exact missing-window failure")
            NativeState.reset(); NativeState.window()
            check(await run(current: { false }) == .refused && NativeState.effects.isEmpty, "native cancellation remains refused with no diagnostic")
            print("PASS \(checks) extracted native diagnostic and closed-running checks; actual OS effects 0")
            return
        }
        NativeState.reset(); NativeState.window()
        check(await run() == .activated && NativeState.effects == ["raise", "key", "activate"], "separate NSRunningApplication wrappers preserve same PID and launchDate")
        for granted in [false, true] {
            NativeState.reset(); NativeState.window()
            NativeState.trusted = granted; NativeState.screenGranted = !granted
            check(await run() == .refused && NativeState.effects.isEmpty && NSWorkspace.shared.opens == 0, "permission preflight refusal has zero prompt/effect")
        }
        NativeState.reset()
        check(await run() == .activated && NSWorkspace.shared.opens == 1 && NativeState.effects == ["move", "raise", "key", "activate"], "closed running app reopens once and places only its new window")
        NativeState.reset(); NativeState.window(8); NativeState.windows[0].shareable = false
        check(await run() == .activated && NSWorkspace.shared.opens == 1 && NativeState.effects == ["move", "raise", "key", "activate"], "small helper identity does not block AX-confirmed reopen or become a candidate")
        for state in ["AX unknown", "AX existing", "hidden", "minimized", "other Space", "other monitor", "multiple PID", "window appeared", "callback PID changed", "no new window"] {
            NativeState.reset()
            switch state {
            case "AX unknown": NativeState.axCount = nil
            case "AX existing": NativeState.axCount = 1
            case "hidden", "minimized", "other Space": NativeState.window(); NativeState.windows[0].isOnScreen = false
            case "other monitor": NativeState.window(x: 30)
            case "multiple PID": let other = NSRunningApplication(); other.processIdentifier = 43; NSRunningApplication.apps.append(other)
            case "window appeared": NativeState.onSnapshot = { if NativeState.snapshotReads == 2 { NativeState.window(8, x: 30) } }
            case "callback PID changed": NSWorkspace.shared.callbackPID = 43
            case "no new window": NSWorkspace.shared.createsWindow = false
            default: break
            }
            check(await run() == .failed && NativeState.effects.isEmpty, "native closed-running refusal " + state)
            check(NSWorkspace.shared.opens == (["callback PID changed", "no new window"].contains(state) ? 1 : 0), "native bounded reopen admission " + state)
        }
        NativeState.reset(); NativeState.axCount = 0
        let exact = ActivateApplication(requestID: UUID(), bundleID: request.bundleID, generation: "g", videoEpoch: UUID(), windowID: 1, displayID: 1, displayInventoryID: UUID())
        check(await NativeDisplayApplicationActivation(bundleID: request.bundleID, sizer: WindowSizer()).perform(exact, bounds: target, current: { true }) == .failed && NSWorkspace.shared.opens == 0, "exact window request never reopens")
        NativeState.reset(running: false)
        check(await run() == .activated && NSWorkspace.shared.opens == 1 && NativeState.effects == ["move", "raise", "key", "activate"], "background launch then verified new-window placement/focus")
        check(target.contains(NativeState.frames[3]!), "native frame readback")
        NativeState.reset(running: false)
        NativeState.onMove = {
            let replacement = NSRunningApplication()
            replacement.launchDate = Date(timeIntervalSince1970: 200)
            NSRunningApplication.apps = [replacement]
        }
        check(await run() != .activated && NativeState.effects == ["move"], "reused PID with different launchDate blocks focus")
        NativeState.reset(); NativeState.window(); NSRunningApplication.apps[0].processIdentifier = 99
        check(await run() == .failed && NativeState.effects.isEmpty, "own Host PID never activated by adapter")
        NativeState.reset(); NativeState.window(); NSRunningApplication.apps[0].launchDate = nil
        check(await run() == .failed && NSWorkspace.shared.opens == 0 && NativeState.effects.isEmpty, "unknown process birth never becomes not-running launch")
        for running in [false, true] {
        NativeState.reset(running: running); NSWorkspace.shared.automatic = false
        var current = true
        let pending = Task { @MainActor in await run(current: { current }) }
        while NSWorkspace.shared.pending.isEmpty { await Task.yield() }
        current = false
        let callback = NSWorkspace.shared.pending.removeFirst()
        let app = NSRunningApplication(); NSRunningApplication.apps = [app]; NativeState.window(3, x: 30)
        callback(app, nil)
        check(await pending.value != .activated && NativeState.effects.isEmpty, "late launch callback cannot move/focus revoked request")
        NativeState.reset(running: running); NSWorkspace.shared.automatic = false
        check(await run() == .failed && NativeState.effects.isEmpty, "never-returning workspace launch is bounded by timer")
        let late = NSWorkspace.shared.pending.removeFirst()
        late(NSRunningApplication(), nil)
        for _ in 0..<20 { await Task.yield() }
        check(NativeState.effects.isEmpty, "callback after timeout has no native effect or double continuation")
        }
        print("PASS \(checks) extracted production native-adapter checks; fake Workspace/SC/CG/AX only; actual permission/OS effects 0")
    }
}
