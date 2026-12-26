// The iPad's macOS 27 touch rules (iOSClient/TouchHold.swift, build 113), on their own.
import CoreGraphics
import Foundation

var checks = 0, failures = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok { failures += 1; print("FAIL " + what()) }
}

// MARK: TN3212's rule, by travel and time

typealias V = TouchHold.Verdict
check(TouchHold.press == 0.5, "the hold waits 0.5 s (the reference's row 6)")
check(TouchHold.moveSlop == 10, "10 pt makes a scroll (row 55, UIKit's pan and long press)")
check(TouchHold.verdict(travel: 0, elapsed: 0.1, lifted: true) == .tap, "a quick lift in place is a click")
check(TouchHold.verdict(travel: 10, elapsed: 0.49, lifted: true) == .tap, "10 pt is still a tap")
check(TouchHold.verdict(travel: 10.5, elapsed: 0.2, lifted: false) == .scroll, "past 10 pt before the hold: a scroll")
check(TouchHold.verdict(travel: 11, elapsed: 0.9, lifted: true) == .scroll, "a scroll stays a scroll after 0.5 s")
check(TouchHold.verdict(travel: 3, elapsed: 0.2, lifted: false) == .pending, "still down, small, early: undecided")
check(TouchHold.verdict(travel: 3, elapsed: 0.5, lifted: false) == .hold, "0.5 s still: held")
check(TouchHold.verdict(travel: 0, elapsed: 0.49, lifted: false) == .pending, "just under 0.5 s: not yet held")
check(TouchHold.verdict(travel: 0, elapsed: 2, lifted: true) == .hold, "a long press lifted is a hold, not a tap")

// MARK: The held finger

typealias S = TouchHold.Send
let p0 = CGPoint(x: 100, y: 100)
do {
    var h = TouchHold()
    check(!h.ringShown, "no ring before a hold")
    check(h.began(at: p0, drags: true).isEmpty, "a hold sends nothing yet")
    check(h.ringShown && h.isHeld, "the ring shows from the hold")
    check(h.moved(to: CGPoint(x: 104, y: 104)).isEmpty, "a small wobble is not a drag")
    check(h.ended(at: CGPoint(x: 104, y: 104)) == [.rightClick(p0)], "lifted in place: a right click where it was pressed")
    check(!h.ringShown && !h.isHeld, "the ring goes at the lift")
}
do {
    var h = TouchHold()
    _ = h.began(at: p0, drags: true)
    let start = h.moved(to: CGPoint(x: 109, y: 100))
    check(start == [.leftDown(p0), .move(CGPoint(x: 109, y: 100))], "past 8 pt: the button goes down where it was pressed, then the move: \(start)")
    check(h.isDragging && h.ringShown, "dragging, the ring still on")
    check(h.moved(to: CGPoint(x: 150, y: 120)) == [.move(CGPoint(x: 150, y: 120))], "each move a drag step")
    let drop = CGPoint(x: 200, y: 140)
    check(h.ended(at: drop) == [.move(drop), .leftUp(drop)], "the drop's last move over its target, then the button up (row 13)")
    check(h.ended(at: drop).isEmpty, "nothing after the lift")
}
do {
    var h = TouchHold()
    _ = h.began(at: p0, drags: true)
    _ = h.moved(to: CGPoint(x: 120, y: 100))
    check(h.cancelled() == [.leftUp(CGPoint(x: 120, y: 100))], "a cancelled drag lets the button up where the finger was")
    _ = h.began(at: p0, drags: true)
    check(h.cancelled().isEmpty, "a cancelled hold clicks nothing")
}
do {
    var h = TouchHold()
    check(h.began(at: p0, drags: false) == [.rightClick(p0)], "the switch off: a right click at once")
    check(!h.ringShown, "and no ring")
    check(h.moved(to: CGPoint(x: 200, y: 200)).isEmpty && h.ended(at: p0).isEmpty, "and nothing after it")
}

// MARK: The coast

check(TouchHold.momentumDecayPerMillisecond == 0.998, "iOS's normal deceleration, 0.998 a millisecond (row 9)")
check(abs(TouchHold.decayPerTick(rate: 60) - pow(0.998, 1000.0 / 60)) < 1e-12, "per 60 Hz tick")
check(abs(TouchHold.decayPerTick(rate: 60) - 0.9672) < 0.001, "about 0.967 a tick")

