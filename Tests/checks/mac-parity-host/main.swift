import Foundation

// The host's side of the iPad's Mac parity (H6, H7): MacParityHost.swift (window frames, text focus and the tell-on-change
// rule, a screenshot's name) and the protocol they use (MacParity.swift: the title bar's hit test, kind 53's framing, an
// older host's window list and a window with no frame), compiled with Sources/StreamProtocol as one module.

var failures = 0, checks = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL (line \(line)): \(what())") }
}

// MARK: Window frames

let main = (id: UInt32(1), rect: CGRect(x: 0, y: 0, width: 1512, height: 982))
let second = (id: UInt32(2), rect: CGRect(x: 1512, y: -200, width: 2560, height: 1440))
let places = [WindowFrames.Place(id: 10, rect: CGRect(x: 100, y: 50, width: 800, height: 600)),
              WindowFrames.Place(id: 11, rect: CGRect(x: 1600, y: 100, width: 700, height: 500)),
              WindowFrames.Place(id: 12, rect: CGRect(x: 1400, y: 300, width: 400, height: 300)),     // centre at x 1600: the second display
              WindowFrames.Place(id: 13, rect: CGRect(x: 5000, y: 5000, width: 100, height: 100))]    // on none
let frames = WindowFrames.frames(of: places, displays: [main, second], front: [11, 10, 99, 12])
check(frames[10]?.display == 1 && frames[10]?.x == 100 && frames[10]?.y == 50, "a window on the main display: \(String(describing: frames[10]))")
check(frames[11]?.display == 2 && frames[11]?.x == 88 && frames[11]?.y == 300, "a window on the second display is placed from its origin: \(String(describing: frames[11]))")
check(frames[12]?.display == 2 && frames[12]?.x == -112, "a window across two belongs to the display holding its centre: \(String(describing: frames[12]))")
check(frames[13]?.display == nil && frames[13]?.x == 5000, "a window on no display keeps global numbers and no display")
check(frames[11]?.z == 0 && frames[10]?.z == 1 && frames[12]?.z == 3, "front to back, ids the server does not list skipped: \(frames.mapValues(\.z))")
check(frames[13]!.z >= 4 && frames[13]!.z != frames[12]!.z, "a window the server does not list is behind the rest: \(frames[13]!.z)")
check(frames[10]?.width == 800 && frames[10]?.height == 600, "size is kept")

// MARK: The title bar's hit test

func bar(_ x: Double, _ y: Double, display: UInt32? = 1, _ windows: [(id: UInt32, frame: WindowFrame)]) -> UInt32? {
    WindowFrame.titleBar(at: x, y, display: display, in: windows)
}
let back = WindowFrame(x: 100, y: 100, width: 600, height: 400, display: 1, z: 1)
let front = WindowFrame(x: 300, y: 120, width: 600, height: 400, display: 1, z: 0)
let wins: [(id: UInt32, frame: WindowFrame)] = [(1, back), (2, front)]
check(bar(400, 110, wins) == 1, "on the back window's title bar, clear of the front one")
check(bar(400, 125, wins) == 2, "the front window's title bar wins where both are under the finger")
check(bar(400, 120, [(1, back)]) == 1 && bar(400, 127.9, [(1, back)]) == 1, "inside the strip")
check(bar(400, 100 + WindowFrame.titleBarHeight, [(1, back)]) == nil, "the strip ends at titleBarHeight")
check(bar(350, 105, [(1, back)]) == 1 && bar(100 + WindowFrame.trafficLightsWidth - 1, 105, [(1, back)]) == nil, "the traffic lights are not a drag")
check(bar(100 + WindowFrame.trafficLightsWidth, 105, [(1, back)]) == 1, "the strip starts after them")
check(bar(400, 300, wins) == nil, "a finger in a window's body is no title bar")
check(bar(400, 125, [(1, back), (2, front)]) == 2 && bar(310, 125, [(1, back), (2, front)]) == nil, "a finger on the front window's lights is not the back's bar either")
check(bar(400, 110, display: 2, wins) == nil, "another display's windows are not there")
check(bar(400, 110, display: nil, wins) == nil, "no display, no hit")
check(bar(400, 110, []) == nil, "no windows")
check(WindowFrame(x: 0, y: 0, width: 10, height: 10, display: 1, z: 0).contains(0, 0) && !WindowFrame(x: 0, y: 0, width: 10, height: 10, display: 1, z: 0).contains(10, 5), "a frame holds its top left and not its far edge")

// MARK: Text focus

check(MacStateTracker.isText(role: "AXTextField", editable: nil) && MacStateTracker.isText(role: "AXTextArea", editable: true), "text roles")
check(MacStateTracker.isText(role: "AXSearchField", editable: nil) && MacStateTracker.isText(role: "AXComboBox", editable: nil), "search field and combo box")
check(!MacStateTracker.isText(role: "AXTextArea", editable: false), "a read-only text view is not a place to type")
check(!MacStateTracker.isText(role: "AXButton", editable: nil) && !MacStateTracker.isText(role: nil, editable: nil) && !MacStateTracker.isText(role: "AXStaticText", editable: nil), "other roles are not")
check(MacStateTracker.isText(role: "AXWebArea", editable: true) && !MacStateTracker.isText(role: "AXWebArea", editable: false), "an editable web area is")

