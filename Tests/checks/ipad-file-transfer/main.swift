import Foundation
import Network
import CryptoKit
import StreamProtocol

// Neither connection is started. A hold catches every control before it reaches the wire.
let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let a = NWConnection(host: "127.0.0.1", port: 1, using: .tcp)
let b = NWConnection(host: "127.0.0.1", port: 1, using: .tcp)
var controls: [FileTransfer] = []
let link = SessionLink { data in
    if data.first == StreamMessageKind.fileTransfer.rawValue {
        controls.append(try! JSONDecoder().decode(FileTransfer.self, from: data.dropFirst(StreamMessage.headerLength)))
    }
    return true
}
link.connection = a
precondition(link.hold(a))
let inbox = DeviceInbox(staging: scratch.appendingPathComponent("staging"), folder: { _ in scratch })
let files = DeviceFiles(link: link, inbox: inbox)
var incoming: IncomingFiles?
var outgoing: OutgoingFiles?
let offered = DispatchSemaphore(value: 0)
files.onIncoming = { incoming = $0 }
files.onSnapshot = {
    outgoing = $0
    if $0.phase == .offering { offered.signal() }
}
func drain() { files.queue.sync {} }
var checks = 0
func check(_ value: Bool, _ message: String) {
    checks += 1
    if !value { print("FAIL \(message)"); exit(1) }
}

func offer(_ name: String) -> FileTransfer {
    .offer(transfer: 7, files: [.init(id: 11, name: name, size: 3)])
}
files.received(offer("A.jpg"), from: a)
drain()
let first = incoming!.serial
// A disappears, then B reuses even the same wire IDs before A's button callbacks run.
files.received(.cancel(transfer: 7, reason: .cancelled), from: a)
files.received(offer("B.jpg"), from: a)
files.acceptIncoming(serial: first)
files.declineIncoming(serial: first)
files.cancelIncoming(serial: first)
drain()
let second = incoming!.serial
check(second != first && incoming?.names == ["B.jpg"], "new offer must get a fresh serial")
check(incoming?.phase == .asking && controls.isEmpty, "stale controls answered the new offer")

files.received(.offer(transfer: 8, files: []), from: a)
files.received(.offer(transfer: 9, files: [.init(id: 12, name: "C", size: 1)]), from: a)
files.acceptIncoming(serial: second)
files.cancelIncoming(serial: first)
drain()
check(controls.map(\.knownReason) == [.damaged, .busy, nil], "malformed or busy refusal")
check(controls.last == .accepted(transfer: 7) && incoming?.phase == .receiving, "matched accept")
let bytes = Data([1, 2, 3])
let digest = Base64URL.encode(Data(SHA256.hash(data: bytes)))
files.receivedPart(FileChunk.pack(id: 11, name: "", total: 3, offset: 0, bytes: bytes), from: a)
files.received(.end(transfer: 7, file: 11, sha256: digest), from: a)
drain()
check(controls.contains(.ack(transfer: 7, file: 11, offset: 3)), "received bytes acknowledged")
check(incoming?.phase == .done(["B.jpg"]) && controls.last?.knownOp == .done, "complete transfer")
let url = scratch.appendingPathComponent("B.jpg")
check(try Data(contentsOf: url) == bytes, "received original")

