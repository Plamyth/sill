import Foundation

var checks = 0, failures = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok { failures += 1; print("FAIL " + what()) }
}

// MARK: The wire: names, frames, kinds

check(MacParity.has(MacParity.screenshot, in: [MacParity.screenshot]), "a named part is had")
check(!MacParity.has(MacParity.screenshot, in: [MacParity.globeKey]), "an unnamed part is not")
check(!MacParity.has(MacParity.screenshot, in: nil), "a host before it names none (Host 256)")
check(StreamMessageKind.macState.rawValue == 51 && StreamMessageKind.screenshotRequest.rawValue == 52 && StreamMessageKind.screenshotResult.rawValue == 53, "kinds 51, 52, 53")
check(StreamMessage.hostPayloadLimit(for: .screenshotResult) == 48 << 20 && StreamMessage.hostPayloadLimit(for: .macState) == StreamMessage.maxOtherHostPayload, "a picture's cap, the state's ordinary")
check(StreamMessage.clientPayloadLimit(for: .screenshotRequest) > 0 && StreamMessage.clientPayloadLimit(for: .macState) < 0 && StreamMessage.clientPayloadLimit(for: .screenshotResult) < 0, "a device sends only the request")

// An old host's window list decodes with no part, and a window without a frame.
let oldList = #"{"macName":"Mac","windows":[{"id":7,"title":"t","appName":"a","bundleID":"b","width":10,"height":10}],"active":{"none":{}}}"#
if let list = Wire.decode(WindowList.self, from: Data(oldList.utf8)) {
    check(list.macParity == nil && list.windows.first?.frame == nil, "Host 256's list: no parts, no frame")
} else { check(false, "an old window list decodes") }
do {
    var list = WindowList(macName: "Mac", windows: [WindowInfo(id: 1, title: "", appName: "", bundleID: "", width: 5, height: 5,
                          frame: WindowFrame(x: 1, y: 2, width: 3, height: 4, display: 9, z: 0))], active: .none)
    list.macParity = MacParity.all
    let back = Wire.decode(WindowList.self, from: Wire.encode(list))
    check(back?.macParity == MacParity.all && back?.windows.first?.frame == list.windows.first?.frame, "parts and frames round-trip")
    check(list.windows[0].withoutFrame.frame == nil && list.windows[0].withoutFrame.id == 1, "withoutFrame drops only the place")
}
do {
    let state = MacState(textFocus: true, zoomOn: nil, zoomHotkeys: false)
    check(Wire.decode(MacState.self, from: Wire.encode(state)) == state, "kind 51 round-trips")
    let id = UUID()
    let ok = ScreenshotResult(requestID: id, ok: true, name: "Screenshot.png", width: 2, height: 2, savedOnMac: true)
    let payload = ScreenshotWire.encode(ok, file: Data([1, 2, 3]))
    let back = ScreenshotWire.decode(payload)
    check(back?.result == ok && back?.file == Data([1, 2, 3]), "kind 53 carries the header and the bytes")
    check(ScreenshotWire.decode(ScreenshotWire.encode(ok, file: Data())) == nil, "an ok answer without a picture is refused")
    let no = ScreenshotResult(requestID: id, ok: false, reason: "locked")
    check(ScreenshotWire.decode(ScreenshotWire.encode(no))?.result == no, "a refusal has no bytes")
    check(ScreenshotWire.decode(ScreenshotWire.encode(no, file: Data([1]))) == nil, "a refusal with bytes is refused")
    check(ScreenshotWire.decode(Data([0, 0])) == nil && ScreenshotWire.decode(Data([0, 0, 0, 9, 1])) == nil, "a cut payload is refused")
}

// MARK: Title bars