var tracker = MacStateTracker()
check(tracker.sample(textFocus: false, zoomOn: nil, zoomHotkeys: nil) == MacState(textFocus: false), "the first reading is told at once")
check(tracker.sample(textFocus: false, zoomOn: nil, zoomHotkeys: nil) == nil, "the same again is not told")
check(tracker.sample(textFocus: true, zoomOn: nil, zoomHotkeys: nil) == nil, "a change needs a second sample")
check(tracker.sample(textFocus: true, zoomOn: nil, zoomHotkeys: nil) == MacState(textFocus: true), "and is told with the second")
check(tracker.sample(textFocus: false, zoomOn: nil, zoomHotkeys: nil) == nil, "a flicker out...")
check(tracker.sample(textFocus: true, zoomOn: nil, zoomHotkeys: nil) == nil && tracker.told.textFocus == true, "...and back is never told")
check(tracker.sample(textFocus: nil, zoomOn: nil, zoomHotkeys: nil) == nil, "unreadable tells nothing")
check(tracker.sample(textFocus: false, zoomOn: nil, zoomHotkeys: nil) == nil, "unreadable breaks the streak: one sample after it is not enough")
check(tracker.sample(textFocus: false, zoomOn: nil, zoomHotkeys: nil) == MacState(textFocus: false), "two are")
check(tracker.sample(textFocus: false, zoomOn: true, zoomHotkeys: false) == MacState(textFocus: false, zoomOn: true, zoomHotkeys: false), "zoom is told as it is read")
check(tracker.sample(textFocus: false, zoomOn: nil, zoomHotkeys: nil) == nil, "a sample without zoom keeps the last told")
check(tracker.told.zoomOn == true, "and does not forget it")
check(tracker.sample(textFocus: false, zoomOn: false, zoomHotkeys: false) == MacState(textFocus: false, zoomOn: false, zoomHotkeys: false), "zoom out is told")
do {
    var t = MacStateTracker()
    _ = t.sample(textFocus: true, zoomOn: nil, zoomHotkeys: nil)
    check(t.sample(textFocus: false, zoomOn: nil, zoomHotkeys: nil) == nil && t.sample(textFocus: nil, zoomOn: nil, zoomHotkeys: nil) == nil
          && t.sample(textFocus: false, zoomOn: nil, zoomHotkeys: nil) == nil && t.told.textFocus == true, "an unreadable sample between two is not two in a row")
    check(t.sample(textFocus: false, zoomOn: nil, zoomHotkeys: nil) == MacState(textFocus: false), "the next one settles it")
}
tracker.reset()
check(tracker.told == MacState() && tracker.sample(textFocus: false, zoomOn: false, zoomHotkeys: true) == MacState(textFocus: false, zoomOn: false, zoomHotkeys: true),
      "a joining device is told everything again")

// MARK: Screenshot names

var utc = TimeZone(identifier: "UTC")!
let moment = Date(timeIntervalSince1970: 1_797_610_000)       // 2026-12-18 16:06:40 UTC
let name1 = ScreenshotNaming.name(date: moment, timeZone: utc) { _ in false }
check(name1 == "Screenshot 2026-12-18 at 4.06.40 PM.png", "the Mac's own name: \(name1)")
let name2 = ScreenshotNaming.name(date: moment, timeZone: utc) { $0 == name1 }
check(name2 == "Screenshot 2026-12-18 at 4.06.40 PM 2.png", "a second in the same second: \(name2)")
let name3 = ScreenshotNaming.name(date: moment, timeZone: utc) { $0 == name1 || $0 == name2 }
check(name3 == "Screenshot 2026-12-18 at 4.06.40 PM 3.png", "a third: \(name3)")
check(ScreenshotNaming.name(date: moment.addingTimeInterval(-4 * 3600), timeZone: utc) { _ in false } == "Screenshot 2026-12-18 at 12.06.40 PM.png", "noon is 12")
check(ScreenshotNaming.name(date: moment, timeZone: utc) { _ in true }.hasSuffix("1000.png") || ScreenshotNaming.name(date: moment, timeZone: utc) { _ in true }.hasSuffix("999.png"), "an endless clash ends")

// MARK: The wire

