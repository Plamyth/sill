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
    var fileOut: OutgoingFiles? { didSet { if let fileOut { shown.append(fileOut) } } }
    var shown: [OutgoingFiles] = []
    var fileOutExpiry: DispatchWorkItem?
    var filesLocalToken = 0
    var lastFileProgressAt: Double?
    var connection: NWConnection? { link.connection }
    let connected = true, macLocked = false, hostVersion = "0.7", macName = "Mac"
    var hostFiles: Int? = 1
    static let deviceWord = "iPad"
    struct Host { let sessionPaired = true }
    struct Settings { let host: Host? = Host() }
    let settings = Settings()
    func filesMovesResume() {}
    func updateFilesContext() {}
    func beginFilesBackgroundTask() {}
    func endFilesBackgroundTaskIfIdle() {}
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

// Run the real picker completion, client and file queue. Only the Photos provider and
// UIKit effects are substituted. Hold A's first snapshot off the main thread until Cancel.
struct UIDevice {
    enum Idiom { case phone, pad }
    static let current = UIDevice()
    let userInterfaceIdiom = Idiom.pad
}
struct UINotificationFeedbackGenerator {
    enum Feedback { case warning, success }
    func notificationOccurred(_ feedback: Feedback) {}
}
struct DeviceIdleTimer { static let shared = DeviceIdleTimer(); func used() {} }
struct PHPickerResult {
    struct Provider { let suggestedName: String? = "photo.jpg" }
    let itemProvider = Provider()
}
enum FilePickers {
    static var loaded: (([DeviceFiles.Source], [String]) -> Void)?
    static func load(_ results: [PHPickerResult], done: @escaping ([DeviceFiles.Source], [String]) -> Void) {
        loaded = done
    }
}
func photo(_ name: String) throws -> DeviceFiles.Source {
    let url = scratch.appendingPathComponent(name)
    try bytes.write(to: url)
    return .init(url: url, name: name, ownCopy: true)
}
func cancelled(_ s: OutgoingFiles?) -> Bool {
    if case .stopped(let reason, _, false, _)? = s?.phase { return reason == FileReason.cancelled.rawValue }
    return false
}

precondition(link.hold(a))
let registered = DispatchSemaphore(value: 0)
let resume = DispatchSemaphore(value: 0)
files.onSnapshot = { snapshot in
    outgoing = snapshot
    DispatchQueue.main.async { client.fileSnapshot(snapshot) }
    if snapshot.phase == .preparing {
        registered.signal()
        precondition(resume.wait(timeout: .now() + 5) == .success)
    }
}
FilePickers.send([PHPickerResult()], client: client)
let pickerA = client.fileOut!.serial
let copyA = try photo("photo-A.jpg")
let beforePicker = controls.count
FilePickers.loaded!([copyA], [])
precondition(registered.wait(timeout: .now() + 5) == .success)
client.cancelFiles(serial: pickerA)
let cancelledAt = client.shown.count
resume.signal()
drainCallbacks()
check(cancelled(outgoing), "picker cancel missed registration on the file queue")
check(outgoing?.serial == pickerA && pickerA < 0, "picker identity changed on the queue")
check(cancelled(client.fileOut) && client.fileOut?.serial == pickerA, "picker cancellation was replaced")
check(client.shown.dropFirst(cancelledAt).allSatisfy(\.isOver), "late preparation redisplayed after cancellation")
check(!FileManager.default.fileExists(atPath: copyA.url.path), "cancelled queue copy not released")
check(controls.count == beforePicker, "cancelled before sizing but still offered")

// A late provider and A's delayed drop/cancel cannot dismiss a later pick.
files.onSnapshot = { snapshot in
    outgoing = snapshot
    DispatchQueue.main.async { client.fileSnapshot(snapshot) }
}
FilePickers.send([PHPickerResult()], client: client)
let pickerB = client.fileOut!.serial
let late = FilePickers.loaded!
client.cancelFiles(serial: pickerB)
FilePickers.send([PHPickerResult()], client: client)
let pickerC = client.fileOut!.serial
let copyB = try photo("photo-B.jpg")
late([copyB], [])
client.filesDropped(serial: pickerB)
client.cancelFiles(serial: pickerB)
drainCallbacks()
check(!FileManager.default.fileExists(atPath: copyB.url.path), "late provider leaked its copy")
check(pickerB != pickerC && client.fileOut?.serial == pickerC && client.fileOut?.phase == .preparing,
      "old drop or cancel dismissed the next picker")
