#!/usr/bin/env python3
"""Exercise real iPad send/flush and Mac input routing with a deterministic queue and no OS input."""
from pathlib import Path
from tempfile import TemporaryDirectory
import re
import subprocess

ROOT = Path(__file__).resolve().parents[3]
HOST = ROOT / "Sources/SillHost/StreamCoordinator.swift"
CLIENT = ROOT / "iOSClient/StreamClient.swift"
FENCE = ROOT / "Sources/SillHost/SourceInputFence.swift"


def extract(src, marker):
    assert src.count(marker) == 1, marker
    start = src.index(marker)
    brace = src.index("{", start)
    level = 1
    end = brace + 1
    while level:
        level += (src[end] == "{") - (src[end] == "}")
        end += 1
    return src[start:end]


def once(src, old, new):
    assert src.count(old) == 1, old
    return src.replace(old, new)


host, client = HOST.read_text(), CLIENT.read_text()
route = host.split("        case .input:\n            let device = ObjectIdentifier(connection)", 1)[1]
route = "            let device = ObjectIdentifier(connection)" + route.split("        case .pen:", 1)[0]
send = extract(client, "    func sendInput(_ event: InputEvent)")
send = send[:send.index("#if os(visionOS)")] + send.split("        #else\n", 1)[1]
send = once(send, "        #endif\n    }", "    }")
flush = extract(client, "    private func flushPendingMove()")
state = re.search(r"private var pendingMove:[^\n]+", client).group()
rotation = extract(host, "package private(set) var active: StreamSource")
assert re.search(r"if active != oldValue \{[^}]*inputGeneration = UUID\(\).uuidString", rotation)
assert "inputFence.sourceChanged(to: active, desktopScope: desktopScope)" in rotation
switch_stream = extract(host, "private func selectStream(_ source: StreamSource")
assert "changingGestureScope(for: gestureOperation) { inputGeneration = UUID().uuidString }" in switch_stream
assert "changingGestureScope(for: gestureOperation) { videoEpoch = nil }" in switch_stream

