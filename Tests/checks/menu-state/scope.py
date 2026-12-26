#!/usr/bin/env python3
"""실제 StreamClient 메뉴 메서드·SessionLink와 Host246 scope 계약의 순수 회귀.

scope.py ROOT OUTPUT. UIKit/AX/소켓/실기 수용은 검사하지 않는다.
"""
from pathlib import Path
import os, sys, subprocess, json, hashlib, re
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from swift_platform import select_platform
root, out = [Path(p).resolve() for p in sys.argv[1:]]
out.mkdir(parents=True, exist_ok=True)
(out/'tmp').mkdir(exist_ok=True)
env = os.environ.copy()
env.update(TMPDIR=str(out/'tmp'), CLANG_MODULE_CACHE_PATH=str(out/'module-cache'),
           SWIFT_MODULECACHE_PATH=str(out/'module-cache'), PYTHONDONTWRITEBYTECODE='1')

def extract(s, marker):
    start = s.index(marker); opening = s.index('{', start); end = opening + 1; depth = 1
    while depth:
        depth += (s[end] == '{') - (s[end] == '}'); end += 1
    return s[start:end]

source = (root/'iOSClient/StreamClient.swift').read_text()
screen = (root/'iOSClient/StreamScreen.swift').read_text()
dock = extract(screen, 'struct RemoteDock: View')
assert 'client.select(' not in dock and 'client.launch(' not in dock and not re.search(r'^\s*Menu\s*\{', dock, re.MULTILINE)
assert 'app.isRunning == true' in dock and 'client.windows' not in dock
assert 'otherMacWindows(for: app.bundleID)' in dock
assert 'globalFocusToken: menu.token' in dock
assert 'client.select(.window' not in screen
assert screen.count('client.launch(bundleID:') == 1
assert re.search(r'if opensOnVirtualDesktop\s*\{\s*client.launch\(bundleID:', extract(screen, 'struct AppDrawer:'))
assert '!client.isSecondaryScene && client.active == .desktop && client.settings.host?.opensAppsOnVirtualDesktop == true' in screen
strip = extract(screen, 'struct WindowStrip:')
assert 'let windows = client.activationWindows' in strip
assert '.onChange(of: Set(windows.map(' in strip
assert 'let windows = client.orderedWindows' not in strip
for marker in ['struct WindowStrip:', 'struct AppDrawer:']:
    assert 'activateApplication(bundleID:' in extract(screen, marker)
assert 'client.selectDisplay(display)' in screen and 'client.select(.desktop)' in screen
secondary = (root/'iOSClient/IPadInteractiveScenes.swift').read_text()
assert 'ContentView(client: client' in secondary and 'InputOverlay(' not in secondary
assert 'RemoteDock(client: client)' in screen and '.safeAreaInset(edge: .bottom' in screen
assert 'AppDrawer(client: client' in screen
assert 'if !client.isSecondaryScene, let mac = client.appDrawerMacID' in screen
assert 'guard !client.isSecondaryScene, mac == client.appDrawerMacID' in screen

# 메인 스레드 철회 hook도 실제 소스에 있어야 한다. 테스트용 callback만으로 통과시키지 않는다.
for marker in ['@Published var active:', 'var connection: NWConnection?',
               'private var visionInputPermit:', '@Published private(set) var visionInputBinding', 'private var moving:']:
    assert 'revokeMenuRequests()' in extract(source, marker), marker
    assert 'cancelApplicationActivation(' in extract(source, marker), marker
assert 'self.receiveMenus(menu, from: from)' in source
methods = ['func subscribeToMenus()', 'func fetchTopMenu(', 'func fetchMenu(_ row:',
           'private func fetchMenu(id:', 'func pressMenuItem(', 'private func captureMenuTarget()',
           'private func menuRequestTarget()', 'private func sendMenuRequest(', 'private func revokeMenuRequests()',
           'private func receiveMenus(', 'private func finishMenus(', 'private var menusTimeout:',
           'private func scheduleMenusExpiry()', 'private func expireMenus()', 'func resetMenus()',
           'func menusMoved()', 'private func nextMenuToken()', 'private func runningChanged()', 'func pictureInPictureChanged(', 'var canActivateApplication:', 'var applicationActivationMessage:',
           'private func acceptsActivationDisplay(', 'private var applicationActivationUnavailableReason:', 'private func observeApplicationActivationCatalog(', 'private func captureApplicationActivationTarget()',
           'func activateApplication(', 'private func receiveApplicationActivation(', 'private func cancelApplicationActivation(',
           'private func scheduleActivationExpiry(', 'private func expireApplicationActivation(', 'var orderedWindows:', 'var activationWindows:',
           'func moveWindow(', 'func canCommandWindow(', 'func otherMacWindows(', 'private func showGlobalWindowFocusFeedback(', 'private func invalidatePresentedInput()']
selected = select_platform('\n'.join(extract(source, m) for m in methods), vision=False, ios=True)
fields = extract(source, 'private struct MenuTarget:') + '''
    private var menuTarget: MenuTarget?
    private var menuSubmissions: [Int: SessionLink.Submission] = [:]
    private var revokingMenuRequests = false
'''
permit = select_platform(extract(source, 'private var visionInputPermit:'), vision=False, ios=True)
binding = select_platform(extract(source, '@Published private(set) var visionInputBinding'), vision=False, ios=True).replace('@Published ', '')
pause = select_platform(extract(source, 'var inputPaused ='), vision=False, ios=True)
held = extract(source, 'private var deviceInputHeld:')
pip_only = extract(source, 'var shownOnlyInPictureInPicture:')
activation = extract(source, 'private func observePictureActivation()')
deactivation = activation.rsplit('guard let self, ours(note) else { return }', 1)[1].split('\n            }', 1)[0]
scene_observer = 'func fixtureSceneDeactivation() {' + deactivation + '\n}\n'

