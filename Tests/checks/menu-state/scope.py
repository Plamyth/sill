#!/usr/bin/env python3
"""실제 StreamClient 메뉴 메서드·SessionLink와 Host246 scope 계약의 순수 회귀.

scope.py ROOT OUTPUT. UIKit/AX/소켓/실기 수용은 검사하지 않는다.
"""
from pathlib import Path
import os, sys, subprocess, json, hashlib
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
# 메인 스레드 철회 hook도 실제 소스에 있어야 한다. 테스트용 callback만으로 통과시키지 않는다.
for marker in ['@Published var active:', 'var connection: NWConnection?',
               'private var visionInputPermit:', '@Published private(set) var visionInputBinding', 'private var moving:']:
    assert 'revokeMenuRequests()' in extract(source, marker), marker
assert 'self.receiveMenus(menu, from: from)' in source
methods = ['func subscribeToMenus()', 'func fetchTopMenu(', 'func fetchMenu(_ row:',
           'private func fetchMenu(id:', 'func pressMenuItem(', 'private func captureMenuTarget()',
           'private func menuRequestTarget()', 'private func sendMenuRequest(', 'private func revokeMenuRequests()',
           'private func receiveMenus(', 'private func finishMenus(', 'private var menusTimeout:',
           'private func scheduleMenusExpiry()', 'private func expireMenus()', 'func resetMenus()',
           'func menusMoved()', 'private func nextMenuToken()', 'private func runningChanged()', 'func pictureInPictureChanged(']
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

fixture = r'''
import Foundation
import StreamProtocol
final class NWConnection {
    enum Completion { case contentProcessed((Error?) -> Void) }
    var writes: [Data] = []
    func send(content: Data?, completion: Completion) {
        if let content { writes.append(content) }
        if case .contentProcessed(let done) = completion { done(nil) }
    }
}
final class MacMenuHub {
    static let shared = MacMenuHub()
    var changes = 0
    func menusChanged(_ client: StreamClient) { changes += 1 }
}
// UIKit/renderer/audio facade는 호출만 기록한다. 실제 readiness·소리·입력은 만들지 않는다.
final class DisplayProbe {
    var calls = 0
    func setPictureInPictureActive(_ value: Bool) { calls += 1 }
    func setFrozen(_ value: Bool) { calls += 1 }
    func checkLayer(_ reason: String) { calls += 1 }
}
final class SoundProbe {
    var calls = 0
    func setPictureInPicture(_ state: PictureInPicturePolicy.State) { calls += 1 }
}
final class RecoveryProbe {
    var leaves = 0
    func leftForeground() { leaves += 1 }
}
final class StreamClient {
    let displayView = DisplayProbe(), sound = SoundProbe(), keyframeRecovery = RecoveryProbe()
    var keyframeAskWork: DispatchWorkItem?
    var appInBackground = false
    func considerKeyframeAsk() {}
    func pictureBackInSill() {}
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
}
'''
fixture = fixture.rstrip()[:-1] + '\n'+fields+'\n'+permit+'\n'+binding+'\n'+pause+'\n'+held+'\n'+pip_only+'\n'+scene_observer+'\n'+selected+'\n}\n'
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
    @MainActor static func main() async {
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

        for wire in [Wire.encode(MacMenu(generation: e.generation, videoEpoch: e.id)),
                     Wire.encode(FetchMenu(generation: e.generation, videoEpoch: e.id)),
                     Wire.encode(PressMenuItem(generation: e.generation, videoEpoch: e.id))] {
            let object = try! JSONSerialization.jsonObject(with: wire) as! [String: Any]
            check(object["generation"] as? String == e.generation && object["videoEpoch"] as? String == e.id.uuidString, "Host b5 field names and types preserved")
        }
        print("PASS \(checks) actual menu source/peer/epoch/token contract checks (pure; no UIKit/AX/device)")
    }
}
'''
link = (root/'iOSClient/SessionLink.swift').read_text().replace('import Network', '')
input_source = (root/'visionOSClient/VisionInputDebt.swift').read_text()
debt = extract(input_source, 'enum VisionInputBinding:') + '\n' + extract(input_source, 'struct CapturedVisionInput {')
state = (root/'iOSClient/MacMenuState.swift').read_text()
program = fixture+'\n'+link+'\n'+debt+'\n'+state+'\n'+(root/'iOSClient/PictureInPicturePolicy.swift').read_text()
path = out/'scope.swift'; path.write_text(program)
commands = [(['xcrun','swiftc','-emit-library','-emit-module','-module-name','StreamProtocol',
              *map(str,sorted((root/'Sources/StreamProtocol').glob('*.swift'))),
              '-o',str(out/'libStreamProtocol.dylib'),'-emit-module-path',str(out/'StreamProtocol.swiftmodule')], 'protocol-build'),
            (['xcrun','swiftc','-parse-as-library','-I',str(out),'-L',str(out),'-lStreamProtocol',
              '-Xlinker','-rpath','-Xlinker',str(out),str(path),'-o',str(out/'check')], 'scope-build'),
            ([str(out/'check')], 'scope-run')]
for command, name in commands:
    run = subprocess.run(command, env=env, cwd=out, capture_output=True, text=True)
    (out/(name+'.log')).write_text(run.stdout+run.stderr)
    print(run.stdout, end='')
    if run.returncode:
        print(run.stderr); raise SystemExit(run.returncode)
(out/'receipt.json').write_text(json.dumps({'exit':0,'streamClientSHA256':hashlib.sha256((root/'iOSClient/StreamClient.swift').read_bytes()).hexdigest(),
    'macMenuSHA256':hashlib.sha256((root/'Sources/StreamProtocol/MacMenu.swift').read_bytes()).hexdigest(),
    'scope':'extracted source methods and real SessionLink; Host246 pure predicate; no UIKit/AX/device',
    'actualAppHostDeviceOperations':0}, indent=2)+'\n')
