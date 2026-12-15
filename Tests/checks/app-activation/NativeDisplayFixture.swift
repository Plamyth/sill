import Foundation
import CoreGraphics
import StreamProtocol

typealias AXUIElement = Int
func CFEqual(_ a: Int, _ b: Int) -> Bool { a == b }
enum AXError { case success, failure }
@MainActor enum NativeState {
    static var trusted = true, screenGranted = true, focus = true, resolveOK = true, frameOK = true
    static var resolveNeedsTitleMismatch = false
    static var windows: [SCWindow] = [], frames: [UInt32: CGRect] = [:], effects: [String] = []
    static var minimized: [UInt32: Bool] = [:], restoredIDs: [UInt32] = []
    static var restoreVisible = true, restoreOK = true
    static var minimizedToken: Int?
    static var onFrame: (() -> Void)?, frameReads = 0
    static var onRestore: (() -> Void)?
    static var axCount: Int? = 0
    static var soleAXID: Int?
    static var requestedActivation = false
    static var failNextAXCount = false
    static var onSnapshot: (() -> Void)?, snapshotReads = 0
    static var snapshotOK = true, requiresActiveOpen = false
    static var onUnhide: (() -> Void)?
    static var onOpen: (() -> Void)?
    static var activateOK = true, frontmostOK = true
    static var onRegistryRead: (() -> Void)?
    static var onMove: (() -> Void)?
    static var onResize: (() -> Void)?, frontOrder: [UInt32]? = nil
    static var moveOK = true, resizeOK = true, ignoreResize = false, allCGAvailable = true
    static var allCGExtraIDs: [UInt32] = []
    static var allCGOmitMinimized = false
    static var globalCGReads = 0
    static func reset(running: Bool = true) {
        soleAXID = nil; requestedActivation = false
        allCGOmitMinimized = false
        snapshotOK = true; requiresActiveOpen = false; onUnhide = nil; failNextAXCount = false
        globalCGReads = 0; onResize = nil; frontOrder = nil; allCGAvailable = true; allCGExtraIDs = []; moveOK = true; resizeOK = true; ignoreResize = false
        activateOK = true; frontmostOK = true; resolveNeedsTitleMismatch = false; onRegistryRead = nil; NSRunningApplication.hiddenRegistryReads = 0
        trusted = true; screenGranted = true; focus = true; resolveOK = true; frameOK = true
        windows = []; frames = [:]; effects = []; onMove = nil; onOpen = nil; axCount = 0; onSnapshot = nil; snapshotReads = 0
        minimized = [:]; restoredIDs = []; restoreVisible = true; restoreOK = true; minimizedToken = nil; onRestore = nil; onFrame = nil; frameReads = 0
        NSRunningApplication.apps = running ? [NSRunningApplication()] : []
        NSWorkspace.shared.opens = 0; NSWorkspace.shared.pending = []; NSWorkspace.shared.automatic = true; NSWorkspace.shared.createsWindow = true; NSWorkspace.shared.callbackPID = 42; NSWorkspace.shared.registryReadDelay = 0
    }
    static func window(_ id: UInt32 = 1, pid: Int32 = 42, x: Double = -800) {
        windows.append(SCWindow(id: id, pid: pid))
        frames[id] = CGRect(x: x, y: 30, width: 400, height: 300)
    }
}
@MainActor func AXIsProcessTrusted() -> Bool { NativeState.trusted }
@MainActor func CGPreflightScreenCaptureAccess() -> Bool { NativeState.screenGranted }
let kAXWindowsAttribute = "AXWindows"
let kAXFrontmostAttribute = "AXFrontmost"
let kAXHiddenAttribute = "AXHidden"
@MainActor func AXUIElementSetAttributeValue(_ app: Int, _ attribute: CFString, _ value: CFTypeRef) -> AXError {
    if attribute as String == kAXHiddenAttribute {
        precondition(app == 42 && (value as? Bool) == false)
        NativeState.effects.append("unhide")
        NSRunningApplication.apps[0].isHidden = false
        NativeState.onUnhide?()
        return .success
    }
    precondition(attribute as String == kAXFrontmostAttribute && app == 42)
    NativeState.effects.append("activate")
    return NativeState.frontmostOK ? .success : .failure
}
@MainActor func AXUIElementCreateApplication(_ pid: Int32) -> Int { Int(pid) }
func AXUIElementSetMessagingTimeout(_ app: Int, _ seconds: Float) {}
@MainActor func AXUIElementCopyAttributeValue(_ app: Int, _ attribute: CFString, _ value: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    if NativeState.failNextAXCount { NativeState.failNextAXCount = false; return .failure }
    guard let count = NativeState.axCount else { return .failure }
    let id = NativeState.soleAXID ?? NativeState.windows.first.map { Int($0.windowID) } ?? 1
    value.pointee = Array(repeating: id, count: count) as NSArray
    return .success
}