// MARK: Two taps, one double click

do {
    check(TapSnap.aim(landing: p0, lift: CGPoint(x: 108, y: 96)) == CGPoint(x: 102, y: 99), "a rolling fingertip clicks near touchdown")
    check(TapSnap.aim(landing: nil, lift: p0) == p0, "a tap from the letterbox keeps the valid lift")
    check(TapSnap.aim(landing: .zero, lift: p0) == p0, "never reuse a distant landing")
    var t = TapSnap()
    let a = CGPoint(x: 300, y: 200)
    check(t.place(a, at: 10) == a, "a first tap goes where it lands")
    check(t.place(CGPoint(x: 310, y: 209), at: 10.3) == a, "a second within 0.35 s and 16 pt goes where the first did")
    check(t.place(CGPoint(x: 290, y: 195), at: 10.6) == a, "a third chained within 0.35 s of the second, too (a triple click)")
    check(t.place(CGPoint(x: 295, y: 200), at: 11.2) == CGPoint(x: 295, y: 200), "after 0.35 s: where it lands")
    check(t.place(CGPoint(x: 330, y: 200), at: 11.3) == CGPoint(x: 330, y: 200), "35 pt off: where it lands")
    check(t.place(CGPoint(x: 330, y: 216), at: 11.6) == CGPoint(x: 330, y: 200), "16 pt off: snapped")
    check(t.place(CGPoint(x: 330, y: 217), at: 11.7) == CGPoint(x: 330, y: 217), "17 pt off: where it lands")
    check(t.place(CGPoint(x: 330, y: 217), at: 11.0) == CGPoint(x: 330, y: 217), "a clock that went back: where it lands")
}
check(TapSnap.interval == 0.35, "the host's multi-click interval")

// MARK: Smart zoom

do {
    var z = SmartZoom()
    let first = z.toggle()
    check(first.count == SmartZoom.steps && abs(first.reduce(0, +) - 1.0) < 1e-9 && first.allSatisfy { $0 > 0 }, "in: a pinch out to twice the size: \(first)")
    check(z.zoomedIn, "zoomed in")
    let second = z.toggle()
    check(abs(second.reduce(0, +) + 0.5) < 1e-9 && second.allSatisfy { $0 < 0 }, "out: back by half: \(second)")
    check(!z.zoomedIn, "zoomed out")
    var k = SmartZoom()
    check(k.key() == 0x2E && k.key() == 0x2D && k.key() == 0x2E, "without the pinch: ⌘=, ⌘-, ⌘=")
}

// MARK: An iPad's pinch (PadPinch, PinchKeys, MacMagnifier)

check(PadPinch.route(magnifierOn: true, macTakesPinch: true) == .macZoomKeys, "the magnifier on: the Mac's Accessibility Zoom")
check(PadPinch.route(magnifierOn: true, macTakesPinch: false) == .macZoomKeys, "even from a Mac that takes no pinch")
check(PadPinch.route(magnifierOn: false, macTakesPinch: true) == .appMagnify, "off: the app's magnify")
check(PadPinch.route(magnifierOn: false, macTakesPinch: false) == .appZoomKeys, "off, an older Mac: ⌘= and ⌘-")
check(PadPinch.key(.macZoomKeys, zoomIn: true) == SystemShortcuts.macZoomIn && PadPinch.key(.macZoomKeys, zoomIn: false) == SystemShortcuts.macZoomOut,
      "⌥⌘= in, ⌥⌘- out, the keyboard's own shortcuts")
