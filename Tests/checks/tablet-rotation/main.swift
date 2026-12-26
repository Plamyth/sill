// swiftc -O Sources/SillHost/TabletRotation.swift Tests/checks/tablet-rotation/main.swift -o .build/check && .build/check
import CoreGraphics
import Foundation

enum WindowCatalog {
    static func onlineDisplayIDs() -> [CGDirectDisplayID] { fatalError("real displays") }
}
enum WorkScreen {
    static func key(of id: CGDirectDisplayID) -> String? { fatalError("real displays") }
}

for device in ["iPad", "iPad (iPad14,5)", "iPad (iPad8,12)", "CCR Android (Eco Smart Display Lite)"] {
    precondition(TabletRotation.matches(device), device)
}
for device in [nil, "", "iPad Pro Phone", "iPad (iPhone14,3)", "CCR Android (SM-S911N)", "CCR Android (SM-F926N)"] {
    precondition(!TabletRotation.matches(device))
}

typealias Screen = TabletRotation.Screen
let suite = "tablet-rotation-test-\(UUID().uuidString)"
let preferences = UserDefaults(suiteName: suite)!
defer { preferences.removePersistentDomain(forName: suite) }
let portrait = Screen(key: "GX", frame: CGRect(x: -1440, y: -1139, width: 1440, height: 2560), degrees: 90, hz: 75)
let left = Screen(key: "TV", frame: CGRect(x: -4000, y: -1139, width: 2560, height: 1440), degrees: 0, hz: 60)
let extra = Screen(key: "iPad", frame: CGRect(x: 1512, y: 982, width: 1366, height: 1024), degrees: 0, hz: 60)
var monitors = [portrait, left, extra]
var turns: [Int] = []
var placements = 0
var ignoreTurns = false
var ignoreMoves = false
func driver() -> TabletRotation.Driver {
    TabletRotation.Driver(target: "GX", defaults: preferences, read: { monitors }, turn: { goal in
        precondition(preferences.data(forKey: "CCRTabletPortrait.v1.GX") != nil)
        precondition(goal.key == "GX" && goal.hz == 75)
        turns.append(goal.degrees)
        guard !ignoreTurns else { return }
        monitors[0] = goal
        monitors[0].frame.origin.y = -100
        if let index = monitors.firstIndex(where: { $0.key == "iPad" }) {
            monitors[index].frame.origin.y += 50
        }
    }, place: { changes in
        placements += 1
        if !ignoreMoves {
            for screen in changes {
                let index = monitors.firstIndex(where: { $0.key == screen.key })!
                monitors[index].frame.origin = screen.frame.origin
            }
        }
        return true
    })
}
let first = driver()
func saved() -> Bool { preferences.data(forKey: first.record) != nil }
first.apply(connected: false)
first.apply(connected: true)
precondition(turns == [0] && saved() && placements == 1)
precondition(monitors[0].frame == CGRect(x: -2560, y: -1139, width: 2560, height: 1440))
precondition(monitors[1].frame.minX == -5120 && monitors[2] == extra)
let landscape = monitors
first.apply(connected: true)
precondition(turns == [0] && placements == 1)
monitors.removeLast()
first.apply(connected: true)
precondition(turns == [0] && placements == 1)
monitors = []
driver().apply(connected: false)
precondition(saved())
monitors = landscape
driver().apply(connected: false)
precondition(!saved() && turns == [0, 90] && monitors == [portrait, left, extra])
driver().apply(connected: false)
precondition(turns == [0, 90] && placements == 2)
monitors = landscape
first.apply(connected: true)
first.apply(connected: false)
precondition(!saved() && turns == [0, 90] && placements == 2)
monitors = [left]
first.apply(connected: true)
precondition(!saved() && turns == [0, 90])
monitors = [portrait, left, extra]
ignoreTurns = true
first.apply(connected: true)
precondition(saved() && monitors == [portrait, left, extra])
first.apply(connected: false)
precondition(!saved() && turns == [0, 90, 0])
ignoreTurns = false
first.apply(connected: true)
ignoreTurns = true
first.apply(connected: false)
precondition(saved() && monitors == landscape)
ignoreTurns = false
ignoreMoves = true
first.apply(connected: false)
precondition(saved() && monitors[0].degrees == 90)
ignoreMoves = false
driver().apply(connected: false)
precondition(!saved() && monitors == [portrait, left, extra])
monitors = [portrait, left]
first.apply(connected: true)
monitors.append(extra)
first.apply(connected: false)
precondition(!saved() && monitors == [portrait, left, extra])
monitors = [portrait, left, extra]
first.apply(connected: true)
first.apply(connected: false, retainRecord: true)
precondition(saved() && monitors == [portrait, left, extra])
monitors = landscape
driver().apply(connected: false)
precondition(!saved() && monitors == [portrait, left, extra])
print("Passed: tablet identification, reconnect, arrangement, previous landscape, absence, failures and relaunch")

let landscapeRect = CGRect(x: -2560, y: -1139, width: 2560, height: 1440)
let shiftedPanel = CGRect(x: 2560, y: 1139, width: 1512, height: 982)
for rect in [landscapeRect, CGRect(x: 0, y: 0, width: 1512, height: 982),
             CGRect(x: -5120, y: -1139, width: 2560, height: 1440), extra.frame] {
    var shifted = rect
    shifted.origin = TabletRotation.translated(rect, relativeTo: landscapeRect)
    precondition(TabletRotation.translated(shifted, relativeTo: shiftedPanel) == rect.origin)
}
print("PASS native Dock main display and reverse translation")