voiceReply = source.split('case .skyfallResult:', 1)[1].split('#endif', 1)[0]
fields += '\n    enum VoicePhase' + source.split('    enum VoicePhase', 1)[1].split('#endif', 1)[0].replace('@Published ', '')
fields += '\n    @MainActor\n    func startVoiceCommand()' + source.split('    func startVoiceCommand()', 1)[1].split('#endif', 1)[0]
fixture = r'''
import Foundation
import StreamProtocol

struct AVCaptureDevice {
    enum Media { case audio }
    static var allowed = true
    static func requestAccess(for: Media) async -> Bool { allowed }
}
class IPadMicrophoneCapture {
    static var busy = false
    struct Busy: Error {}
    func start(sampleRate: Int, emitBatch: @escaping @Sendable ([IPadMicrophonePCMFrame]) -> Void) async throws {
        if Self.busy { throw Busy() }
    }
    func stop() throws {}
}
final class UIImage { let bytes: Data; init?(data: Data) { bytes = data } }
final class NWConnection {
    enum Completion { case contentProcessed((Error?) -> Void) }
    var writes: [Data] = []
    func send(content: Data?, completion: Completion) {
        if let content { writes.append(content) }
        if case .contentProcessed(let done) = completion { DispatchQueue.main.async { done(nil) } }
    }
}
final class MacMenuHub {
    static let shared = MacMenuHub()
    var changes = 0
    func menusChanged(_ client: StreamClient) { changes += 1 }
}
// UIKit/renderer/audio facade는 호출만 기록한다. 실제 readiness·소리·입력은 만들지 않는다.
final class DisplayProbe {
    struct Window { var windowScene: Int? }
    let window: Window? = nil
    var calls = 0
    func setPictureInPictureActive(_ value: Bool) { calls += 1 }
    func setFrozen(_ value: Bool) { calls += 1 }
    func checkLayer(_ reason: String) { calls += 1 }
    func setPresentation(epoch: VideoEpoch?, peer: ObjectIdentifier?, modern: Bool) { calls += 1 }
}
final class SoundProbe {
    var calls = 0
    func setPictureInPicture(_ state: PictureInPicturePolicy.State) { calls += 1 }
}
final class RecoveryProbe {
    var leaves = 0
    func leftForeground() { leaves += 1 }
}
enum PenStrokes { struct Palm {} }
func askDefaultExtendedDesktop() {}
final class StreamClient {
    var palm = PenStrokes.Palm()
    func suspendPen() {}
    func endSessionIfAway(from: PictureInPicturePolicy.State, to: PictureInPicturePolicy.State) {}
    static func screenFacts(_ scene: Int?) -> ViewportScreen? { nil }
    let displayView = DisplayProbe(), sound = SoundProbe(), keyframeRecovery = RecoveryProbe()
    var keyframeAskWork: DispatchWorkItem?
    var appInBackground = false
    func considerKeyframeAsk() {}
    func pictureBackInSill() {}
    var workScreenWanted = false
    var unprotectedSince: Double?

    var lockView = false
    var interactivePrimaryTarget: Int? = 1
    var observedVoiceID: UUID? { voiceID }
    func mockVoice(_ count: Int, sound: Bool = true) {
        guard let id = voiceID else { return }
        let samples = Data(repeating: sound ? 55 : 0, count: 1920)
        hear(Array(repeating: .init(sequence: 1, frameCount: 960, pcm: samples), count: count), id: id)
    }
    func receiveVoice(_ data: Data, peer: NWConnection) {
''' + voiceReply + r'''
    }
    var applicationActivationCapability: Int?
    var displayScopedApplicationActivationCapability: Int?
    var isSecondaryScene = false
    var secondaryPhysicalInputReady = true
    var secondaryPeerAllowed = true
    struct Session { var macID: String? = "fixture" }
    var session: Session? = Session()
    func secondaryPeerIsAllowed(_ peer: NWConnection, macID: String?) -> Bool { secondaryPeerAllowed }
    var activeDisplayID: UInt32?
    var displayInventoryID: UUID?
    var displays: [DisplayInfo] = []
    var displaySelectionReady = true
    let fixtureInventory = UUID()
    var icons: [String: UIImage] = [:]
    var lastViewport: Viewport?
    var viewportHeld: Viewport?
    final class LocalCursor { var wanted: Bool? }
    let localCursorState = LocalCursor()
    var awayCapsFrameRate = false
    static func wantedFPS(remote: Bool) -> Int { 60 }
    func reconcileExtendedDesktopIntent() {}

    var applicationActivationStatus: String?
    private var applicationActivationCatalog: ApplicationActivationCatalog?
    private var pendingApplicationActivation: PendingApplicationActivation?
    private var applicationActivationExpiry: DispatchWorkItem?
    var windows: [WindowInfo] = []
    var windowOrder: [UInt32] = []
    private var applicationActivationWindowIDs: Set<UInt32>?
    private var moveWindowToSelectedDisplayAvailable = false
    private var globalWindowFocusToken: UUID?
    var globalWindowFocusFeedback: String?
    private var globalWindowFocusFeedbackExpiry: DispatchWorkItem?
    var dockApps: [AppInfo] = []
    var apps: [AppInfo] = []
    var sourceIntents = 101, choicesSent = 202
    var actions = 0
    func noteAction() { actions += 1 }
    func activationCatalog(_ epoch: VideoEpoch?, peer: NWConnection, capability: Int? = 1, generation: String? = nil,
                           scoped: Int? = 1, displayID: UInt32? = 7, inventory: UUID? = nil, role: String? = nil,
                           activationIDs: [UInt32]? = nil, additionalWindows: [WindowInfo] = [], globalFocus: Int? = nil,
                           moveWindow: Int? = nil, isMain: Bool = false) {
        activeDisplayID = active == .desktop ? displayID : nil
        displayInventoryID = active == .desktop ? (inventory ?? fixtureInventory) : nil
        displays = activeDisplayID.map { [DisplayInfo(id: $0, name: "fixture", width: 1920, height: 1080, isMain: isMain, role: role)] } ?? []
        windows = [WindowInfo(id: 42, title: "Test", appName: "Finder", bundleID: "com.apple.finder", width: 100, height: 100)] + additionalWindows
        dockApps = [AppInfo(name: "Finder", bundleID: "com.apple.finder")]
        apps = [AppInfo(name: "Closed", bundleID: "org.test.closed")]
        var catalog = WindowList(macName: "Test", windows: windows, active: active,
            inputGeneration: generation ?? epoch?.generation, videoEpoch: epoch, displaySelection: 1, displays: displays, displayInventoryID: displayInventoryID,
            activeDisplayID: activeDisplayID, dockApps: dockApps, appActivation: capability,
            displayScopedAppActivation: scoped)
        catalog.activationWindowIDs = activationIDs
        catalog.globalWindowFocus = globalFocus
        catalog.moveWindowToSelectedDisplay = moveWindow
        observeApplicationActivationCatalog(catalog, from: peer)
    }
    func finishActivation(_ result: ApplicationActivationResult, from peer: NWConnection) { receiveApplicationActivation(result, from: peer) }
    func fireQueueExpiry() { applicationActivationExpiry?.perform() }
    var activationPending: Bool { pendingApplicationActivation != nil }
    func showActivationEpoch(_ epoch: VideoEpoch) {
        visionInputBinding = .presented(epoch)
        visionInputPermit = UUID()
        _ = link.setInputPermit(visionInputPermit, epoch: epoch.id)
    }
    let link = SessionLink()
    let queue = DispatchQueue(label: "pure.menu.scope")
    var connected = true, appInForeground = true
    var sceneInFront = true
    var pictureInPictureState = PictureInPicturePolicy.State.off
    var audioReconciles = 0
    func reconcileDesiredAudio() { audioReconciles += 1 }
    func releaseOwedPointerMove() {}
    var capturedPermit: UUID? { visionInputPermit }
    var moving: Int?
    var active = StreamSource.desktop { didSet { if oldValue != active { revokeMenuRequests() } } }
    var onInputAdmissionChanged: (() -> Void)?
    var onCaretMayMove: (() -> Void)?
    var macName = "Fixture Mac"
    var settingsTimeout = 4.0
    var menus = MacMenuState()
    private var menuCompletions: [Int: (MacMenuState.Content) -> Void] = [:]
    private var menuKey = 0, menuToken = 1
    private var menusExpiry: DispatchWorkItem?
    var refusals: [MacMenuState.Refusal] = []
    var connection: NWConnection? {
        get { link.connection }
        set { if link.connection !== newValue { revokeMenuRequests() }; link.connection = newValue }
    }
    func flushPendingMove() {}
    func cancelVisionInputs() {}
    func menuRefused(_ refusal: MacMenuState.Refusal) { refusals.append(refusal) }
    func send(_ kind: StreamMessageKind, payload: Data) {
        link.send(StreamMessage(kind: kind, timestamp: 0, isKeyframe: false, payload: payload).serialized())
    }
    func install(_ epoch: VideoEpoch?, peer: NWConnection, presented: Bool = true, legacy: Bool = false) {
        connection = peer
        link.observeInputEpoch(epoch?.id, modern: !legacy)
        active = epoch?.source ?? .desktop
        if legacy { visionInputBinding = .confirmedLegacy }
        else if let epoch { visionInputBinding = presented ? .presented(epoch) : .awaitingPresentation(epoch) }
        else { visionInputBinding = .awaitingPresentation(nil) }
        if presented { visionInputPermit = UUID(); _ = link.setInputPermit(visionInputPermit, epoch: epoch?.id) }
    }
    func observe(_ m: MacMenu, from peer: NWConnection) { receiveMenus(m, from: peer) }
    func open(_ completion: @escaping (MacMenuState.Content) -> Void) {
        fetchTopMenu(id: "2", title: "편집", builtVersion: 7, completion: completion)
    }
    func revoke() { visionInputPermit = nil }
    func nowExpire() { settingsTimeout = -1; expireMenus() }
    func becameBackground() { appInBackground = true; runningChanged() }
    func beginActivationSelection() { invalidatePresentedInput() }
}
'''
activation_fields = '\n'.join(extract(source, marker) for marker in [
    'private struct ApplicationActivationDisplay:', 'private struct ApplicationActivationCatalog:', 'private struct ApplicationActivationTarget:', 'private struct PendingApplicationActivation {'])
receiver = source.split('        case .applicationActivationResult:\n', 1)[1].split('\n        case .', 1)[0]
activation_fields += '\nfunc deliverActivation(_ data: Data, peer: NWConnection) {\n' + receiver + '\n}\n'
for kind, following, name in [('appList','cursorKind','deliverApps'),('appIcon','appList','deliverIcon')]:
    body = source.split('        case .' + kind + ':\n', 1)[1].split('        case .' + following + ':', 1)[0]
    activation_fields += '\nfunc ' + name + '(_ data: Data, peer: NWConnection) {\n' + select_platform(body, vision=False, ios=True) + '\n}\n'
viewport = (root/'iOSClient/StreamClient+Viewport.swift').read_text()
activation_fields += '\n' + select_platform(extract(viewport, 'func sendViewport('), vision=False, ios=True)

fixture = fixture.rstrip()[:-1] + '\n'+activation_fields+'\n'+fields+'\n'+permit+'\n'+binding+'\n'+pause+'\n'+held+'\n'+pip_only+'\n'+scene_observer+'\n'+selected+'\n}\n'
geometry = 'enum HEVCDisplayView {\n' + extract((root/'iOSClient/HEVCDisplayView.swift').read_text(), 'static func videoRect(') + '\n}\n'
geometry += 'struct GeometryProbe { let screenScale: CGFloat? = nil; var bounds: CGRect; var videoSize: CGSize; var zoom = StreamZoom(); var fillPan: (() -> PicturePan?)? = nil\n'
geometry += extract((root/'iOSClient/InputOverlay.swift').read_text(), 'private var videoRect:').replace('private ', '') + '\n'
geometry += extract((root/'iOSClient/InputOverlay.swift').read_text(), 'private func normalized(').replace('private ', '') + '\n}\n'
geometry += extract(screen, 'enum IPadViewportSizing {') + '\n'
geometry += 'final class WorkspaceViewportProducer { let client: StreamClient; var panelSize: CGSize; var availableSize: CGSize; var textScale: Double?; var isPadDevice = true; var hiddenRoomSize = CGSize.zero; var pendingViewport: Task<Void, Never>?\n'
geometry += 'init(client: StreamClient, panel: CGSize, available: CGSize) { self.client = client; panelSize = panel; availableSize = available }\n'
geometry += select_platform(extract(screen, 'private func sendViewport(after'), vision=False, ios=True).replace('private ', '') + '\n}\n'
fixture += geometry