check(SystemShortcuts.macZoomIn.usage == 0x2E && SystemShortcuts.macZoomIn.modifiers == (1 << 20 | 1 << 19) && SystemShortcuts.macZoomOut.usage == 0x2D, "⌥⌘= and ⌥⌘-")
if let k = PadPinch.key(.appZoomKeys, zoomIn: true), let o = PadPinch.key(.appZoomKeys, zoomIn: false) {
    check(k.usage == 0x2E && o.usage == 0x2D && k.modifiers == 1 << 20 && o.modifiers == 1 << 20, "⌘= in, ⌘- out, no ⌥")
} else { check(false, "the app's keys") }
check(PadPinch.key(.appMagnify, zoomIn: true) == nil, "the magnify sends no key")
do {
    var p = PinchKeys()
    p.began()
    check(p.changed(0.1).isEmpty, "under a step: nothing")
    check(p.changed(0.2) == [1], "a quarter all told: one in")
    check(p.changed(0.6) == [1, 1], "and two more")
    check(p.changed(-1.2) == [-1, -1, -1, -1], "back past where it began: out")
    check(p.changed(.nan).isEmpty, "a broken amount: nothing")
    p.began()
    check(p.changed(-0.24).isEmpty && p.changed(-0.02) == [-1], "a new pinch starts from nothing")
}
do {
    var m = MacMagnifier()
    check(!m.on, "off until turned on")
    m.toggle()
    check(m.on, "the button turns it on")
    m.toggle()
    check(!m.on, "and off")
    m.toggle()
    m.turnOff()
    check(!m.on, "the indicator turns it off")
    check(MacMagnifier.toggle == SystemShortcuts.macZoomToggle && MacMagnifier.toggle.usage == 0x25 && MacMagnifier.toggle.modifiers == (1 << 20 | 1 << 19), "⌥⌘8, the keyboard's own")
    // H6d: once the Mac reports its zoom, the button only asks and the Mac's word is the state.
    var r = MacMagnifier()
    r.mac(zoomOn: nil)
    check(!r.reported, "no word from the Mac: nothing reported")
    r.toggle()
    check(r.on, "before the Mac reports, the button flips as it was sent")
    r.mac(zoomOn: false)
    check(r.reported && !r.on, "the Mac says off: off, whatever was sent")
    r.toggle()
    check(!r.on, "reporting Mac: the button changes nothing by itself")
    r.mac(zoomOn: true)
    check(r.on, "the Mac says on: on")
    r.mac(zoomOn: nil)
    check(r.on, "a report without zoomOn leaves it")
    check(MacMagnifier.hotkeysOffLine(zoomHotkeys: false)?.contains("키보드 단축키를 사용하여 확대/축소") == true, "shortcuts off: a line saying which switch")
    check(MacMagnifier.hotkeysOffLine(zoomHotkeys: true) == nil && MacMagnifier.hotkeysOffLine(zoomHotkeys: nil) == nil, "shortcuts on or unknown: no line")
    check(MacMagnifier.indicator == "돋보기 켜짐 · 끄기", "the indicator's words")
    check(MacMagnifier.guide.contains("손쉬운 사용") && MacMagnifier.guide.contains("키보드 단축키를 사용하여 확대/축소"), "the guide names the Mac's switch")
    check(MacMagnifier.footnote.hasSuffix(MacMagnifier.guide), "Settings' footnote says it: nothing comes up to (build 115)")
}
UserDefaults.standard.set(false, forKey: PinchRouting.zoomOnMacKey)
check(PinchRouting.zoomOnMacStored(onIPad: true), "an iPad's pinch is never the picture's, whatever is stored")
check(!PinchRouting.zoomOnMacStored(onIPad: false), "an iPhone's follows what is stored")
UserDefaults.standard.removeObject(forKey: PinchRouting.zoomOnMacKey)

// MARK: Fingers by count (FingerMap)