// The runner appends the actual StreamClient photo methods to this file. Substitute only
// the system boundary, and hold the completion until after the file and the chip change.
enum PhotoSaver {
    static var requests: [[URL]] = []
    static var completion: ((DeviceFilesCopy.PhotosResult) -> Void)?
    static func save(_ urls: [URL], done: @escaping (DeviceFilesCopy.PhotosResult) -> Void) {
        requests.append(urls)
        completion = done
    }
}
enum UIAccessibility {
    enum Notification { case announcement }
    static func post(notification: Notification, argument: String) {}
}
final class StreamClient {
    var fileIn: IncomingFiles?
    var photosResult: DeviceFilesCopy.PhotosResult?
    let deviceFiles = files
    func noteAction() {}
    func automatic(_ serial: Int) { importPhotos(serial: serial) }
}
func drainCallbacks() {
    drain()
    var reached = false
    DispatchQueue.main.async { reached = true }
    let deadline = Date(timeIntervalSinceNow: 5)
    while !reached && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001)) }
    precondition(reached)
}
let client = StreamClient()
client.fileIn = incoming
client.saveToPhotos(serial: first)
drainCallbacks()
check(PhotoSaver.requests.isEmpty, "stale Save read B")
client.automatic(second)
client.saveToPhotos(serial: second)
drainCallbacks()
check(PhotoSaver.requests == [[url]], "duplicate import while saving")
check(DeviceFilesCopy.receiveFootnote(askBefore: true, photos: true, mac: "Mac", device: "iPad")
    .contains("파일 앱에 원본을 남기고"), "automatic import copy explanation")
let edited = Data([4, 5, 6])
try edited.write(to: url, options: .atomic)
PhotoSaver.completion?(.saved(1))
check(try Data(contentsOf: url) == edited, "import removed a replacement at the same path")
check(client.photosResult == .saved(1), "current result missing")
client.photosResult = nil
client.saveToPhotos(serial: second)
drainCallbacks()
check(PhotoSaver.requests.count == 2, "current manual Save")
let pending = PhotoSaver.completion
client.photosResult = nil
files.received(offer("D.jpg"), from: a)
client.saveToPhotos(serial: second)
drainCallbacks()
check(PhotoSaver.requests.count == 2, "manual Save during a queued replacement")
client.fileIn = incoming
pending?(.failed("B.jpg"))
check(client.photosResult == nil, "late result overwrote another chip")
files.declineIncoming(serial: incoming!.serial)
drain()
check(controls.last?.knownReason == .declined, "matched decline")

files.pickFiles(on: a)
drain()
let pick = incoming!.serial
files.cancelIncoming(serial: second)
drain()
check(incoming?.phase == .picking && controls.last?.knownOp == .pick, "stale pick cancel")
files.cancelIncoming(serial: pick)
drain()
check(incoming?.isOver == true && controls.last?.knownOp == .cancel, "matched pick cancel")
let source = DeviceFiles.Source(url: url, name: "B.jpg")
for _ in 0..<2 {
    let old = outgoing?.serial ?? -1
    files.send([source], on: a)
    precondition(offered.wait(timeout: .now() + 5) == .success)
    files.cancel(serial: old)
    drain()
    check(outgoing?.phase == .offering, "stale sender cancel")
    let before = files.queue.sync { controls.count }
    files.cancel(serial: outgoing!.serial)
    drain()
    check(outgoing?.isOver == true && controls.count > before && controls.last?.knownOp == .cancel, "matched sender cancel")
}
files.received(offer("E.jpg"), from: a)
drain()
let stale = incoming!.serial
check(link.adopt(b)?.held == 0, "a file control was handed to a replacement connection")
precondition(link.hold(b))
let count = controls.count
files.acceptIncoming(serial: stale)
files.received(.offer(transfer: 10, files: []), from: a)
files.pickFiles(on: a)
drain()
check(controls.count == count, "late accept or damaged refusal on a stale connection")
files.stop(.lost, tellPeer: false)
files.pickFiles(on: a)
drain()
check(incoming?.phase != .picking, "stale pick started")
files.received(offer("F.jpg"), from: b)
drain()
files.cancelIncoming(serial: stale)
drain()
check(incoming?.phase == .asking, "stale cancel reached a new peer")
files.cancelIncoming(serial: incoming!.serial)
drain()
check(controls.last?.knownOp == .cancel && incoming?.isOver == true, "current receiver cancel")
check(link.adopt(a)?.held == 0, "cancel leaked across handoff")
print("PASS \(checks) file transfer checks")
