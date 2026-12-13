import Foundation
import Network
import StreamProtocol

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    guard condition() else { print("FAIL \(name)"); exit(1) }
    checks += 1
    print("PASS \(name)")
}
func inputs(_ peer: NWConnection) -> [SourceInput] {
    peer.sent.filter { $0.first == StreamMessageKind.input.rawValue }.compactMap {
        Wire.decode(SourceInput.self, from: Data($0.dropFirst(StreamMessage.headerLength)))
    }
}
func makeEpoch(_ generation: String, source: StreamSource = .desktop) -> VideoEpoch {
    VideoEpoch(generation: generation, source: source,
               geometry: .init(x: 0, y: 0, width: 800, height: 600), width: 800, height: 600)
}
func catalog(_ epoch: VideoEpoch) -> WindowList {
    WindowList(macName: "검사 Mac", windows: [], active: epoch.source, inputGeneration: epoch.generation,
               presentationInput: 1, videoEpoch: epoch)
}
let layer = NSObject()
func present(_ client: StreamClient, _ peer: NWConnection, _ epoch: VideoEpoch) {
    client.catalog(catalog(epoch), peer: peer)
    client.ready(VisionPresentation.Ticket(epoch: epoch, peer: ObjectIdentifier(peer), layer: ObjectIdentifier(layer)))
}
func drainMain() {
    var done = false
    DispatchQueue.main.async { done = true }
    while !done { _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.001)) }
}
let client = StreamClient(), peer = NWConnection()
client.connection = peer
client.sendInput(.text("표시 전 입력"))
client.queue.sync {}
check(peer.sent.isEmpty, "현재 프레임 실제 표시 전 iOS 입력 거부")

let epoch = makeEpoch("A")
client.catalog(catalog(epoch), peer: peer)
client.sendInput(.pointer(.leftDown, x: 0.3, y: 0.4)); client.queue.sync {}
check(peer.sent.isEmpty, "catalog만 수신하고 아직 표시하지 않은 클릭 거부")
present(client, peer, epoch)
client.sendInput(.text("현재 표시된 화면"))
client.queue.sync {}
let payload = peer.sent.last.map { Data($0.dropFirst(StreamMessage.headerLength)) }
let received = payload.flatMap { Wire.decode(SourceInput.self, from: $0) }
check(received?.generation == "A" && received?.videoEpoch == epoch.id, "iOS 입력이 표시 epoch와 generation을 함께 전송")

for event in [InputEvent.pointer(.move, x: 0.1, y: 0.2), .pointer(.leftDown, x: 0.1, y: 0.2),
              .pointer(.leftUp, x: 0.1, y: 0.2), .key(hidUsage: 4, down: true, modifiers: 0),
              .key(hidUsage: 4, down: false, modifiers: 0), .text("한글👩‍💻") ] {
    let count = inputs(peer).count
    client.sendInput(event); client.flush()
    check(inputs(peer).count == count + 1 && inputs(peer).last?.event == event
          && inputs(peer).last?.videoEpoch == epoch.id && inputs(peer).last?.generation == "A",
          "이동·클릭·하드웨어 키·조합 문자가 같은 표시 snapshot 사용 \(event)")
}
let held = InputEvent.pointer(.leftDown, x: 0.3, y: 0.4)
client.sendInput(held); client.queue.sync {}
let beforeSwitch = inputs(peer).count
let second = makeEpoch("B", source: .window(42))
client.catalog(catalog(second), peer: peer); client.queue.sync {}
check(inputs(peer).count == beforeSwitch + 1 && inputs(peer).last?.event == .pointer(.leftUp, x: 0.3, y: 0.4)
      && inputs(peer).last?.videoEpoch == epoch.id && inputs(peer).last?.generation == "A", "실제 전송 down만 원래 epoch로 해제")
client.ready(VisionPresentation.Ticket(epoch: epoch, peer: ObjectIdentifier(peer), layer: ObjectIdentifier(layer)))
client.sendInput(.text("옛 표시 콜백")); client.queue.sync {}
check(inputs(peer).count == beforeSwitch + 1, "소스 교체 뒤 이전 표시 티켓이 입력을 다시 열지 못함")
present(client, peer, second)
let beforeLateUp = inputs(peer).count
client.sendInput(.pointer(.leftUp, x: 0.3, y: 0.4))
client.sendInput(.key(hidUsage: 4, down: false, modifiers: 0)); client.queue.sync {}
check(inputs(peer).count == beforeLateUp, "소스 교체 뒤 늦은 UIKit 종료가 새 binding의 up으로 유출되지 않음")