typealias G = TrackpadGestures.Gesture
do {
    func keys(_ a: FingerMap.Action?) -> String? { if case .keys(let s)? = a { return s.name }; return nil }
    var f = FingerMap()
    check(keys(f.action(for: .pinch, fingers: 3, at: 1)) == "⌘C", "three pinching: copy")
    check(keys(f.action(for: .pinch, fingers: 3, at: 1.5)) == "⌘X", "a second within 0.6 s: cut")
    check(keys(f.action(for: .pinch, fingers: 3, at: 1.9)) == "⌘C", "a third: copy again, not another cut")
    check(keys(f.action(for: .pinch, fingers: 3, at: 3)) == "⌘C", "later: copy")
    check(keys(f.action(for: .spread, fingers: 3, at: 3.2)) == "⌘V", "spreading: paste")
    check(keys(f.action(for: .pinch, fingers: 3, at: 3.4)) == "⌘C", "a pinch after a spread: copy")
    var g = FingerMap()
    check(keys(g.action(for: .pinch, fingers: 3, at: 10)) == "⌘C" && keys(g.action(for: .pinch, fingers: 3, at: 11)) == "⌘C", "two pinches a second apart: copy, copy")
    check(keys(g.action(for: .pinch, fingers: 3, at: 11.5)) == "⌘X", "a third within 0.6 s of the second: cut, from the last pinch")
    check(keys(f.action(for: .swipeLeft, fingers: 3, at: 4)) == "⌘Z", "left: undo")
    check(keys(f.action(for: .swipeRight, fingers: 3, at: 5)) == "⌘⇧Z", "right: redo")
    check(FingerMap.redo.modifiers == SystemShortcuts.command | SystemShortcuts.shift && FingerMap.redo.usage == 0x1D, "⌘⇧Z")
    check(f.action(for: .swipeUp, fingers: 3, at: 6) == nil && f.action(for: .swipeDown, fingers: 3, at: 6) == nil, "three up or down: nothing")
    for g in G.allCases {
        check(f.action(for: g, fingers: 4, at: 7) == .mac(g), "four \(g): the Mac's own")
        check(f.action(for: g, fingers: 5, at: 7) == nil && f.action(for: g, fingers: 2, at: 7) == nil, "\(g) of other counts: nothing")
    }
    check(FingerMap.tap(count: 2) == FingerMap.undo && FingerMap.tap(count: 1) == nil, "three tapped twice: undo; once: nothing")
    check(Set(FingerMap.table.map { "\($0.fingers)\($0.gesture)" }).count == FingerMap.table.count, "no count and gesture twice")
    check(FingerMap.line.contains("세 손가락은 편집") && FingerMap.line.contains("네 손가락은 Mac 화면 전환"), "the line")
    check(FingerMap.trackpad.contains("트랙패드 세·네 손가락은 iPad가 먼저") && FingerMap.trackpad.contains("⌃↑") && FingerMap.trackpad.contains("⌃←→"), "a trackpad's three and four fingers: the keys instead")
    check(FingerMap.iPadSettings.contains("멀티태스킹 제스처") && FingerMap.iPadSettings.contains("생산성 제스처"), "where iPadOS's own are turned off")
}

// A stroke is a swipe or a pinch, never both: the decisions don't overlap.
do {
    func stroke(_ fingers: [(CGPoint, CGPoint)]) -> TrackpadGestures.Output {
        var t = TrackpadGestures()
        for (i, f) in fingers.enumerated() { _ = t.down(i, at: f.0, time: 0.01 * Double(i), holding: false) }
        for step in 1...10 {
            for (i, f) in fingers.enumerated() {
                let k = CGFloat(step) / 10
                t.moved(i, to: CGPoint(x: f.0.x + (f.1.x - f.0.x) * k, y: f.0.y + (f.1.y - f.0.y) * k), time: 0.05 + 0.03 * Double(step))
            }
        }
        var out = TrackpadGestures.Output.none
        for (i, f) in fingers.enumerated().reversed() {
            let o = t.up(i, at: f.1, time: 0.5)
            if case .gesture = o { out = o }
        }
        return out
    }
    let three = [CGPoint(x: 300, y: 300), CGPoint(x: 360, y: 280), CGPoint(x: 420, y: 300)]
    let left = stroke(three.map { ($0, CGPoint(x: $0.x - 120, y: $0.y)) })
    check(left == .gesture(.swipeLeft, fingers: 3), "three together left: a swipe, not a pinch: \(left)")
    let center = CGPoint(x: 360, y: 293)
    let pinch = stroke(three.map { ($0, CGPoint(x: center.x + ($0.x - center.x) * 0.4, y: center.y + ($0.y - center.y) * 0.4)) })
    check(pinch == .gesture(.pinch, fingers: 3), "three closing in place: a pinch, not a swipe: \(pinch)")
    let spread = stroke(three.map { ($0, CGPoint(x: center.x + ($0.x - center.x) * 1.8, y: center.y + ($0.y - center.y) * 1.8)) })
    check(spread == .gesture(.spread, fingers: 3), "three opening: a spread: \(spread)")
    let four = three + [CGPoint(x: 480, y: 320)]
    let up4 = stroke(four.map { ($0, CGPoint(x: $0.x, y: $0.y - 150)) })
    check(up4 == .gesture(.swipeUp, fingers: 4), "four up: Mission Control's: \(up4)")
    let still = stroke(three.map { ($0, $0) })
    check(still == .none, "three tapped: no stroke gesture, the tap's alone")
    let g = TrackpadGestures()
    check(g.swipeDistance > g.chordTravel && g.pinchRatio > 0, "a swipe needs more than the chord's slack; a pinch a real change")
}