let id = UUID()
let png = Data((0..<1000).map { UInt8($0 & 0xff) })
let ok = ScreenshotResult(requestID: id, ok: true, name: "a.png", width: 3456, height: 2234, savedOnMac: true)
let wire = ScreenshotWire.encode(ok, file: png)
let back2 = ScreenshotWire.decode(wire)
check(back2?.result == ok && back2?.file == png, "kind 53 round trip")
check(ScreenshotWire.decode(Data(wire.prefix(5))) == nil && ScreenshotWire.decode(Data()) == nil, "a cut payload is nothing")
check(ScreenshotWire.decode(ScreenshotWire.encode(ok, file: Data())) == nil, "ok with no picture is refused")
let failed = ScreenshotResult(requestID: id, ok: false, reason: "잠겨 있습니다.")
check(ScreenshotWire.decode(ScreenshotWire.encode(failed))?.result == failed, "a refusal round trips")
check(ScreenshotWire.decode(ScreenshotWire.encode(failed, file: png)) == nil, "a refusal with bytes is refused")
var bad = Data(); bad.appendBigEndian(UInt32(500)); bad.append(Data(count: 20))
check(ScreenshotWire.decode(bad) == nil, "a header longer than the payload is nothing")
check(StreamMessage.hostPayloadLimit(for: .screenshotResult) == ScreenshotWire.maxPayload && StreamMessage.hostPayloadLimit(for: .macState) == StreamMessage.maxOtherHostPayload, "a device takes a picture's size")
check(StreamMessage.clientPayloadLimit(for: .screenshotRequest) == 256 && StreamMessage.clientPayloadLimit(for: .macState) < 0 && StreamMessage.clientPayloadLimit(for: .screenshotResult) < 0, "a host takes a request and no host-to-device kind")
check(StreamMessageKind.macState.rawValue == 51 && StreamMessageKind.screenshotRequest.rawValue == 52 && StreamMessageKind.screenshotResult.rawValue == 53, "kinds 51 to 53")
let request = ScreenshotRequest(requestID: id, displayID: 7)
check(Wire.decode(ScreenshotRequest.self, from: Wire.encode(request)) == request, "request round trip")
check(Wire.encode(request).count < 256, "a request fits the host's 256")

// MARK: An older host and an older device

let oldList = #"{"macName":"Mac","windows":[{"id":1,"title":"t","appName":"a","bundleID":"b","width":10,"height":20}],"active":{"none":{}}}"#
let oldWindow = Wire.decode(WindowInfo.self, from: Data(#"{"id":1,"title":"t","appName":"a","bundleID":"b","width":10,"height":20}"#.utf8))
check(oldWindow != nil && oldWindow?.frame == nil, "a window with no frame decodes")
if let list = Wire.decode(WindowList.self, from: Data(oldList.utf8)) {
    check(list.macParity == nil && !MacParity.has(MacParity.screenshot, in: list.macParity), "an older host's list names nothing")
} else { check(Wire.decode(WindowList.self, from: Wire.encode(WindowList(macName: "m", windows: [], active: .none))) != nil, "list decodes") }
var list = WindowList(macName: "m", windows: [WindowInfo(id: 1, title: "", appName: "", bundleID: "", width: 1, height: 1, frame: back)], active: .none)
list.macParity = MacParity.all
let again = Wire.decode(WindowList.self, from: Wire.encode(list))
check(again?.macParity == MacParity.all && again?.windows.first?.frame == back, "names and frames round trip")
check(MacParity.all.allSatisfy { MacParity.has($0, in: again?.macParity) } && !MacParity.has("something else", in: again?.macParity), "has")
// The work screen: asked for by a viewport key an older host skips, answered only by a host that names it.
check(MacParity.all.contains(MacParity.workScreen) && MacParity.workScreen == "workScreen", "the work screen has its name")
let asking = Viewport(width: 1366, height: 1024, scale: nil, workScreen: true)
check(Wire.decode(Viewport.self, from: Wire.encode(asking))?.workScreen == true, "a viewport that asks round trips")
check(Wire.decode(Viewport.self, from: Wire.encode(Viewport(width: 1366, height: 1024, scale: nil)))?.workScreen == nil, "a viewport that does not ask says nothing")
check(Wire.decode(Viewport.self, from: Data(#"{"width":1366,"height":1024}"#.utf8))?.workScreen == nil, "an older device's viewport asks for nothing")
check(WindowInfo(id: 1, title: "", appName: "", bundleID: "", width: 1, height: 1, frame: back).withoutFrame ==
      WindowInfo(id: 1, title: "", appName: "", bundleID: "", width: 1, height: 1), "a moved window is the same window for a thumbnail")
// A device's Globe key, which an older host cannot decode (so a device sends it only to a host that names globeKey).
let globe = InputEvent.globe(hidUsage: 0x06)
check(Wire.decode(InputEvent.self, from: Wire.encode(globe)) == globe, "globe round trip")
check(Wire.decode(SourceInput.self, from: SourceInput.payload(globe, generation: "g"))?.event == globe, "globe in a scoped input")

print(failures == 0 ? "ok: \(checks) checks" : "FAILED: \(failures) of \(checks) checks")
exit(failures == 0 ? 0 : 1)