_ = client.link.hold(peer)
client.sendInput(.key(hidUsage: 5, down: true, modifiers: 0))
client.sendInput(.key(hidUsage: 5, down: false, modifiers: 0)); client.queue.sync {}
check(inputs(peer).count == beforeLateUp, "대기 down과 up은 전송 전 debt를 만들지 않음")
_ = client.link.unhold(peer)
check(Array(inputs(peer).suffix(2)).map(\.event) == [.key(hidUsage: 5, down: true, modifiers: 0), .key(hidUsage: 5, down: false, modifiers: 0)],
      "deferred flush는 down 뒤 debt를 만들고 대응 up을 허용")
let beforeUnsent = inputs(peer).count
_ = client.link.hold(peer)
client.sendInput(held); client.sendInput(.text("취소할 조합 문자")); client.queue.sync {}
client.cancel(); client.queue.sync {}; _ = client.link.unhold(peer)
check(inputs(peer).count == beforeUnsent, "전송되지 않은 queued down·문자는 취소되며 가짜 up을 생성하지 않음")

present(client, peer, second)
client.coalesceNextMove()
client.sendInput(.pointer(.move, x: 0.9, y: 0.8)); client.queue.sync {}
check(inputs(peer).count == beforeUnsent, "기존 이동 coalescer에 snapshot이 대기")
client.cancel(); client.flush()
check(inputs(peer).count == beforeUnsent, "표시 취소는 coalesced 이동도 폐기")

present(client, peer, second)
let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
client.queue.async { entered.signal(); resume.wait() }
entered.wait()
client.sendInput(.text("큐의 옛 문자"))
client.sendInput(held)
client.cancel()
resume.signal(); client.queue.sync {}
check(inputs(peer).count == beforeUnsent, "network queue 대기 문자와 클릭은 취소 뒤 재인코딩·전송되지 않음")

present(client, peer, second)
client.sendInput(.key(hidUsage: 6, down: true, modifiers: 0)); client.queue.sync {}
let replacement = NWConnection(), oldCount = inputs(peer).count
client.connection = replacement; client.queue.sync {}
check(inputs(peer).count == oldCount + 1 && inputs(peer).last?.event == .key(hidUsage: 6, down: false, modifiers: 0)
      && inputs(peer).last?.videoEpoch == second.id, "연결 교체는 old peer의 전송 down만 old binding으로 해제")
check(replacement.sent.isEmpty, "연결 교체가 새 peer로 up을 보내지 않음")
let third = makeEpoch("C")
present(client, replacement, third)
client.sendInput(.key(hidUsage: 6, down: false, modifiers: 0))
client.sendInput(.pointer(.leftUp, x: 0.1, y: 0.2)); client.queue.sync {}
check(replacement.sent.isEmpty, "이전 기기 제스처의 늦은 up은 새 peer에서도 거부")

_ = client.link.hold(replacement)
client.sendInput(.text("전경 이탈 전 문자")); client.queue.sync {}
client.cancel(); client.appInForeground = false
_ = client.link.unhold(replacement)
client.sendInput(.text("백그라운드 문자")); client.queue.sync {}
check(replacement.sent.isEmpty, "전경 이탈이 대기 문자와 후속 입력을 차단")
client.appInForeground = true
present(client, replacement, third)
client.sendInput(.text("새 전경 표시")); client.queue.sync {}
check(inputs(replacement).last?.videoEpoch == third.id, "새 전경의 표시 확인 뒤 정상 입력 복구")