// MARK: Corner swipes (CornerSwipe)

do {
    let size = CGSize(width: 1180, height: 820)
    typealias C = CornerSwipe
    // The squares start 44 pt in from each side (build 115): Stage Manager's resize handle has the corner itself.
    check(C.handle >= 44, "the squares clear the resize handle's 44 pt target")
    check(C.inCorner(CGPoint(x: 74, y: 800), in: size) && C.inCorner(CGPoint(x: 1106, y: 790), in: size), "the bottom corners' squares, in from the sides")
    check(C.inCorner(CGPoint(x: 44, y: 800), in: size) && C.inCorner(CGPoint(x: 104, y: 800), in: size)
          && C.inCorner(CGPoint(x: 1136, y: 800), in: size) && C.inCorner(CGPoint(x: 1076, y: 800), in: size), "44 to 104 pt in, both ends")
    check(!C.inCorner(CGPoint(x: 20, y: 810), in: size) && !C.inCorner(CGPoint(x: 1165, y: 810), in: size)
          && !C.inCorner(CGPoint(x: 43, y: 810), in: size) && !C.inCorner(CGPoint(x: 1137, y: 810), in: size), "not on the resize handle at the corner itself")
    check(!C.inCorner(CGPoint(x: 140, y: 800), in: size) && !C.inCorner(CGPoint(x: 74, y: 700), in: size) && !C.inCorner(CGPoint(x: 74, y: 20), in: size), "not along the bottom, up the side or at the top")
    check(C.judge(start: CGPoint(x: 70, y: 810), moved: CGVector(dx: 30, dy: -30), in: size) == .screenshot, "bottom left, up and in: ⌘⇧3")
    check(C.judge(start: CGPoint(x: 1110, y: 810), moved: CGVector(dx: -30, dy: -30), in: size) == .screenshotTool, "bottom right, up and in: ⌘⇧5")
    check(C.judge(start: CGPoint(x: 20, y: 810), moved: CGVector(dx: 30, dy: -30), in: size) == nil, "from the corner itself (the handle's): nothing")
    check(C.judge(start: CGPoint(x: 70, y: 810), moved: CGVector(dx: 12, dy: -12), in: size) == nil, "under 24 pt: not yet")
    check(C.judge(start: CGPoint(x: 70, y: 810), moved: CGVector(dx: 60, dy: -10), in: size) == nil, "along the bottom: the Dock's")
    check(C.judge(start: CGPoint(x: 70, y: 810), moved: CGVector(dx: -60, dy: -5), in: size) == nil, "along the bottom the other way: the Dock's")
    check(C.judge(start: CGPoint(x: 70, y: 810), moved: CGVector(dx: 5, dy: -40), in: size) == nil, "straight up: not the diagonal")
    check(C.judge(start: CGPoint(x: 70, y: 810), moved: CGVector(dx: -30, dy: -30), in: size) == nil, "outward: nothing")
    check(C.judge(start: CGPoint(x: 1110, y: 810), moved: CGVector(dx: 30, dy: -30), in: size) == nil, "outward on the right: nothing")
    check(C.judge(start: CGPoint(x: 70, y: 810), moved: CGVector(dx: 30, dy: 30), in: size) == nil, "down: nothing")
    check(C.judge(start: CGPoint(x: 300, y: 810), moved: CGVector(dx: 30, dy: -30), in: size) == nil, "from the Dock's middle: the Dock's")
    check(C.judge(start: CGPoint(x: 600, y: 810), moved: CGVector(dx: -30, dy: -30), in: size) == nil, "from the middle, either way: the Dock's")
    check(C.screenshot.shortcut.name == "⌘⇧3" && C.screenshotTool.shortcut.name == "⌘⇧5", "⌘⇧3 and ⌘⇧5, the keyboard's own")
    check(C.screenshot.notice.contains("Mac 데스크탑에 저장"), "the notice says where the file went")
    check(FingerMap.iPadSettings.contains("모서리에서 손가락으로 쓸어넘기기"), "the advice turns iPadOS's corner swipe off")
    check(FingerMap.iPadSettings.contains("Stage Manager에서는") && FingerMap.iPadSettings.contains("모서리 끝 대신 조금 안쪽에서"), "Settings says where to start under Stage Manager")
    // Along the Dock band: 9% of 820 is 74 pt, so the corner's 60 pt square is inside the Dock's stroke.
    check(CGFloat(DockScrub.bandFraction) * 820 >= C.band, "the corner square lies within the Dock's band")
}

