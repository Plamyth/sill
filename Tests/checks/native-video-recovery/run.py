#!/usr/bin/env python3
"""HEVC 복구 및 창 전환 회귀. macOS의 Python 3와 xcrun Swift를 사용한다.

실행: python3 Tests/checks/native-video-recovery/run.py ROOT OUTPUT
선택: --avfoundation (기존 ffmpeg/libx265로 합성 영상을 디코드하는 격리 검사)
결과·캐시·로그는 OUTPUT에만 쓴다. 앱·Host·기기·SDK 빌드를 실행하지 않는다.
"""
from pathlib import Path
import argparse
import subprocess, os, hashlib, json, shutil

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('ROOT', type=Path, help='검사할 저장소 루트')
parser.add_argument('OUTPUT', type=Path, help='결과·캐시·로그 출력 폴더')
parser.add_argument('--avfoundation', action='store_true', help='ffmpeg를 사용하는 AVFoundation 격리 검사도 실행')
args = parser.parse_args()
root = args.ROOT.expanduser().resolve()
out = args.OUTPUT.expanduser().resolve()
if out == root:
    parser.error('OUTPUT은 저장소 루트와 다른 폴더여야 합니다.')
inputs = {name: (root/name).read_bytes() for name in (
    'iOSClient/HEVCDisplayView.swift', 'visionOSClient/VisionPresentation.swift',
    'Sources/StreamProtocol/StreamMessage.swift')}
source_path = root/'iOSClient/HEVCDisplayView.swift'
candidate_source = inputs['iOSClient/HEVCDisplayView.swift'].decode()
source_sha = hashlib.sha256(inputs['iOSClient/HEVCDisplayView.swift']).hexdigest()
if 'private let backgroundReturnLabel' in candidate_source:
    assert 'backgroundReturnLabel.layer.zPosition = presentationShield.zPosition + 1' in candidate_source

out.mkdir(parents=True, exist_ok=True)
cache = out/'module-cache'
tmp = out/'tmp'
cache.mkdir(exist_ok=True)
tmp.mkdir(exist_ok=True)
env = os.environ.copy()
env.update(CLANG_MODULE_CACHE_PATH=str(cache), SWIFT_MODULECACHE_PATH=str(cache), TMPDIR=str(tmp))

def extract(source, start):
    a = source.index(start)
    b = source.index('{', a)
    depth, i = 1, b + 1
    while depth:
        if source[i] == '{': depth += 1
        elif source[i] == '}': depth -= 1
        i += 1
    return source[a:i]

