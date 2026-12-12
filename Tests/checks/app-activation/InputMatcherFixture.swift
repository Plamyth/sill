import Foundation
import CoreGraphics

typealias AXUIElement = Int
enum AXError { case success, failure }
let kAXWindowsAttribute = "AXWindows", kAXTitleAttribute = "AXTitle"
struct Owner { let processID: Int32 }
struct SCWindow {
    var owningApplication: Owner? = Owner(processID: 5831)
    var windowID: UInt32 = 3564
    var title: String? = "screen-capture-title"
    var frame = CGRect(x: 1512, y: 1264, width: 1444, height: 1296)
}
@MainActor enum AXState {
    static var trusted = true, available = true
    static var windows: [Int] = [11, 12]
    static var frames: [Int: CGRect] = [:], titles: [Int: String] = [:]
    static var bounds: CGRect?
    static var created: [Int32] = [], applicationsRead: [Int] = []
}
@MainActor func AXIsProcessTrusted() -> Bool { AXState.trusted }
@MainActor func AXUIElementCreateApplication(_ pid: Int32) -> Int {
    AXState.created.append(pid); return Int(pid)
}
func AXUIElementSetMessagingTimeout(_ element: Int, _ seconds: Float) {}
@MainActor func AXUIElementCopyAttributeValue(_ app: Int, _ attribute: CFString,
                                            _ value: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    AXState.applicationsRead.append(app)
    guard AXState.available, app == 5831, attribute as String == kAXWindowsAttribute else { return .failure }
    value.pointee = AXState.windows as NSArray; return .success
}
@MainActor final class WindowSizer {
    private static let frameTolerance: CGFloat = 4
    private static func liveBounds(of id: UInt32) -> CGRect? { id == 3564 ? AXState.bounds : nil }
    private static func frame(of element: Int) -> CGRect? { AXState.frames[element] }
    private static func string(of element: Int, _ attribute: String) -> String? { AXState.titles[element] }
__PRODUCTION_ELEMENT__
__PRODUCTION_AX_WINDOW__
    func activationElement(for window: SCWindow) -> AXUIElement? {
        __ACTIVATION_CALL__
    }
}
@main struct InputMatcherChecks {
    @MainActor static func main() {
        var checks = 0, failures = 0
        func check(_ success: Bool, _ label: String) {
            checks += 1
            if !success { failures += 1; print("FAIL " + label) }
        }
        for state in ["observed-title-mismatch", "empty-sc-title", "unique-title-match", "matching-title-wrong-frame",
                      "two-titles-one-frame", "duplicate-frames", "duplicate-window-entry", "moved-frame",
                      "missing-live-frame", "missing-ax-frame", "AX-unavailable", "no-windows", "untrusted",
                      "missing-owner", "unknown-owner", "missing-AX-title", "wrong-live-window-id",
                      "tolerance-edge", "past-tolerance"] {
            var window = SCWindow()
            let rect = window.frame
            AXState.trusted = true; AXState.available = true; AXState.windows = [11, 12]
            AXState.frames = [11: CGRect(x: 1864, y: 1307, width: 1000, height: 660), 12: rect]
            AXState.titles = [11: "other-window", 12: "accessibility-title"]
            AXState.bounds = rect; AXState.created = []; AXState.applicationsRead = []
            switch state {
            case "empty-sc-title": window.title = nil
            case "unique-title-match": AXState.titles[12] = window.title
            case "matching-title-wrong-frame": AXState.titles[11] = window.title
            case "two-titles-one-frame": AXState.titles = [11: window.title!, 12: window.title!]
            case "duplicate-frames": AXState.frames[11] = rect
            case "duplicate-window-entry": AXState.windows = [12, 12]
            case "moved-frame": AXState.frames[12] = rect.offsetBy(dx: 20, dy: 0)
            case "missing-live-frame": AXState.bounds = nil
            case "missing-ax-frame": AXState.frames[12] = nil
            case "AX-unavailable": AXState.available = false
            case "no-windows": AXState.windows = []
            case "untrusted": AXState.trusted = false
            case "missing-owner": window.owningApplication = nil
            case "unknown-owner": window.owningApplication = Owner(processID: 777)
            case "missing-AX-title": AXState.titles[12] = nil
            case "wrong-live-window-id": window.windowID = 9999
            case "tolerance-edge": AXState.frames[12] = rect.offsetBy(dx: 4, dy: -4)
            case "past-tolerance": AXState.frames[12] = rect.offsetBy(dx: 4.01, dy: 0)
            default: break
            }
            let sizer = WindowSizer()
            let result = sizer.activationElement(for: window)
            let permitted = ["observed-title-mismatch", "empty-sc-title", "unique-title-match",
                             "two-titles-one-frame", "missing-AX-title", "tolerance-edge"].contains(state)
            check(result == (permitted ? 12 : nil), "opted-in input " + state)
            let strict = sizer.element(for: window, input: true)
            let strictPermitted = ["empty-sc-title", "unique-title-match", "two-titles-one-frame"].contains(state)
            check(strict == (strictPermitted ? 12 : nil), "default strict input " + state)
            check(AXState.applicationsRead.allSatisfy { $0 == Int(window.owningApplication?.processID ?? 0) },
                  "reads stay with requested application " + state)
            if state == "untrusted" || state == "missing-owner" {
                check(AXState.created.isEmpty && AXState.applicationsRead.isEmpty, "reject before app access " + state)
            }
        }
        var window = SCWindow()
        AXState.trusted = true; AXState.available = true; AXState.windows = [11, 12]
        AXState.titles = [11: "screen-capture-title", 12: "changed-title"]
        AXState.frames = [11: window.frame.offsetBy(dx: 30, dy: 0), 12: window.frame]
        AXState.bounds = window.frame
        check(WindowSizer().element(for: window) == 11, "noninput unique title keeps historical behavior")
        AXState.titles[11] = "another-title"
        check(WindowSizer().element(for: window) == 12, "noninput zero titles keeps historical frame fallback")
        AXState.bounds = nil
        check(WindowSizer().element(for: window) == 12, "noninput keeps stale SC bounds fallback")
        window.title = nil; AXState.bounds = window.frame
        AXState.frames[11] = window.frame
        check(WindowSizer().element(for: window, input: true) == nil, "strict empty title duplicate frames stay rejected")
        print("\(failures == 0 ? "PASS" : "FAIL") \(checks) extracted WindowSizer input matcher checks, failures=\(failures); fake AX/CG only; actual OS effects 0")
        if failures != 0 { exit(1) }
    }
}
