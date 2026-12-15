import Foundation
import Network
import StreamProtocol

var count = 0
func check(_ ok: Bool, _ what: String) {
    precondition(ok, what)
    count += 1
}
let epoch = UUID()
let pen = PenInput(phase: "move", samples: [.init(x: 0.1, y: 0.7, p: 0.83, alt: 1, az: 0.7, t: 20)])
let flat = SourcePenInput.payload(pen, generation: "retina", videoEpoch: epoch)
let root = try JSONSerialization.jsonObject(with: flat) as! [String: Any]
check(Set(root.keys) == ["phase","samples","generation","videoEpoch"], "flat kind 45")
check(Wire.decode(PenInput.self, from: flat) == pen, "official stylus reader")
check(Wire.decode(SourcePenInput.self, from: flat) == SourcePenInput(pen: pen, generation:"retina", videoEpoch:epoch), "scoped reader")
let stock = SourcePenInput.payload(pen, generation: nil, videoEpoch: epoch)
check(Wire.decode(PenInput.self, from: stock) == pen && Wire.decode(SourcePenInput.self, from: stock) == nil, "stock fallback")
for event in [InputEvent.magnify(.began, x:0.2, y:0.7, amount:0.2), .rotate(.ended, x:0.1, y:0.8, degrees:10)] {
    let scoped = Wire.decode(SourceInput.self, from: SourceInput.payload(event, generation:"gx",videoEpoch:epoch))
    check(scoped?.videoEpoch == epoch && scoped?.generation == "gx" && scoped?.event == event,"scoped gesture")
    check(Wire.decode(InputEvent.self, from: SourceInput.payload(event,generation:nil)) == event,"original gesture")
}
let hello = Hello(sourceInput:1,presentationInput:1,audio:["aac"],offConsoleView:1,files:1,audioTransport:"ccr")
check(Wire.decode(Hello.self,from:Wire.encode(hello)) == hello, "hello")
check(Wire.decode(Hello.self,from:Data("{}".utf8))?.files == nil, "old hello")
var catalog = WindowList(macName:"Stub",windows:[],active:.desktop, gestures:1,remoteAudio:1, inputGeneration:"retina", presentationInput:1,clipboard:2, appActivation:1,displayScopedAppActivation:1,pencil:1)
catalog.pinch = 1
catalog.files = 1
catalog.moveWindowToSelectedDisplay = 1
let back = Wire.decode(WindowList.self,from:Wire.encode(catalog))!
check(back.files == 1 && back.pencil == 1 && back.pinch == 1 && back.remoteAudio == 1 && back.moveWindowToSelectedDisplay == 1,"catalog")
let viewport = Viewport(width:1024,height:700,scale:1,room:.init(width:1024,height:768),screen:.init(pixelWidth:2048,pixelHeight:1536,scale:2,phone:false),extendedDesktop:.init(width:1024,height:768),extendedDesktopIntent:.request)
let v = Wire.decode(Viewport.self,from:Wire.encode(viewport))!
check(v.screen == viewport.screen && v.room == viewport.room && v.extendedDesktopIntent == .request && v.extendedDesktop == viewport.extendedDesktop, "viewport")
let c = FileChunk.pack(id:3,name:"",total:3,offset:0,bytes:Data([1,2,3]))
check(FileChunk.unpack(c)?.bytes == Data([1,2,3]) && FileChunk.unpack(c.prefix(21)) == nil, "chunk")
let offer = FileTransfer(op:"offer",transfer:3,files:[.init(id:3,name:"test.png",size:3)])
check(Wire.decode(FileTransfer.self,from:Wire.encode(offer)) == offer, "file offer")
let picture = Clipboard(image: Data(repeating: 0x40,count:Clipboard.maxImageBytes))
check(Wire.encode(picture).count < StreamMessage.hostPayloadLimit(for:.clipboard), "large image limit")
check(StreamMessage.maxClientPayload(for:.clipboard,clipboardImages:false) == 1<<20, "non subscriber")
check(StreamMessage.hostPayloadLimit(for:.epochFrame) == 32<<20,"epoch frame")
check(StreamMessage.hostPayloadLimit(for:.activateApplication) == -1, "no reverse app launch")
check(StreamMessage.clientPayloadLimit(for:.activateApplication) == 4096,"CCR limit")
for (kind,raw) in [(StreamMessageKind.audio,33),(.fileChunk,34),(.upstreamAudio,43),(.keyframeRequest,44),(.pen,45),(.nextDisplay,47),(.fileTransfer,49),(.cursorKind,50),(.activateApplication,227)] {
    check(Int(kind.rawValue) == raw, "kind")
}
// No connection is started. Exercise release accounting with distinct peer identities.
let debt = VisionInputDebt()
let a = NWConnection(host: "127.0.0.1", port: 9, using: .tcp)
let b = NWConnection(host: "127.0.0.1", port: 9, using: .tcp)
let pinch = CapturedVisionInput(event: .magnify(.began, x: 0.4, y: 0.5, amount: 0), generation: "retina", videoEpoch: epoch)
let rotate = pinch.replacing(.rotate(.began, x: 0.5, y: 0.7, degrees: 0))
let delta = pinch.replacing(.magnify(.changed, x: 0.6, y: 0.7, amount: 0.1))
check(!debt.permits(delta, on: a), "a gesture must start first")
debt.record(pinch, on: a)
debt.record(rotate, on: a)
check(debt.permits(delta, on: a), "matching gesture")
check(!debt.permits(delta, on: b), "stale peer")
check(!debt.permits(.init(event: delta.event, generation: "gx", videoEpoch: epoch), on: a), "stale generation")
check(!debt.permits(.init(event: delta.event, generation: "retina", videoEpoch: UUID()), on: a), "stale epoch")
debt.record(delta, on: a)
check(debt.release(on: b).isEmpty, "wrong peer cannot release")
let endings = debt.release(on: a)
check(endings.count == 2 && endings.allSatisfy { $0.videoEpoch == epoch && $0.generation == "retina" }, "release on original screen")
if case .magnify(.ended, 0.6, 0.7, 0) = endings[0].event {} else { fatalError("pinch end") }
if case .rotate(.ended, 0.5, 0.7, 0) = endings[1].event {} else { fatalError("rotation end") }
check(debt.release(on: a).isEmpty && !debt.permits(delta, on: a), "balanced release")
let raw = Array(repeating: [Int16.min, Int16.max], count: 480).flatMap { $0 }
let packet = raw.withUnsafeBufferPointer { AudioPacket.pack(sampleRate: 48_000, channels: 2, samples: $0) }
let pcm = AudioPacket.unpack(packet)!
let floats = raw.map { Float($0) / 32768 }
let split = RecordedSound.stereo(samples: pcm.samples.map { Float($0) / 32768 }, rate: pcm.sampleRate, channels: pcm.channels)!
check(split.left.count == 480 && split.left.first == -1 && split.right.last == Float(Int16.max) / 32768, "stereo PCM")
check(RecordedSound.stereo(samples: Array(floats.dropLast()), rate: 48_000, channels: 2) == nil, "truncated audio")
check(RecordedSound.stereo(samples: floats, rate: 44_100, channels: 2) == nil, "unsupported recording sample rate")
check(RecordedSound.stereo(samples: floats, rate: 48_000, channels: 3) == nil, "wrong channel count")
let mono = RecordedSound.stereo(samples: [0.1, -0.3], rate: 48_000, channels: 1)
check(mono?.left == mono?.right && mono?.right == [0.1, -0.3], "decoded mono")
check(RecordedSound.stereo(samples: Array(repeating: 0.01, count: 1024), rate: 48_000, channels: 2)?.left.count == 512, "AAC-ELD")
check(RecordedSound.stereo(samples: [], rate: 48_000, channels: 1) == nil, "empty")
var movie = RecordingTimeline<Data>(withSound: true)
_ = movie.begin(.atNextKeyframe, sets: Data([1]), preroll: [], lastKeyframe: nil, seeds: [], light: 1)
_ = movie.frame(id: 1, stamp: 500, isKeyframe: true, arrival: 1)
movie.audioFormat(epoch: -1, .init(framesPerPacket: split.left.count, primingFrames: 0))
let (_, segment) = movie.audio(epoch: -1, seq: 0, index: 0, segmentStart: true, stamp: 500)
check(segment.contains(.packet(index: 0, from: 0, count: 480, fadeIn: true, hold: 240)), "first recording packet")
let (_, next) = movie.audio(epoch: -1, seq: 1, index: 0, segmentStart: false, stamp: 500.010)
check(next.first == .tail(fadeOut: false), "consecutive samples")
check(movie.audio(epoch: -1, seq: 1, index: 0, segmentStart: false, stamp: 500.010).1.isEmpty, "duplicate recording packet")
check(FilesCopy.reasonLine("busy", mac:"Mac", device:"iPad").contains("전송"), "local file error")
let workspace = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
let legacy = workspace.appendingPathComponent("canvas-relay.json")
let backup = workspace.appendingPathComponent("Library")
let marker = Data("untrusted".utf8)
try marker.write(to: legacy)
try SillDocuments.isolateLegacyRelay(in: workspace, support: backup)
check(!FileManager.default.fileExists(atPath: legacy.path), "relay is no longer in public documents")
try SillDocuments.isolateLegacyRelay(in: workspace, support: backup)
let moved = try FileManager.default.contentsOfDirectory(at: backup.appendingPathComponent("Sill/LegacyRelay"), includingPropertiesForKeys: nil)
check(moved.count == 1, "private relay kept once")
check(try Data(contentsOf: moved[0]) == marker, "preserve untrusted original")
check(RecordingPolicy.Copy.note(.writerFailed("no space"), movies:0, failure:nil, device:"iPad",mac:nil,macTakesAsks:true)?.contains("저장하지 못했습니다") == true, "pre-roll failure")
print("PASS",count)
