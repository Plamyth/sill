import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

@main struct ActivationReopenProbe {
    @MainActor static func main() async throws {
        guard CommandLine.arguments.dropFirst().elementsEqual(["--coordinated-open-once"]) else {
            print("{\"status\":\"manual-coordinated-window-required-no-effect\"}");return
        }
        let bundle = "com.kakao.KakaoTalkMac"
        func windowCount(_ pid: pid_t) -> Int? {
            let element = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(element,0.2)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element,kAXWindowsAttribute as CFString,&value) == .success,
                  let windows = value as? [AXUIElement] else { return nil }
            return windows.count
        }
        func frames(_ pid: pid_t) -> [[String:Any]] {
            (CGWindowListCopyWindowInfo([.optionAll,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []).compactMap { row in
                guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                      (row[kCGWindowLayer as String] as? Int) == 0,
                      let id = row[kCGWindowNumber as String] as? NSNumber,
                      let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                      let r = CGRect(dictionaryRepresentation:bounds as CFDictionary), r.width > 100, r.height > 100 else { return nil }
                return ["id":id,"bounds":[r.minX,r.minY,r.width,r.height],"onScreen":(row[kCGWindowIsOnscreen as String] as? Bool) ?? false]
            }
        }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier:bundle).filter { !$0.isTerminated }
        guard apps.count == 1,let app = apps.first,app.processIdentifier == 86234,
              windowCount(app.processIdentifier) == 0,frames(app.processIdentifier).isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) else {
            let observed: [String:Any] = ["status":"precondition-changed-no-effect","apps":apps.map { ["pid":$0.processIdentifier,"axWindows":windowCount($0.processIdentifier) ?? -1,"cgWindows":frames($0.processIdentifier)] }]
            print(String(decoding:try JSONSerialization.data(withJSONObject:observed,options:[.sortedKeys]),as:UTF8.self));return
        }
        let before = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
        let options = NSWorkspace.OpenConfiguration();options.activates = false;options.createsNewApplicationInstance = false
        let result: Int32? = await withCheckedContinuation { continuation in
            var pending: CheckedContinuation<Int32?,Never>? = continuation
            let timer = Task { @MainActor in
                try? await Task.sleep(for:.seconds(3));let reply = pending;pending = nil;reply?.resume(returning:nil)
            }
            NSWorkspace.shared.openApplication(at:url,configuration:options) { opened,error in
                Task { @MainActor in
                    guard let reply = pending else { return };pending = nil;timer.cancel()
                    reply.resume(returning:error == nil ? opened?.processIdentifier : nil)
                }
            }
        }
        var afterFrames: [[String:Any]] = []
        for _ in 0..<16 {
            afterFrames = frames(app.processIdentifier)
            if !afterFrames.isEmpty { break }
            try? await Task.sleep(for:.milliseconds(100))
        }
        let after = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
        let data: [String:Any] = ["observedAt":ISO8601DateFormatter().string(from:Date()),"bundleID":bundle,"pid":app.processIdentifier,"callbackPID":result ?? -1,"samePID":result == app.processIdentifier,"beforeAXWindows":0,"afterAXWindows":windowCount(app.processIdentifier) ?? -1,"afterCGWindows":afterFrames,"frontmostPIDBefore":before,"frontmostPIDAfter":after,"focusPreserved":before == after,"openRequests":1,"keyboardMouseMessagesOrAudioActions":0,"hostChanged":false]
        print(String(decoding:try JSONSerialization.data(withJSONObject:data,options:[.sortedKeys]),as:UTF8.self))
    }
}
