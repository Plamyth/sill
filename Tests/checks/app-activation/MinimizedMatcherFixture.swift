import Foundation
import CoreGraphics

typealias AXUIElement = Int
enum AXError { case success, failure }
let kAXWindowsAttribute = "AXWindows", kAXMinimizedAttribute = "AXMinimized", kAXTitleAttribute = "AXTitle"
@MainActor enum AXState {
    static var windows: [Int]? = [11]
    static var frames: [Int: CGRect] = [:], titles: [Int: String] = [:], minimized: [Int: Bool] = [:]
    static var setters: [Int] = [], setterOK = true, cgReads = 0
}
@MainActor func AXIsProcessTrusted() -> Bool { true }
func AXUIElementCreateApplication(_ pid: Int32) -> Int { Int(pid) }
func AXUIElementSetMessagingTimeout(_ element: Int, _ seconds: Float) {}
@MainActor func AXUIElementCopyAttributeValue(_ element: Int, _ attribute: CFString, _ value: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    if attribute as String == kAXWindowsAttribute {
        guard let windows = AXState.windows else { return .failure }
        value.pointee = windows as NSArray; return .success
    }
    guard attribute as String == kAXMinimizedAttribute, let minimized = AXState.minimized[element] else { return .failure }
    value.pointee = NSNumber(value: minimized); return .success
}
@MainActor func AXUIElementSetAttributeValue(_ element: Int, _ attribute: CFString, _ value: CFTypeRef?) -> AXError {
    precondition(attribute as String == kAXMinimizedAttribute && CFEqual(value, kCFBooleanFalse))
    AXState.setters.append(element)
    if AXState.setterOK { AXState.minimized[element] = false; return .success }
    return .failure
}
struct Owner { let processID: Int32 = 42 }
struct SCWindow {
    var isOnScreen = false
    var owningApplication: Owner? = Owner()
    var frame = CGRect(x: -800, y: 30, width: 400, height: 300)
    var title: String? = "fixture"
}
@MainActor final class WindowSizer {
    private static let frameTolerance: CGFloat = 4
    private static func frame(of element: Int) -> CGRect? { AXState.frames[element] }
    private static func string(of element: Int, _ attribute: String) -> String? { AXState.titles[element] }
    private static func liveBounds(of id: UInt32) -> CGRect? { AXState.cgReads += 1; return nil }
__PRODUCTION_MINIMIZED_MATCHER__
}
@main struct MinimizedMatcherChecks {
    @MainActor static func main() {
        var checks = 0
        func check(_ b: Bool, _ label: String) { checks += 1; precondition(b, label) }
        for state in ["unique", "empty title", "duplicate", "duplicate mixed minimized", "unknown minimized", "not minimized", "wrong frame", "wrong title", "AX unavailable", "visible", "setter failed", "missing frame", "unrelated unreadable frame", "absent AX entry", "stale title not minimized", "unreadable title not minimized", "duplicate not minimized"] {
            var window = SCWindow()
            AXState.windows = [11]; AXState.frames = [11: window.frame]; AXState.titles = [11: "fixture"]
            AXState.minimized = [11: true]; AXState.setters = []; AXState.setterOK = true; AXState.cgReads = 0
            switch state {
            case "empty title": window.title = nil
            case "duplicate", "duplicate mixed minimized": AXState.windows = [11, 12]; AXState.frames[12] = window.frame; AXState.titles[12] = "fixture"; AXState.minimized[12] = state == "duplicate"
            case "unknown minimized": AXState.minimized[11] = nil
            case "not minimized": AXState.minimized[11] = false
            case "wrong frame": AXState.frames[11] = window.frame.offsetBy(dx: 20, dy: 0)
            case "wrong title": AXState.titles[11] = "other"
            case "AX unavailable": AXState.windows = nil
            case "visible": window.isOnScreen = true
            case "setter failed": AXState.setterOK = false
            case "missing frame": AXState.frames = [:]
            case "unrelated unreadable frame": AXState.windows = [11,12]
            case "absent AX entry": AXState.windows = []
            case "stale title not minimized": AXState.minimized[11] = false; AXState.titles[11] = "other"
            case "unreadable title not minimized": AXState.minimized[11] = false; AXState.titles[11] = nil
            case "duplicate not minimized": AXState.windows = [11,12]; AXState.frames[12] = window.frame; AXState.titles[12] = "other"; AXState.minimized = [11:false,12:false]
            default: break
            }
            let observedState = WindowSizer().minimizedState(for: window)
            let expectedStates: [String: Bool] = ["unique":true, "empty title":true, "setter failed":true, "not minimized":false, "wrong frame":false, "absent AX entry":false, "stale title not minimized":false, "unreadable title not minimized":false, "duplicate not minimized":false]
            check(observedState == expectedStates[state], "minimized state distinguishes absent/false from unconfirmed " + state)
            let element = WindowSizer().minimizedElement(for: window)
            let admitted = ["unique", "empty title", "setter failed", "unrelated unreadable frame"].contains(state)
            check((element == 11) == admitted, "unique affirmative minimized matcher " + state)
            check(AXState.cgReads == 0 && AXState.setters.isEmpty, "matching reads only SC/AX; no CG fallback or setter " + state)
            if let element {
                check(WindowSizer.restoreMinimized(element) == (state != "setter failed"), "only false attribute setter " + state)
                check(AXState.setters == [11], "one exact element write " + state)
            }
        }
        print("PASS \(checks) extracted WindowSizer minimized matcher checks; inert AX only; actual OS effects 0")
    }
}