// MARK: Edge swipes in

do {
    let size = CGSize(width: 1180, height: 820)
    typealias E = MacEdgeSwipe
    check(E.judge(start: CGPoint(x: 500, y: 20), travel: CGVector(dx: 3, dy: 30), in: size) == .menuBar, "down from the top: the menu bar")
    check(E.judge(start: CGPoint(x: 500, y: 32), travel: CGVector(dx: 0, dy: 12), in: size) == .menuBar, "the band's edge")
    check(E.judge(start: CGPoint(x: 500, y: 33), travel: CGVector(dx: 0, dy: 40), in: size) == nil, "below the band: a scroll")
    check(E.judge(start: CGPoint(x: 500, y: 20), travel: CGVector(dx: 0, dy: -12), in: size) == nil, "up at the top: a scroll")
    check(E.judge(start: CGPoint(x: 500, y: 20), travel: CGVector(dx: 30, dy: 12), in: size) == nil, "along the top: a scroll")
    check(E.judge(start: CGPoint(x: 1160, y: 400), travel: CGVector(dx: -30, dy: 4), in: size) == .notificationCenter, "in from the right: Notification Center")
    check(E.judge(start: CGPoint(x: 1147, y: 400), travel: CGVector(dx: -30, dy: 4), in: size) == nil, "inside the right band's edge: a scroll")
    check(E.judge(start: CGPoint(x: 1160, y: 400), travel: CGVector(dx: 30, dy: 0), in: size) == nil, "out to the right: a scroll")
    check(E.judge(start: CGPoint(x: 1160, y: 400), travel: CGVector(dx: -5, dy: 30), in: size) == nil, "down the right edge: a scroll")
    check(E.judge(start: CGPoint(x: 600, y: 400), travel: CGVector(dx: 0, dy: 40), in: size) == nil, "the middle: a scroll")
    check(E.judge(start: CGPoint(x: 10, y: 400), travel: CGVector(dx: 40, dy: 0), in: size) == nil, "the left edge is Stage Manager's")
    check(E.judge(start: .zero, travel: CGVector(dx: 0, dy: 40), in: .zero) == nil, "no pane: nothing")
    // Row 30: the top edge's right quarter is Control Center on a Mac that takes the Globe key; else the menu bar's.
    check(E.judge(start: CGPoint(x: 1000, y: 20), travel: CGVector(dx: 2, dy: 30), in: size, controlCenter: true) == .controlCenter, "right quarter, down, Globe key: Control Center")
    check(E.judge(start: CGPoint(x: 1000, y: 20), travel: CGVector(dx: 2, dy: 30), in: size) == .menuBar, "right quarter, no Globe key: the menu bar, as before")
    check(E.judge(start: CGPoint(x: 884, y: 20), travel: CGVector(dx: 2, dy: 30), in: size, controlCenter: true) == .menuBar, "just left of the quarter: the menu bar")
    check(E.judge(start: CGPoint(x: 885, y: 20), travel: CGVector(dx: 2, dy: 30), in: size, controlCenter: true) == .controlCenter, "the quarter's edge: Control Center")
    check(E.judge(start: CGPoint(x: 500, y: 20), travel: CGVector(dx: 2, dy: 30), in: size, controlCenter: true) == .menuBar, "the middle of the top edge: the menu bar")
    check(E.judge(start: CGPoint(x: 1000, y: 60), travel: CGVector(dx: 0, dy: 40), in: size, controlCenter: true) == nil, "below the band: a scroll")
    check(E.judge(start: CGPoint(x: 1160, y: 400), travel: CGVector(dx: -30, dy: 4), in: size, controlCenter: true) == .notificationCenter, "the right edge in is still Notification Center")
    check(CornerSwipe.requestedNotice.contains("Mac 데스크탑에 저장") && CornerSwipe.requestedNotice.contains("iPad"), "the new screenshot's notice says both places")
    if let c = E.clock(videoSize: CGSize(width: 3024, height: 1964)) {
        check(abs(c.x - (1 - 30.0 / 3024)) < 1e-9 && abs(c.y - 12.0 / 1964) < 1e-9, "the clock: 30 px in, 12 px down")
    } else { check(false, "a frame has a clock") }
    check(E.clock(videoSize: .zero) == nil, "no frame: no clock")
}