let display = DisplayInfo(id: 5, name: "d", width: 1000, height: 800, isMain: true)
func win(_ id: UInt32, _ x: Double, _ y: Double, _ w: Double, _ h: Double, z: Int, on: UInt32? = 5) -> WindowInfo {
    WindowInfo(id: id, title: "", appName: "", bundleID: "", width: Int(w), height: Int(h), frame: WindowFrame(x: x, y: y, width: w, height: h, display: on, z: z))
}
do {
    let a = win(1, 100, 100, 400, 300, z: 1)
    func lands(_ px: Double, _ py: Double, _ windows: [WindowInfo], capable: Bool = true, on: DisplayInfo? = display) -> Bool {
        TitleBarDrag.lands(x: px / 1000, y: py / 800, display: on, windows: windows, capable: capable)
    }
    check(lands(300, 110, [a]), "on the title bar, past the traffic lights")
    check(!lands(300, 140, [a]), "below the title bar's 28 pt: the window's body")
    check(lands(300, 127, [a]) && !lands(300, 128, [a]), "the title bar ends at 28 pt")
    check(!lands(120, 110, [a]), "on the traffic lights: a tap stays a tap")
    check(lands(100 + WindowFrame.trafficLightsWidth, 110, [a]) && !lands(100 + WindowFrame.trafficLightsWidth - 1, 110, [a]), "the lights end at 76 pt")
    check(!lands(50, 110, [a]) && !lands(600, 110, [a]) && !lands(300, 90, [a]), "outside the window")
    check(!lands(300, 110, [a], capable: false), "a host without frames: no title bar, the long press drags")
    check(!lands(300, 110, [a], on: nil), "no display streams: none")
    check(!lands(300, 110, [WindowInfo(id: 1, title: "", appName: "", bundleID: "", width: 5, height: 5)]), "a window without a frame has none")
    // The window in front is the finger's, whatever the list's order.
    let front = win(2, 150, 90, 300, 200, z: 0)
    for order in [[a, front], [front, a]] {
        let framed = order.map { (id: $0.id, frame: $0.frame!) }
        check(WindowFrame.titleBar(at: 300, 110, display: 5, in: framed) == 2, "a window in front: its own title bar is the finger's")
        check(WindowFrame.titleBar(at: 300, 150, display: 5, in: framed) == nil, "its body in front of the other's title bar: none")
    }
    // A window in front that covers a title bar below it, with its own body there: no drag.
    let body = win(4, 200, 60, 300, 200, z: 0)
    check(!lands(300, 110, [a, body]), "a window's body in front of another's title bar takes the finger")
    check(!lands(300, 110, [win(5, 100, 100, 400, 300, z: 0, on: 6)]), "a window on another display is not under the finger")
    check(!TitleBarDrag.lands(x: 0.3, y: 0.14, display: DisplayInfo(id: 5, name: "", width: 0, height: 0, isMain: true), windows: [a], capable: true), "an empty display: none")
    // The work screen (build 117 field report): 1366×1024 pt, a window filling it under the 24 pt menu bar. A finger in
    // the middle of the picture is on its body, never its title bar, so a scroll there is never taken for a drag.
    let work = DisplayInfo(id: 9, name: "w", width: 1366, height: 1024, isMain: true, role: "ipadExtendedDesktop")
    let full = win(7, 0, 24, 1366, 1000, z: 0, on: 9)
    check(!TitleBarDrag.lands(x: 0.5, y: 0.5, display: work, windows: [full], capable: true), "the work screen's middle: the window's body")
    check(TitleBarDrag.lands(x: 0.5, y: 30.0 / 1024, display: work, windows: [full], capable: true), "the work screen's title bar: 24 to 52 pt down")
}

// MARK: The keyboard follows the Mac's text focus by its edges

do {
    var k = TextFocusKeyboard()
    check(k.changed(focus: false, hardwareKeyboard: false, keyboardShown: false) == .none, "no focus at first: nothing")
    check(k.changed(focus: true, hardwareKeyboard: false, keyboardShown: false) == .show, "focus in, no keyboard: show")
    check(k.changed(focus: true, hardwareKeyboard: false, keyboardShown: true) == .none, "the same focus again: nothing")
    check(k.changed(focus: false, hardwareKeyboard: false, keyboardShown: true) == .hide, "focus out: the keyboard it put up goes down")
    check(k.changed(focus: false, hardwareKeyboard: false, keyboardShown: false) == .none, "nothing again")
}
do {
    var k = TextFocusKeyboard()
    check(k.changed(focus: true, hardwareKeyboard: true, keyboardShown: false) == .none, "a hardware keyboard: never shown")
    check(k.changed(focus: false, hardwareKeyboard: true, keyboardShown: true) == .none, "a hardware keyboard: never hidden")
}
do {
    var k = TextFocusKeyboard()
    check(k.changed(focus: true, hardwareKeyboard: false, keyboardShown: true) == .none, "the person's keyboard is already up")
    check(k.changed(focus: false, hardwareKeyboard: false, keyboardShown: true) == .none, "the person's keyboard stays when the focus leaves")
}
do {
    var k = TextFocusKeyboard()
    _ = k.changed(focus: true, hardwareKeyboard: false, keyboardShown: false)
    // The person puts it away while the focus stays in the field: nothing brings it back.
    check(k.changed(focus: true, hardwareKeyboard: false, keyboardShown: false) == .none, "put away by the person: not fought")
    check(k.changed(focus: false, hardwareKeyboard: false, keyboardShown: false) == .none, "and nothing to hide when the focus leaves")
    check(k.changed(focus: true, hardwareKeyboard: false, keyboardShown: false) == .show, "a new focus in shows it again")
    check(k.changed(focus: false, hardwareKeyboard: false, keyboardShown: true) == .hide, "and hides it at the next out")
}
do {
    var k = TextFocusKeyboard()
    _ = k.changed(focus: true, hardwareKeyboard: false, keyboardShown: false)
    k.reset()
    check(k.changed(focus: false, hardwareKeyboard: false, keyboardShown: true) == .none, "a new session forgets: no hide of what it did not show")
    check(k.changed(focus: true, hardwareKeyboard: false, keyboardShown: false) == .show, "and shows afresh")
}