prefix = r'''
import Foundation
import CoreGraphics
struct VideoEpoch: Equatable { let id: UUID }
struct ParameterSets {
    var tag: UInt8 = 1
    var nalUnitHeaderLength = 4
    func encoded() -> Data { Data([tag]) }
}
enum StreamMessage {
    static let maxFramePayload = 32 << 20
    static let maxOtherHostPayload = 4 << 20
}
final class Peer {}
final class FakeRenderer {
    static var pending: [() -> Void] = []
    var displayed: Data?
    func displayedPixelBuffer() -> Data? { displayed }
    func flush(removingDisplayedImage: Bool, completionHandler: @escaping () -> Void) {
        Self.pending.append(completionHandler)
    }
}
final class AVSampleBufferDisplayLayer: NSObject {
    enum Status { case unknown, failed }
    enum Gravity { case resizeAspect }
    static var created = 0
    var status = Status.unknown
    var error: Error?
    var requiresFlushToResumeDecoding = false
    var isReadyForDisplay = false
    var decodedTag: UInt8?
    var isHidden = false
    var contents: Data?
    var backgroundColor: Int?
    var contentsScale: CGFloat = 1
    var videoGravity = Gravity.resizeAspect
    var frame = CGRect.zero
    let sampleBufferRenderer = FakeRenderer()
    override init() { super.init(); Self.created += 1 }
    func removeFromSuperlayer() {}
    func insertSublayer(_ child: AVSampleBufferDisplayLayer, at index: UInt32) {}
}
class ViewBase {
    struct Traits { let displayScale: CGFloat = 2 }
    var window: Int? = 1
    let traitCollection = Traits()
    let layer = AVSampleBufferDisplayLayer()
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
    func didMoveToWindow() {}
}
extension Notification.Name {
    static let AVSampleBufferDisplayLayerReadyForDisplayDidChange = Notification.Name("mock-ready")
}
func CACurrentMediaTime() -> Double { ProcessInfo.processInfo.systemUptime }
typealias CGImage = Data
let noErr = 0
func VTCreateCGImageFromCVPixelBuffer(_ pixels: Data, options: Int?, imageOut: inout CGImage?) -> Int {
    imageOut = pixels
    return noErr
}
struct UIColor {
    static let black = UIColor(white: 0, alpha: 1)
    var white: Double
    var alpha: Double
    var cgColor: Int { Int(white * 100) }
}
enum CATransaction {
    static func begin() {}
    static func setDisableActions(_ disabled: Bool) {}
    static func commit() {}
}
'''
body = r'''
final class HEVCRegression: ViewBase {
    private var nativeBinding = NativeBinding.closed
    private var nativeLegacyPeer: ObjectIdentifier?
    private var presentation = VisionPresentation()
    private var nativeLayer: AVSampleBufferDisplayLayer?
    private var retiring: (id: UUID, layer: AVSampleBufferDisplayLayer)?
    private var layerObservers: [NSObjectProtocol] = []
    private var presentationObservers: [NSObjectProtocol] = []
    private var presentationForeground = true
    private var presentationVisible = true
    private var transitionPicture: UUID?
    private var pictureInPictureBinding: NativeBinding?
    private var inputPresentation: VisionPresentation.Ticket?
    private var appIsBackgrounded = false
    private var waitingForForegroundIDR = false
    private var pendingLiveIDR: Data?
    private var backgroundReturnPicture: CGImage?
    private var backgroundReturnDeadline: TimeInterval?
    private var backgroundReturnDeviceLocked = false
    private var backgroundReturnExpiry: DispatchWorkItem?
    private let presentationShield = AVSampleBufferDisplayLayer()
    private let backgroundReturnLabel = AVSampleBufferDisplayLayer()
    private let cursorLayer = AVSampleBufferDisplayLayer()
    private var pendingNativePS: ParameterSets?
    private var pendingNativeIDR: Data?
    private var mayReplayNativeIDR = false
    private var nativeRecovery = NativeRecoveryGOP()
    private var mayReplayNativeGOP = false
    private var nativeRecoveryNeeded = false
    private var replayingNativeGOP = false
    private var recoveredDisplay: (ticket: VisionPresentation.Ticket, revision: UUID)?
    private var formatDescription: Data?
    private var lastParameterSets: Data?
    private var waitingForKeyframe = true
    private var pointerVideoSize = CGSize.zero
    private var frozen = false
    private var resumedAt = 0.0
    var onPresentation: ((VisionPresentation.Ticket?) -> Void)?
    var onVideoSize: ((CGSize) -> Void)?
    var onSampleBufferLayerChange: ((AVSampleBufferDisplayLayer?) -> Void)?
    var onPictureBack: (() -> Void)?
    var onNeedsKeyframe: (() -> Void)?
    var lastPicture: Data?
    var proof: VisionPresentation.Ticket?
    var requests = 0
    var enqueues = 0
    var failEnqueues = false
    var layerID: ObjectIdentifier? { nativeLayer.map(ObjectIdentifier.init) }
    var hasBarrier: Bool { retiring != nil }
    var hasObservers: Bool { !presentationObservers.isEmpty }
    var hasFormat: Bool { formatDescription != nil }
    var cache: Data? { nativeRecovery.frames.first ?? pendingNativeIDR }
    var hasGap: Bool { nativeRecovery.hasGap }
    var cachedFrames: Int { nativeRecovery.frames.count }
    var cachedBytes: Int { nativeRecovery.bytes }
    var visibleHistory: [Data] = []
    var deferDisplay = false
    var pendingDisplay: (() -> Void)?
    var onEnqueued: ((Bool) -> Void)?
    var proofPictures: [Data?] = []
    func finishDisplay() {
        let done = pendingDisplay; pendingDisplay = nil; done?()
    }
    var cachedParameters: Data? { pendingNativePS?.encoded() }
    var canRender: Bool { canRenderNativeMedia }
    var pictureVisible: Bool { presentationShield.isHidden }
    var recoveryCoverVisible: Bool { !presentationShield.isHidden && presentationShield.contents != nil }
    var returnStatusVisible: Bool { !backgroundReturnLabel.isHidden }
    var returnShieldIsNeutral: Bool { presentationShield.backgroundColor == UIColor(white: 0.14, alpha: 1).cgColor }
    func expireCoverClock() { backgroundReturnDeadline = 0 }

    override init() {
        super.init()
        onPresentation = { [weak self] ticket in
            self?.proof = ticket
            if ticket != nil { self?.proofPictures.append(self?.lastPicture) }
        }
        onNeedsKeyframe = { [weak self] in self?.requests += 1 }
    }
    private func observeLayer(_ layer: AVSampleBufferDisplayLayer) {}
    private func applyFormat(_ ps: ParameterSets) {
        if formatDescription != nil, lastParameterSets == ps.encoded() { return }
        lastParameterSets = ps.encoded()
        formatDescription = ps.encoded()
        waitingForKeyframe = true
    }
    @discardableResult
    private func enqueueSample(_ data: Data, isKeyframe: Bool, display: Bool = true) -> Bool {
        guard let child = nativeLayer, formatDescription != nil, !frozen else { return false }
        if waitingForKeyframe { guard isKeyframe else { return false }; waitingForKeyframe = false }
        enqueues += 1
        if failEnqueues { child.status = .failed }
        if checkLayer("mock decoder") { return false }
        if !isKeyframe, child.decodedTag.map({ UInt8(truncatingIfNeeded: Int($0) + 1) }) != data.last {
            child.status = .failed
            _ = checkLayer("missing reference")
            return false
        }
        child.decodedTag = data.last
        // AVFoundation 실측처럼 DoNotDisplay 참조는 표시 readiness를 만들지 않는다.
        if display {
            let done = { [weak self, weak child] in
                guard let self, let child else { return }
                child.isReadyForDisplay = true
                child.sampleBufferRenderer.displayed = data
                if self.nativeLayer === child {
                    self.lastPicture = data; self.visibleHistory.append(data)
                    if let ticket = self.presentation.ticket { self.readPresentation(ticket) }
                }
            }
            if deferDisplay { pendingDisplay = done } else { done() }
        }
        if let ticket = presentation.ticket {
            if isKeyframe { presentation.enqueuedIDR(ticket) }
            readPresentation(ticket)
        }
        onEnqueued?(display)
        return true
    }
    func start(_ epoch: VideoEpoch, _ peer: Peer, frame: Data) {
        setPresentation(epoch: epoch, peer: ObjectIdentifier(peer), modern: true)
        receiveParameters(ParameterSets(), epoch: epoch.id, peer: ObjectIdentifier(peer))
        receiveFrame(frame, keyframe: true, epoch: epoch.id, peer: ObjectIdentifier(peer))
    }
    func failPlatform() {
        nativeLayer?.requiresFlushToResumeDecoding = true
    }
    func clearLastPicture() { lastPicture = nil }
    func loseReadiness() { nativeLayer?.isReadyForDisplay = false }
    func loseRendererSnapshot() { nativeLayer?.sampleBufferRenderer.displayed = nil }
    func readReadiness() { if let ticket = presentation.ticket { readPresentation(ticket) } }
    func drainMainQueue() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
'''
tests = r'''
}
var failures: [String] = []
var checks = 0
func check(_ label: String, _ value: Bool) {
    checks += 1
    if !value { failures.append(label) }
}
func frame(_ tag: UInt8, keyframe: Bool = true) -> Data { Data([0, 0, 0, 3, keyframe ? 0x26 : 0x02, 0x01, tag]) }
@discardableResult
func finishFlushes() -> Int {
    var iterations = 0
    while !FakeRenderer.pending.isEmpty && iterations < 12 {
        let work = FakeRenderer.pending
        FakeRenderer.pending = []
        work.forEach { $0() }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        iterations += 1
    }
    return iterations
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer(), idr = frame(1)
    v.start(e, p, frame: idr)
    let oldID = v.proof?.id, oldLayer = v.layerID
    v.setPresentationForeground(false)
    check("비활성 시 입력 proof 철회", v.proof == nil)
    v.setPresentationForeground(true)
    finishFlushes()
    check("kind44 없는 정지 화면 복귀", v.hasFormat && v.proof != nil && v.lastPicture == idr && v.requests == 0)
    check("정상 디코더 재사용", v.layerID == oldLayer)
    check("복귀 입력 ticket 신규 발급", v.proof?.id != nil && v.proof?.id != oldID)
    for _ in 0..<3 {
        let prior = v.proof?.id
        v.window = nil; v.didMoveToWindow()
        check("이탈 시 입력 proof 철회", v.proof == nil)
        v.window = 1; v.didMoveToWindow()
        finishFlushes()
        check("재부착 정지 화면/decoder 보존", v.layerID == oldLayer && v.proof?.id != nil && v.proof?.id != prior)
    }
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer(), idr = frame(60)
    v.start(e, p, frame: idr)
    let oldTicket = v.proof?.id, oldLayer = v.layerID
    v.setPresentationForeground(false, visible: true)
    check("잠깐 비활성인 창은 마지막 그림과 디코더 유지", v.pictureVisible && v.lastPicture == idr && v.layerID == oldLayer)
    check("그림이 보이는 비활성 창도 입력은 철회", v.proof == nil)
    v.loseReadiness(); v.readReadiness()
    check("비활성 창의 준비 상태 변동은 승인된 레이어를 유지", v.pictureVisible && v.layerID == oldLayer && v.proof == nil)
    v.setPresentationForeground(true)
    check("창이 먼저 활성화돼도 디코더 준비까지 기존 영상만 유지", v.pictureVisible && v.layerID == oldLayer && v.proof == nil)
    v.setPresentationForeground(false, visible: true)
    let delta = frame(61, keyframe: false)
    v.receiveFrame(delta, keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    check("창 전환 중 같은 영상 계속 수신", v.pictureVisible && v.lastPicture == delta && v.layerID == oldLayer && v.requests == 0 && v.proof == nil)
    v.setPresentationForeground(true)
    check("재활성화는 디코더 교체 없이 새 입력 proof 발급", v.pictureVisible && v.layerID == oldLayer && v.proof != nil && v.proof?.id != oldTicket)
    v.setPresentationForeground(false, visible: true)
    v.setPresentationForeground(false, visible: false)
    check("비활성에서 실제 배경 진입은 화면 제거", !v.pictureVisible && !v.canRender && v.proof == nil)
    v.setPresentationForeground(false, visible: true)
    check("동일 화면 전경 복귀는 입력 없이 그림 재개", v.pictureVisible && v.lastPicture == delta && v.proof == nil)
    v.setPresentation(epoch: VideoEpoch(id: UUID()), peer: ObjectIdentifier(p), modern: true)
    check("비활성 중 영상 epoch 변경은 이전 화면 제거", !v.pictureVisible && v.proof == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(62))
    v.setPresentationForeground(false, visible: true)
    v.blank()
    check("비활성 창이어도 Mac 잠금은 이전 영상 제거", !v.pictureVisible && v.proof == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer(), idr = frame(67)
    v.start(e, p, frame: idr)
    let oldLayer = v.layerID
    v.setPresentationForeground(false, visible: true)
    v.loseReadiness(); v.readReadiness()
    v.setPresentationForeground(true)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
    finishFlushes()
    check("활성 복귀 뒤 준비 신호가 없으면 정지 화면 복구", v.pictureVisible && v.proof != nil && v.layerID != oldLayer && v.lastPicture == idr)
}
do {
    let v = HEVCRegression(), p = Peer(), peer = ObjectIdentifier(p)
    v.setPresentation(epoch: nil, peer: peer, modern: false)
    v.applyLegacy(ParameterSets(), peer: peer)
    v.enqueueLegacy(frame(63), isKeyframe: true, peer: peer)
    v.drainMainQueue()
    let oldLayer = v.layerID
    v.setPresentationForeground(false, visible: true)
    v.enqueueLegacy(frame(64, keyframe: false), isKeyframe: false, peer: peer)
    v.drainMainQueue()
    v.setPresentationForeground(true)
    v.enqueueLegacy(frame(65, keyframe: false), isKeyframe: false, peer: peer)
    v.drainMainQueue()
    check("구형 Host의 델타 참조는 창 비활성 중에도 이어짐", v.pictureVisible && v.lastPicture == frame(65, keyframe: false) && v.layerID == oldLayer && v.proof == nil)
    v.setPresentationForeground(false)
    v.enqueueLegacy(frame(66, keyframe: false), isKeyframe: false, peer: peer)
    v.drainMainQueue()
    check("구형 Host의 실제 배경 영상은 계속 숨김", !v.pictureVisible && !v.canRender && v.lastPicture == frame(65, keyframe: false))
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer(), idr = frame(2)
    v.start(e, p, frame: idr)
    let prior = v.proof?.id
    v.setPresentationForeground(false)
    v.failPlatform()
    v.clearLastPicture()
    v.setPresentationForeground(true)
    finishFlushes()
    check("platform flush 후 새 패킷 없이 IDR 복구", v.hasFormat && v.proof != nil && v.proof?.id != prior && v.lastPicture == idr)
    check("platform 복구 뒤 barrier 해제/observer 유지", !v.hasBarrier && v.hasObservers)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer(), idr = frame(3)
    v.start(e, p, frame: idr)
    v.setPictureInPictureActive(true)
    let created = AVSampleBufferDisplayLayer.created
    var entered = false, barrier = false, blockedRebuild = false
    v.onSampleBufferLayerChange = { layer in
        guard layer == nil, !entered else { return }
        entered = true
        barrier = v.hasBarrier
        v.setPictureInPictureActive(false)
        blockedRebuild = v.layerID == nil && AVSampleBufferDisplayLayer.created == created
    }
    v.failPlatform()
    _ = v.checkLayer("PiP 종료 재진입")
    check("nil callback 전에 retiring 등록", entered && barrier)
    check("PiP.ended 재진입은 old flush 이전 rebuild 금지", blockedRebuild)
    finishFlushes()
    check("old flush 뒤 format/IDR/observer 복구", v.proof != nil && v.hasFormat && v.hasObservers && !v.hasBarrier)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer(), wrong = Peer()
    v.start(e, p, frame: frame(4))
    let original = v.cache
    v.receiveFrame(frame(5), keyframe: true, epoch: e.id, peer: ObjectIdentifier(wrong))
    v.receiveFrame(frame(6), keyframe: true, epoch: UUID(), peer: ObjectIdentifier(p))
    check("다른 peer/epoch의 IDR는 캐시 불변", v.cache == original)
    v.setPresentationForeground(false)
    for n in 7...25 { v.receiveFrame(frame(UInt8(n)), keyframe: true, epoch: e.id, peer: ObjectIdentifier(p)) }
    check("캐시는 최신 PS/IDR 한 쌍", v.cache == frame(25) && v.cache?.count == frame(25).count && v.cachedParameters == ParameterSets().encoded())
    v.setPresentation(epoch: VideoEpoch(id: UUID()), peer: ObjectIdentifier(p), modern: true)
    finishFlushes()
    check("source epoch 교체 시 이전 캐시 폐기", v.cache == nil && v.cachedParameters == nil && v.proof == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(26))
    v.blank()
    finishFlushes()
    check("잠금 blank는 이전 IDR 재표시 금지", v.cache == nil && v.proof == nil)
    v.clear()
    finishFlushes()
    check("종료 clear는 이전 format/캐시 폐기", v.cache == nil && v.cachedParameters == nil && v.proof == nil && v.layerID == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(27))
    v.failEnqueues = true
    v.failPlatform()
    _ = v.checkLayer("불량 복구 IDR")
    let loops = finishFlushes()
    check("불량 IDR는 무한 복구 루프 금지", FakeRenderer.pending.isEmpty && loops <= 2 && v.enqueues <= 2 && v.proof == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(28))
    v.setPresentation(epoch: nil, peer: ObjectIdentifier(p), modern: false)
    v.setPresentationForeground(false)
    finishFlushes()
    check("epoch 없는 legacy 복구 캐시 재생 금지", v.cache == nil && v.proof == nil && !v.canRender)
}

do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer(), idr = frame(29)
    v.start(e, p, frame: idr)
    v.setPresentationForeground(false)
    v.loseReadiness()
    v.clearLastPicture()
    v.setPresentationForeground(true)
    finishFlushes()
    check("requiresFlush 없이 readiness만 하강해도 캐시 복구", v.hasFormat && v.proof != nil && v.lastPicture == idr)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), next = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(30))
    var changed = false, keptBarrier = false
    v.onSampleBufferLayerChange = { layer in
        guard layer == nil, !changed else { return }
        changed = true
        v.setPresentation(epoch: next, peer: ObjectIdentifier(p), modern: true)
        keptBarrier = v.hasBarrier && v.layerID == nil
        v.receiveFrame(frame(31), keyframe: true, epoch: e.id, peer: ObjectIdentifier(p))
    }
    v.failPlatform()
    _ = v.checkLayer("중첩 source 변경")
    finishFlushes()
    check("중첩 무효화가 이전 flush barrier 유지", keptBarrier)
    check("중첩 source 변경 후 이전 캐시 재삽입 금지", v.cache == nil && v.cachedParameters == nil && v.proof == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer(), latest = frame(33)
    v.start(e, p, frame: frame(32))
    v.setFrozen(true)
    v.receiveFrame(latest, keyframe: true, epoch: e.id, peer: ObjectIdentifier(p))
    v.setFrozen(false)
    finishFlushes()
    check("PiP 정지 해제도 Host 응답 없이 최신 IDR 복구", v.proof != nil && v.lastPicture == latest)
}


do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(1))
    v.receiveFrame(frame(2, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.setPresentationForeground(false); v.failPlatform(); v.clearLastPicture()
    v.visibleHistory = []; v.proofPictures = []
    v.setPresentationForeground(true); finishFlushes()
    check("P2-4 I0→P1의 최신 B를 복구", v.lastPicture == frame(2, keyframe: false) && v.proof != nil)
    check("복구 중 I0를 표시·입력 승인하지 않음", v.visibleHistory == [frame(2, keyframe: false)] && v.proofPictures.allSatisfy { $0 == frame(2, keyframe: false) })
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(3)); v.setPresentationForeground(false)
    v.receiveFrame(frame(4, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.setPresentationForeground(true); finishFlushes()
    check("background P1도 건너뛰지 않고 복원", v.lastPicture == frame(4, keyframe: false) && v.proof != nil)
    v.receiveFrame(frame(5, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    check("복구 후 P2는 실제 P1 참조에 연결", v.lastPicture == frame(5, keyframe: false) && v.proof != nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(6)); v.setFrozen(true)
    check("freeze 중 입력 철회", v.proof == nil)
    v.receiveFrame(frame(7, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.receiveFrame(frame(8, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.setFrozen(false); finishFlushes()
    check("freeze 동안 최신 delta까지 전부 복구", v.lastPicture == frame(8, keyframe: false) && v.proof != nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(20))
    var layerChanges = [Bool]()
    v.onSampleBufferLayerChange = { layerChanges.append($0 != nil) }
    v.setPresentationForeground(false)
    v.prepareForAppBackground()
    v.receiveFrame(frame(21), keyframe: true, epoch: e.id, peer: ObjectIdentifier(p))
    v.receiveFrame(frame(22, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    finishFlushes()
    check("앱 백그라운드에서는 입력과 이전 GOP 재생이 닫힘", v.proof == nil && v.cache == nil && v.requests == 0)
    v.resumeFromAppBackground(); v.setPresentationForeground(true); finishFlushes()
    check("동일 소스로 복귀하면 새 layer가 준비된 뒤 1회 IDR 요청", layerChanges == [false, true] && v.requests == 1)
    check("새 IDR 전에는 이전에 표시된 영상으로 전경만 채우며 입력은 계속 닫힘",
          v.recoveryCoverVisible && v.proof == nil && v.lastPicture == frame(20))
    v.receiveFrame(frame(23, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    check("복귀 직후 delta는 검증된 영상을 만들지 않음", v.proof == nil && v.lastPicture == frame(20))
    v.receiveFrame(frame(24), keyframe: true, epoch: e.id, peer: ObjectIdentifier(p))
    check("복귀 후 같은 peer와 epoch의 새 IDR로 영상과 입력 복구",
          v.proof?.epoch == e && v.lastPicture == frame(24) && !v.recoveryCoverVisible)
}
do {
    let v = HEVCRegression(), old = VideoEpoch(id: UUID()), next = VideoEpoch(id: UUID()), p = Peer()
    v.start(old, p, frame: frame(25))
    v.setPresentationForeground(false); v.prepareForAppBackground()
    v.setPresentation(epoch: next, peer: ObjectIdentifier(p), modern: true)
    v.receiveParameters(ParameterSets(), epoch: next.id, peer: ObjectIdentifier(p))
    v.receiveFrame(frame(26), keyframe: true, epoch: next.id, peer: ObjectIdentifier(p))
    v.resumeFromAppBackground(); v.setPresentationForeground(true); finishFlushes()
    check("백그라운드에서 새 epoch가 와도 이전에 받은 프레임으로 입력 복구 금지",
          v.proof == nil && v.cache == nil && v.requests == 1 && !v.recoveryCoverVisible)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(54))
    v.setPresentationForeground(false); v.prepareForAppBackground(); finishFlushes()
    check("백그라운드와 앱 전환기에는 복구 이미지 숨김", !v.recoveryCoverVisible && v.proof == nil)
    v.resumeFromAppBackground(); v.setPresentationForeground(true); finishFlushes()
    v.blank(); finishFlushes()
    check("잠금 blank는 동일 세션의 복구 이미지도 버림", !v.recoveryCoverVisible && v.proof == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(55))
    v.setPresentationForeground(false); v.prepareForAppBackground(); finishFlushes()
    v.resumeFromAppBackground(); v.setPresentationForeground(true); finishFlushes()
    v.setPresentation(epoch: e, peer: ObjectIdentifier(Peer()), modern: true); finishFlushes()
    check("같은 영상 epoch라도 연결이 바뀌면 복구 이미지를 버림", !v.recoveryCoverVisible && v.proof == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(56))
    v.receiveFrame(frame(57, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.loseRendererSnapshot()
    v.setPresentationForeground(false); v.prepareForAppBackground(); finishFlushes()
    check("렌더러 이미지 nil과 백그라운드가 겹쳐도 복귀 상태를 전경 밖에 표시하지 않음", !v.returnStatusVisible)
    v.resumeFromAppBackground(); v.setPresentationForeground(true); finishFlushes()
    check("렌더러 nil이면 과거 키프레임 없이 복귀 상태만 표시하며 입력 차단",
          v.returnStatusVisible && !v.recoveryCoverVisible && v.proof == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.setPresentation(epoch: e, peer: ObjectIdentifier(p), modern: true)
    v.receiveParameters(ParameterSets(), epoch: e.id, peer: ObjectIdentifier(p))
    v.setPresentationForeground(false); v.prepareForAppBackground(); finishFlushes()
    check("표시 확인이 끊긴 장면도 복귀 애니메이션에서는 중립 배경", v.returnShieldIsNeutral && !v.returnStatusVisible && v.proof == nil)
    v.resumeFromAppBackground(); v.setPresentationForeground(true); finishFlushes()
    check("첫 화면 확인 없는 복귀에서 상태만 표시", v.returnShieldIsNeutral && v.returnStatusVisible && !v.recoveryCoverVisible && v.proof == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(60))
    v.captureBackgroundReturnPicture()
    v.setPresentationForeground(false); v.prepareForAppBackground(); finishFlushes()
    check("전경 전에 이전 그림 대신 중립 배경 유지", v.returnShieldIsNeutral && !v.recoveryCoverVisible && v.proof == nil)
    v.receiveParameters(ParameterSets(tag: 2), epoch: e.id, peer: ObjectIdentifier(p))
    v.resumeFromAppBackground(); v.setPresentationForeground(true); finishFlushes()
    check("같은 epoch 형식 변경에서도 그림은 폐기하고 중립 복귀 표시 유지",
          v.returnShieldIsNeutral && v.returnStatusVisible && !v.recoveryCoverVisible && v.proof == nil)
    v.receiveFrame(frame(61), keyframe: true, epoch: e.id, peer: ObjectIdentifier(p))
    check("새 형식의 실제 IDR 확인 뒤 복귀 표시를 해제", v.proof?.epoch == e && !v.returnStatusVisible)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(57)); v.captureBackgroundReturnPicture()
    v.setBackgroundReturnDeviceLocked(true)
    v.setPresentationForeground(false); v.prepareForAppBackground(); finishFlushes()
    v.setBackgroundReturnDeviceLocked(false)
    v.resumeFromAppBackground(); v.setPresentationForeground(true); finishFlushes()
    check("iPad 잠금 후 늦은 백그라운드 콜백이 이전 프레임을 다시 캡처할 수 없음",
          !v.recoveryCoverVisible && !v.returnStatusVisible && v.proof == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(58)); v.captureBackgroundReturnPicture()
    v.setPresentationForeground(false); v.prepareForAppBackground(); finishFlushes()
    v.expireCoverClock()
    v.resumeFromAppBackground(); v.setPresentationForeground(true); finishFlushes()
    check("만료 타이머 콜백 전 전경 복귀에도 오래된 프레임과 상태는 표시하지 않음",
          !v.recoveryCoverVisible && !v.returnStatusVisible && v.proof == nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(59)); v.captureBackgroundReturnPicture()
    v.setPictureInPictureActive(true); v.setPresentationForeground(false); v.prepareForAppBackground()
    v.setPictureInPictureActive(false); v.resumeFromAppBackground(); v.setPresentationForeground(true); finishFlushes()
    check("앱 전환 전에 얻은 대체 이미지가 PiP 이후 다시 나타나지 않음", !v.recoveryCoverVisible)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(27)); v.setPresentationForeground(false)
    v.receiveFrame(frame(28, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.deferDisplay = true
    v.setPresentationForeground(true); finishFlushes()
    v.receiveFrame(frame(29), keyframe: true, epoch: e.id, peer: ObjectIdentifier(p))
    v.receiveFrame(frame(30), keyframe: true, epoch: e.id, peer: ObjectIdentifier(p))
    v.deferDisplay = false
    finishFlushes()
    check("복구 중 받은 최신 IDR을 layer 교체 뒤 확인", v.proof?.epoch == e && v.lastPicture == frame(30) && v.requests == 0)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(31))
    v.setPictureInPictureActive(true); v.setPresentationForeground(false); v.prepareForAppBackground()
    v.receiveFrame(frame(32, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.setPictureInPictureActive(false)
    v.receiveFrame(frame(33, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.resumeFromAppBackground(); v.setPresentationForeground(true); finishFlushes()
    check("백그라운드에서 PiP 종료 후 복귀하면 새 기준 프레임부터 복구",
          v.proof == nil && v.cache == nil && v.requests == 1)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(9)); v.setPresentationForeground(false)
    v.receiveFrame(frame(10, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.deferDisplay = true
    v.setPresentationForeground(true); finishFlushes()
    check("IDR readiness와 enqueue만으로 proof 금지", v.proof == nil)
    v.finishDisplay()
    check("tail 실제 표시 대역 응답 뒤에만 proof", v.lastPicture == frame(10, keyframe: false) && v.proof != nil)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(11)); v.setPresentationForeground(false)
    v.receiveFrame(frame(12, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.deferDisplay = true
    v.setPresentationForeground(true); finishFlushes()
    v.receiveFrame(frame(13, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.finishDisplay(); finishFlushes()
    check("미확인 tail 뒤 새 P-frame은 과거 proof 불가", v.proof == nil && v.hasGap)
    v.deferDisplay = false
    v.receiveFrame(frame(14), keyframe: true, epoch: e.id, peer: ObjectIdentifier(p)); finishFlushes()
    check("gap 이후 live IDR로만 재개", v.proof != nil && v.lastPicture == frame(14) && !v.hasGap)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(1)); v.setPresentationForeground(false)
    for index in 2...513 {
        v.receiveFrame(frame(UInt8(truncatingIfNeeded: index), keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    }
    check("GOP 개수 상한 초과는 gap과 빈 캐시", v.hasGap && v.cachedFrames == 0 && v.cachedBytes == 0)
    v.setPresentationForeground(true); finishFlushes()
    check("상한 초과 후 과거 IDR proof 복원 금지", v.proof == nil)
    v.receiveFrame(frame(4, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    check("gap 뒤 delta만으로 복구 금지", v.proof == nil && v.hasGap)
    v.receiveFrame(frame(5), keyframe: true, epoch: e.id, peer: ObjectIdentifier(p)); finishFlushes()
    check("상한 초과 뒤 새 IDR은 복구", v.proof != nil && v.lastPicture == frame(5))
}
do {
    var cache = HEVCRegression.NativeRecoveryGOPForTest()
    check("GOP byte 상한에 정확히 맞는 IDR", cache.append(Data(repeating: 1, count: StreamMessage.maxFramePayload), keyframe: true))
    check("GOP byte 상한 한 byte 초과 거부", !cache.append(Data([2]), keyframe: false) && cache.hasGap && cache.bytes == 0 && cache.frames.isEmpty)
    check("gap 뒤 delta는 자료를 되살리지 않음", !cache.append(Data([3]), keyframe: false) && cache.hasGap)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(15))
    v.receiveFrame(Data([0, 0, 0, 40]), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p)); finishFlushes()
    check("손상 packet 뒤 과거 복구 금지", v.proof == nil && v.hasGap)
}
do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(16)); v.setPresentationForeground(false)
    v.receiveFrame(frame(17, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.deferDisplay = true; v.setPresentationForeground(true); finishFlushes()
    v.setPresentation(epoch: VideoEpoch(id: UUID()), peer: ObjectIdentifier(p), modern: true)
    v.finishDisplay(); finishFlushes()
    check("old tail 표시 완료는 새 epoch proof가 아님", v.proof == nil && v.cache == nil)
}


do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(40)); v.setPresentationForeground(false)
    v.receiveFrame(frame(41, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.setPresentationForeground(true); finishFlushes()
    v.receiveFrame(frame(42, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.setPresentationForeground(false); v.failPlatform(); v.setPresentationForeground(true); finishFlushes()
    check("같은 GOP라도 새 tail이 생기면 다음 flush에서 최신까지 재복구", v.proof != nil && v.lastPicture == frame(42, keyframe: false))
}

do {
    let v = HEVCRegression(), e = VideoEpoch(id: UUID()), next = VideoEpoch(id: UUID()), p = Peer()
    v.start(e, p, frame: frame(50)); v.setPresentationForeground(false)
    v.receiveFrame(frame(51, keyframe: false), keyframe: false, epoch: e.id, peer: ObjectIdentifier(p))
    v.deferDisplay = true; v.setPresentationForeground(true); finishFlushes()
    v.onPresentation = { ticket in
        guard ticket == nil else { return }
        v.onPresentation = { ticket in v.proof = ticket }
        v.proof = nil
        v.setPresentation(epoch: next, peer: ObjectIdentifier(p), modern: true)
        v.receiveParameters(ParameterSets(), epoch: next.id, peer: ObjectIdentifier(p))
    }
    v.deferDisplay = false
    v.receiveFrame(frame(52), keyframe: true, epoch: e.id, peer: ObjectIdentifier(p)); finishFlushes()
    check("복구 철회 callback이 source를 바꾸면 이전 IDR은 새 epoch 캐시에 진입 불가", v.proof == nil && v.cache == nil)
    v.receiveFrame(frame(53), keyframe: true, epoch: next.id, peer: ObjectIdentifier(p)); finishFlushes()
    check("callback source 변경 뒤 새 epoch의 실제 IDR만 입력 복구", v.proof?.epoch == next && v.lastPicture == frame(53))
}

let result: [String: Any] = ["checks": checks, "failures": failures]
let encoded = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
print(String(data: encoded, encoding: .utf8)!)
exit(failures.isEmpty ? 0 : 1)
'''
markers = ['private enum NativeBinding:', 'private var canRenderNativeMedia:', 'private var rendersInPictureInPicture:',
           'override func didMoveToWindow()', 'func setPresentation(epoch:', 'func setPresentationForeground(',
           'func setPictureInPictureActive(', 'func receiveParameters(', 'func receiveFrame(',
           'func applyLegacy(', 'func enqueueLegacy(',
           'private func invalidateNativeMedia(', 'private func rebuildNativeLayer()', 'private func readPresentation(',
           'func checkLayer(', 'func blank()', 'func clear()', 'func setFrozen(',
           'private func loseNativeContinuity()', 'func captureBackgroundReturnPicture()',
           'func setBackgroundReturnDeviceLocked(', 'private func clearBackgroundReturnPicture()', 'private var hasActiveBackgroundReturn: Bool', 'private func showActiveBackgroundReturn()', 'private func showBackgroundReturnPicture(', 'func prepareForAppBackground()', 'func resumeFromAppBackground()',
           'private func awaitLiveKeyframe(',
           'private func requestForegroundIDRIfReady()',
           'private func suspendNativePresentation(', 'private func restoreNativePresentation(', 'private func replayPreservedKeyframe()']
