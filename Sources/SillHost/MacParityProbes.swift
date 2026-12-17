import ApplicationServices
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import StreamProtocol
import UniformTypeIdentifiers

// The calls into the Mac that MacParityHost's decisions are made on (docs/ccr-ipad-mac-parity-plan.md, H6 and H7):
// the accessibility focus, Accessibility Zoom's two preferences (read only: nothing here writes
// `com.apple.universalaccess`, which TCC guards), and one display's screenshot. Not checked on their own:
// they need a Mac with Accessibility, Screen Recording and a screen. Their rules are in MacParityHost.swift.

package enum MacProbes {
    // MARK: Text focus (row 18)

    /// Whether the Mac's keyboard focus is in a place to type, from the system-wide focused element's role and,
    /// for a text role, whether its value can be set (a read-only text view is not). Never reads a value or a
    /// title. Nil: Accessibility is not allowed (never asked for here), or the focused app did not answer in
    /// 0.2 s. Nothing focused is false.
    package static func textFocus() -> Bool? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        var focused: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused)
        if status == .noValue { return false }
        guard status == .success, let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success else { return nil }
        let roleName = role as? String
        var settable: DarwinBoolean = false
        var editable: Bool?
        if let roleName, MacStateTracker.textRoles.contains(roleName),
           AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &settable) == .success {
            editable = settable.boolValue
        }
        return MacStateTracker.isText(role: roleName, editable: editable)
    }

    // MARK: Accessibility Zoom (H6d)

    package static let universalAccess = "com.apple.universalaccess" as CFString

    /// Zoomed in now (`closeViewZoomedIn`), and whether "Use keyboard shortcuts to zoom" is on
    /// (`closeViewHotkeysEnabled`); nil for a key the Mac has not written. Read only.
    package static func zoom() -> (on: Bool?, hotkeys: Bool?) {
        CFPreferencesAppSynchronize(universalAccess)
        func flag(_ key: String) -> Bool? {
            guard let value = CFPreferencesCopyAppValue(key as CFString, universalAccess) else { return nil }
            return (value as? NSNumber)?.boolValue
        }
        return (flag("closeViewZoomedIn"), flag("closeViewHotkeysEnabled"))
    }

    // MARK: One display's screenshot (H7)

    package struct Shot {
        package var png: Data
        package var width: Int
        package var height: Int
    }

    package enum ShotFailure: Error {
        case noDisplay, noPermission, encoding
    }

    /// `displayID`'s display at its own pixels, no cursor, as a PNG. A one-shot capture (SCScreenshotManager):
    /// no stream, no encoder.
    package static func screenshot(displayID: CGDirectDisplayID) async -> Result<Shot, ShotFailure> {
        guard let content = await WindowCatalog.shareableContent(excludingDesktopWindows: false, onScreenWindowsOnly: true, timeout: 3) else {
            return .failure(.noPermission)
        }
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return .failure(.noDisplay) }
        let mode = CGDisplayCopyDisplayMode(displayID)
        let config = SCStreamConfiguration()
        config.width = mode?.pixelWidth ?? display.width
        config.height = mode?.pixelHeight ?? display.height
        config.showsCursor = false
        config.captureResolution = .best
        do {
            let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []),
                                                                   configuration: config)
            let data = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return .failure(.encoding) }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { return .failure(.encoding) }
            return .success(Shot(png: data as Data, width: image.width, height: image.height))
        } catch {
            return .failure(.noPermission)
        }
    }

    /// Where the Mac's own screenshots go: `com.apple.screencapture location` (read only), else the Desktop.
    package static func screenshotFolder() -> URL {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/Desktop")
        guard let raw = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String,
              !raw.isEmpty else { return desktop }
        let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue ? url : desktop
    }

    /// Saves `png` in the Mac's screenshot folder under the Mac's own name. `saved` is false when it could not be
    /// written (a folder Sill may not write to: the Mac asks once for the Desktop); the name is still the one it
    /// would have had.
    package static func saveScreenshot(_ png: Data, at date: Date = Date()) -> (name: String, saved: Bool) {
        let folder = screenshotFolder()
        let name = ScreenshotNaming.name(date: date) { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        let saved = (try? png.write(to: folder.appendingPathComponent(name), options: .withoutOverwriting)) != nil
        return (name, saved)
    }
}