# b5bb9dd5 PeerStreamState.accepts 원문과 같은 predicate. capture/AX는 실행하지 않는다.
fixture += r'''
struct Host246Lane {
    var closed = false
    var pending: Bool?
    var epoch: VideoEpoch?
    func accepts(generation: String?, epoch: UUID?) -> Bool {
        guard !closed, pending == nil, let current = self.epoch else { return false }
        return generation == current.generation && epoch == current.id
    }
}
func epoch(_ source: StreamSource = .desktop) -> VideoEpoch {
    VideoEpoch(generation: UUID().uuidString, source: source,
      geometry: .init(x: 0, y: 0, width: 100, height: 100), width: 100, height: 100)
}
func top(_ e: VideoEpoch? = nil) -> MacMenu {
    MacMenu(version: 7, menus: [.init(id: "2", title: "편집", submenu: true)], generation: e?.generation, videoEpoch: e?.id)
}
func reply(_ e: VideoEpoch?, _ token: Int, stale: Bool = false) -> MacMenu {
    MacMenu(version: 7, answering: token, menu: "2", items: [.init(id: "2.1", title: "복사")],
            stale: stale, note: stale ? "App isn’t responding." : nil, generation: e?.generation, videoEpoch: e?.id)
}
func payload<T: Decodable>(_ data: Data, _ type: T.Type) -> T { Wire.decode(type, from: data.dropFirst(14))! }
var checks = 0
func check(_ ok: @autoclosure () -> Bool, _ name: String) {
    checks += 1; precondition(ok(), "FAIL " + name)
}
@main struct Check {
    @MainActor static func drain(_ c: StreamClient) async {
        c.queue.sync {}
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }
    @MainActor static func checkVoice() async {
        let e = epoch(), v = StreamClient(), q = NWConnection(), p = NWConnection()
        await v.startVoiceCommand()
        check(v.voicePhase == .idle, "no session")
        v.install(e, peer: q)
        AVCaptureDevice.allowed = false
        await v.startVoiceCommand()
        check(v.voicePhase == .idle, "permission")
        AVCaptureDevice.allowed = true
        IPadMicrophoneCapture.busy = true
        await v.startVoiceCommand()
        check(v.voicePhase == .idle, "busy")
        IPadMicrophoneCapture.busy = false
        await v.startVoiceCommand()
        check(v.voicePhase == .listening, "recording")
        v.mockVoice(6)
        v.cancelVoiceCommand()
        v.finishVoiceCommand()
        await drain(v)
        check(q.writes.isEmpty && v.voicePhase == .idle, "cancel before submit")
        await v.startVoiceCommand()
        v.mockVoice(3)
        v.finishVoiceCommand()
        await drain(v)
        check(q.writes.isEmpty && v.voicePhase == .idle, "too short")
        await v.startVoiceCommand()
        v.mockVoice(6)
        v.install(epoch(), peer: q)
        v.finishVoiceCommand()
        await drain(v)
        check(q.writes.isEmpty && v.voicePhase == .idle, "changed epoch")
        await v.startVoiceCommand()
        v.mockVoice(6)
        v.lockView = true
        v.finishVoiceCommand()
        await drain(v)
        check(q.writes.isEmpty && v.voicePhase == .idle, "lock")
        v.lockView = false
        await v.startVoiceCommand()
        let gateVoice = DispatchSemaphore(value: 0)
        v.queue.async { gateVoice.wait() }
        v.mockVoice(6)
        v.finishVoiceCommand()
        v.cancelVoiceCommand()
        gateVoice.signal()
        await drain(v)
        check(q.writes.isEmpty && v.voicePhase == .idle, "cancel before queue admission")
        await v.startVoiceCommand()
        let idVoice = v.observedVoiceID!
        v.mockVoice(6)
        v.mockVoice(17, sound: false)
        v.finishVoiceCommand()
        await drain(v)
        check(q.writes.count == 1 && v.voicePhase == .waiting, "one request on audio pause")
        let dataVoice = q.writes.first!
        check(StreamMessage.parseHeader(dataVoice.prefix(StreamMessage.headerLength))?.kind == .skyfallAudio, "audio kind")
        check(String(decoding:dataVoice.dropFirst(StreamMessage.headerLength).prefix(36), as: UTF8.self) == idVoice.uuidString, "uuid and pcm")
        func result(_ id: UUID) -> Data {
            try! JSONSerialization.data(withJSONObject: ["requestID": id.uuidString.lowercased(), "ok": true, "message": "테스트 완료"])
        }
        v.receiveVoice(result(UUID()), peer: q)
        v.receiveVoice(result(idVoice), peer: p)
        await drain(v)
        check(v.voicePhase == .waiting, "only expected peer and reply")
        v.receiveVoice(result(idVoice), peer: q)
        await drain(v)
        check(v.voicePhase == .idle && v.globalWindowFocusFeedback == "테스트 완료", "reply")
    }
    @MainActor static func main() async {
        await checkVoice()
        let e = epoch(), p = NWConnection(), c = StreamClient()
        c.connection = p; c.subscribeToMenus()
        let subscription = payload(p.writes.last!, FetchMenu.self)
        check(subscription.id == nil && subscription.generation == nil && subscription.videoEpoch == nil, "top subscription remains observational")
        c.observe(top(), from: p)
        var completions = 0
        c.open { _ in completions += 1 }; await drain(c)
        check(completions == 1 && p.writes.count == 1, "observation cannot admit missing presentation")
        c.install(e, peer: p, presented: false); c.observe(top(e), from: p)
        c.open { _ in completions += 1 }; await drain(c)
        check(completions == 2 && p.writes.count == 1, "unpresented epoch cannot send")
        c.install(e, peer: p); c.observe(top(e), from: p)
        c.open { _ in completions += 1 }; c.open { _ in completions += 1 }; await drain(c)
        let fetch = payload(p.writes.last!, FetchMenu.self), lane = Host246Lane(epoch: e)
        check(fetch.generation == e.generation && fetch.videoEpoch == e.id, "actual fetch restores scope")
        check(lane.accepts(generation: fetch.generation, epoch: fetch.videoEpoch), "Host246 accepts exact scope")
        check(!lane.accepts(generation: nil, epoch: nil), "Host246 rejects omitted scope")
        check(!lane.accepts(generation: UUID().uuidString, epoch: e.id), "Host246 rejects old generation")
        check(!lane.accepts(generation: e.generation, epoch: UUID()), "Host246 rejects old epoch")
        check(!Host246Lane(pending: true, epoch: e).accepts(generation: e.generation, epoch: e.id), "pending source never admitted")
        let other = NWConnection()
        c.observe(reply(e, fetch.token!), from: other)
        c.observe(reply(nil, fetch.token!), from: p)
        c.observe(reply(epoch(), fetch.token!), from: p)
        c.observe(reply(e, fetch.token! + 99), from: p)
        check(completions == 2, "wrong peer/missing scope/old scope/wrong token cannot settle")
        c.observe(reply(e, fetch.token!), from: p); c.observe(reply(e, fetch.token!), from: p)
        check(completions == 4, "joined fetch settles each callback exactly once")
        let row = MacMenuState.Row(kind: .item, id: "2.1", title: "복사", key: nil, enabled: true, mark: .off, version: 7)
        c.pressMenuItem(row); await drain(c)
        let press = payload(p.writes.last!, PressMenuItem.self)
        check(press.generation == e.generation && press.videoEpoch == e.id && press.token != fetch.token, "press uses captured scope and distinct token")
        check(lane.accepts(generation: press.generation, epoch: press.videoEpoch), "Host246 accepts scoped press")
        c.open { _ in completions += 1 }; await drain(c)
        let old = payload(p.writes.last!, FetchMenu.self)
        let next = epoch(.window(42)); c.install(next, peer: p); c.observe(top(next), from: p)
        check(completions == 5, "same-peer source change revokes pending")
        c.open { _ in completions += 1 }; await drain(c)
        let fresh = payload(p.writes.last!, FetchMenu.self)
        c.observe(reply(e, old.token!), from: p)
        check(completions == 5, "old source response cannot settle new token")
        c.observe(reply(next, fresh.token!), from: p)
        check(completions == 6, "fresh source response settles")
        check(c.link.hold(p), "fixture holds actual SessionLink")
        c.open { _ in completions += 1 }; await drain(c)
        let sent = p.writes.count
        c.connection = other; _ = c.link.adopt(other); await drain(c)
        check(completions == 7, "peer replacement completes pending once")
        check(p.writes.count == sent && other.writes.isEmpty, "queued source request never migrates peers")
        c.install(next, peer: other); c.observe(top(next), from: other)
        c.open { _ in completions += 1 }; await drain(c)
        let latest = payload(other.writes.last!, FetchMenu.self)
        c.revoke(); check(completions == 8, "presentation permit loss revokes pending")
        c.observe(reply(next, latest.token!), from: other); await drain(c)
        check(completions == 8, "late callback after permit revoke remains once")
        c.install(next, peer: other); c.observe(top(next), from: other)
        c.open { _ in completions += 1 }; await drain(c)
        let beforeTimeout = completions; c.nowExpire()
        check(completions == beforeTimeout + 1, "unchanged timeout settles network silence")
        c.install(next, peer: other); c.observe(top(next), from: other)
        var stale = false
        c.open { content in if case .sections(let sections, _) = content { stale = sections.flatMap { $0 }.contains { $0.kind == .note && $0.title == "App isn’t responding." } } }; await drain(c)
        let refusal = payload(other.writes.last!, FetchMenu.self)
        c.observe(reply(next, refusal.token!, stale: true), from: other)
        check(stale, "explicit host notAnswering differs from local network timeout")
        let legacy = StreamClient(), legacyPeer = NWConnection()
        legacy.install(nil, peer: legacyPeer, legacy: true); legacy.observe(top(), from: legacyPeer)
        var legacyDone = 0; legacy.open { _ in legacyDone += 1 }; await drain(legacy)
        let legacyFetch = payload(legacyPeer.writes.last!, FetchMenu.self)
        check(legacyFetch.generation == nil && legacyFetch.videoEpoch == nil, "legacy never invents modern epoch")
        legacy.observe(reply(nil, legacyFetch.token!), from: legacyPeer)
        check(legacyDone == 1, "legacy response stays on legacy peer")
        legacy.install(e, peer: legacyPeer, presented: false); legacy.observe(top(), from: legacyPeer)
        let legacyWrites = legacyPeer.writes.count; legacy.open { _ in legacyDone += 1 }; await drain(legacy)
        check(legacyPeer.writes.count == legacyWrites, "legacy top cannot upgrade modern missing proof")
        let held = StreamClient(), heldPeer = NWConnection()
        held.install(e, peer: heldPeer); held.observe(top(e), from: heldPeer)
        held.inputPaused = true
        var heldDone = 0; held.open { _ in heldDone += 1 }; await drain(held)
        check(heldDone == 1 && heldPeer.writes.isEmpty, "tour/PiP input gate also blocks menu effects")
        held.inputPaused = false
        check(held.link.hold(heldPeer), "same-peer queue hold")
        held.open { _ in heldDone += 1 }; held.queue.sync {}
        held.install(next, peer: heldPeer); held.observe(top(next), from: heldPeer)
        held.open { _ in heldDone += 1 }; _ = held.link.unhold(heldPeer); await drain(held)
        check(heldDone == 2 && heldPeer.writes.count == 1, "same-peer old queued scope cancelled without cancelling fresh request")
        let heldFetch = payload(heldPeer.writes.last!, FetchMenu.self)
        check(heldFetch.generation == next.generation && heldFetch.videoEpoch == next.id, "held queue contains only new epoch")
        held.observe(reply(next, heldFetch.token!), from: heldPeer)
        check(heldDone == 3, "late cancellation callback cannot revoke new target")
        let nested = StreamClient(), nestedPeer = NWConnection()
        nested.install(e, peer: nestedPeer); nested.observe(top(e), from: nestedPeer)
        var nestedDone = 0, secondChanged = false
        nested.open { _ in nestedDone += 1; nested.install(next, peer: nestedPeer) }
        nested.open { value in nestedDone += 1; secondChanged = value == .message(MacMenuState.changedNote) }
        await drain(nested)
        let nestedFetch = payload(nestedPeer.writes.last!, FetchMenu.self)
        nested.observe(reply(e, nestedFetch.token!), from: nestedPeer)
        check(nestedDone == 2 && secondChanged, "source change inside first completion cannot deliver stale rows to joined callback")
        let paused = StreamClient(), pausedPeer = NWConnection()
        paused.install(e, peer: pausedPeer); paused.observe(top(e), from: pausedPeer)
        check(paused.link.hold(pausedPeer), "P1 actual SessionLink hold")
        paused.pressMenuItem(row); paused.queue.sync {}
        let writesBeforePause = pausedPeer.writes.count, permitBeforePause = paused.capturedPermit
        paused.inputPaused = true
        _ = paused.link.unhold(pausedPeer); await drain(paused)
        let pressSent = pausedPeer.writes.count - writesBeforePause
        print("P1 OBSERVATION hold→press enqueue→inputPaused(true)→unhold: sent=\(pressSent), samePermit=\(paused.capturedPermit == permitBeforePause), audioObserver=\(paused.audioReconciles)")
        fflush(stdout)
        check(pressSent == 0, "P1 queued press must not escape after actual inputPaused observer")
        check(paused.capturedPermit == permitBeforePause, "pause cancels only menu submissions without minting or revoking input proof")
        paused.inputPaused = false; await drain(paused)
        check(pausedPeer.writes.count == writesBeforePause, "unpause never replays cancelled press")
        paused.pressMenuItem(row); await drain(paused)
        check(pausedPeer.writes.count == writesBeforePause + 1, "fresh user request works after pause ends")
        let queued = StreamClient(), queuedPeer = NWConnection(), queueGate = DispatchSemaphore(value: 0)
        queued.install(e, peer: queuedPeer); queued.observe(top(e), from: queuedPeer)
        queued.queue.async { queueGate.wait() }
        queued.pressMenuItem(row)
        queued.inputPaused = true
        queueGate.signal(); await drain(queued)
        check(queuedPeer.writes.isEmpty, "pause before queue admission cancels unclaimed submission")
        let renewed = StreamClient(), renewedPeer = NWConnection()
        renewed.install(e, peer: renewedPeer); renewed.observe(top(e), from: renewedPeer)
        check(renewed.link.hold(renewedPeer), "same-permit pause holds real link")
        renewed.pressMenuItem(row); renewed.queue.sync {}
        renewed.inputPaused = true; renewed.inputPaused = false
        renewed.pressMenuItem(row); _ = renewed.link.unhold(renewedPeer); await drain(renewed)
        check(renewedPeer.writes.count == 1, "old cancellation callback cannot cancel fresh same-permit request")
        let background = StreamClient(), backgroundPeer = NWConnection()
        background.install(e, peer: backgroundPeer); background.observe(top(e), from: backgroundPeer)
        check(background.link.hold(backgroundPeer), "background holds real link")
        background.pressMenuItem(row); background.queue.sync {}
        background.becameBackground()
        _ = background.link.unhold(backgroundPeer); await drain(background)
        check(backgroundPeer.writes.isEmpty && !background.appInForeground, "actual runningChanged authority cancels pending foreground request")
        let pip = StreamClient(), pipPeer = NWConnection()
        pip.install(e, peer: pipPeer); pip.observe(top(e), from: pipPeer)
        check(pip.link.hold(pipPeer), "PiP holds real link")
        pip.pressMenuItem(row); pip.queue.sync {}; pip.sceneInFront = false
        pip.pictureInPictureChanged(from: .off, to: .init(active: true, paused: false))
        _ = pip.link.unhold(pipPeer); await drain(pip)
        check(pipPeer.writes.isEmpty && pip.shownOnlyInPictureInPicture && pip.sound.calls == 1, "actual PiP authority cancels pending press without a renderer proof callback")
        let scene = StreamClient(), scenePeer = NWConnection()
        scene.install(e, peer: scenePeer); scene.observe(top(e), from: scenePeer)
        check(scene.link.hold(scenePeer), "scene deactivation holds real link")
        scene.pressMenuItem(row); scene.queue.sync {}
        scene.fixtureSceneDeactivation(); scene.sceneInFront = false
        _ = scene.link.unhold(scenePeer); await drain(scene)
        check(scenePeer.writes.isEmpty && scene.keyframeRecovery.leaves == 1, "actual own-scene observer body cancels pending press")
        scene.pressMenuItem(row); await drain(scene)
        check(scenePeer.writes.isEmpty, "inactive scene cannot capture a fresh request")
        let pausedFetch = StreamClient(), pausedFetchPeer = NWConnection()
        pausedFetch.install(e, peer: pausedFetchPeer); pausedFetch.observe(top(e), from: pausedFetchPeer)
        var pausedCallbacks = 0
        check(pausedFetch.link.hold(pausedFetchPeer), "pause callback holds real link")
        pausedFetch.open { _ in pausedCallbacks += 1 }; pausedFetch.open { _ in pausedCallbacks += 1 }
        pausedFetch.queue.sync {}; pausedFetch.inputPaused = true
        _ = pausedFetch.link.unhold(pausedFetchPeer); await drain(pausedFetch)
        check(pausedCallbacks == 2 && pausedFetchPeer.writes.isEmpty, "pause settles joined fetch callbacks once and cancels queued fetch")

        check(StreamMessageKind.activateApplication.rawValue == 227 && StreamMessageKind.applicationActivationResult.rawValue == 228, "activation wire kinds exact")
        check(StreamMessage.clientPayloadLimit(for: .activateApplication) == 4096 && StreamMessage.hostPayloadLimit(for: .applicationActivationResult) == 4096, "activation payload caps exact")
        check(StreamMessage.clientPayloadLimit(for: .applicationActivationResult) == -1 && StreamMessage.hostPayloadLimit(for: .activateApplication) == -1, "wrong activation direction rejected")
        let activate = StreamClient(), activatePeer = NWConnection()
        activate.install(e, peer: activatePeer); activate.activationCatalog(e, peer: activatePeer, capability: nil)
        activate.activateApplication(bundleID: "com.apple.finder"); await drain(activate)
        check(activatePeer.writes.isEmpty && activate.applicationActivationMessage?.contains("지원하지") == true, "old host receives no fallback and shows unsupported")
        activate.activationCatalog(e, peer: activatePeer, capability: 2)
        activate.activateApplication(bundleID: "com.apple.finder"); await drain(activate)
        check(activatePeer.writes.isEmpty, "unknown capability fails closed")
        activate.activationCatalog(e, peer: activatePeer)
        let originalSource = activate.active, originalPermit = activate.capturedPermit
        activate.activateApplication(bundleID: "com.apple.finder"); await drain(activate)
        let appRequest = payload(activatePeer.writes.last!, ActivateApplication.self)
        check(StreamMessage.parseHeader(activatePeer.writes.last!)?.kind == .activateApplication, "app activation uses only kind227")
        check(appRequest.generation == e.generation && appRequest.videoEpoch == e.id && appRequest.bundleID == "com.apple.finder" && appRequest.windowID == nil, "app activation carries exact admitted source")
        check(activate.active == originalSource && activate.capturedPermit == originalPermit && activate.sourceIntents == 101 && activate.choicesSent == 202, "app activation never changes capture or creates source intent")
        let requestCount = activatePeer.writes.count
        activate.activateApplication(bundleID: "com.apple.finder"); await drain(activate)
        check(activatePeer.writes.count == requestCount, "pending activation is not duplicated")
        activate.finishActivation(.init(requestID: UUID(), status: .activated), from: activatePeer)
        activate.finishActivation(.init(requestID: appRequest.requestID, status: .activated), from: NWConnection())
        check(activate.activationPending, "wrong nonce or peer cannot finish activation")
        activate.finishActivation(.init(requestID: appRequest.requestID, status: .activated), from: activatePeer)
        check(!activate.activationPending && activate.applicationActivationStatus == "선택한 모니터에서 앱을 활성화했습니다.", "matching host result alone reports activation")
        activate.finishActivation(.init(requestID: appRequest.requestID, status: .failed), from: activatePeer)
        check(activate.applicationActivationStatus == "선택한 모니터에서 앱을 활성화했습니다.", "duplicate late result cannot overwrite terminal status")
        activate.activateApplication(bundleID: "com.apple.finder", windowID: 42); await drain(activate)
        let windowRequest = payload(activatePeer.writes.last!, ActivateApplication.self)
        check(windowRequest.windowID == 42 && windowRequest.videoEpoch == e.id, "window tap preserves precise windowID and source epoch")
        activate.finishActivation(.init(requestID: windowRequest.requestID, status: .refused, note: "거부됨"), from: activatePeer)
        check(activate.applicationActivationStatus == "거부됨", "refused is explicit, never launch/select fallback")
        let beforeBadWindow = activatePeer.writes.count
        activate.activateApplication(bundleID: "org.test.closed", windowID: 42)
        activate.activateApplication(bundleID: "com.apple.finder", windowID: 99); await drain(activate)
        check(activatePeer.writes.count == beforeBadWindow && !activate.activationPending, "foreign/stale window cannot silently pick another window")
        activate.activateApplication(bundleID: "org.test.closed"); await drain(activate)
        let closedRequest = payload(activatePeer.writes.last!, ActivateApplication.self)
        check(closedRequest.bundleID == "org.test.closed" && StreamMessage.parseHeader(activatePeer.writes.last!)?.kind == .activateApplication, "closed-app entry uses same activation, not kind7")
        activate.finishActivation(.init(requestID: closedRequest.requestID, status: .failed), from: activatePeer)
        check(activate.applicationActivationStatus == "Mac 앱을 활성화하지 못했습니다.", "failed result shown without fake success")
        let awaiting = StreamClient(), awaitingPeer = NWConnection()
        awaiting.install(e, peer: awaitingPeer, presented: false); awaiting.activationCatalog(e, peer: awaitingPeer)
        awaiting.activateApplication(bundleID: "com.apple.finder"); await drain(awaiting)
        check(awaitingPeer.writes.isEmpty, "catalog epoch without displayed proof cannot activate")
        awaiting.showActivationEpoch(e)
        awaiting.activateApplication(bundleID: "com.apple.finder"); await drain(awaiting)
        check(awaitingPeer.writes.count == 1, "same catalog survives actual awaiting-to-presented observer and admits fresh proof")
        let none = StreamClient(), nonePeer = NWConnection()
        none.install(nil, peer: nonePeer, presented: false); none.active = .none
        none.activationCatalog(nil, peer: nonePeer, generation: "idle-A")
        none.activateApplication(bundleID: "com.apple.finder"); await drain(none)
        let idleRequest = payload(nonePeer.writes.last!, ActivateApplication.self)
        check(idleRequest.generation == "idle-A" && idleRequest.videoEpoch == nil && none.capturedPermit == nil, "stable none uses generation without inventing input permission")
        none.finishActivation(.init(requestID: idleRequest.requestID, status: .activated), from: nonePeer)
        check(none.active == .none && none.sourceIntents == 101 && none.choicesSent == 202, "none activation never selects capture")
        none.activationCatalog(nil, peer: nonePeer)
        let noneCount = nonePeer.writes.count
        none.activateApplication(bundleID: "com.apple.finder"); await drain(none)
        check(nonePeer.writes.count == noneCount, "none missing generation rejected")
        none.activationCatalog(nil, peer: nonePeer, generation: "idle-B")
        check(none.link.hold(nonePeer), "none selection holds real link")
        none.activateApplication(bundleID: "com.apple.finder"); none.queue.sync {}
        none.beginActivationSelection(); _ = none.link.unhold(nonePeer); await drain(none)
        check(nonePeer.writes.count == noneCount && !none.activationPending, "actual local selection boundary cancels none request")
        none.activateApplication(bundleID: "com.apple.finder"); await drain(none)
        check(nonePeer.writes.count == noneCount, "none cannot reuse old catalog while selection is pending")
        let legacyActivation = StreamClient(), legacyActivationPeer = NWConnection()
        legacyActivation.install(nil, peer: legacyActivationPeer, legacy: true); legacyActivation.activationCatalog(nil, peer: legacyActivationPeer, generation: "legacy")
        legacyActivation.activateApplication(bundleID: "com.apple.finder"); await drain(legacyActivation)
        check(legacyActivationPeer.writes.isEmpty, "window/desktop legacy cannot upgrade absent video epoch")
        let cancelledApp = StreamClient(), cancelledAppPeer = NWConnection()
        cancelledApp.install(e, peer: cancelledAppPeer); cancelledApp.activationCatalog(e, peer: cancelledAppPeer)
        check(cancelledApp.link.hold(cancelledAppPeer), "activation held by real link")
        cancelledApp.activateApplication(bundleID: "com.apple.finder"); cancelledApp.queue.sync {}
        cancelledApp.inputPaused = true; _ = cancelledApp.link.unhold(cancelledAppPeer); await drain(cancelledApp)
        check(cancelledAppPeer.writes.isEmpty && !cancelledApp.activationPending, "pause cancels held activation")
        cancelledApp.inputPaused = false
        cancelledApp.activateApplication(bundleID: "com.apple.finder"); await drain(cancelledApp)
        check(cancelledAppPeer.writes.count == 1, "fresh activation works after pause, without replay")
        let pendingNonce = payload(cancelledAppPeer.writes.last!, ActivateApplication.self).requestID
        cancelledApp.revoke()
        cancelledApp.finishActivation(.init(requestID: pendingNonce, status: .activated), from: cancelledAppPeer)
        check(cancelledApp.applicationActivationStatus == "앱 활성화 요청이 취소되었습니다.", "permit loss rejects late activated result")
        let switchedApp = StreamClient(), switchedPeer = NWConnection(), replacementPeer = NWConnection()
        switchedApp.install(e, peer: switchedPeer); switchedApp.activationCatalog(e, peer: switchedPeer)
        check(switchedApp.link.hold(switchedPeer), "peer replacement holds activation")
        switchedApp.activateApplication(bundleID: "com.apple.finder"); switchedApp.queue.sync {}
        switchedApp.connection = replacementPeer; _ = switchedApp.link.adopt(replacementPeer); await drain(switchedApp)
        check(switchedPeer.writes.isEmpty && replacementPeer.writes.isEmpty, "activation never migrates to replacement peer")
        let timeout = StreamClient(), timeoutPeer = NWConnection()
        timeout.install(e, peer: timeoutPeer); timeout.activationCatalog(e, peer: timeoutPeer)
        check(timeout.link.hold(timeoutPeer), "timeout holds activation")
        timeout.settingsTimeout = 0.25
        timeout.activateApplication(bundleID: "com.apple.finder"); timeout.queue.sync {}
        try? await Task.sleep(for: .milliseconds(400))
        check(!timeout.activationPending, "an unsent Dock request still expires on the queue")
        _ = timeout.link.unhold(timeoutPeer); await drain(timeout)
        check(timeoutPeer.writes.isEmpty && timeout.applicationActivationStatus == "Mac의 앱 활성화 응답이 없습니다.", "timeout cancels queued effect without retry")
        let wireReceiver = StreamClient(), wirePeer = NWConnection()
        wireReceiver.install(e, peer: wirePeer); wireReceiver.activationCatalog(e, peer: wirePeer)
        wireReceiver.activateApplication(bundleID: "com.apple.finder"); await drain(wireReceiver)
        let wireNonce = payload(wirePeer.writes.last!, ActivateApplication.self).requestID
        wireReceiver.deliverActivation(Data(repeating: 32, count: 4097), peer: wirePeer)
        wireReceiver.deliverActivation(Data(("{\"requestID\":\""+wireNonce.uuidString+"\",\"status\":\"unknown\"}").utf8), peer: wirePeer)
        await drain(wireReceiver)
        check(wireReceiver.activationPending, "actual receiver rejects oversized and unknown status")
        wireReceiver.deliverActivation(Wire.encode(ApplicationActivationResult(requestID: wireNonce, status: .activated)), peer: wirePeer)
        await drain(wireReceiver)
        check(!wireReceiver.activationPending, "actual result decode reaches scoped receiver")
        let oldApp = Wire.decode(AppInfo.self, from: Data(#"{"name":"A","bundleID":"a"}"#.utf8))!
        check(oldApp.isRunning == nil, "old host running state remains unknown")
        let scopedWindows = StreamClient(), scopedWindowsPeer = NWConnection()
        let extra = [43, 44].map {
            WindowInfo(id: UInt32($0), title: "Another", appName: "Finder",
                       bundleID: "com.apple.finder", width: 100, height: 100)
        }
        scopedWindows.install(e, peer: scopedWindowsPeer)
        scopedWindows.activationCatalog(e, peer: scopedWindowsPeer, additionalWindows: extra)
        check(scopedWindows.activationWindows.map(\.id) == [42, 43, 44], "legacy catalog keeps previous strip")
        scopedWindows.activationCatalog(e, peer: scopedWindowsPeer, activationIDs: [44, 42, 42, 301], additionalWindows: extra)
        check(scopedWindows.activationWindows.map(\.id) == [42, 44] && scopedWindows.windows.map(\.id) == [42, 43, 44],
              "strip intersects Host candidates with catalog, preserving order and the global catalog")
        scopedWindows.moveWindow(44, to: 0)
        check(scopedWindows.activationWindows.map(\.id) == [44, 42] && scopedWindows.orderedWindows.map(\.id) == [44, 43, 42],
              "strip reorder leaves the other display's slot in place")
        scopedWindows.activateApplication(bundleID: "com.apple.finder", windowID: 43)
        await drain(scopedWindows)
        check(scopedWindowsPeer.writes.isEmpty, "exact window outside this display cannot send")
        check(scopedWindows.link.hold(scopedWindowsPeer), "activation test holds the actual link")
        scopedWindows.activateApplication(bundleID: "com.apple.finder", windowID: 44)
        scopedWindows.queue.sync {}
        scopedWindows.activationCatalog(e, peer: scopedWindowsPeer, activationIDs: [], additionalWindows: extra)
        _ = scopedWindows.link.unhold(scopedWindowsPeer)
        await drain(scopedWindows)
        check(scopedWindows.activationWindows.isEmpty && scopedWindowsPeer.writes.isEmpty && !scopedWindows.activationPending,
              "authoritative empty scope clears the strip and cancels a held exact request")
        scopedWindows.activateApplication(bundleID: "com.apple.finder")
        await drain(scopedWindows)
        check(scopedWindowsPeer.writes.count == 1 && payload(scopedWindowsPeer.writes[0], ActivateApplication.self).windowID == nil,
              "empty exact-window scope does not block Dock app requests")
        let scopedNonce = payload(scopedWindowsPeer.writes[0], ActivateApplication.self).requestID
        scopedWindows.finishActivation(.init(requestID: scopedNonce, status: .activated), from: scopedWindowsPeer)
        scopedWindows.activationCatalog(e, peer: scopedWindowsPeer, activationIDs: [42], additionalWindows: extra)
        scopedWindows.activationCatalog(e, peer: NWConnection(), activationIDs: [], additionalWindows: extra)
        check(scopedWindows.activationWindows.map(\.id) == [42], "foreign peer cannot replace confirmed candidates")
        scopedWindows.onCaretMayMove = {
            scopedWindows.activationCatalog(e, peer: scopedWindowsPeer, activationIDs: [], additionalWindows: extra)
        }
        scopedWindows.activateApplication(bundleID: "com.apple.finder", windowID: 42)
        await drain(scopedWindows)
        check(scopedWindowsPeer.writes.count == 1, "catalog withdrawal before enqueue prevents exact send")
        scopedWindows.onCaretMayMove = nil
        let otherEpoch = epoch(.window(42))
        scopedWindows.install(otherEpoch, peer: scopedWindowsPeer)
        scopedWindows.activationCatalog(otherEpoch, peer: scopedWindowsPeer, activationIDs: [], additionalWindows: extra)
        check(scopedWindows.activationWindows.map(\.id) == [44, 43, 42], "individual-window source ignores desktop candidates")
        let focus = StreamClient(), focusPeer = NWConnection()
        focus.install(e, peer: focusPeer)
        focus.activationCatalog(e, peer: focusPeer, activationIDs: [42], additionalWindows: extra)
        check(focus.otherMacWindows(for: "com.apple.finder") == nil, "old host does not advertise exact global focus")
        focus.activateApplication(bundleID: "com.apple.finder", windowID: 43, globalFocusToken: UUID())
        await drain(focus)
        check(focusPeer.writes.isEmpty, "old host never receives explicit cross-display focus")
        focus.activationCatalog(e, peer: focusPeer, activationIDs: nil, additionalWindows: extra, globalFocus: 1)
        check(focus.otherMacWindows(for: "com.apple.finder") == nil, "global focus needs authoritative desktop candidates")
        focus.activationCatalog(e, peer: focusPeer, activationIDs: [42], additionalWindows: extra, globalFocus: 1)
        check(focus.otherMacWindows(for: "com.apple.finder")?.windows.map(\.id) == [43, 44], "exact menu excludes same display windows")
        let token = focus.otherMacWindows(for: "com.apple.finder")!.token
        focus.activateApplication(bundleID: "com.apple.finder", windowID: 42, globalFocusToken: token)
        focus.activateApplication(bundleID: "com.apple.finder", globalFocusToken: token)
        focus.activateApplication(bundleID: "org.test.closed", windowID: 43, globalFocusToken: token)
        await drain(focus)
        check(focusPeer.writes.isEmpty, "no global focus for local window, absent id, or wrong app")
        check(focus.link.hold(focusPeer), "test holds actual SessionLink")
        focus.activateApplication(bundleID: "com.apple.finder", windowID: 43, globalFocusToken: token)
        focus.queue.sync {}
        focus.activationCatalog(e, peer: focusPeer, activationIDs: [42, 43], additionalWindows: extra, globalFocus: 1)
        _ = focus.link.unhold(focusPeer)
        await drain(focus)
        check(focusPeer.writes.isEmpty && !focus.activationPending, "window moving to current screen cancels held remote focus")
        focus.activateApplication(bundleID: "com.apple.finder", windowID: 44, globalFocusToken: token)
        await drain(focus)
        let globalRequest = payload(focusPeer.writes.last!, ActivateApplication.self)
        check(globalRequest.windowID == 44 && globalRequest.displayID == nil && globalRequest.displayInventoryID == nil &&
              globalRequest.videoEpoch == e.id && globalRequest.generation == e.generation &&
              focus.active == .desktop && focus.sourceIntents == 101, "exact global focus preserves current capture and its input scope")
        focus.finishActivation(.init(requestID: globalRequest.requestID, status: .activated), from: focusPeer)
        check(!focus.activationPending && focus.globalWindowFocusFeedback == "Mac에서 창을 앞으로 가져왔습니다.", "same peer confirms global result with transient feedback")
        check(focus.link.hold(focusPeer), "capability withdrawal test holds actual SessionLink")
        focus.activateApplication(bundleID: "com.apple.finder", windowID: 44, globalFocusToken: token)
        focus.queue.sync {}
        focus.activationCatalog(e, peer: focusPeer, activationIDs: [42], additionalWindows: extra, globalFocus: nil)
        _ = focus.link.unhold(focusPeer)
        await drain(focus)
        check(focusPeer.writes.count == 1 && !focus.activationPending, "withdrawn capability cancels queued global focus")
        let refreshed = epoch()
        focus.install(refreshed, peer: focusPeer)
        focus.activationCatalog(refreshed, peer: focusPeer, activationIDs: [42], additionalWindows: extra, globalFocus: 1)
        check(focus.otherMacWindows(for: "com.apple.finder")?.token != token, "new epoch rotates menu token")
        focus.activateApplication(bundleID: "com.apple.finder", windowID: 44, globalFocusToken: token)
        await drain(focus)
        check(focusPeer.writes.count == 1, "old menu cannot send against the new epoch")
        let oldPermitMenu = focus.otherMacWindows(for: "com.apple.finder")!
        focus.showActivationEpoch(refreshed)
        check(focus.otherMacWindows(for: "com.apple.finder")?.token != oldPermitMenu.token,
              "renewed presentation permit invalidates a menu even for the same epoch")
        focus.activateApplication(bundleID: "com.apple.finder", windowID: 44, globalFocusToken: oldPermitMenu.token)
        await drain(focus)
        check(focusPeer.writes.count == 1, "menu from prior presentation permit cannot send")
        let currentMenu = focus.otherMacWindows(for: "com.apple.finder")!
        focus.activateApplication(bundleID: "com.apple.finder", windowID: 44, globalFocusToken: currentMenu.token)
        await drain(focus)
        let latestFocus = payload(focusPeer.writes.last!, ActivateApplication.self)
        focus.finishActivation(.init(requestID: latestFocus.requestID, status: .failed), from: focusPeer)
        check(focusPeer.writes.count == 2 && focus.globalWindowFocusFeedback == "Mac에서 창을 앞으로 가져오지 못했습니다.",
              "fresh menu sends and failed global action receives transient feedback")
        var newList = WindowList(macName: "Mac", windows: extra, active: .desktop)
        newList.activationWindowIDs = []
        check(Wire.decode(WindowList.self, from: Wire.encode(newList))?.activationWindowIDs == [], "wire distinguishes empty candidates from missing")
        newList.activationWindowIDs = nil
        check(Wire.decode(WindowList.self, from: Wire.encode(newList))?.activationWindowIDs == nil, "wire omission remains compatible")
        let move = StreamClient(), movePeer = NWConnection()
        move.install(e, peer: movePeer)
        move.showActivationEpoch(e)
        move.activationCatalog(e, peer: movePeer, activationIDs: [42], additionalWindows: extra, moveWindow: 1)
        check(move.activationWindows.contains(where: { $0.id == 43 }), "move-capable host exposes exact foreign window")
        check(move.canCommandWindow(42) && !move.canCommandWindow(43), "foreign window only exposes move/focus, not native close/minimize/zoom")
        move.activateApplication(bundleID: "com.apple.finder", windowID: 43)
        await drain(move)
        let moveRequest = payload(movePeer.writes.last!, ActivateApplication.self)
        check(moveRequest.windowID == 43 && moveRequest.moveWindowToSelectedDisplay == true &&
              moveRequest.displayID == 7 && moveRequest.displayInventoryID != nil && moveRequest.videoEpoch == e.id,
              "foreign exact window uses the current physical display and explicit move")
        move.finishActivation(.init(requestID: moveRequest.requestID, status: .activated), from: movePeer)
        move.settingsTimeout = 0.25
        move.activateApplication(bundleID: "com.apple.finder")
        move.queue.sync {}
        move.fireQueueExpiry()
        check(move.activationPending, "send wins before submitted callback when the queue deadline fires")
        await drain(move)
        let dockMove = payload(movePeer.writes.last!, ActivateApplication.self)
        check(dockMove.windowID == nil && dockMove.moveWindowToSelectedDisplay == true, "Dock app click opts into scoped move")
        try? await Task.sleep(for: .milliseconds(400))
        check(move.activationPending && movePeer.writes.count == 2, "submitted Dock request outlives the short settings timeout without retry")
        move.finishActivation(.init(requestID: dockMove.requestID, status: .activated), from: movePeer)
        check(move.applicationActivationStatus == "선택한 모니터에서 앱을 활성화했습니다.", "delayed response accepted on the same display")
        move.settingsTimeout = 4
        check(move.link.hold(movePeer), "queued move fixture holds the connection")
        move.activateApplication(bundleID: "com.apple.finder", windowID: 43)
        move.queue.sync {}
        move.activationCatalog(e, peer: movePeer, activationIDs: [42], additionalWindows: extra)
        _ = move.link.unhold(movePeer)
        await drain(move)
        check(movePeer.writes.count == 2 && !move.activationPending, "withdrawal cancels move before sending")
        check(!move.activationWindows.contains(where: { $0.id == 43 }), "older host uses scoped recent windows")
        let invalidMove = ActivateApplication(requestID: UUID(), bundleID: "fixture", generation: "g",
            videoEpoch: e.id, windowID: 43, moveWindowToSelectedDisplay: true)
        check(Wire.encode(invalidMove).isEmpty, "unscoped move is invalid on the wire")
        for running in [false, true] {
            let app = AppInfo(name: "A", bundleID: "a", isRunning: running)
            check(Wire.decode(AppInfo.self, from: Wire.encode(app))?.isRunning == running, "running tri-state wire preserved")
        }
        for wire in [Wire.encode(MacMenu(generation: e.generation, videoEpoch: e.id)),
                     Wire.encode(FetchMenu(generation: e.generation, videoEpoch: e.id)),
                     Wire.encode(PressMenuItem(generation: e.generation, videoEpoch: e.id))] {
            let object = try! JSONSerialization.jsonObject(with: wire) as! [String: Any]
            check(object["generation"] as? String == e.generation && object["videoEpoch"] as? String == e.id.uuidString, "Host b5 field names and types preserved")
        }
        // Wire compatibility: old requests remain unscoped, incomplete scopes never decode/encode.
        let unscoped = ActivateApplication(requestID: UUID(), bundleID: "a", generation: "g", videoEpoch: nil)
        let oldWire = Wire.encode(unscoped)
        let oldObject = try! JSONSerialization.jsonObject(with: oldWire) as! [String: Any]
        check(oldObject["displayID"] == nil && oldObject["displayInventoryID"] == nil, "old request omits both new fields")
        check(Wire.decode(ActivateApplication.self, from: oldWire) == unscoped, "old request roundtrips")
        for key in ["displayID", "displayInventoryID"] {
            var object = oldObject
            object[key] = key == "displayID" ? 7 : UUID().uuidString
            check(Wire.decode(ActivateApplication.self, from: try! JSONSerialization.data(withJSONObject: object)) == nil, "partial scope decode rejected")
            object[key == "displayID" ? "displayInventoryID" : "displayID"] = NSNull()
            check(Wire.decode(ActivateApplication.self, from: try! JSONSerialization.data(withJSONObject: object)) == nil, "null partial scope rejected")
            var invalid = unscoped
            if key == "displayID" { invalid.displayID = 7 } else { invalid.displayInventoryID = UUID() }
            check((try? JSONEncoder().encode(invalid)) == nil, "partial scope encode rejected")
        }
        let oldList = WindowList(macName: "old", windows: [], active: .none)
        check(Wire.decode(WindowList.self, from: Wire.encode(oldList))?.displayScopedAppActivation == nil, "old catalog remains compatible")
        check(appRequest.displayID == 7 && appRequest.displayInventoryID == activate.fixtureInventory, "desktop binds physical display pair")
        check(idleRequest.displayID == nil && idleRequest.displayInventoryID == nil, "primary none retains generic activation")
        let genericWindow = StreamClient(), genericPeer = NWConnection(), windowEpoch = epoch(.window(42))
        genericWindow.install(windowEpoch, peer: genericPeer)
        genericWindow.activationCatalog(windowEpoch, peer: genericPeer, scoped: nil)
        genericWindow.activateApplication(bundleID: "com.apple.finder"); await drain(genericWindow)
        let genericRequest = payload(genericPeer.writes.last!, ActivateApplication.self)
        check(genericRequest.displayID == nil && genericRequest.displayInventoryID == nil && genericRequest.videoEpoch == windowEpoch.id, "primary window retains generic source proof")
        genericWindow.finishActivation(.init(requestID: genericRequest.requestID, status: .activated), from: genericPeer)
        check(genericWindow.applicationActivationStatus == "Mac에서 앱을 활성화했습니다.", "generic result preserved")
        for cap: Int? in [nil, 0, 2] {
            let client = StreamClient(), peer = NWConnection()
            client.install(e, peer: peer); client.activationCatalog(e, peer: peer, scoped: cap)
            client.activateApplication(bundleID: "com.apple.finder"); await drain(client)
            check(peer.writes.isEmpty && client.applicationActivationMessage?.contains("업데이트") == true, "unsupported scoped capability has no global fallback")
        }
        let virtual = StreamClient(), virtualPeer = NWConnection()
        virtual.install(e, peer: virtualPeer); virtual.activationCatalog(e, peer: virtualPeer, role: "extended")
        virtual.activateApplication(bundleID: "com.apple.finder"); await drain(virtual)
        check(virtualPeer.writes.isEmpty && virtual.applicationActivationMessage?.contains("가상") == true, "virtual role explicitly refused")
        for (main, secondary, move) in [(true, false, 1), (false, false, 1), (true, true, 1), (true, false, 0)] {
            let work = StreamClient(), peer = NWConnection()
            work.isSecondaryScene = secondary
            work.install(e, peer: peer)
            work.activationCatalog(e, peer: peer, role: "ipadExtendedDesktop", moveWindow: move, isMain: main)
            work.activateApplication(bundleID: "com.apple.finder"); await drain(work)
            check((!peer.writes.isEmpty) == (main && !secondary && move == 1), "only the host-authorized iPad work screen opens an app")
        }
        for source in [StreamSource.none, .window(42)] {
            let client = StreamClient(), peer = NWConnection(), video = source == .none ? nil : epoch(source)
            client.isSecondaryScene = true; client.install(video, peer: peer); client.active = source
            client.activationCatalog(video, peer: peer, generation: video?.generation ?? "idle")
            client.activateApplication(bundleID: "com.apple.finder"); await drain(client)
            check(peer.writes.isEmpty, "secondary has no generic none/window fallback")
        }
        for id: UInt32 in [7,14] {
            let client = StreamClient(), peer = NWConnection(), video = epoch()
            client.isSecondaryScene = id == 14
            client.install(video, peer: peer); client.activationCatalog(video, peer: peer, displayID: id)
            client.activateApplication(bundleID: "com.apple.finder"); await drain(client)
            let request = payload(peer.writes.last!, ActivateApplication.self)
            check(request.displayID == id && request.displayInventoryID == client.fixtureInventory && request.videoEpoch == video.id, "each scene captures its own display and epoch")
        }
        for boundary in ["missing", "duplicate", "inventory", "selection", "scene", "admission"] {
            let client = StreamClient(), peer = NWConnection()
            client.isSecondaryScene = true; client.install(e, peer: peer); client.activationCatalog(e, peer: peer)
            switch boundary {
            case "missing": client.displays = []
            case "duplicate": client.displays += client.displays
            case "inventory": client.displayInventoryID = UUID()
            case "selection": client.displaySelectionReady = false
            case "scene": client.sceneInFront = false
            default: client.secondaryPhysicalInputReady = false
            }
            client.activateApplication(bundleID: "com.apple.finder"); await drain(client)
            check(peer.writes.isEmpty, "physical scene admission boundary " + boundary)
        }
        for boundary in ["inventory", "display", "capability", "permit"] {
            let client = StreamClient(), peer = NWConnection()
            client.isSecondaryScene = true; client.install(e, peer: peer); client.activationCatalog(e, peer: peer)
            check(client.link.hold(peer), "scope change holds actual SessionLink")
            client.activateApplication(bundleID: "com.apple.finder"); client.queue.sync {}
            switch boundary {
            case "inventory": client.activationCatalog(e, peer: peer, inventory: UUID())
            case "display": client.activationCatalog(e, peer: peer, displayID: 14)
            case "capability": client.activationCatalog(e, peer: peer, scoped: nil)
            default: client.revoke()
            }
            _ = client.link.unhold(peer); await drain(client)
            check(peer.writes.isEmpty && !client.activationPending, "held activation cancelled on " + boundary)
        }
        let early = StreamClient(), earlyPeer = NWConnection(), latePeer = NWConnection()
        early.isSecondaryScene = true; early.connection = earlyPeer; early.connected = false
        let earlyApps = [AppInfo(name: "Early", bundleID: "org.test.early")]
        let icon = ImageBlob.encodeIcon(bundleID: "org.test.early", png: Data([1,2,3]))
        early.deliverApps(Wire.encode(earlyApps), peer: earlyPeer); early.deliverIcon(icon, peer: earlyPeer); await drain(early)
        check(early.apps.first?.bundleID == "org.test.early" && early.icons["org.test.early"] != nil, "current peer app list/icons can precede connected WindowList")
        early.activateApplication(bundleID: "org.test.early"); await drain(early)
        check(earlyPeer.writes.isEmpty, "early metadata cannot authorize kind227")
        early.deliverApps(Wire.encode([AppInfo(name: "Late", bundleID: "late")]), peer: earlyPeer)
        early.deliverIcon(ImageBlob.encodeIcon(bundleID: "late", png: Data([4])), peer: earlyPeer)
        early.connection = latePeer; await drain(early)
        check(early.apps.first?.bundleID == "org.test.early" && early.icons["late"] == nil, "queued old-peer catalog cannot overwrite replacement")
        early.secondaryPeerAllowed = false
        early.deliverApps(Wire.encode([] as [AppInfo]), peer: latePeer)
        early.deliverIcon(ImageBlob.encodeIcon(bundleID: "denied", png: Data([4])), peer: latePeer); await drain(early)
        check(early.apps.count == 1 && early.icons["denied"] == nil, "same-peer metadata still requires scene admission")
        early.secondaryPeerAllowed = true; early.connected = true
        early.install(e, peer: latePeer); early.activationCatalog(e, peer: latePeer)
        early.deliverApps(Wire.encode(earlyApps), peer: latePeer); await drain(early)
        early.activateApplication(bundleID: "org.test.early"); await drain(early)
        check(latePeer.writes.count == 1 && payload(latePeer.writes.last!, ActivateApplication.self).displayID == 7, "fresh presented catalog authorizes early metadata without a fetch replay")
        // Post-safeAreaInset panel sizes feed the real producer, viewport clamp and input conversion.
        // UIKit layout is not simulated here; the single shared ZStack/inset linkage is checked above.
        for size in [CGSize(width: 1194, height: 834), CGSize(width: 834, height: 1194)] {
            for dock: CGFloat in [62,94] {
                let panel = CGSize(width: size.width, height: size.height - 48 - dock)
                let client = StreamClient(), peer = NWConnection(); client.connection = peer
                let producer = WorkspaceViewportProducer(client: client, panel: panel, available: size)
                producer.sendViewport(); await producer.pendingViewport?.value
                let sent = payload(peer.writes.last!, Viewport.self)
                check(sent.width == panel.width && sent.height == panel.height && sent.scale == nil, "viewport reports reduced panel without changing scale")
                // The iPad's first connection (docs/ccr-ipad-mac-parity-plan.md, P1): the extended desktop is made as big as the
                // whole screen (the room with Sill's interface hidden), in either turn and whatever the panel is.
                let wholeClient = StreamClient(), wholePeer = NWConnection(); wholeClient.connection = wholePeer
                let whole = WorkspaceViewportProducer(client: wholeClient, panel: panel, available: size)
                whole.hiddenRoomSize = size
                whole.sendViewport(); await whole.pendingViewport?.value
                let wholeSent = payload(wholePeer.writes.last!, Viewport.self)
                check(wholeSent.extendedDesktop?.width == Double(size.width) && wholeSent.extendedDesktop?.height == Double(size.height),
                      "the extended desktop is the whole iPad screen: no margin, no bar, no Dock")
                check(wholeSent.width == panel.width && wholeSent.height == panel.height, "the panel's own size still goes as the viewport")
                for video in [CGSize(width:1920,height:1080), CGSize(width:1440,height:2560)] {
                    var geometry = GeometryProbe(bounds: CGRect(origin:.zero,size:panel), videoSize:video)
                    let rect = geometry.videoRect
                    check(rect.minX >= 0 && rect.minY >= 0 && rect.maxY <= panel.height + 0.001, "video fits reduced input pane")
                    let center = CGPoint(x:rect.midX,y:rect.midY)
                    let normal = geometry.normalized(center, clamped:false)!
                    check(abs(normal.x - 0.5) < 0.001 && abs(normal.y - 0.5) < 0.001, "actual input center agrees with video rect")
                    let outside = CGPoint(x:rect.minX - 1,y:rect.midY)
                    check(geometry.normalized(outside,clamped:false) == nil && geometry.normalized(outside,clamped:true)?.x == 0, "letterbox cannot click but drag clamps")
                    geometry.zoom.pinch(factor:2,from:center,to:center,in:panel)
                    let shown = geometry.zoom.zoomedPoint(center,in:panel)
                    let zoomed = geometry.normalized(shown,clamped:false)!
                    check(abs(zoomed.x - 0.5) < 0.001 && abs(zoomed.y - 0.5) < 0.001, "zoom retains normalized coordinates after Dock inset")
                }
            }
        }
        print("PASS \(checks) actual menu/source/display activation and viewport/input checks (pure; no UIKit/AX/device)")
    }
}
'''
link = (root/'iOSClient/SessionLink.swift').read_text().replace('import Network', '')
input_source = (root/'visionOSClient/VisionInputDebt.swift').read_text()
debt = extract(input_source, 'enum VisionInputBinding:') + '\n' + extract(input_source, 'struct CapturedVisionInput {')
state = (root/'iOSClient/MacMenuState.swift').read_text()
program = (root/'iOSClient/IPadMicrophonePCM.swift').read_text()+'\n'+(root/'iOSClient/PictureFit.swift').read_text()+'\n'+fixture+'\n'+link+'\n'+debt+'\n'+state+'\n'+(root/'iOSClient/PictureInPicturePolicy.swift').read_text()+'\n'+(root/'iOSClient/StreamZoom.swift').read_text()
path = out/'scope.swift'; path.write_text(program)
commands = [(['xcrun','swiftc','-emit-library','-emit-module','-module-name','StreamProtocol',
              *map(str,sorted((root/'Sources/StreamProtocol').glob('*.swift'))),
              '-o',str(out/'libStreamProtocol.dylib'),'-emit-module-path',str(out/'StreamProtocol.swiftmodule')], 'protocol-build'),
            (['xcrun','swiftc','-parse-as-library','-I',str(out),'-L',str(out),'-lStreamProtocol',
              '-Xlinker','-rpath','-Xlinker',str(out),str(path),'-o',str(out/'check')], 'scope-build'),
            ([str(out/'check')], 'scope-run')]
