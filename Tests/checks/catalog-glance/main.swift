// CatalogGlance (Sources/SillHost/CatalogGlance.swift) on its own: whether a poll asks ScreenCaptureKit for the windows.
//
//   Tests/checks/catalog-glance/run.sh
import Foundation

var failures = 0, passes = 0
func check(_ ok: Bool, _ what: String) { if ok { passes += 1; print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") } }
func row(_ id: UInt32, x: Double = 0, title: String? = "t", pid: Int32 = 7) -> CatalogGlance.Row {
    .init(id: id, pid: pid, frame: CGRect(x: x, y: 0, width: 300, height: 200), title: title)
}
let a = [row(1), row(2)]
func asks(_ now: [CatalogGlance.Row], _ last: [CatalogGlance.Row]? = a, age: TimeInterval? = 2) -> Bool { CatalogGlance.asks(now, last: last, age: age) }

check(asks(a, nil), "no look to go by")
check(asks(a, age: nil), "nor its age")
check(!asks(a), "nothing changed")
check(!asks(a, age: 59.9), "nothing changed, just under a minute")
check(asks(a, age: 60), "a look a minute, whatever the list says")
check(asks([row(1)]), "a window closed")
check(asks([row(1), row(2), row(3)]), "a window opened")
check(asks([row(1, x: 1), row(2)]), "a window moved")
check(asks([row(2), row(1)]), "another in front")
check(asks([row(1, pid: 8), row(2)]), "its number another app's")
check(asks([row(1, title: "u"), row(2)], age: 10), "a title changed, 10 s after the look")
check(!asks([row(1, title: "u"), row(2)], age: 9.9), "a title alone waits for 10 s")
check(asks([row(1, x: 1, title: "u"), row(2)], age: 1), "a title and a move do not")
check(!asks([], []), "no windows, as before")
print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