cache_type = extract(candidate_source, 'private struct NativeRecoveryGOP {')
body = body.replace('    private var nativeBinding', cache_type + '\n    typealias NativeRecoveryGOPForTest = NativeRecoveryGOP\n    private var nativeBinding', 1).replace('private struct NativeRecoveryGOP', 'struct NativeRecoveryGOP')
vision = inputs['visionOSClient/VisionPresentation.swift'].decode().replace('import StreamProtocol', '')
media = inputs['Sources/StreamProtocol/StreamMessage.swift'].decode()
media = 'enum PresentationMedia {\n' + extract(media, 'public static func validFrame(') + '\n}\n'
selected = '\n'.join(extract(candidate_source, marker) for marker in markers)
program = prefix+'\n'+vision+'\n'+media+'\n'+body+'\n'+selected+'\n'+tests
(out/'regression.swift').write_text(program)
run = subprocess.run(['xcrun', 'swift', '-module-cache-path', str(cache), '-'],
    input=program, text=True, capture_output=True, env=env, cwd=out)
(out/'regression.log').write_text(run.stdout+run.stderr)
try:
    result = json.loads(run.stdout.splitlines()[-1])
except (ValueError, IndexError):
    print(run.stdout); print(run.stderr)
    raise SystemExit(run.returncode or 2)