results = []
for command, name in commands:
    run = subprocess.run(command, env=env, cwd=out, capture_output=True, text=True)
    results.append({'phase':name,'exitCode':run.returncode})
    (out/(name+'.log')).write_text(run.stdout+run.stderr)
    print(run.stdout, end='')
    if run.returncode:
        print(run.stderr); raise SystemExit(run.returncode)
(out/'receipt.json').write_text(json.dumps({'exit':0,'commands':results,
    'sourceSHA256':{name:hashlib.sha256((root/name).read_bytes()).hexdigest() for name in [
        'iOSClient/StreamClient.swift','iOSClient/StreamClient+Viewport.swift','iOSClient/InputOverlay.swift',
        'iOSClient/HEVCDisplayView.swift','iOSClient/PictureFit.swift','iOSClient/StreamZoom.swift','iOSClient/StreamScreen.swift',
        'iOSClient/IPadInteractiveScenes.swift','iOSClient/SessionLink.swift','iOSClient/IPadMicrophonePCM.swift','Sources/StreamProtocol/Switcher.swift',
        'Sources/StreamProtocol/MacMenu.swift','Tests/checks/menu-state/scope.py']},
    'scope':'extracted source methods and real SessionLink/viewport/coordinate functions; inert image/TLS/UI dependencies; Host246 menu predicate; no UIKit/AX/device',
    'actualAppHostDeviceOperations':0}, indent=2)+'\n')
