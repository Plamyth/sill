import AppKit
import CoreGraphics
import Foundation
import ApplicationServices

var count: UInt32 = 0
CGGetOnlineDisplayList(0, nil, &count)
var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
CGGetOnlineDisplayList(count, &ids, &count)
let displays = Array(ids.prefix(Int(count))).filter { CGDisplayIsActive($0) != 0 }
func rect(_ r: CGRect) -> [String: Double] {
    ["x":r.minX,"y":r.minY,"width":r.width,"height":r.height]
}
let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
let windows: [[String: Any]] = rows.compactMap { row in
    guard (row[kCGWindowLayer as String] as? Int) == 0,
          let id = row[kCGWindowNumber as String] as? NSNumber,
          let pid = row[kCGWindowOwnerPID as String] as? NSNumber,
          let value = row[kCGWindowBounds as String] as? NSDictionary,
          let frame = CGRect(dictionaryRepresentation: value as CFDictionary) else { return nil }
    let overlap: [[String: Any]] = displays.compactMap { display in
        let area = CGDisplayBounds(display).intersection(frame)
        guard !area.isNull, area.width > 0, area.height > 0 else { return nil }
        return ["displayID":display,"contained":CGDisplayBounds(display).contains(frame),"fraction":area.width * area.height / (frame.width * frame.height)]
    }
    return ["windowID":id,"pid":pid,"bundleID":NSRunningApplication(processIdentifier:pid.int32Value)?.bundleIdentifier ?? "unknown","bounds":rect(frame),"displayOverlap":overlap]
}

let appObservations: [[String: Any]] = ["com.kakao.KakaoTalkMac", "com.apple.finder", "com.apple.TextEdit"].flatMap { bundle in
    NSRunningApplication.runningApplications(withBundleIdentifier: bundle).map { app -> [String:Any] in
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.2)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &value)
        let elements = value as? [AXUIElement] ?? []
        let states: [[String:Any]] = elements.map { element in
            AXUIElementSetMessagingTimeout(element, 0.2)
            var minimized: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &minimized)
            return ["minimizedRead":error.rawValue,"minimized":(minimized as? Bool) ?? false]
        }
        return ["bundleID":bundle,"pid":app.processIdentifier,"hidden":app.isHidden,"active":app.isActive,"axWindowsRead":status.rawValue,"axWindowStates":states]
    }
}

let result: [String: Any] = ["appObservations":appObservations,"observedAt":ISO8601DateFormatter().string(from:Date()),"screenRecordingPreflight":CGPreflightScreenCaptureAccess(),"displays":displays.map { ["id":$0,"bounds":rect(CGDisplayBounds($0))] },"windows":windows,"windowTitlesRead":false,"inputOrFocusEffects":0]
print(String(decoding:try JSONSerialization.data(withJSONObject:result,options:[.sortedKeys]),as:UTF8.self))