var missing = catalog(third); missing.videoEpoch = nil
client.catalog(missing, peer: replacement)
client.sendInput(.text("epoch 유실")); client.queue.sync {}
check(inputs(replacement).count == 1 && client.visionInputBinding == .awaitingPresentation(nil), "modern epoch 유실은 fail closed")
let legacy = WindowList(macName: "구형", windows: [], active: .desktop, inputGeneration: "legacy")
client.catalog(legacy, peer: replacement)
client.sendInput(.text("downgrade")); client.queue.sync {}
check(inputs(replacement).count == 1 && client.visionInputBinding == .awaitingPresentation(nil), "modern 확인 뒤 legacy 메타데이터로 fail open하지 않음")
let oldPeer = NWConnection()
client.connection = oldPeer
client.catalog(legacy, peer: oldPeer)
client.sendInput(.text("구형 generation 계약")); client.queue.sync {}
check(inputs(oldPeer).last?.generation == "legacy" && inputs(oldPeer).last?.videoEpoch == nil, "새 구형 host는 기존 generation 계약 유지")
let rawPeer = NWConnection()
client.connection = rawPeer
client.catalog(WindowList(macName: "더 오래된 host", windows: [], active: .desktop), peer: rawPeer)
client.sendInput(.text("원시 입력")); client.queue.sync {}
check(Wire.decode(InputEvent.self, from: Data(rawPeer.sent.last!.dropFirst(StreamMessage.headerLength))) == .text("원시 입력"), "확인된 구형 host의 raw legacy 정책 유지")

let current = NWConnection()
let previousPermit = client.visionInputPermit!
let replaced = DispatchSemaphore(value: 0)
client.queue.async { client.connection = current; replaced.signal() }
replaced.wait()
check(!client.link.send(Data([8, 1]), onlyOn: current, permit: previousPermit), "network queue 연결 교체 즉시 이전 permit 차단")
drainMain()
check(client.visionInputBinding == .awaitingCatalog && client.displayView.mainOnly, "network queue 교체의 UIKit 무효화는 main에서만 실행")
let transient = NWConnection(), latest = NWConnection()
client.queue.async { client.connection = transient; client.connection = latest; replaced.signal() }
replaced.wait()
drainMain()
check(client.displayView.peer == nil && client.connection === latest, "지연된 이전 peer 무효화는 최신 연결 상태를 덮지 않음")
func overlay(_ client: StreamClient) -> InputOverlayView {
    let view = InputOverlayView()
    view.send = { client.sendInput($0) }
    view.captureInputSender = { client.captureInputSender() }
    return view
}
let producerClient = StreamClient(), firstPeer = NWConnection(), nextPeer = NWConnection()
producerClient.connection = firstPeer
present(producerClient, firstPeer, makeEpoch("producer-A"))
let pointerView = overlay(producerClient), oldTouch = UITouch(), newTouch = UITouch()
do {
    let senderView = InputOverlayView(), reusedPan = UIPanGestureRecognizer()
    var delivered: [Int] = []
    senderView.captureInputSender = { { _ in delivered.append(1) } }
    let interrupted = senderView.sender(for: reusedPan)
    senderView.inputGeneration += 1
    senderView.captureInputSender = { { _ in delivered.append(2) } }
    let scroll = InputEvent.scroll(x: 0.5, y: 0.5, dx: 0, dy: 1)
    interrupted(scroll)
    senderView.sender(for: reusedPan, startsNewGesture: true)(scroll)
    senderView.sender(for: reusedPan)(scroll)
    check(delivered == [2, 2], "앱 전환 중 종료되지 않은 간접 제스처는 이전 permit을 재활용하지 않음")
}
pointerView.touchesBegan([oldTouch], with: nil); producerClient.flush()
check(inputs(firstPeer).last?.event == .pointer(.leftDown, x: 0.2, y: 0.3), "실제 Pencil producer가 첫 scope의 down 생성")
producerClient.connection = nextPeer
present(producerClient, nextPeer, makeEpoch("producer-B"))
let beforeBlockedReplacement = inputs(nextPeer).count
pointerView.touchesBegan([newTouch], with: nil); producerClient.flush()
check(inputs(nextPeer).count == beforeBlockedReplacement, "같은 overlay는 epoch 교체 뒤에도 기존 물리 owner 종료 전 새 touch 거부")
// A replacement overlay may start a new producer while UIKit finishes the old view's touch.
let replacementPointerView = overlay(producerClient)
replacementPointerView.touchesBegan([newTouch], with: nil); producerClient.flush()
let beforeOldTouchEnd = inputs(nextPeer).count
pointerView.touchesEnded([oldTouch], with: nil); producerClient.flush()
check(inputs(nextPeer).count == beforeOldTouchEnd, "P2 실제 Pencil 옛 종료가 새 down 뒤 새 드래그를 해제하지 않음")
replacementPointerView.touchesEnded([newTouch], with: nil); producerClient.flush()
check(inputs(nextPeer).count == beforeOldTouchEnd + 1 && inputs(nextPeer).last?.event == .pointer(.leftUp, x: 0.2, y: 0.3), "새 Pencil producer의 종료만 새 드래그를 해제")
let afterReplacementEnd = inputs(nextPeer).count
pointerView.touchesEnded([newTouch], with: nil); producerClient.flush()
check(inputs(nextPeer).count == afterReplacementEnd, "같은 overlay가 거부했던 새 touch의 늦은 종료도 가짜 up 없음")