// MARK: A cancel, from every state, leaves each judge idle, and the next touch is judged as ever (build 115: the
// owner's Stage Manager report; the system cancels whatever it takes as a window resizes or goes full screen).
do {
    // TouchHold: held, and held while dragging.
    for drags in [false, true] {
        var h = TouchHold()
        _ = h.began(at: CGPoint(x: 10, y: 10), drags: true)
        if drags { _ = h.moved(to: CGPoint(x: 60, y: 10)) }
        let out = h.cancelled()
        check(!h.isHeld && !h.isDragging, "hold \(drags ? "dragging" : "held"): a cancel leaves it idle")
        check(out == (drags ? [.leftUp(CGPoint(x: 60, y: 10))] : []), "hold \(drags ? "dragging" : "held"): a drag's button comes up, nothing clicks")
        _ = h.began(at: CGPoint(x: 5, y: 5), drags: true)
        check(h.ended(at: CGPoint(x: 5, y: 5)) == [.rightClick(CGPoint(x: 5, y: 5))], "after the cancel, the next hold right-clicks as ever")
    }
    // TrackpadGestures: a cancel at each stage (one finger, two, three that silenced and armed, armed and moving), then
    // the next stroke: one finger is not silent, and three fingers swiping still make their gesture.
    for stage in 1...4 {
        var t = TrackpadGestures()
        let n = min(stage, 3)
        for i in 0..<n { _ = t.down(i, at: CGPoint(x: 100 + 40 * i, y: 300), time: 0.01 * Double(i), holding: false) }
        if stage == 4 { for i in 0..<n { t.moved(i, to: CGPoint(x: 100 + 40 * i, y: 250), time: 0.1) } }
        for i in 0..<n { t.cancelled(i) }
        _ = t.down(10, at: CGPoint(x: 200, y: 200), time: 1, holding: false)
        check(!t.silent, "stage \(stage): after a cancel the next stroke's first finger is heard")
        _ = t.up(10, at: CGPoint(x: 200, y: 200), time: 1.05)
        for i in 0..<3 { _ = t.down(20 + i, at: CGPoint(x: 100 + 40 * i, y: 300), time: 2 + 0.01 * Double(i), holding: false) }
        for step in 1...10 { for i in 0..<3 { t.moved(20 + i, to: CGPoint(x: 100 + 40 * i - 20 * step, y: 300), time: 2.05 + 0.02 * Double(step)) } }
        let g = t.up(20, at: CGPoint(x: -100, y: 300), time: 2.3)
        for i in 1..<3 { _ = t.up(20 + i, at: CGPoint(x: 100 + 40 * i - 200, y: 300), time: 2.31) }
        check(g == .gesture(.swipeLeft, fingers: 3), "stage \(stage): after a cancel three fingers still swipe: \(g)")
    }
    // DockScrub: a cancelled stroke clicks nothing (the overlay drops it) and the next lands as ever.
    check(DockScrub.begin(applies: true, x: 0.5, y: 0.95) != nil, "after a cancel the Dock's band takes the next finger")
}

print("touch-judge: \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