prefix = r'''
import Foundation
import StreamProtocol
var fixtureTime = 10.0
func CACurrentMediaTime() -> Double { fixtureTime }
final class Queue {
    var ready: [() -> Void] = []
    var delayed: [() -> Void] = []
    func async(_ block: @escaping () -> Void) { ready.append(block) }
    func asyncAfter(deadline: DispatchTime, execute block: @escaping () -> Void) { delayed.append(block) }
    func drain() { let jobs = ready; ready = []; jobs.forEach { $0() } }
    func fire() { let jobs = delayed; delayed = []; jobs.forEach { $0() } }
}
final class Client {
    var inputGeneration: String? = "A"
    var lastInputAt = 0.0
    var queue = Queue()
    var lastMoveAt = fixtureTime
    var moveFlushScheduled = false
    var sent: [Data] = []
    static let moveInterval = 0.008
    func pointerNoteSent(_ event: InputEvent) {}
    func send(_ kind: StreamMessageKind, _ payload: Data) { sent.append(payload) }
'''
middle = r'''
}
final class Peer {}
struct Message { let payload: Data; let requiresPresentation: Bool }
struct Chords { func input(_ event: InputEvent) {} }
final class Injector {
    var owed = false
    var stopped = 0
    func stopRepeating() { stopped += 1 }
    func isUpOfSomethingDown(_ event: InputEvent, from device: ObjectIdentifier) -> Bool {
        guard owed else { return false }
        if case .pointer(.leftUp, _, _) = event { return true }
        return false
    }
}
final class Host {
    var inputFence = SourceInputFence<ObjectIdentifier>()
    var inputGeneration = "A"
    var active: StreamSource = .window(1)
    var desktopScope: String? = nil
    var switching = false
    var synthetic = true
    var videoEpoch: VideoEpoch?
    var canvas: CGRect? = CGRect(x: 10, y: 20, width: 80, height: 60)
    var delivered: [(InputEvent, CGRect)] = []
    var gestureChords = Chords()
    let injector = Injector()
    func presentationInputRect(_ input: SourceInput?) -> CGRect? { canvas }
    func currentSourceRect() -> CGRect? { canvas }
    func raiseIfInteracting(_ event: InputEvent) {}
    func desktopInputMayActivate(_ event: InputEvent) {}
    static func gestureInput(_ event: InputEvent) -> InputEvent { event }
    func deliver(_ event: InputEvent, in rect: CGRect, from device: ObjectIdentifier, epoch: VideoEpoch? = nil) {
        delivered.append((event, rect))
        if rect.isNull { injector.owed = false }
    }
    func receive(_ bytes: Data, from connection: Peer, presented: Bool = false) {
        let message = Message(payload: bytes, requiresPresentation: presented)
        let event = Wire.decode(SourceInput.self, from: bytes)?.event ?? Wire.decode(InputEvent.self, from: bytes)
        let passed = event.map { (event: Optional($0), ignored: false) }
'''
suffix = r'''
    }
}
var checks = 0
func expect(_ ok: @autoclosure () -> Bool, _ name: String) {
    guard ok() else { print("FAIL \(name)"); exit(1) }
    checks += 1
}
let host = Host(), client = Client(), peer = Peer(), stranger = Peer()
let id = ObjectIdentifier(peer)
let click = InputEvent.pointer(.leftDown, x: 0.2, y: 0.8)
let up = InputEvent.pointer(.leftUp, x: 0.2, y: 0.8)
let move = InputEvent.pointer(.move, x: 0.1, y: 0.9)
expect(host.inputFence.join(id, source: host.active, switching: false), "join")
host.inputFence.negotiate(id, supportsScoped: true)
client.sendInput(move)
client.queue.drain()
expect(client.sent.isEmpty && client.queue.delayed.count == 1, "coalesced move held")
client.sendInput(click)
client.inputGeneration = "B"
client.queue.drain()
expect(client.sent.count == 2, "pending move before click")
expect(client.sent.allSatisfy { Wire.decode(SourceInput.self, from: $0)?.generation == "A" }, "capture before dispatch")
host.switching = true
host.receive(client.sent[0], from: peer)
expect(host.delivered.isEmpty, "in-progress switch drops otherwise valid input")
host.switching = false
host.active = .window(2)
host.inputGeneration = "B"
for old in client.sent { host.receive(old, from: peer) }
expect(host.delivered.isEmpty, "old move and click not delivered to new window")
client.queue.fire()
expect(client.sent.count == 2, "old delayed flush cannot replay")
client.sendInput(click)
client.queue.drain()
expect(client.sent.count == 3, "fresh click sent")
let fresh = client.sent[2]
host.receive(fresh, from: stranger)
expect(host.delivered.isEmpty, "unregistered peer ignored")
host.receive(fresh, from: peer)
expect(host.delivered.count == 1 && host.delivered[0].0 == click, "fresh click delivered")
host.injector.owed = true
host.receive(SourceInput.payload(up, generation: "A"), from: peer)
expect(host.delivered.count == 2 && host.delivered[1].1.isNull && !host.injector.owed, "stale up release only")
host.receive(SourceInput.payload(up, generation: "A"), from: peer)
expect(host.delivered.count == 2, "no unowed release")
let geom = VideoEpoch.Geometry(x: 10, y: 20, width: 80, height: 60)
let epoch = VideoEpoch(generation: "B", source: host.active, geometry: geom, width: 80, height: 60)
host.videoEpoch = epoch
host.receive(SourceInput.payload(click, generation: "B", videoEpoch: UUID()), from: peer, presented: true)
expect(host.delivered.count == 2, "wrong video frame generation ignored")
host.receive(SourceInput.payload(click, generation: "B", videoEpoch: epoch.id), from: peer, presented: true)
expect(host.delivered.count == 3, "current frame allows input")
host.canvas = nil
host.receive(fresh, from: peer)
expect(host.delivered.count == 3, "no destination means no click")
host.canvas = CGRect(x: 30, y: 40, width: 160, height: 90)
host.active = .desktop
host.desktopScope = "portable-display"
host.inputGeneration = "C"
host.videoEpoch = VideoEpoch(generation: "C", source: .desktop, geometry: geom, width: 1920, height: 1080)
host.receive(fresh, from: peer)
expect(host.delivered.count == 3, "window input cannot follow switch to 16:9 desktop")
let portable = SourceInput.payload(click, generation: "C", videoEpoch: host.videoEpoch!.id)
host.receive(portable, from: peer, presented: true)
expect(host.delivered.count == 4 && host.delivered[3].1 == host.canvas, "current portable display uses its own bounds")
host.desktopScope = "built-in-display"
host.inputGeneration = "D"
host.videoEpoch = VideoEpoch(generation: "D", source: .desktop, geometry: geom, width: 1512, height: 982)
host.receive(portable, from: peer, presented: true)
expect(host.delivered.count == 4, "same desktop category does not allow old monitor input")
host.inputFence.leave(id)
host.receive(SourceInput.payload(click, generation: "D", videoEpoch: host.videoEpoch!.id), from: peer, presented: true)
expect(host.delivered.count == 4, "disconnect ends the old peer's input")
let legacy = Peer()
var fence = SourceInputFence<ObjectIdentifier>()
expect(fence.join(ObjectIdentifier(legacy), source: .desktop, switching: false, desktopScope: "display-1"), "legacy joins")
expect(!fence.allowsSelection(.desktop, desktopScope: "display-2"), "legacy cannot hop displays")
expect(!fence.accepts(ObjectIdentifier(legacy), generation: nil, current: "B", source: .desktop, desktopScope: "display-2"), "legacy input cannot land on new display")
expect(fence.accepts(ObjectIdentifier(legacy), generation: nil, current: "B", source: .desktop, desktopScope: "display-1"), "legacy retains matching display")
print("PASS \(checks) input handoff checks, no OS input posted")
'''