let keyView = overlay(producerClient), oldPress = UIPress(), newPress = UIPress()
_ = keyView.forward([oldPress], down: true); producerClient.queue.sync {}
present(producerClient, nextPeer, makeEpoch("producer-C"))
_ = keyView.forward([newPress], down: true); producerClient.queue.sync {}
let beforeOldKeyEnd = inputs(nextPeer).count
_ = keyView.forward([oldPress], down: false); producerClient.queue.sync {}
check(inputs(nextPeer).count == beforeOldKeyEnd, "P2 실제 hardware key 옛 종료가 같은 usage의 새 down을 해제하지 않음")
_ = keyView.forward([newPress], down: false); producerClient.queue.sync {}
check(inputs(nextPeer).count == beforeOldKeyEnd + 1 && inputs(nextPeer).last?.event == .key(hidUsage: 0x50, down: false, modifiers: 0), "옛 key 종료가 새 UIPress 소유권도 지우지 않음")

let oldFinger = overlay(producerClient), oldLong = UILongPressGestureRecognizer(), finger = UITouch()
_ = oldFinger.gestureRecognizer(oldLong, shouldReceive: finger)
oldLong.state = .began; oldFinger.handleLongPress(oldLong); producerClient.flush()
present(producerClient, nextPeer, makeEpoch("producer-D"))
let newFinger = overlay(producerClient), newLong = UILongPressGestureRecognizer()
_ = newFinger.gestureRecognizer(newLong, shouldReceive: finger)
newLong.state = .began; newFinger.handleLongPress(newLong); producerClient.flush()
let beforeOldLongEnd = inputs(nextPeer).count
oldLong.state = .ended; oldFinger.handleLongPress(oldLong); producerClient.flush()
check(inputs(nextPeer).count == beforeOldLongEnd, "P2 실제 손가락 인식기 옛 종료가 새 down을 해제하지 않음")
newLong.state = .ended; newFinger.handleLongPress(newLong); producerClient.flush()
check(inputs(nextPeer).count == beforeOldLongEnd + 1, "새 손가락 인식기는 자기 scope로 정상 종료")

