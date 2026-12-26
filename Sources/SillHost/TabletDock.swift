import AppKit
import ApplicationServices
import StreamProtocol

struct TabletDock {
    let request: ActivateApplication
    let point: CGPoint
    let down: InputEvent
    let pressedAt = ContinuousClock.now

    func tracks(_ point: CGPoint, epoch: VideoEpoch, selection: DisplaySelection) -> Bool {
        request.videoEpoch == epoch.id && request.generation == epoch.generation &&
            request.displayID == selection.displayID && request.displayInventoryID == selection.inventoryID &&
            hypot(point.x - self.point.x, point.y - self.point.y) <= 12
    }

    @MainActor
    static func application(at point: CGPoint) -> String? { item(at: point)?.bundle }

    @MainActor
    static func press(at point: CGPoint, bundleID: String) -> Bool {
        guard let tile = item(at: point), tile.bundle == bundleID else { return false }
        AXUIElementSetMessagingTimeout(tile.element, 0.25)
        return AXUIElementPerformAction(tile.element, kAXPressAction as CFString) == .success
    }

    @MainActor
    private static func item(at point: CGPoint) -> (element: AXUIElement, bundle: String)? {
        let system = AXUIElementCreateSystemWide()
        var found: AXUIElement?
        var pid: pid_t = 0
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found) == .success,
              let item = found, AXUIElementGetPid(item, &pid) == .success,
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.dock" else { return nil }
        AXUIElementSetMessagingTimeout(item, 0.05)
        func value(_ attribute: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, attribute as CFString, &result) == .success else { return nil }
            return result
        }
        guard value(kAXRoleAttribute) as? String == kAXDockItemRole,
              value(kAXSubroleAttribute) as? String == kAXApplicationDockItemSubrole,
              let url = value(kAXURLAttribute) as? URL, url.isFileURL, url.pathExtension == "app" else { return nil }
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        return (item, id)
    }
}