result.update(source_sha256=source_sha, exit=run.returncode,
    scope='portable source regression; not physical-device acceptance',
    actualAppHostDeviceOperations=0)
(out/'result.json').write_text(json.dumps(result, ensure_ascii=False, indent=2)+'\n')
print(f"현재 소스: {result['checks']}개 중 {len(result['failures'])}개 실패; SHA-256 {source_sha}")
for failure in result['failures']:
    print('  실패: '+failure)
if run.returncode != 0 or result['failures'] or result['checks'] != 82:
    raise SystemExit(run.returncode or 1)

if args.avfoundation:
    # 실제 AVFoundation은 합성 software-encoded 프레임만 받는다. 화면/기기/Host에 연결하지 않는다.
    import base64
    ffmpeg = shutil.which('ffmpeg')
    if ffmpeg is None:
        raise SystemExit('--avfoundation 검사에는 기존 ffmpeg/libx265가 필요합니다.')
    encoded = subprocess.run([ffmpeg, '-v', 'error', '-f', 'lavfi', '-i',
        'testsrc2=size=64x64:rate=1:duration=3', '-frames:v', '3', '-pix_fmt', 'yuv420p',
        '-c:v', 'libx265', '-x265-params',
        'keyint=50:min-keyint=50:scenecut=0:bframes=0:pools=none:frame-threads=1:aud=1:log-level=error',
        '-f', 'hevc', 'pipe:1'], capture_output=True, env=env, cwd=out)
    assert encoded.returncode == 0, encoded.stderr.decode()
    raw = encoded.stdout
    import re
    nals = [x for x in re.split(b'\x00\x00\x00\x01|\x00\x00\x01', raw) if x]
    sets = [x for x in nals if (x[0] >> 1) & 63 in [32, 33, 34]]
    frames = []; current = []
    for nal in nals:
        kind = (nal[0] >> 1) & 63
        if kind == 35:
            if current: frames.append(b''.join(len(x).to_bytes(4, 'big') + x for x in current)); current = []
        elif kind < 32:
            current.append(nal)
    if current: frames.append(b''.join(len(x).to_bytes(4, 'big') + x for x in current))
    assert len(sets) == 3 and len(frames) == 3
    literal = lambda x: 'Data(base64Encoded: "' + base64.b64encode(x).decode() + '")!'
    probe = r"""
    import Foundation
    import AVFoundation
    import CoreMedia
    import CoreVideo
    import CoreGraphics
    import QuartzCore
    import VideoToolbox
    struct ProbePresentation {
        var ticket: Int? = 1
        mutating func enqueuedIDR(_ ticket: Int) {}
    }
    final class Probe {
        var nativeLayer: AVSampleBufferDisplayLayer? = AVSampleBufferDisplayLayer()
        var formatDescription: CMVideoFormatDescription?
        var frozen = false, waitingForKeyframe = true, replayingNativeGOP = true
        var resumedAt = 0.0
        var presentation = ProbePresentation()
        var onPictureBack: (() -> Void)?
        init(_ format: CMVideoFormatDescription) {
            formatDescription = format
            nativeLayer!.frame = CGRect(x: 0, y: 0, width: 64, height: 64)
        }
        func readPresentation(_ ticket: Int) {}
        func checkLayer(_ why: String, failedToDecode: Error? = nil, droppingKeyframe: Bool = false) -> Bool {
            nativeLayer!.status == .failed || nativeLayer!.requiresFlushToResumeDecoding || nativeLayer!.error != nil
        }
        func put(_ data: Data, key: Bool, visible: Bool) -> Bool {
            enqueueSample(data, isKeyframe: key, display: visible)
        }
    """ + extract(candidate_source, 'private func enqueueSample(') + r"""
    }
    """
    probe += 'let sets = [' + ','.join(literal(x) for x in sets) + ']\n'
    probe += 'let frames = [' + ','.join(literal(x) for x in frames) + ']\n'
    probe += r"""
    let buffers = sets.map { data -> UnsafeMutablePointer<UInt8> in
        let p = UnsafeMutablePointer<UInt8>.allocate(capacity: data.count)
        data.copyBytes(to: p, count: data.count); return p
    }
    defer { buffers.forEach { $0.deallocate() } }
    var format: CMVideoFormatDescription?
    let status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil,
        parameterSetCount: sets.count, parameterSetPointers: buffers.map { UnsafePointer($0) },
        parameterSetSizes: sets.map(\.count), nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &format)
    guard status == noErr, let format else { fatalError("format \(status)") }
    let recovery = Probe(format)
    let a = recovery.put(frames[0], key: true, visible: false)
    let b = recovery.put(frames[1], key: false, visible: false)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
    let hiddenReady = recovery.nativeLayer!.isReadyForDisplay
    let c = recovery.put(frames[2], key: false, visible: true)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.0))
    let pixels = recovery.nativeLayer!.sampleBufferRenderer.displayedPixelBuffer()
    var image: CGImage?
    let copied = pixels.map { VTCreateCGImageFromCVPixelBuffer($0, options: nil, imageOut: &image) == noErr } ?? false
    let result: [String: Any] = ["referenceOnlyReady": hiddenReady, "allEnqueues": a && b && c,
        "copiedVisibleFrame": copied && image?.width == 64 && image?.height == 64,
        "visibleTailReady": recovery.nativeLayer!.isReadyForDisplay,
        "healthy": recovery.nativeLayer!.status != .failed && recovery.nativeLayer!.error == nil,
        "actualHostDeviceAppOperations": 0]
    print(String(data: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), encoding: .utf8)!)
    exit(a && b && c && !hiddenReady && recovery.nativeLayer!.isReadyForDisplay && recovery.nativeLayer!.status != .failed ? 0 : 1)
    """
    probe_path = out/'native-decoder.swift'
    probe_path.write_text(probe)
    run = subprocess.run(['xcrun', 'swift', '-module-cache-path', str(cache), '-'], input=probe,
        text=True, capture_output=True, env=env, cwd=out)
    (out/'native-decoder.log').write_text(run.stdout + run.stderr)
    try: native = json.loads(run.stdout.splitlines()[-1])
    except (ValueError, IndexError):
        print(run.stdout); print(run.stderr); raise SystemExit(run.returncode or 2)
    native.update(exit=run.returncode, sourceSHA256=hashlib.sha256(candidate_source.encode()).hexdigest())
    (out/'native-decoder.json').write_text(json.dumps(native, ensure_ascii=False, indent=2)+'\n')
    print('격리 AVFoundation: '+json.dumps(native, ensure_ascii=False))
    assert run.returncode == 0, '실제 decoder의 참조-only와 tail readiness 경계 검증 실패'



unchanged = all((root/name).read_bytes() == data for name, data in inputs.items())
manifest = {name: {'sha256': hashlib.sha256(data).hexdigest(), 'bytes': len(data)} for name, data in inputs.items()}
(out/'input-manifest.json').write_text(json.dumps({'inputs': manifest, 'byteUnchanged': unchanged,
    'avfoundation': 'isolated synthetic decoder' if args.avfoundation else 'not run',
    'physicalDeviceAcceptance': 'not tested', 'actualAppHostDeviceOperations': 0}, ensure_ascii=False, indent=2)+'\n')
if not unchanged:
    raise SystemExit('검사 중 입력 소스 바이트가 변경되었습니다. 결과를 재사용하지 마세요.')
print('입력 소스 바이트 불변 확인; 실제 앱·Host·기기 조작 0')