let oldPad = TrackpadSurface(), oldPadLong = UILongPressGestureRecognizer()
oldPad.send = producerClient.captureInputSender()
oldPadLong.state = .began; oldPad.handleLongPress(oldPadLong); producerClient.flush()
present(producerClient, nextPeer, makeEpoch("producer-E"))
let newPad = TrackpadSurface(), newPadLong = UILongPressGestureRecognizer()
newPad.send = producerClient.captureInputSender()
newPadLong.state = .began; newPad.handleLongPress(newPadLong); producerClient.flush()
let beforeOldPadEnd = inputs(nextPeer).count
oldPadLong.state = .ended; oldPad.handleLongPress(oldPadLong); producerClient.flush()
check(inputs(nextPeer).count == beforeOldPadEnd, "P2 실제 trackpad 옛 producer 종료가 새 드래그를 해제하지 않음")
newPadLong.state = .ended; newPad.handleLongPress(newPadLong); producerClient.flush()
check(inputs(nextPeer).count == beforeOldPadEnd + 1, "새 trackpad producer의 종료는 정상 전송")
func padAdapter(_ client: StreamClient) -> TrackpadView {
    TrackpadView(send: { client.sendInput($0) }, setPointer: { _ in }, feed: { (nil, 0) },
                 onFingers: { _ in }, latched: [], onModifiersConsumed: {},
                 captureInputSender: { client.captureInputSender() })
}
let coastClient = StreamClient(), coastPeer = NWConnection(), afterCoastPeer = NWConnection()
coastClient.connection = coastPeer
present(coastClient, coastPeer, makeEpoch("coast-A"))
let firstPadAdapter = padAdapter(coastClient)
let reusedPad = firstPadAdapter.makeUIView(context: ())
firstPadAdapter.updateUIView(reusedPad, context: ())
reusedPad.beginScroll(); reusedPad.endScroll(momentumVelocity: CGPoint(x: 30, y: 40)); coastClient.flush()
coastClient.connection = afterCoastPeer
present(coastClient, afterCoastPeer, makeEpoch("coast-B"))
padAdapter(coastClient).updateUIView(reusedPad, context: ())
let beforeOldCoast = inputs(afterCoastPeer).count
reusedPad.momentum.step(); coastClient.flush()
check(inputs(afterCoastPeer).count == beforeOldCoast, "실제 updateUIView 이후 옛 trackpad coast step이 새 epoch로 유출되지 않음")
reusedPad.momentum.stop(); coastClient.flush()
check(inputs(afterCoastPeer).count == beforeOldCoast, "옛 trackpad momentum 종료도 시작 scope에 묶임")
reusedPad.beginScroll(); reusedPad.endScroll(momentumVelocity: CGPoint(x: 30, y: 40)); coastClient.flush()
let beforeNewCoast = inputs(afterCoastPeer).count
reusedPad.momentum.step(); coastClient.flush()
check(inputs(afterCoastPeer).count == beforeNewCoast + 1 && inputs(afterCoastPeer).last?.generation == "coast-B", "재사용 trackpad의 새 flick은 현재 scope로 정상 전송")
reusedPad.momentum.stop(); coastClient.flush()
let reusedOldLong = UILongPressGestureRecognizer(), reusedNewLong = UILongPressGestureRecognizer()
reusedOldLong.state = .began; reusedPad.handleLongPress(reusedOldLong); coastClient.flush()
present(coastClient, afterCoastPeer, makeEpoch("coast-C"))
padAdapter(coastClient).updateUIView(reusedPad, context: ())
reusedNewLong.state = .began; reusedPad.handleLongPress(reusedNewLong); coastClient.flush()
let beforeReusedOldUp = inputs(afterCoastPeer).count
reusedOldLong.state = .ended; reusedPad.handleLongPress(reusedOldLong); coastClient.flush()
check(inputs(afterCoastPeer).count == beforeReusedOldUp, "실제 updateUIView 이후 옛 drag 종료가 새 drag를 해제하지 않음")
reusedNewLong.state = .ended; reusedPad.handleLongPress(reusedNewLong); coastClient.flush()
check(inputs(afterCoastPeer).count == beforeReusedOldUp + 1, "재사용 trackpad의 새 drag 종료 소유권 보존")