with TemporaryDirectory(prefix="ccr-input-handoff-") as tmp:
    out = Path(tmp)
    flags = ["xcrun", "swiftc", "-module-cache-path", str(out / "cache")]
    sources = sorted((ROOT / "Sources/StreamProtocol").glob("*.swift"))
    module = out / "StreamProtocol.swiftmodule"
    obj = out / "StreamProtocol.o"
    subprocess.run(flags + ["-parse-as-library", "-whole-module-optimization", "-emit-module", "-emit-object",
        "-module-name", "StreamProtocol", *map(str, sources), "-emit-module-path", str(module), "-o", str(obj)], check=True)
    for name, r, s, wants in [
        ("current", route, send, None),
        ("stale-frame", once(route, "scoped?.videoEpoch == videoEpoch?.id", "true"), send, "wrong video frame generation ignored"),
        ("remove-switch-guard", once(route, "guard !switching,", "guard true,"), send, "in-progress switch drops otherwise valid input"),
        ("stamp-after-dispatch", route, once(once(send, "        let payload = SourceInput.payload(event, generation: inputGeneration)\n", ""),
         "            self.pointerNoteSent(event)\n", "            let payload = SourceInput.payload(event, generation: self.inputGeneration)\n            self.pointerNoteSent(event)\n"), "capture before dispatch"),
    ]:
        main = out / "main.swift"
        main.write_text(prefix + state + "\n" + s + "\n" + flush + middle + r + suffix)
        exe = out / "run"
        subprocess.run(flags + ["-I", tmp, str(FENCE), str(main), str(obj), "-o", str(exe)], check=True)
        result = subprocess.run([str(exe)], text=True, capture_output=True, timeout=10)
        if wants is None:
            assert result.returncode == 0, result.stdout + result.stderr
            print(result.stdout.strip(), flush=True)
        else:
            assert result.returncode == 1 and ("FAIL " + wants) in result.stdout, (name, result)
            print("PASS detected " + name, flush=True)