check(controls.count == beforePicker, "cancelled provider registered a new send")

// The queue already has an outgoing offer, but the main thread still shows preparation.
// Cancel from that exact chip before delivering its offering snapshot.
let copyC = try photo("photo-C.jpg")
var delayedOffer: OutgoingFiles?
files.onSnapshot = { snapshot in
    outgoing = snapshot
    if snapshot.phase == .offering { delayedOffer = snapshot }
    else { DispatchQueue.main.async { client.fileSnapshot(snapshot) } }
}
FilePickers.loaded!([copyC], [])
func waitForOffer() {
    let deadline = Date(timeIntervalSinceNow: 5)
    while files.queue.sync(execute: { outgoing?.phase != .offering }) && Date() < deadline {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
    }
    drain()
    check(outgoing?.phase == .offering, "picker never reached the offer")
}
waitForOffer()
check(delayedOffer?.serial == pickerC && client.fileOut?.phase == .preparing, "handoff changed picker identity")
files.cancel(serial: pickerB)
drain()
check(outgoing?.phase == .offering, "old cancel stopped a replacement in the queue")
client.cancelFiles(serial: pickerC)
client.fileSnapshot(delayedOffer!)
drainCallbacks()
check(cancelled(outgoing) && outgoing?.serial == pickerC, "picker cancel missed the outgoing offer")
check(cancelled(client.fileOut) && client.fileOut?.serial == pickerC, "late offer replaced cancellation")
check(controls.last?.knownOp == .cancel && controls.last?.transfer == controls.last(where: { $0.knownOp == .offer })?.transfer,
      "cancel did not target the offered transfer")
check(!FileManager.default.fileExists(atPath: copyC.url.path), "outgoing copy leaked")

// A connection change while loading invalidates the picker, even without a disconnect callback.
FilePickers.send([PHPickerResult()], client: client)
let copyD = try photo("photo-D.jpg")
let sentBeforeMove = controls.count
check(link.adopt(b)?.held == 0, "picker controls leaked after adoption")
precondition(link.hold(b))
FilePickers.loaded!([copyD], [])
drainCallbacks()
check(client.fileOut == nil && controls.count == sentBeforeMove, "photo crossed to a different connection")
check(!FileManager.default.fileExists(atPath: copyD.url.path), "stale connection retained its copy")

// A provider failure ends the same serial. A normal photo offer keeps its serial,
// blocks competing sends, and still reports a lost connection after handoff.
FilePickers.send([PHPickerResult()], client: client)
let failureSerial = client.fileOut!.serial
FilePickers.loaded!([], ["missing.jpg"])
check(client.fileOut?.serial == failureSerial && client.fileOut?.isOver == true, "failed pick lost its identity")
files.onSnapshot = { snapshot in
    outgoing = snapshot
    DispatchQueue.main.async { client.fileSnapshot(snapshot) }
}
FilePickers.send([PHPickerResult()], client: client)
let lastPicker = client.fileOut!.serial
let finalCopy = try photo("photo-E.jpg")
FilePickers.loaded!([finalCopy], [])
waitForOffer()
drainCallbacks()
check(client.fileOut?.phase == .offering && client.fileOut?.serial == lastPicker, "normal picker did not offer")
check(client.filesOffering == .busy, "active picker let another send through")
client.filesSessionEnded()
drainCallbacks()
if case .stopped(let reason, _, false, _)? = client.fileOut?.phase {
    check(reason == FileReason.lost.rawValue && client.fileOut?.serial == lastPicker, "wrong session end")
} else { check(false, "active pick disappeared instead of reporting the lost session") }
check(!FileManager.default.fileExists(atPath: finalCopy.url.path), "session end retained the photo copy")

print("PASS \(checks) file transfer checks")