do {
    // What it put up is hidden only while no hardware keyboard has come since; the mark ends with the focus.
    var k = TextFocusKeyboard()
    _ = k.changed(focus: true, hardwareKeyboard: false, keyboardShown: false)
    check(k.changed(focus: false, hardwareKeyboard: true, keyboardShown: true) == .none, "a hardware keyboard came: its keyboard state is not ours to hide")
    _ = k.changed(focus: true, hardwareKeyboard: false, keyboardShown: false)
    _ = k.changed(focus: false, hardwareKeyboard: false, keyboardShown: false)   // the person put it away, then focus left
    check(k.changed(focus: true, hardwareKeyboard: false, keyboardShown: true) == .none, "a keyboard the person raised afterwards")
    check(k.changed(focus: false, hardwareKeyboard: false, keyboardShown: true) == .none, "stays: what an earlier focus showed is forgotten")
}

// MARK: Screenshot requests

do {
    var p = ScreenshotPending()
    let t0 = Date(timeIntervalSince1970: 1000), id = UUID(), other = UUID()
    check(p.isEmpty, "none out at first")
    p.request(id, at: t0)
    check(!p.settle(other, at: t0 + 1), "a stranger's answer settles nothing")
    check(p.settle(id, at: t0 + 5), "the answer settles its request")
    check(!p.settle(id, at: t0 + 6) && p.isEmpty, "a repeat settles nothing")
    p.request(id, at: t0)
    check(!p.settle(id, at: t0 + ScreenshotPending.timeout + 1), "an answer after its time settles nothing")
    check(p.isEmpty, "and is forgotten")
    p.request(id, at: t0); p.request(other, at: t0 + 15)
    check(p.expire(at: t0 + 10) == 0, "none due yet")
    check(p.expire(at: t0 + 21) == 1 && !p.isEmpty, "only the old one expires")
    check(p.settle(other, at: t0 + 22), "the newer one still waits")
    check(p.isEmpty, "the expired one was forgotten")
    p.request(id, at: t0); p.reset()
    check(p.isEmpty, "a new session drops them")
    check(ScreenshotPending.timeout == 20, "20 s")
    check(ScreenshotPending.notice(for: ScreenshotResult(requestID: id, ok: true, name: "a.png")) == nil, "an ok answer says nothing: the picture is saved")
    let refused = ScreenshotPending.notice(for: ScreenshotResult(requestID: id, ok: false, reason: "화면 기록 권한이 없습니다"))
    check(refused?.contains("화면 기록 권한이 없습니다") == true && refused?.hasSuffix(".") == true, "a refusal says why")
    check(ScreenshotPending.notice(for: ScreenshotResult(requestID: id, ok: false)) != nil, "a refusal with no reason still says so")
    check(ScreenshotPending.notice(for: ScreenshotResult(requestID: id, ok: false, reason: "a\nb"))?.contains("\n") == false, "a reason is a clean line")
}

