import Foundation
import StreamProtocol

@main struct DockChecks {
    static func main() {
        let pinned = [AppInfo(name: "Pinned Z", bundleID: "z"), AppInfo(name: "Pinned A", bundleID: "a"),
                      AppInfo(name: "dup", bundleID: "z"), AppInfo(name: "own", bundleID: "own"), AppInfo(name: "private", bundleID: "private")]
        let running = [AppInfo(name: "Pinned running", bundleID: "a"), AppInfo(name: "No windows", bundleID: "n"),
                       AppInfo(name: "Own running", bundleID: "own"), AppInfo(name: "Private running", bundleID: "private"), AppInfo(name: "dup", bundleID: "n")]
        let list = DockAppSnapshot.make(pinned: pinned, running: running, runningBundleIDs: ["a", "n", "own", "private"], excludedBundleIDs: ["own", "private"])
        precondition(list.map(\.bundleID) == ["z", "a", "n"])
        precondition(list.map(\.isRunning) == [false, true, true])
        precondition(list[1].name == "Pinned A")
        precondition(AppInfo(name: "old", bundleID: "a").isRunning == nil)
        precondition(Wire.decode(AppInfo.self, from: Data(#"{"name":"old","bundleID":"a"}"#.utf8))?.isRunning == nil)
        precondition(Wire.decode([AppInfo].self, from: Wire.encode(list)) == list)
        let terminated = DockAppSnapshot.make(pinned: pinned, running: [], runningBundleIDs: [], excludedBundleIDs: ["own", "private"])
        precondition(terminated.map(\.isRunning) == [false, false])
        print("PASS pure Dock snapshot order/dedup/running-without-window/unknown/terminated/exclusions; no shared prefs read")
    }
}