let ownerClient = StreamClient(), ownerPeer = NWConnection()
ownerClient.connection = ownerPeer
present(ownerClient, ownerPeer, makeEpoch("pointer-owner"))
let ownerView = overlay(ownerClient), pencilOwner = UITouch(), ignoredPointer = UITouch()
ignoredPointer.type = .indirectPointer
ownerView.touchesBegan([pencilOwner], with: nil); ownerClient.flush()
let afterOwnerDown = inputs(ownerPeer).count
check(inputs(ownerPeer).last?.event == .pointer(.leftDown, x: 0.2, y: 0.3), "동일 epoch의 첫 물리 포인터가 버튼 소유")
ownerView.touchesBegan([ignoredPointer], with: nil); ownerClient.flush()
check(inputs(ownerPeer).count == afterOwnerDown, "동일 epoch의 두 번째 물리 포인터 down과 선행 move 모두 거부")
ignoredPointer.point = CGPoint(x: 70, y: 80)
ownerView.touchesMoved([ignoredPointer], with: nil)
ownerView.touchesEnded([ignoredPointer], with: nil); ownerClient.flush()
check(inputs(ownerPeer).count == afterOwnerDown, "거부한 물리 포인터의 move와 up은 전송·debt 없음")
pencilOwner.point = CGPoint(x: 40, y: 50)
ownerView.touchesMoved([ignoredPointer, pencilOwner], with: nil); ownerClient.flush()
check(inputs(ownerPeer).count == afterOwnerDown + 1 && inputs(ownerPeer).last?.event == .pointer(.move, x: 0.4, y: 0.5), "혼합 touch 집합에서도 현재 owner만 이동")
ownerView.touchesEnded([ignoredPointer, pencilOwner], with: nil); ownerClient.flush()
let afterOwnerEnd = inputs(ownerPeer).count
check(afterOwnerEnd == afterOwnerDown + 2 && inputs(ownerPeer).last?.event == .pointer(.leftUp, x: 0.4, y: 0.5), "물리 포인터 owner의 종료는 자기 down만 한 번 해제")
ownerView.touchesMoved([ignoredPointer], with: nil)
ownerView.touchesCancelled([ignoredPointer], with: nil); ownerClient.flush()
check(inputs(ownerPeer).count == afterOwnerEnd, "owner 종료 뒤 거부한 touch를 승격하거나 가짜 up을 보내지 않음")
let nextPointerOwner = UITouch(), ignoredPencil = UITouch()
nextPointerOwner.type = .indirectPointer
ownerView.touchesBegan([nextPointerOwner], with: nil); ownerClient.flush()
check(inputs(ownerPeer).count == afterOwnerEnd + 2, "owner 종료 뒤 새 touch만 다음 버튼 소유 허용")
let beforeIgnoredPencil = inputs(ownerPeer).count
let secondaryClick = UIEvent(); secondaryClick.buttonMask = .secondary
ownerView.touchesBegan([ignoredPencil], with: secondaryClick)
ownerView.touchesCancelled([ignoredPencil], with: nil); ownerClient.flush()
check(inputs(ownerPeer).count == beforeIgnoredPencil, "간접 포인터 소유 중 Pencil의 down과 cancel도 거부")
ownerView.touchesEnded([pencilOwner], with: nil); ownerClient.flush()
check(inputs(ownerPeer).count == beforeIgnoredPencil, "이전 owner의 중복 종료가 다음 owner를 해제하지 않음")
ownerView.touchesCancelled([nextPointerOwner], with: nil); ownerClient.flush()
check(inputs(ownerPeer).count == beforeIgnoredPencil + 1 && inputs(ownerPeer).last?.event == .pointer(.leftUp, x: 0.2, y: 0.3), "owner cancel은 자기 버튼만 한 번 해제")
let secondaryOwner = UITouch(); secondaryOwner.type = .indirectPointer
ownerView.touchesBegan([secondaryOwner], with: secondaryClick); ownerClient.flush()
check(inputs(ownerPeer).last?.event == .pointer(.rightDown, x: 0.2, y: 0.3), "cancel 뒤 새 포인터의 secondary 버튼도 허용")
ownerView.touchesCancelled([secondaryOwner], with: nil); ownerClient.flush()
check(inputs(ownerPeer).last?.event == .pointer(.rightUp, x: 0.2, y: 0.3), "secondary owner cancel은 대응 rightUp으로 종료")
let trackpadClient = StreamClient(), trackpadPeer = NWConnection()
trackpadClient.connection = trackpadPeer
present(trackpadClient, trackpadPeer, makeEpoch("trackpad-drag-end"))
let trackpadView = overlay(trackpadClient), firstClick = UITouch(), lastClick = UITouch()
firstClick.type = .indirectPointer
lastClick.type = .indirectPointer
trackpadView.touchesBegan([firstClick], with: nil)
trackpadView.touchesEnded([firstClick], with: nil)
trackpadClient.flush()
check(Array(inputs(trackpadPeer).suffix(2)).map(\.event) == [
    .pointer(.leftDown, x: 0.2, y: 0.3), .pointer(.leftUp, x: 0.2, y: 0.3)
], "트랙패드 정지 클릭은 같은 위치의 down/up")
trackpadView.touchesBegan([lastClick], with: nil)
lastClick.point = CGPoint(x: 64, y: 72)
trackpadView.touchesEnded([lastClick], with: nil)
trackpadClient.flush()
check(Array(inputs(trackpadPeer).suffix(3)).map(\.event) == [
    .pointer(.leftDown, x: 0.2, y: 0.3), .pointer(.move, x: 0.64, y: 0.72), .pointer(.leftUp, x: 0.64, y: 0.72)
], "트랙패드 두 번째 누름의 종료 위치는 release 전에 drag로 전송")