// H10: the work screen as the first screen of every connection (WorkScreenDefault), all 64 inputs of `wanted`, 8 of `holdsMain`.
do {
    for pad in [false, true] { for primary in [false, true] { for on in [false, true] {
    for picked in [false, true] { for names in [false, true] { for listed in [false, true] {
        let want = pad && primary && on && !picked && (names || listed)
        check(WorkScreenDefault.wanted(pad: pad, primary: primary, switchOn: on, personPicked: picked, hostNames: names, listed: listed) == want,
              "wanted pad \(pad) primary \(primary) switch \(on) picked \(picked) names \(names) listed \(listed)")
    }}}}}}
    check(WorkScreenDefault.wanted(pad: true, primary: true, switchOn: true, personPicked: false, hostNames: false, listed: true),
          "a Mac that keeps the work screen listed is enough, without naming workScreen")
    check(!WorkScreenDefault.wanted(pad: true, primary: true, switchOn: true, personPicked: false, hostNames: false, listed: false),
          "a Mac that neither names nor lists it keeps its main monitor (Host 256)")
    for wanted in [false, true] { for listed in [false, true] { for asked in [false, true] {
        check(WorkScreenDefault.holdsMain(wanted: wanted, listed: listed, asked: asked) == (wanted && listed && !asked),
              "holdsMain wanted \(wanted) listed \(listed) asked \(asked)")
    }}}
}

// The automatic pick never leaves nothing picked (Host 486: the work screen is the Mac's main display).
do {
    let work = DisplayInfo(id: 9, name: "w", width: 2732, height: 2048, isMain: true, role: "ipadExtendedDesktop")
    let workSide = DisplayInfo(id: 9, name: "w", width: 2732, height: 2048, isMain: false, role: "ipadExtendedDesktop")
    let panel = DisplayInfo(id: 1, name: "p", width: 3024, height: 1964, isMain: true)
    let panelSide = DisplayInfo(id: 1, name: "p", width: 3024, height: 1964, isMain: false)
    let ext = DisplayInfo(id: 2, name: "e", width: 3840, height: 2160, isMain: false)
    check(WorkScreenDefault.automaticPick([panelSide, work, ext], wanted: true) == work, "Host 486: the work screen, main, wanted")
    check(WorkScreenDefault.automaticPick([panelSide, work, ext], wanted: false) == work, "Host 486: the work screen, main, even unwanted (no role-less main)")
    check(WorkScreenDefault.automaticPick([panel, workSide, ext], wanted: true) == workSide, "the work screen beside the panel, wanted")
    check(WorkScreenDefault.automaticPick([panel, workSide, ext], wanted: false) == panel, "unwanted: the panel")
    check(WorkScreenDefault.automaticPick([panel, ext], wanted: true) == panel, "no work screen listed: the panel")
    check(WorkScreenDefault.automaticPick([panelSide, ext], wanted: true) == panelSide, "no main at all: the first")
    check(WorkScreenDefault.automaticPick([ext, panelSide], wanted: false) == ext, "no main at all: the first listed")
    check(WorkScreenDefault.automaticPick([], wanted: true) == nil, "nothing listed: nothing")
    check(WorkScreenDefault.automaticPick([panel, workSide, workSide], wanted: true) == panel, "two work screens: neither, the panel")
    check(WorkScreenDefault.automaticPick([panelSide, ext, DisplayInfo(id: 3, name: "m", width: 1, height: 1, isMain: true, role: "other")], wanted: false)?.id == 3,
          "a single main of another role beats the first listed")
    let otherMain = DisplayInfo(id: 4, name: "o", width: 1, height: 1, isMain: true, role: "other")
    check(WorkScreenDefault.automaticPick([otherMain, workSide], wanted: false) == workSide,
          "no role-less main: the work screen before a main of another role")
    var rng = SystemRandomNumberGenerator()
    var ok = true
    for _ in 0..<5_000 {
        let n = Int.random(in: 0...5, using: &rng)
        let list = (0..<n).map { DisplayInfo(id: UInt32($0), name: "", width: 1, height: 1, isMain: Bool.random(using: &rng),
                                              role: [nil, nil, "ipadExtendedDesktop", "other"].randomElement(using: &rng)!) }
        let pick = WorkScreenDefault.automaticPick(list, wanted: Bool.random(using: &rng))
        if (pick == nil) != list.isEmpty || (pick.map { p in list.contains { $0 == p } } == false) { ok = false; break }
    }
    check(ok, "5,000 random lists: a pick whenever any display is listed, always one of them")
}

print("mac-parity-client: \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