@MainActor func inertCGWindowListCopyWindowInfo(_ options: CGWindowListOption, _ id: UInt32) -> Any? {
    if options.contains(.excludeDesktopElements) && !options.contains(.optionOnScreenOnly) {
        NativeState.globalCGReads += 1
        guard NativeState.allCGAvailable else { return nil }
        let values: [[String: Any]] = NativeState.windows.filter { !NativeState.allCGOmitMinimized || $0.isOnScreen }.map { window in
            [kCGWindowNumber as String: NSNumber(value: window.windowID), kCGWindowOwnerPID as String: NSNumber(value: window.owningApplication!.processID),
             kCGWindowIsOnscreen as String: window.isOnScreen, kCGWindowLayer as String: window.windowLayer]
        }
        return values + NativeState.allCGExtraIDs.map { id in
            [kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: 42),
             kCGWindowIsOnscreen as String: true, kCGWindowLayer as String: 0]
        }
    }
    if options.contains(.optionOnScreenOnly) {
        NativeState.globalCGReads += 1
        guard let order = NativeState.frontOrder else { return nil }
        return order.compactMap { id -> [String: Any]? in
            if id == 999 || id == 998 {
                return [kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: id == 999 ? 42 : 70),
                        kCGWindowIsOnscreen as String: true, kCGWindowLayer as String: 0]
            }
            guard let window = NativeState.windows.first(where: { $0.windowID == id && $0.isOnScreen }) else { return nil }
            return [kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: window.owningApplication!.processID),
                    kCGWindowIsOnscreen as String: window.isOnScreen, kCGWindowLayer as String: window.windowLayer]
        }
    }
    guard let window = NativeState.windows.first(where: { $0.windowID == id }) else { return nil }
    return [[kCGWindowNumber as String: NSNumber(value: id),
             kCGWindowOwnerPID as String: NSNumber(value: window.owningApplication!.processID),
             kCGWindowIsOnscreen as String: window.isOnScreen, kCGWindowLayer as String: window.windowLayer]]
}
@MainActor final class NSRunningApplication {
    static var apps: [NSRunningApplication] = []
    static var hiddenRegistryReads = 0
    var instanceIdentity = UUID()
    var processIdentifier: Int32 = 42
    var bundleIdentifier: String? = "com.example.app"
    var launchDate: Date? = Date(timeIntervalSince1970: 100)
    var bundleURL: URL? = URL(fileURLWithPath: "/inert/app")
    var isTerminated = false
    private var hidden = false
    var isHidden: Bool {
        get { Self.apps.first(where: { $0.instanceIdentity == instanceIdentity })?.hidden ?? hidden }
        set { hidden = newValue }
    }
    init() {}
    convenience init?(processIdentifier pid: Int32) {
        let current = Self.apps.filter { $0.processIdentifier == pid && !$0.isTerminated }
        guard current.count == 1 else { return nil }
        self.init()
        let app = current[0]
        instanceIdentity = app.instanceIdentity; processIdentifier = app.processIdentifier
        bundleIdentifier = app.bundleIdentifier; launchDate = app.launchDate
        isTerminated = app.isTerminated; isHidden = app.isHidden
    }
    func isEqual(_ other: Any?) -> Bool {
        guard let other = other as? NSRunningApplication else { return false }
        return instanceIdentity == other.instanceIdentity && processIdentifier == other.processIdentifier
    }
    func activate(options: [Int]) -> Bool {
        if !NativeState.activateOK { NativeState.effects.append("activate-refused"); return false }
        NativeState.effects.append("activate"); return true
    }
    static func runningApplications(withBundleIdentifier id: String) -> [NSRunningApplication] {
        NativeState.onRegistryRead?()
        if hiddenRegistryReads > 0 { hiddenRegistryReads -= 1; return [] }
        return apps.filter { $0.bundleIdentifier == id }.map {
            let copy = NSRunningApplication()
            copy.instanceIdentity = $0.instanceIdentity
            copy.processIdentifier = $0.processIdentifier; copy.launchDate = $0.launchDate
            copy.bundleIdentifier = $0.bundleIdentifier; copy.isTerminated = $0.isTerminated; copy.isHidden = $0.isHidden
            return copy
        }
    }
}
@MainActor final class NSWorkspace {
    final class OpenConfiguration { var activates = true; var createsNewApplicationInstance = true }
    static let shared = NSWorkspace()
    var opens = 0, automatic = true, createsWindow = true
    var callbackPID: Int32 = 42
    var registryReadDelay = 0
    var pending: [(NSRunningApplication?, Error?) -> Void] = []
    func urlForApplication(withBundleIdentifier id: String) -> URL? { URL(fileURLWithPath: "/inert/app") }
    func openApplication(at url: URL, configuration: OpenConfiguration, completionHandler: @escaping (NSRunningApplication?, Error?) -> Void) {
        precondition(!configuration.createsNewApplicationInstance)
        NativeState.requestedActivation = configuration.activates
        opens += 1
        NativeState.onOpen?()
        if automatic {
            let original = NSRunningApplication.apps.first { $0.processIdentifier == callbackPID }
            let app = NSRunningApplication(); app.processIdentifier = callbackPID
            if let original { app.instanceIdentity = original.instanceIdentity; app.launchDate = original.launchDate }
            NSRunningApplication.apps = [app]
            if createsWindow && (!NativeState.requiresActiveOpen || configuration.activates) { NativeState.window(3, pid: callbackPID, x: 30) }
            NSRunningApplication.hiddenRegistryReads = registryReadDelay
            completionHandler(app, nil)
        } else { pending.append(completionHandler) }
    }
}
struct SCOwner { var processID: Int32; var bundleIdentifier = "com.example.app" }
@MainActor final class SCWindow {
    let windowID: UInt32
    var owningApplication: SCOwner?
    var frame: CGRect { NativeState.frames[windowID] ?? .null }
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
        if !NativeState.snapshotOK { return nil }
        return SCContent(windows: NativeState.windows)
    }
}
@MainActor final class WindowSizer {
    func element(for window: SCWindow, input: Bool, allowTitleMismatch: Bool = false) -> Int? { precondition(input); return NativeState.resolveOK && (!NativeState.resolveNeedsTitleMismatch || allowTitleMismatch) ? Int(window.windowID) : nil }
    func minimizedState(for window: SCWindow) -> Bool? {
        guard NativeState.axCount != nil else { return nil }
        return NativeState.minimized[window.windowID] ?? false
    }
    func minimizedElement(for window: SCWindow) -> Int? {
        guard NativeState.resolveOK, NativeState.minimized[window.windowID] == true else { return nil }
        return NativeState.minimizedToken ?? Int(window.windowID)
    }
    static func restoreMinimized(_ element: Int) -> Bool {
        let id = UInt32(element)
        guard NativeState.minimized[id] == true else { return false }
        NativeState.restoredIDs.append(id); NativeState.effects.append("restore")
        NativeState.onRestore?()
        guard NativeState.restoreOK else { return false }
        NativeState.minimized[id] = false
        if NativeState.restoreVisible { NativeState.windows.first(where: { $0.windowID == id })?.isOnScreen = true }
        return true
    }
    static func liveBounds(of id: UInt32) -> CGRect? {
        NativeState.windows.contains(where: { $0.windowID == id && $0.isOnScreen }) ? NativeState.frames[id] : nil
    }
    static func frame(of element: Int) -> CGRect? {
        NativeState.frameReads += 1; NativeState.onFrame?()
        return NativeState.frameOK ? NativeState.frames[UInt32(element)] : nil
    }
    static func setSize(_ element: Int, _ size: CGSize) -> AXError {
        NativeState.effects.append("resize")
        guard NativeState.resizeOK, let frame = NativeState.frames[UInt32(element)] else { return .failure }
        if !NativeState.ignoreResize { NativeState.frames[UInt32(element)] = CGRect(origin: frame.origin, size: size) }
        NativeState.onResize?()
        return .success
    }
    static func setPosition(_ element: Int, _ point: CGPoint) -> AXError {
        NativeState.effects.append("move")
        guard NativeState.moveOK, let frame = NativeState.frames[UInt32(element)] else { return .failure }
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
        if CommandLine.arguments.contains("--dock-reused-only") {
            var failures = 0
            let other = CGRect(x: 0, y: 0, width: 1600, height: 1000)
            for state in ["local", "transfer", "two AX", "two visible", "mixed IDs", "mixed unreadable", "helper", "changed owner", "revoked", "no focus"] {
                NativeState.reset()
                var allowed = true, r = request
                r.moveWindowToSelectedDisplay = true
                NativeState.window(14242, x: 200)
                NativeState.window(14254, x: state == "local" ? target.minX + 20 : 30)
                for w in NativeState.windows { w.isOnScreen = false }
                if state == "helper" { NativeState.windows[1].shareable = false }
                NSWorkspace.shared.createsWindow = false
                NativeState.frontOrder = []
                NativeState.onOpen = {
                    if state == "revoked" { allowed = false }
                    if state == "no focus" { NativeState.focus = false }
                    NativeState.axCount = state == "two AX" ? 2 : 1
                    NativeState.soleAXID = 14254
                    NativeState.frontOrder = [14254]
                    let w = NativeState.windows[1]
                    w.isOnScreen = true
                    w.shareable = true
                    if state == "changed owner" { w.owningApplication?.bundleIdentifier = "other" }
                    if state == "two visible" { NativeState.windows[0].isOnScreen = true }
                    if state == "mixed IDs" || state == "mixed unreadable" {
                        NativeState.window(15555, x: target.minX + 20)
                        NativeState.frontOrder = [14254, 15555]
                        if state == "mixed unreadable" {
                            NativeState.frames[14254] = nil
                            NativeState.frontOrder = [15555, 14254]
                        }
                        NativeState.axCount = 2
                    }
                }
                let result = await NativeDisplayApplicationActivation(bundleID: r.bundleID, sizer: WindowSizer(),
                    displayFrames: { [1:target, 3:other] }).perform(r, bounds:target, current:{ allowed })
                let success = state == "local" || state == "transfer"
                let expected = state == "local" ? ["raise", "key", "activate"] :
                    (state == "transfer" || state == "no focus" ? ["move", "raise", "key", "activate"] : [])
                let ok = (result == .activated) == success && NativeState.effects == expected &&
                    NSWorkspace.shared.opens == 1 && (!success || NativeState.requestedActivation) &&
                    NativeState.frames[14242]?.minX == 200
                if !ok { failures += 1 }
                print("\(ok ? "PASS" : "FAIL") cached window \(state) status=\(result) effects=\(NativeState.effects)")
            }
            if failures > 0 { exit(1) }
            return
        }
        let reviewOnly = CommandLine.arguments.contains("--dock-review-only")
        if reviewOnly || CommandLine.arguments.contains("--dock-readiness-only") {
            var failures = 0
            let other = CGRect(x: 0, y: 0, width: 1600, height: 1000)
            let review = ["active reopen", "late reopen", "reopen revoked", "reopen new window",
                          "hidden", "hidden wrong frame", "hidden unreadable frame", "hidden AX replaced",
                          "hidden multi", "hidden revoked", "new minimized", "last minimized", "last minimized revoked",
                          "last minimized unsettled"]
            let existing = ["active reopen", "late cold", "late reopen", "transient snapshot", "persistent snapshot",
                          "early AX unknown", "persistent AX unknown", "exact resolve", "changed order", "revoked",
                          "hidden", "hidden replaced", "hidden multi", "hidden revoked", "hidden AX unknown",
                          "sole minimized", "minimized extra", "minimized ambiguous", "minimized AX transient",
                          "minimized AX unknown", "new minimized", "no focus", "persistent resolve",
                          "new foreground", "replaced PID", "hidden delayed", "minimized order changed",
                          "minimized new local", "minimized extra local", "minimized no CG",
                          "minimized empty CG", "reopen revoked", "reopen new window", "no window after open"]
            for state in (reviewOnly ? review : existing + review.filter { !existing.contains($0) }) {
                NativeState.reset(running: state != "late cold")
                var allowed = true, r = request
                r.moveWindowToSelectedDisplay = true
                NativeState.frontOrder = [9]
                var expected = ["move", "raise", "key", "activate"]
                var opens = 0, success = true, id: UInt32 = 9
                let lastMinimized = state.hasPrefix("last minimized")
                if lastMinimized || ["active reopen", "late cold", "late reopen", "early AX unknown", "persistent AX unknown",
                    "new minimized", "reopen revoked", "reopen new window", "no window after open"].contains(state) {
                    id = 3; opens = 1; NativeState.frontOrder = [3]
                    NativeState.requiresActiveOpen = state == "active reopen"
                    if state == "active reopen" { expected = []; success = false }
                    if state.hasPrefix("late") || lastMinimized { NSWorkspace.shared.createsWindow = false }
                    if state == "early AX unknown" { NativeState.failNextAXCount = true }
                    if state == "persistent AX unknown" { NativeState.axCount = nil }
                    NativeState.onSnapshot = {
                        if state == "late cold" && NativeState.snapshotReads == 19 ||
                           state == "late reopen" && NativeState.snapshotReads == 20 { NativeState.window(3, x: 30) }
                        // Initial + pre-dispatch snapshots, then the 40th and last discovery read.
                        if lastMinimized && NativeState.snapshotReads == 42 {
                            NativeState.window(3, x: 30)
                            NativeState.windows[0].isOnScreen = false
                            NativeState.minimized[3] = true
                        }
                        if !NativeState.windows.isEmpty { NativeState.axCount = 1 }
                        if state == "new minimized", NativeState.snapshotReads == 3 {
                            NativeState.windows[0].isOnScreen = false; NativeState.minimized[3] = true
                        }
                    }
                    if state == "persistent AX unknown" { opens = 0; expected = []; success = false }
                    if state == "new minimized" || lastMinimized { expected.insert("restore", at: 0) }
                    if state == "last minimized revoked" {
                        NativeState.onRestore = { allowed = false }
                        expected = ["restore"]; success = false
                    }
                    if state == "last minimized unsettled" {
                        NativeState.restoreVisible = false
                        expected = ["restore"]; success = false
                    }
                    if state == "reopen revoked" {
                        NativeState.onOpen = { allowed = false }
                        expected = []; success = false
                    }
                    if state == "reopen new window" {
                        NativeState.onSnapshot = { if NativeState.snapshotReads == 2 { NativeState.window(3) } }
                        opens = 0; expected = []; success = false
                    }
                    if state == "no window after open" {
                        NSWorkspace.shared.createsWindow = false
                        expected = []; success = false
                    }
                } else {
                    NativeState.window(9, x: 30); NativeState.axCount = 1
                }
                if state.hasSuffix("snapshot") {
                    NativeState.onSnapshot = { NativeState.snapshotOK = state == "transient snapshot" && NativeState.snapshotReads > 1 }
                    if state == "persistent snapshot" { success = false; expected = [] }
                }
                if ["exact resolve", "changed order", "revoked", "persistent resolve", "replaced PID", "new foreground"].contains(state) {
                    if state == "exact resolve" { r.windowID = 9 }
                    if state == "changed order" {
                        NativeState.window(10, x: 600); NativeState.axCount = 2; NativeState.frontOrder = [9, 10]
                    }
                    NativeState.onSnapshot = {
                        NativeState.resolveOK = NativeState.snapshotReads > 2 && state != "persistent resolve"
                        if NativeState.snapshotReads > 2 {
                            if state == "changed order" { NativeState.frontOrder = [10, 9] }
                            if state == "revoked" { allowed = false }
                            if state == "new foreground" { NativeState.window(10); NativeState.frontOrder = [10, 9] }
                            if state == "replaced PID" { NSRunningApplication.apps[0].instanceIdentity = UUID() }
                        }
                    }
                    if state != "exact resolve" { expected = []; success = false }
                }
                if state.hasPrefix("hidden") {
                    NSRunningApplication.apps[0].isHidden = true
                    NativeState.windows[0].isOnScreen = false
                    if state == "hidden multi" { NativeState.window(10); NativeState.windows[1].isOnScreen = false; NativeState.axCount = 2 }
                    if state == "hidden AX unknown" { NativeState.axCount = nil }
                    if state == "hidden wrong frame" {
                        NativeState.soleAXID = 10
                        NativeState.frames[10] = NativeState.frames[9]!.offsetBy(dx: 1, dy: 0)
                    }
                    if state == "hidden unreadable frame" { NativeState.frameOK = false }
                    NativeState.onUnhide = {
                        if state == "hidden AX replaced" { NativeState.soleAXID = 10 }
                        NativeState.windows[0].isOnScreen = state != "hidden delayed"
                        if state == "hidden delayed" {
                            NativeState.onSnapshot = { if NativeState.snapshotReads == 4 { NativeState.windows[0].isOnScreen = true } }
                        }
                        if state == "hidden replaced" { NativeState.windows.removeAll(); NativeState.window(10); NativeState.frontOrder = [10] }
                        if state == "hidden revoked" { allowed = false }
                    }
                    success = state == "hidden" || state == "hidden delayed"
                    let rejected = ["hidden multi", "hidden AX unknown", "hidden wrong frame", "hidden unreadable frame"]
                    expected = success ? ["unhide"] + expected : (rejected.contains(state) ? [] : ["unhide"])
                }
                if state.hasPrefix("minimized") || state == "sole minimized" {
                    NativeState.windows[0].isOnScreen = false; NativeState.minimized[9] = true
                    if state == "minimized extra" { NativeState.allCGExtraIDs = [999] }
                    if state == "minimized no CG" { NativeState.allCGAvailable = false }
                    if state == "minimized empty CG" { NativeState.allCGOmitMinimized = true }
                    if state == "minimized new local" || state == "minimized extra local" {
                        NativeState.frames[9]!.origin.x = -800
                        NativeState.onSnapshot = {
                            if NativeState.snapshotReads == 4 {
                                NativeState.window(10, x: -500); NativeState.axCount = 2
                                NativeState.windows[1].isOnScreen = state == "minimized new local"
                                NativeState.minimized[10] = state == "minimized extra local"
                                NativeState.frontOrder = [10, 9]
                            }
                        }
                    }
                    if state == "minimized order changed" {
                        NativeState.onSnapshot = { if NativeState.snapshotReads == 4 { NativeState.allCGExtraIDs = [999] } }
                    }
                    if state == "minimized ambiguous" { NativeState.window(10, x: 600); NativeState.windows[1].isOnScreen = false; NativeState.minimized[10] = true; NativeState.axCount = 2 }
                    if state.hasPrefix("minimized AX") {
                        NativeState.onSnapshot = { NativeState.axCount = state.hasSuffix("transient") && NativeState.snapshotReads > 1 ? 1 : nil }
                    }
                    success = state == "sole minimized" || state == "minimized AX transient" || state == "minimized empty CG"
                    expected = success ? ["restore"] + expected : []
                }
                if state == "no focus" { NativeState.focus = false; success = false }
                let status = await NativeDisplayApplicationActivation(bundleID: r.bundleID, sizer: WindowSizer(),
                    displayFrames: { [1:target, 3:other] }).perform(r, bounds:target, current:{ allowed })
                let ok = (status == .activated) == success && NativeState.effects == expected && NSWorkspace.shared.opens == opens &&
                    !NativeState.requestedActivation && (!success || NativeState.frames[id].map(target.contains) == true) &&
                    NativeState.snapshotReads <= (lastMinimized ? 50 : 44)
                checks += 1
                if !ok { failures += 1 }
                print("\(ok ? "PASS" : "FAIL") \(state) status=\(status.rawValue) reads=\(NativeState.snapshotReads) opens=\(NSWorkspace.shared.opens) autoActivate=\(NativeState.requestedActivation) effects=\(NativeState.effects)")
            }
            print("DOCK_READINESS checks=\(checks) failures=\(failures)")
            if failures > 0 { exit(1) }
            return
        }
        if CommandLine.arguments.contains("--hidden-window-classification-only") {
            var failures = 0
            func verify(_ b: Bool, _ label: String) { checks += 1; if !b { failures += 1; print("FAIL " + label) } }
            for state in ["not minimized", "minimized", "unknown AX"] {
                NativeState.reset(); NativeState.window(10914, x:30); NativeState.window(10869, x:-800)
                NativeState.windows[1].isOnScreen = false
                NativeState.minimized[10869] = state == "minimized"
                NativeState.axCount = state == "unknown AX" ? nil : 2
                NativeState.frontOrder = [10914]
                var r = request; r.moveWindowToSelectedDisplay = true
                let other = CGRect(x:0,y:0,width:1600,height:1000)
                let result = await NativeDisplayApplicationActivation(bundleID:r.bundleID,sizer:WindowSizer(),
                    displayMembership:{f,b in WindowDisplayScope.owner(of:f,displays:[1:target,2:other]) == 1},
                    displayFrames:{[1:target,2:other]}).perform(r,bounds:target,current:{true})
                print("TRACE hidden=\(state) status=\(result.rawValue) restores=\(NativeState.restoredIDs) effects=\(NativeState.effects)")
                switch state {
                case "not minimized":
                    verify(result == .activated, "offscreen non-minimized entry cannot block visible window")
                    verify(NativeState.restoredIDs.isEmpty && NativeState.effects == ["move","raise","key","activate"], "same visible window moved once")
                    verify(target.contains(NativeState.frames[10914]!) && NativeState.frames[10869]!.minX == -800, "no hidden window effects")
                case "minimized":
                    verify(result == .activated && NativeState.restoredIDs == [10869], "verified local minimized remains preferred")
                    verify(NativeState.frames[10914]!.minX == 30 && !NativeState.effects.contains("move"), "remote visible unchanged for verified local minimized")
                default:
                    verify(result != .activated && NativeState.effects.isEmpty && NativeState.restoredIDs.isEmpty, "unknown AX evidence cannot authorize fallback")
                }
            }
            print("HIDDEN_CLASSIFICATION checks=\(checks) failures=\(failures); inert OS callbacks only")
            if failures > 0 { exit(1) }
            return
        }
        if CommandLine.arguments.contains("--selected-display-move-only") {
            for scenario in ["unique", "cold", "running closed", "exact", "rank", "missing rank", "duplicate rank", "unknown CG front", "exact unknown CG front", "different PID CG front", "unproved unique", "CG unique disproved", "CG all unavailable", "local unknown CG front", "same display", "minimized", "large", "minimum size", "resize refused", "move refused", "source changed", "target changed", "selection changed", "AX revoked", "screen revoked", "PID instance replaced", "move revoked", "external move", "nil", "false", "global"] {
                NativeState.reset(); NativeState.window(9, x: 30); NativeState.axCount = 1
                let other = CGRect(x: 0, y: 0, width: 1600, height: 1000)
                var frames: [UInt32: CGRect] = [1: target, 2: other], allowed = true
                var r = request; r.moveWindowToSelectedDisplay = true
                if scenario == "exact" || scenario == "minimized" { r.windowID = 9 }
                if ["rank", "missing rank", "duplicate rank"].contains(scenario) {
                    NativeState.window(1, x: 600)
                    NativeState.frontOrder = scenario == "missing rank" ? nil : (scenario == "duplicate rank" ? [9, 9, 1] : [9, 1])
                }
                if scenario == "unknown CG front" || scenario == "exact unknown CG front" { NativeState.frontOrder = [999, 9] }
                if scenario == "exact unknown CG front" { r.windowID = 9 }
                if scenario == "different PID CG front" { NativeState.frontOrder = [998, 9] }
                if scenario == "unproved unique" { NativeState.axCount = nil }
                if scenario == "CG unique disproved" { NativeState.allCGExtraIDs = [999] }
                if scenario == "CG all unavailable" { NativeState.allCGAvailable = false }
                if scenario == "same display" { NativeState.frames[9]!.origin.x = -800 }
                if scenario == "minimized" { NativeState.windows[0].isOnScreen = false; NativeState.minimized[9] = true }
                if ["large", "minimum size", "resize refused"].contains(scenario) { NativeState.frames[9]!.size = CGSize(width: 1300, height: 900) }
                if scenario == "minimum size" { NativeState.ignoreResize = true }
                if scenario == "resize refused" { NativeState.resizeOK = false }
                if scenario == "move refused" { NativeState.moveOK = false }
                if scenario == "source changed" { NativeState.onSnapshot = { if NativeState.snapshotReads == 2 { frames[2]!.origin.x += 1 } } }
                if scenario == "target changed" { NativeState.onSnapshot = { if NativeState.snapshotReads == 2 { frames[1]!.size.width += 1 } } }
                if scenario == "selection changed" { NativeState.onSnapshot = { allowed = false } }
                if scenario == "AX revoked" { NativeState.onMove = { NativeState.trusted = false } }
                if scenario == "screen revoked" { NativeState.onMove = { NativeState.screenGranted = false } }
                if scenario == "PID instance replaced" { NativeState.onMove = { NSRunningApplication.apps[0].instanceIdentity = UUID() } }
                if scenario == "move revoked" { NativeState.onMove = { allowed = false } }
                if scenario == "external move" { NativeState.onMove = { NativeState.frames[9]!.origin.y += 1 } }
                if scenario == "nil" { r.moveWindowToSelectedDisplay = nil }
                if scenario == "false" { r.moveWindowToSelectedDisplay = false }
                if scenario == "global" { r.moveWindowToSelectedDisplay = nil; r.windowID = 9; r.displayID = nil; r.displayInventoryID = nil }
                if scenario == "cold" || scenario == "running closed" {
                    NativeState.windows = []; NativeState.frames = [:]; NativeState.axCount = 0
                    if scenario == "cold" { NSRunningApplication.apps = [] }
                    NativeState.onSnapshot = { if NativeState.windows.contains(where: { $0.windowID == 3 }) { NativeState.axCount = 1 } }
                }
                if scenario == "local unknown CG front" { NativeState.frontOrder = [999, 9]; NativeState.frames[9]!.origin.x = -800 }
                let destination = scenario == "global" ? other : target
                let result = await NativeDisplayApplicationActivation(bundleID: r.bundleID, sizer: WindowSizer(),
                    displayMembership: { frame, _ in WindowDisplayScope.owner(of: frame, displays: frames) == (scenario == "global" ? 2 : 1) },
                    displayFrames: { frames }).perform(r, bounds: destination, current: { allowed })
                let success = ["unique", "cold", "running closed", "exact", "rank", "same display", "minimized", "large", "global", "exact unknown CG front", "different PID CG front"].contains(scenario)
                check((result == .activated) == success, "native move " + scenario)
                check(NSWorkspace.shared.opens == (["cold", "running closed"].contains(scenario) ? 1 : 0), "one cold open or no reopen " + scenario)
                if r.windowID != nil || r.moveWindowToSelectedDisplay != true { check(NativeState.globalCGReads == 0, "exact and legacy never need global rank query " + scenario) }
                if success { check(destination.contains(NativeState.frames[["cold", "running closed"].contains(scenario) ? 3 : 9]!), "final exact target frame " + scenario) }
                if ["nil", "false", "global", "same display", "missing rank", "duplicate rank", "source changed", "target changed", "selection changed"].contains(scenario) {
                    check(!NativeState.effects.contains("move") && !NativeState.effects.contains("resize"), "no placement effects " + scenario)
                }
                if ["AX revoked", "screen revoked", "PID instance replaced", "move revoked", "external move"].contains(scenario) {
                    check(NativeState.effects == ["move"], "no later native effect " + scenario)
                }
            }
            print("PASS \(checks) extracted native selected display move checks; real OS effects 0")
            return
        }
        func run(current: @escaping @MainActor () -> Bool = { true }) async -> ApplicationActivationResult.Status {
            await NativeDisplayApplicationActivation(bundleID: request.bundleID, sizer: WindowSizer()).perform(request, bounds: target, current: current)
        }
        if CommandLine.arguments.contains("--top-window-boundaries-only") {
            let exact = ActivateApplication(requestID: request.requestID, bundleID: request.bundleID,
                generation: request.generation, videoEpoch: request.videoEpoch, windowID: 1,
                displayID: 1, displayInventoryID: request.displayInventoryID)
            func runExact() async -> ApplicationActivationResult.Status {
                await NativeDisplayApplicationActivation(bundleID: request.bundleID, sizer: WindowSizer())
                    .perform(exact, bounds: target, current: { true })
            }
            NativeState.reset(); NativeState.window(); NativeState.resolveNeedsTitleMismatch = true
            check(await runExact() == .activated && NativeState.effects == ["raise", "key", "activate"],
                  "exact activation opts into unique-frame stale-title matching for resolve and live frame")
            for stage in ["snapshot", "after-activate"] {
                NativeState.reset(); NativeState.window()
                if stage == "snapshot" {
                    NativeState.onSnapshot = { NSRunningApplication.hiddenRegistryReads = 100 }
                } else {
                    NativeState.onRegistryRead = {
                        if NativeState.effects.contains("activate") { NSRunningApplication.hiddenRegistryReads = 1 }
                    }
                }
                check(await runExact() == .activated && NativeState.effects == ["raise", "key", "activate"] && NSWorkspace.shared.opens == 0,
                      "same live process instance survives transient empty bundle registry at \(stage)")
            }
            for change in ["gone", "replaced", "wrong-bundle", "terminated", "other-pid", "duplicate"] {
                NativeState.reset(); NativeState.window()
                NativeState.onSnapshot = {
                    guard NativeState.snapshotReads == 1 else { return }
                    NSRunningApplication.hiddenRegistryReads = 100
                    if change == "gone" { NSRunningApplication.apps = [] }
                    if change == "replaced" { NSRunningApplication.apps = [NSRunningApplication()] }
                    if change == "wrong-bundle" { NSRunningApplication.apps[0].bundleIdentifier = "other.app" }
                    if change == "terminated" { NSRunningApplication.apps[0].isTerminated = true }
                    if change == "other-pid" { NSRunningApplication.apps[0].processIdentifier = 43 }
                    if change == "duplicate" { NSRunningApplication.hiddenRegistryReads = 0; NSRunningApplication.apps.append(NSRunningApplication()) }
                }
                check(await runExact() != .activated && NativeState.effects.isEmpty,
                      "empty registry cannot hide \(change) process identity")
            }
            NativeState.reset(); NativeState.window(); NativeState.focus = false
            NativeState.onRegistryRead = { if NativeState.effects.contains("activate") { NSRunningApplication.hiddenRegistryReads = 1 } }
            check(await runExact() == .failed && NativeState.effects == ["raise", "key", "activate"],
                  "independent exact keyboard focus remains required after PID cross-check")
            print("PASS \(checks) top-window native boundaries; inert OS adapters; actual effects 0")
            return
        }
        let globalExactOnly = CommandLine.arguments.contains("--global-exact-only")
        if CommandLine.arguments.contains("--window-scope-only") || globalExactOnly {
            let displays: [UInt32: CGRect] = [1: target, 2: CGRect(x: 0, y: 0, width: 1000, height: 800)]
            func scoped(_ exact: Bool, known: Bool = true) async -> ApplicationActivationResult.Status {
                let r = ActivateApplication(requestID: request.requestID, bundleID: request.bundleID, generation: "g", videoEpoch: request.videoEpoch, windowID: exact ? 1 : nil, displayID: globalExactOnly ? nil : 1, displayInventoryID: globalExactOnly ? nil : request.displayInventoryID)
                return await NativeDisplayApplicationActivation(bundleID: r.bundleID, sizer: WindowSizer(),
                    displayMembership: { frame, bounds in known && bounds == target && WindowDisplayScope.owner(of: frame, displays: displays) == 1 })
                    .perform(r, bounds: target, current: { true })
            }
            for exact in (globalExactOnly ? [true] : [false, true]) {
                for minimized in [false, true] {
                    for (x, allowed) in [(Double(-396), true), (Double(30), false)] {
                        NativeState.reset(); NativeState.window(x: x)
                        if minimized { NativeState.windows[0].isOnScreen = false; NativeState.minimized[1] = true }
                        let result = await scoped(exact)
                        let expected = allowed ? (minimized ? ["restore", "raise", "key", "activate"] : ["raise", "key", "activate"]) : []
                        check(result == (allowed ? .activated : .failed), "native live/minimized app/window belongs to requested display")
                        check(NativeState.effects == expected && NSWorkspace.shared.opens == 0, "native exact effects once, no move/reopen of existing window")
                    }
                }
            }
            NativeState.reset(); NativeState.window(x: -396)
            check(await scoped(true, known: false) == .failed && NativeState.effects.isEmpty, "unknown display proof refuses effects")
            NativeState.reset(); NativeState.window(x: -396); NativeState.resolveOK = false
            check(await scoped(true) == .failed && NativeState.effects.isEmpty, "edge policy does not bypass strict AX resolution")
            NativeState.reset(); NativeState.window(x: -396)
            NativeState.onFrame = { NativeState.frames[1] = CGRect(x: 30, y: 30, width: 400, height: 300) }
            check(await scoped(true) == .failed && NativeState.effects.isEmpty, "live move before focus refuses without moving back")
            NativeState.reset(); NativeState.window(x: -396)
            NativeState.onFrame = {
                if NativeState.effects == ["raise"] { NativeState.frames[1] = CGRect(x: 30, y: 30, width: 400, height: 300) }
            }
            check(await scoped(true) == .failed && NativeState.effects == ["raise"], "move after raise prevents key and activation")
            NativeState.reset(); NativeState.window(x: -396); NativeState.focus = false
            check(await scoped(true) == .failed && NativeState.effects == ["raise", "key", "activate"], "foreground of the exact window is still required")
            print("PASS \(checks) extracted native display ownership checks; inert OS adapters; actual effects 0")
            return
        }
        if CommandLine.arguments.contains("--restore-settle-only") {
            for state in ["transient resolve", "transient frame", "pre-raise frame", "persistent resolve", "persistent frame", "cancelled", "PID replaced", "ID disappeared", "outside target", "ordinary resolve", "ordinary frame"] {
                NativeState.reset(); NativeState.window(); NativeState.windows[0].isOnScreen = false; NativeState.minimized[1] = true
                var allowed = true
                let ordinary = state.hasPrefix("ordinary")
                if ordinary { NativeState.windows[0].isOnScreen = true; NativeState.minimized[1] = false }
                NativeState.onSnapshot = {
                    let read = NativeState.snapshotReads
                    if ordinary && read == 2 {
                        NativeState.resolveOK = state != "ordinary resolve"; NativeState.frameOK = state != "ordinary frame"
                    }
                    if read == 5 && !ordinary && state != "pre-raise frame" {
                        if state.contains("frame") { NativeState.frameOK = false } else { NativeState.resolveOK = false }
                    }
                    if read == 6 && !ordinary {
                        precondition(NativeState.effects == ["restore"], "no focus before fresh stable matching")
                        if !state.hasPrefix("persistent") { NativeState.resolveOK = true; NativeState.frameOK = true }
                        if state == "cancelled" { allowed = false }
                        if state == "PID replaced" { NSRunningApplication.apps[0].instanceIdentity = UUID(); NSRunningApplication.apps[0].launchDate = Date(timeIntervalSince1970: 200) }
                        if state == "ID disappeared" { NativeState.windows.removeAll(); NativeState.window(2) }
                        if state == "outside target" { NativeState.frames[1] = CGRect(x: 30, y: 30, width: 400, height: 300) }
                    }
                }
                if state == "pre-raise frame" {
                    NativeState.onFrame = { NativeState.frameOK = NativeState.frameReads != 3 }
                }
                let exact = ActivateApplication(requestID: request.requestID, bundleID: request.bundleID, generation: "g", videoEpoch: request.videoEpoch, windowID: 1)
                let result = await NativeDisplayApplicationActivation(bundleID: exact.bundleID, sizer: WindowSizer()).perform(exact, bounds: target, current: { allowed })
                let success = ["transient resolve", "transient frame", "pre-raise frame"].contains(state)
                check((result == .activated) == success, "restore animation settlement " + state)
                check(NativeState.restoredIDs == (ordinary ? [] : [1]), "never restore twice " + state)
                check(NSWorkspace.shared.opens == 0 && !NativeState.effects.contains("move"), "no launch or move during settlement " + state)
                check(NativeState.snapshotReads <= 19, "original sixteen polls plus initial and two restore snapshots " + state)
                if ordinary { check(NativeState.snapshotReads == 2 && NativeState.effects.isEmpty, "ordinary visible match remains immediate failure " + state) }
                if !success { check(!NativeState.effects.contains("raise") && !NativeState.effects.contains("key") && !NativeState.effects.contains("activate"), "unconfirmed restored match never focuses " + state) }
                if state == "cancelled" { check(result == .refused, "current revocation stays refused") }
            }
            print("PASS \(checks) extracted native restore-settlement checks; actual OS effects 0")
            return
        }
        if CommandLine.arguments.contains("--minimized-only") {
            for state in ["restore exact", "restore app", "visible wins", "other monitor", "other Space", "hidden app", "AX unknown", "ID closed", "PID replaced", "element replaced", "setter failed", "strict visible resolve", "cancel visible read", "cancel first read", "cancel final read", "cancel after restore", "not visible", "no replacement"] {
                NativeState.reset(); NativeState.window(); NativeState.windows[0].isOnScreen = false; NativeState.minimized[1] = true
                var allowed = true
                switch state {
                case "visible wins": NativeState.window(2)
                case "other monitor": NativeState.frames[1] = CGRect(x: 30, y: 30, width: 400, height: 300)
                case "other Space": NativeState.minimized[1] = false
                case "hidden app": NSRunningApplication.apps[0].isHidden = true
                case "AX unknown": NativeState.minimized[1] = nil
                case "ID closed": NativeState.onSnapshot = { if NativeState.snapshotReads == 4 { NativeState.windows.removeAll() } }
                case "PID replaced": NativeState.onSnapshot = { if NativeState.snapshotReads == 4 { NativeState.windows[0].owningApplication?.processID = 43 } }
                case "setter failed": NativeState.restoreOK = false
                case "strict visible resolve": NativeState.onSnapshot = { if NativeState.snapshotReads == 5 { NativeState.resolveOK = false } }
                case "cancel visible read": NativeState.onSnapshot = { if NativeState.snapshotReads == 5 { allowed = false } }
                case "element replaced": NativeState.onSnapshot = { if NativeState.snapshotReads == 4 { NativeState.minimizedToken = 100 } }
                case "cancel first read": NativeState.onSnapshot = { if NativeState.snapshotReads == 3 { allowed = false } }
                case "cancel final read": NativeState.onSnapshot = { if NativeState.snapshotReads == 4 { allowed = false } }
                case "cancel after restore": NativeState.onRestore = { allowed = false }
                case "not visible": NativeState.restoreVisible = false
                case "no replacement": NativeState.onSnapshot = { if NativeState.snapshotReads == 5 { NativeState.windows.removeAll(); NativeState.window(2) } }
                default: break
                }
                let r = ActivateApplication(requestID: request.requestID, bundleID: request.bundleID, generation: "g", videoEpoch: request.videoEpoch, windowID: ["restore app", "visible wins"].contains(state) ? nil : 1, displayID: 1, displayInventoryID: request.displayInventoryID)
                let result = await NativeDisplayApplicationActivation(bundleID: r.bundleID, sizer: WindowSizer()).perform(r, bounds: target, current: { allowed })
                let success = ["restore exact", "restore app", "visible wins"].contains(state)
                check((result == .activated) == success, "minimized native " + state)
                let restored = ["restore exact", "restore app", "setter failed", "strict visible resolve", "cancel visible read", "cancel after restore", "not visible", "no replacement"].contains(state)
                check(NativeState.restoredIDs == (restored ? [1] : []), "restore is one exact write or zero " + state)
                check(NSWorkspace.shared.opens == 0 && !NativeState.effects.contains("move"), "restoration never opens/moves " + state)
                if !success { check(!NativeState.effects.contains("raise") && !NativeState.effects.contains("key") && !NativeState.effects.contains("activate"), "no focus before strict visible readback " + state) }
                if ["AX unknown", "other Space", "hidden app", "ID closed", "PID replaced", "element replaced"].contains(state) { check(result == .refused, "unknown/admission ambiguity refuses " + state) }
            }
            print("PASS \(checks) extracted native minimized restoration checks; actual OS effects 0")
            return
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
            check(await run() == .refused && NSWorkspace.shared.opens == 0 && NativeState.effects.isEmpty, "hidden/non-minimized window protection refuses without effects")
            NativeState.reset()
            let exactDiagnostic = ActivateApplication(requestID: request.requestID, bundleID: request.bundleID, generation: "g", videoEpoch: request.videoEpoch, windowID: 1)
            check(await NativeDisplayApplicationActivation(bundleID: request.bundleID, sizer: WindowSizer()).perform(exactDiagnostic, bounds: target, current: { true }) == .failed && NSWorkspace.shared.opens == 0, "window scope and unscoped diagnostic preserve exact missing-window failure")
            NativeState.reset(); NativeState.window()
            check(await run(current: { false }) == .refused && NativeState.effects.isEmpty, "native cancellation remains refused with no diagnostic")
            print("PASS \(checks) extracted native diagnostic and closed-running checks; actual OS effects 0")
            return
        }
        if CommandLine.arguments.contains("--dock-boundaries-only") {
            var failures = 0
            func expect(_ ok: Bool, _ label: String) {
                checks += 1
                print("\(ok ? "PASS" : "FAIL") " + label)
                if !ok { failures += 1 }
            }
            NativeState.reset(running: false); NSWorkspace.shared.registryReadDelay = 2
            expect(await run() == .activated && NSWorkspace.shared.opens == 1, "cold callback waits for same application registry instance")
            NativeState.reset(); NativeState.window(); NSRunningApplication.apps[0].launchDate = nil
            expect(await run() == .activated && NSWorkspace.shared.opens == 0, "same instance remains valid without optional launchDate")
            NativeState.reset(); NativeState.window(); NativeState.activateOK = false
            expect(await run() == .activated && NativeState.effects == ["raise", "key", "activate"], "Dock uses existing Host AX frontmost without AppKit activation")
            NativeState.reset(); NativeState.window(); NativeState.activateOK = false; NativeState.frontmostOK = false
            expect(await run() == .failed && NativeState.effects.last == "activate", "AX refusal is failure without reopen or success fallback")
            NativeState.reset(); NativeState.window(); NativeState.activateOK = false; NativeState.focus = false
            expect(await run() == .failed && NSWorkspace.shared.opens == 0, "AX request success requires exact keyboard focus")
            NativeState.reset(running: false); NSWorkspace.shared.registryReadDelay = 100
            expect(await run() == .failed && NativeState.effects.isEmpty && NSWorkspace.shared.opens == 1, "registry wait is bounded and never repeats open")
            for screenPermission in [false, true] {
                NativeState.reset(running: false); NSWorkspace.shared.registryReadDelay = 2
                NativeState.onRegistryRead = {
                    if NSWorkspace.shared.opens == 1 && NSRunningApplication.hiddenRegistryReads > 0 {
                        if screenPermission { NativeState.screenGranted = false } else { NativeState.trusted = false }
                    }
                }
                expect(await run() != .activated && NativeState.effects.isEmpty && NSWorkspace.shared.opens == 1,
                       "permission revoked during cold registry wait prevents later window effects " + String(screenPermission))
            }
            print("RESULT \(checks) checks \(failures) failures; actual native effects 0")
            if failures > 0 { exit(1) }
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
            check(await run() == (["hidden", "minimized", "other Space"].contains(state) ? .refused : .failed) && NativeState.effects.isEmpty, "native closed-running refusal " + state)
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
        check(await run() == .activated && NSWorkspace.shared.opens == 0 && NativeState.effects == ["raise", "key", "activate"], "documented instance identity does not require optional launchDate")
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
