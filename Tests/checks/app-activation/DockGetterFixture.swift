import Foundation
import StreamProtocol

struct RunningApplication {
    enum Policy { case regular, accessory, prohibited }
    var bundleIdentifier: String?
    var localizedName: String?
    var processIdentifier: Int32 = 1
    var activationPolicy = Policy.regular
    var isTerminated = false
}
@MainActor final class NSWorkspace {
    static let shared = NSWorkspace()
    static let didLaunchApplicationNotification = Notification.Name("inert.launch")
    static let didTerminateApplicationNotification = Notification.Name("inert.terminate")
    var runningApplications: [RunningApplication] = []
    let notificationCenter = NotificationCenter()
}
@MainActor final class UserDefaults {
    static var tiles: [[String: Any]] = []
    init?(suiteName: String) { precondition(suiteName == "com.apple.dock") }
    func array(forKey key: String) -> [Any]? { precondition(key == "persistent-apps"); return Self.tiles }
}
struct Bundle {
    static let main = Bundle()
    var bundleIdentifier: String? { "own" }
}
final class WindowCatalog {
    static let ownPID: Int32 = 99
    static func isPrivateApplication(_ bundleID: String) -> Bool { bundleID == "private" }
}
@MainActor final class DockGetter {
    var shuttingDown = false
    var dockAppObservers: [NSObjectProtocol] = []
    var published: [[AppInfo]] = []
    func broadcastList() { published.append(dockApps()) }
    __PRODUCTION_DOCK__
    func snapshot() -> [AppInfo] { dockApps() }
    func watch(_ on: Bool) { watchDockApplications(on) }
}
@main struct DockGetterChecks {
    @MainActor static func main() async {
        UserDefaults.tiles = ["z", "a", "private", "own"].map { ["tile-data": ["bundle-identifier": $0, "file-label": $0]] }
        let workspace = NSWorkspace.shared
        workspace.runningApplications = [
            RunningApplication(bundleIdentifier: "a", localizedName: "A"),
            RunningApplication(bundleIdentifier: "n", localizedName: "No windows"),
            RunningApplication(bundleIdentifier: "own", localizedName: "Own", processIdentifier: 99),
            RunningApplication(bundleIdentifier: "private", localizedName: "Private"),
            RunningApplication(bundleIdentifier: "helper", localizedName: "Helper", activationPolicy: .accessory),
            RunningApplication(bundleIdentifier: "agent", localizedName: "Agent", activationPolicy: .prohibited),
            RunningApplication(bundleIdentifier: "dead", localizedName: "Dead", isTerminated: true),
            RunningApplication(bundleIdentifier: nil, localizedName: nil)
        ]
        let getter = DockGetter()
        let list = getter.snapshot()
        precondition(list.map(\.bundleID) == ["com.apple.finder", "z", "a", "n"])
        precondition(list.map(\.isRunning) == [false, false, true, true])
        getter.watch(true); getter.watch(true)
        precondition(getter.dockAppObservers.count == 2)
        workspace.notificationCenter.post(name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        for _ in 0..<20 { await Task.yield() }
        precondition(getter.published.count == 1 && getter.published.last == list)
        workspace.runningApplications.removeAll { $0.bundleIdentifier == "a" || $0.bundleIdentifier == "n" }
        workspace.notificationCenter.post(name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        for _ in 0..<20 { await Task.yield() }
        precondition(getter.published.count == 2 && getter.published.last?.map(\.bundleID) == ["com.apple.finder", "z", "a"])
        precondition(getter.published.last?.last?.isRunning == false)
        getter.watch(false)
        workspace.notificationCenter.post(name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        for _ in 0..<20 { await Task.yield() }
        precondition(getter.published.count == 2 && getter.dockAppObservers.isEmpty)
        print("PASS extracted production Dock getter + launch/terminate observers; fake workspace/preferences only; no-window changes publish without catalog poll; full Dock identity not claimed")
    }
}