let auxiliary = StreamClient(), auxiliaryPeer = NWConnection()
auxiliary.isSecondaryScene = true
auxiliary.connection = auxiliaryPeer
auxiliary.setSecondarySceneForeground(true)
let auxiliaryEpoch = makeEpoch("aux-display")
present(auxiliary, auxiliaryPeer, auxiliaryEpoch)
let deniedAuxInput = auxiliary.captureInputSender()
deniedAuxInput(.text("대상 확정 전")); auxiliary.flush()
check(inputs(auxiliaryPeer).isEmpty, "보조 창 화면 대상 확정 전 입력 차단")
auxiliary.secondaryPhysicalInputReady = true
deniedAuxInput(.text("확정 전 잡힌 이전 입력")); auxiliary.flush()
check(inputs(auxiliaryPeer).isEmpty, "이전 비허용 입력 closure가 확정 뒤에도 재사용되지 않음")
let allowedAuxInput = auxiliary.captureInputSender()
allowedAuxInput(.text("확정된 보조 물리 화면")); auxiliary.flush()
check(inputs(auxiliaryPeer).count == 1 && inputs(auxiliaryPeer).last?.videoEpoch == auxiliaryEpoch.id,
      "보조 창은 자기 영상 세대의 입력만 전송")
auxiliary.secondaryPhysicalInputReady = false
allowedAuxInput(.text("보조 창 폐기 후")); auxiliary.flush()
check(inputs(auxiliaryPeer).count == 1, "보조 창 대상 폐기 뒤 이미 캡처한 입력도 차단")
// A secondary scene can deactivate while the primary and the app remain foreground.
let sceneClient = StreamClient(), scenePeer = NWConnection()
sceneClient.isSecondaryScene = true
sceneClient.secondaryPhysicalInputReady = true
sceneClient.connection = scenePeer
sceneClient.displayView.onRevoke = { [weak sceneClient] in sceneClient?.ready(nil) }
sceneClient.setSecondarySceneForeground(true)
let sceneEpoch = makeEpoch("secondary-scene")
present(sceneClient, scenePeer, sceneEpoch)
let capturedBeforeInactive = sceneClient.captureInputSender()
sceneClient.sendInput(.pointer(.leftDown, x: 0.4, y: 0.5)); sceneClient.flush()
let sentDown = inputs(scenePeer).count
_ = sceneClient.link.hold(scenePeer)
sceneClient.sendInput(.key(hidUsage: 5, down: true, modifiers: 0)); sceneClient.flush()
check(inputs(scenePeer).count == sentDown, "비활성 전 queued key는 아직 실제 down이 아님")
sceneClient.setSecondarySceneForeground(false)
sceneClient.flush(); _ = sceneClient.link.unhold(scenePeer)
check(inputs(scenePeer).count == sentDown + 1 && inputs(scenePeer).last?.event == .pointer(.leftUp, x: 0.4, y: 0.5)
      && inputs(scenePeer).last?.videoEpoch == sceneEpoch.id, "보조 비활성은 실제 전송 down만 기존 epoch로 해제")
