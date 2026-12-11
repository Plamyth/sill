import AppKit
import ApplicationServices
import Foundation
import ScreenCaptureKit
@testable import SillHostCore

@main struct ActivationWindowReadProbe {
    @MainActor static func main() async throws {
        let started = Date()
        let content = await WindowCatalog.shareableContent(excludingDesktopWindows:false,onScreenWindowsOnly:true,timeout:0.6)
        let elapsed = Date().timeIntervalSince(started)
        let sizer = WindowSizer()
        let windows: [[String:Any]] = (content?.windows ?? []).filter { WindowCatalog.isShareableWindow($0) && $0.isOnScreen && $0.windowLayer == 0 }.map { window in
            let element = sizer.element(for:window,input:true)
            let frame = element.flatMap { WindowSizer.frame(of:$0) }
            return ["windowID":window.windowID,"pid":window.owningApplication?.processID ?? -1,"bundleID":window.owningApplication?.bundleIdentifier ?? "unknown","axMatched":element != nil,"axFrameAvailable":frame != nil,"scFrame":[window.frame.minX,window.frame.minY,window.frame.width,window.frame.height],"axFrame":frame.map { [$0.minX,$0.minY,$0.width,$0.height] } ?? []]
        }
        print(String(decoding:try JSONSerialization.data(withJSONObject:["observedAt":ISO8601DateFormatter().string(from:Date()),"scQuerySucceeded":content != nil,"scQuerySeconds":elapsed,"axTrusted":AXIsProcessTrusted(),"windows":windows,"inputOrFocusEffects":0,"windowContentRecorded":false],options:[.sortedKeys]),as:UTF8.self))
    }
}
