import Foundation
import StreamProtocol

enum DockAppSnapshot {
    static func make(pinned: [AppInfo], running: [AppInfo], runningBundleIDs: Set<String>,
                     excludedBundleIDs: Set<String>) -> [AppInfo] {
        var seen = Set<String>()
        return (pinned + running).compactMap { app in
            guard !app.bundleID.isEmpty, !excludedBundleIDs.contains(app.bundleID), seen.insert(app.bundleID).inserted else { return nil }
            return AppInfo(name: app.name, bundleID: app.bundleID, isRunning: runningBundleIDs.contains(app.bundleID))
        }
    }
}