check(sceneClient.visionInputPermit == nil && !sceneClient.displayView.foreground, "보조 비활성은 permit과 native presentation을 닫음")
let inactiveCount = inputs(scenePeer).count
sceneClient.setAppPresentationForeground(true)
check(!sceneClient.displayView.foreground && sceneClient.visionInputPermit == nil, "주 창 또는 app 활성 알림만으로 보조를 열지 않음")
sceneClient.ready(VisionPresentation.Ticket(epoch: sceneEpoch, peer: ObjectIdentifier(scenePeer), layer: ObjectIdentifier(layer)))
capturedBeforeInactive(.text("비활성 뒤 옛 입력")); sceneClient.flush()
check(inputs(scenePeer).count == inactiveCount && sceneClient.visionInputPermit == nil, "늦은 presentation과 캡처 입력은 비활성 중 거부")
sceneClient.setSecondarySceneForeground(true)
check(sceneClient.displayView.foreground && sceneClient.visionInputPermit == nil, "자기 scene 활성만으로는 표시 proof 없이 입력을 열지 않음")
sceneClient.ready(VisionPresentation.Ticket(epoch: sceneEpoch, peer: ObjectIdentifier(scenePeer), layer: ObjectIdentifier(layer)))
capturedBeforeInactive(.text("재개 뒤 옛 입력")); sceneClient.flush()
check(inputs(scenePeer).count == inactiveCount, "재개 뒤에도 이전 token으로 잡힌 입력 거부")
sceneClient.sendInput(.text("실제 표시 확인 뒤 새 입력")); sceneClient.flush()
check(inputs(scenePeer).count == inactiveCount + 1, "동일 영상 epoch의 새 presentation 확인 뒤 입력 재개")
let primaryScene = StreamClient(), primaryScenePeer = NWConnection()
primaryScene.connection = primaryScenePeer
present(primaryScene, primaryScenePeer, makeEpoch("primary-scene"))
primaryScene.setSecondarySceneForeground(false)
primaryScene.sendInput(.text("주 창 유지")); primaryScene.flush()
check(inputs(primaryScenePeer).count == 1 && primaryScene.displayView.foreground, "보조 경계 함수는 주 창 입력과 presentation을 바꾸지 않음")
// Common workspace control UI can close while another independent viewer remains.
let workspace = StreamClient(), workspacePeer = NWConnection()
workspace.workspaceWindowsManaged = true; workspace.setWorkspaceSceneForeground(true, visible: true)
workspace.connection = workspacePeer
let workspaceEpoch = makeEpoch("workspace-owner")
present(workspace, workspacePeer, workspaceEpoch)
let capturedWorkspace = workspace.captureInputSender()
workspace.sendInput(.key(hidUsage: 40, down: true, modifiers: 0)); workspace.flush()
let beforeRetire = inputs(workspacePeer).count
workspace.setAppPresentationForeground(false, visible: true)
workspace.setWorkspaceSceneForeground(false, visible: true); workspace.flush()
check(workspace.connection === workspacePeer && workspace.displayView.visible, "시스템 창 전환 중 같은 연결과 그림 유지")
check(workspace.visionInputPermit == nil && !workspace.displayView.foreground, "그림이 보이는 비활성 창의 입력 permit은 폐기")
workspace.setAppPresentationForeground(true)
check(workspace.displayView.visible && !workspace.displayView.foreground, "앱 활성만으로 비활성 창 입력을 재개하지 않음")
workspace.setAppPresentationForeground(false)
check(!workspace.displayView.visible && workspace.connection === workspacePeer, "실제 배경에서는 영상만 덮고 기존 연결 유지")
workspace.retireWorkspacePresentation(); workspace.flush()
check(workspace.connection === workspacePeer && workspace.disconnectCalls == 0, "공유 제어 UI 비활성은 owner 전송 연결을 종료하지 않음")
check(workspace.visionInputPermit == nil && !workspace.displayView.visible, "닫힌 owner UI는 입력 permit과 native presentation을 철회")
workspace.setAppPresentationForeground(true)
check(!workspace.displayView.foreground, "다른 창이나 app 활성 알림은 닫힌 owner 입력을 재개하지 않음")
capturedWorkspace(.text("closed owner stale input")); workspace.flush()
check(inputs(workspacePeer).count == beforeRetire + 1, "닫힌 owner의 실제 down 해제만 전송되고 캡처 입력은 폐기")
workspace.setWorkspaceSceneForeground(true, visible: true)
check(workspace.displayView.foreground && workspace.visionInputPermit == nil, "같은 UI 재부착도 새 presentation proof 전까지 입력 대기")
workspace.ready(VisionPresentation.Ticket(epoch: workspaceEpoch, peer: ObjectIdentifier(workspacePeer), layer: ObjectIdentifier(layer)))
workspace.sendInput(.text("reattached owner")); workspace.flush()
check(inputs(workspacePeer).count == beforeRetire + 2, "재부착한 own epoch proof 뒤에만 새 입력 전송")
let busy = StreamClient(); busy.isSecondaryScene = true
let retry = DispatchWorkItem {}; busy.reconnectCheck = retry
check(busy.stopWorkspaceCapacityRetry(reason: Goodbye.busy), "추가 창의 initial busy는 별도 정지 경계")
check(busy.workspaceCapacityHeld && busy.reconnect == nil && busy.reconnectCheck == nil && retry.isCancelled, "busy는 자동 retry 예약과 reconnect를 제거")
check(busy.dialCancellations == 1 && busy.teardownCalls == 1, "busy는 자기 dial만 취소하고 자기 세션만 정리")
let unaffected = StreamClient()
check(!unaffected.stopWorkspaceCapacityRetry(reason: Goodbye.busy) && unaffected.reconnect != nil && unaffected.teardownCalls == 0, "기존 primary busy 정책을 변경하지 않음")
check(!busy.stopWorkspaceCapacityRetry(reason: Goodbye.quit), "일반 단절은 기존 재접속 계약을 유지")
print("iPad 입력 epoch \(checks)/\(checks)")
