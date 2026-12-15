#!/usr/bin/env python3
"""No app/UI launch, network, Keychain or audio. Actual policy/link/registry/ACK source with inert dependencies."""
import argparse, hashlib, json, os, plistlib, re, subprocess
from pathlib import Path
root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('output', type=Path)
args = parser.parse_args()
route = json.loads(subprocess.check_output(['/Users/ambrion/.local/bin/storage-route','path','development-output','--project','BT_CCR-ipad'], text=True))
out = args.output.resolve()
assert out.is_relative_to(Path(route['path']).resolve())
out.mkdir(parents=True, exist_ok=True)
env = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer', PYTHONDONTWRITEBYTECODE='1')
commands = []
def run(label, command, env=env, success=True):
    p = subprocess.run(list(map(str, command)), cwd=root, env=env, capture_output=True, text=True)
    (out/(label+'.log')).write_text(p.stdout+p.stderr)
    commands.append(dict(label=label, exitCode=p.returncode))
    assert (p.returncode == 0) == success, label+'\n'+p.stdout+p.stderr
    return p.stdout

def block(text, signature):
    a=text.index(signature); b=text.index('{',a); depth=1; i=b+1
    while depth:
        depth += (text[i]=='{')-(text[i]=='}'); i+=1
    return text[a:i]

names=['iOSClient/IPadInteractivePolicy.swift','iOSClient/IPadInteractiveScenes.swift','iOSClient/StreamClient.swift',
       'iOSClient/SessionLink.swift','iOSClient/SillApp.swift','iOSClient/HEVCDisplayView.swift','Scripts/ipad-source-identity.py',
       'iOSClient/ContentView.swift','iOSClient/StreamScreen.swift','iOSClient/PortraitStreamScreen.swift',
       'iOSClient/StreamClient+Remote.swift','Tests/checks/ipad-interactive-scenes/main.swift','Tests/checks/ipad-interactive-scenes/run.py']
hashes={n:hashlib.sha256((root/n).read_bytes()).hexdigest() for n in names}
passed=False
try:
    policy=(root/names[0]).read_text(); ui=(root/names[1]).read_text(); client=(root/names[2]).read_text()
    link=(root/names[3]).read_text().replace('import Network','')
    stub='''import Foundation
import Combine
final class NWConnection {
    enum Completion { case contentProcessed((Error?) -> Void) }
    var sent: [Data] = []
    func send(content: Data?, completion: Completion) { if let content { sent.append(content) } }
}
struct SavedMac: Codable {
    var macID: String; var fingerprintData: Data?; var revoked = false; var newKey = false
}
enum SavedMacs {
    static let defaultsKey = "fixture-trust"
    static func decode(_ value: String?) -> [SavedMac] {
        guard let bytes = value?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([SavedMac].self, from: bytes)) ?? []
    }
    static func automaticTarget(_ records: [SavedMac], preferredID: String) -> SavedMac? {
        records.first { $0.macID == preferredID && !$0.revoked && !$0.newKey }
    }
}
final class FixtureDefaults {
    static let standard = FixtureDefaults()
    var value: String?
    func string(forKey: String) -> String? { value }
}
final class StreamClient: ObservableObject {
    @Published var interactivePrimaryTarget: IPadInteractiveTarget?
    var isSecondaryScene = false
    var connected = true
    struct Reconnect { var macID: String?; var remoteAllowed = true }
    struct Session { var macID: String? }
    var reconnect: Reconnect?
    var session: Session?
    var savedMacs: [SavedMac] = []
    var workspaceWindowsManaged = false
    var closes = 0, ownerCloses = 0, retired = 0, connections = 0
    var selectedDisplay: UInt32?; let videoEpoch = UUID()
    final class Sound { var foreground: [Bool] = []; func setSceneForeground(_ v: Bool) { foreground.append(v) } }
    final class Audio { var backgrounds = 0; func backgrounded() { backgrounds += 1 } }
    let sound = Sound(), remoteAudioControl = Audio()
    var microphoneEvents = 0
    enum Event { case interruptionBegan, interruptionEnded(shouldResume: Bool), outputUnavailable, routeChanged, mediaReset }
    var audioEvents: [Event] = []
    init(secondaryScene: Bool = false) { isSecondaryScene = secondaryScene }
    func connectSecondaryScene(_ target: IPadInteractiveTarget, current: @escaping () -> Bool) { if current() { connections += 1 } }
    func closeSecondaryScene() { closes += 1; connected = false }
    func closeWorkspaceOwner() { ownerCloses += 1; connected = false }
    func retireWorkspacePresentation() { retired += 1 }
    func microphoneBecameInactive() { microphoneEvents += 1 }
    func microphoneBackgrounded() { microphoneEvents += 1 }
    func audioSessionChanged(_ e: Event) { audioEvents.append(e) }
    var extendedDesktopRequestPending = false, extendedDesktopRequestReady = true
    var extendedDesktopCandidate: Int?, extendedDesktopControl: Int? = 1
    // EXTENDED_OWNER
    // CONTINUATION
}
'''
    stub=stub.replace('// EXTENDED_OWNER',block(client,'var canSelectIPadExtendedDesktop:'))
    stub=stub.replace('// CONTINUATION',block(client,'func permitsInteractiveContinuation(').replace('UserDefaults.standard', 'FixtureDefaults.standard'))
    stub += """
enum AVAudioSession {
    static let interruptionNotification = Notification.Name("fixture.interruption")
    static let routeChangeNotification = Notification.Name("fixture.route")
    static let mediaServicesWereResetNotification = Notification.Name("fixture.reset")
    enum InterruptionType: UInt { case began = 1, ended = 0 }
    struct InterruptionOptions: OptionSet { let rawValue: UInt; static let shouldResume = Self(rawValue: 1) }
    enum RouteChangeReason: UInt { case categoryChange = 3, oldDeviceUnavailable = 2, noSuitableRouteForCategory = 7 }
}
let AVAudioSessionInterruptionTypeKey = "type", AVAudioSessionInterruptionOptionKey = "options", AVAudioSessionRouteChangeReasonKey = "reason"
"""
    registry=block(ui,'final class IPadInteractiveScenes:').replace('private func cancelOpen(', 'func cancelOpen(')
    ack=block(client,'private func observeDisplaySelection(')
    ack='func observeDisplaySelection(_ list: WindowList, peer: NWConnection) {\n'+ack[ack.index('        guard let pending = pendingDisplaySelection'):]
    ack=ack.replace('#if os(iOS)','').replace('#endif','')
    observer='''
enum StreamSource { case desktop, none }
enum Origin { case human, automatic }
struct DisplayInfo { var id: UInt32; var role: String? = nil; var stableIdentity: String? = nil }
struct VideoEpoch: Equatable { var id: UUID; var generation: String; var source = StreamSource.desktop; var isValid = true }
struct Binding { var isConfirmed: Bool; var epoch: VideoEpoch? }
struct WindowList {
    var selectionRevision: String?; var launchID: String?; var displayInventoryID: UUID?
    var activeDisplayID: UInt32?; var displays: [DisplayInfo]?
    var videoEpoch: VideoEpoch?; var active = StreamSource.desktop; var inputGeneration: String? = "generation"
}
final class Observer {
    struct RememberedDisplay { var macID: String; var launchID: String; var inventoryID: UUID; var displayID: UInt32 }
    struct Pending { var display: RememberedDisplay; var origin: Origin; var peer: ObjectIdentifier; var intent: UInt64; var revision: String?; var epoch: UUID? }
    static var rememberedDisplays: [String: RememberedDisplay] = [:]
    var inventory = UUID(); var explicitSourceIntent: UInt64 = 1; var currentMac = "fixture-a"
    var pendingDisplaySelection: Pending?; var isSecondaryScene = true; var preservesDisplayChoice = false
    var secondarySelection: (peer: ObjectIdentifier, inventory: UUID, display: UInt32, epoch: UUID)?
    var secondaryPendingAck: (list: WindowList, peer: NWConnection)?
    var secondaryTarget: IPadInteractiveTarget? = .init(macID: "fixture-a", pin: Data(repeating: 1, count: 32))
    var secondaryRecovery = IPadSecondaryDisplayRecovery()
    var visionInputBinding = Binding(isConfirmed: false, epoch: nil)
    var active = StreamSource.desktop; var activeDisplayID: UInt32? = 7; var displayInventoryID: UUID?
    struct Session { var macID: String? = "fixture-a" }; var session: Session? = Session(); var allowed = true
    func authenticatedDisplayMacID() -> String? { currentMac }
    func secondaryPeerIsAllowed(_ peer: NWConnection, macID: String?) -> Bool { allowed }
    func cancelSecondaryDisplayRecovery() { preconditionFailure("identity cancellation is covered by the reconnect fixture") }
'''+ack+'\n}\n'
    native = block(ui, 'final class LifetimeView: UIView {')
    native_stub = """
import CoreGraphics
class UIScene: NSObject {
    enum ActivationState { case unattached, foregroundActive }
    static let didActivateNotification = Notification.Name("fixture.scene.activated")
    static let didDisconnectNotification = Notification.Name("fixture.scene.disconnected")
    var activationState = ActivationState.foregroundActive
}
final class UIWindowScene: UIScene {}
final class UIWindow: NSObject { var windowScene: UIWindowScene? }
class UIView: NSObject {
    weak var window: UIWindow?
    var isHidden = false, isUserInteractionEnabled = true
    init(frame: CGRect) { super.init() }
    required init?(coder: NSCoder) { super.init() }
    func didMoveToWindow() {}
}
"""
    (out/'Dependencies.swift').write_text(stub+registry+observer+native_stub+native)
    (out/'SessionLink.swift').write_text(link)
    swift=['/usr/bin/xcrun','swiftc','-swift-version','5','-module-cache-path',out/'modules']
    run('compile',swift+[root/names[0],out/'Dependencies.swift',out/'SessionLink.swift',Path(__file__).with_name('main.swift'),'-o',out/'check'])
    result=run('check',[out/'check']).strip()
    # Assert immutable wire numbers are still the real enum's numbers (not renumbered fixtures).
    kinds=dict((n,int(v)) for n,v in re.findall(r'case (\w+) = (\d+)',(root/'Sources/StreamProtocol/StreamMessage.swift').read_text()))
    assert {kinds[n] for n in ['input','viewport','ping','clientStats','hello','pressMenuItem','fetchMenu','keyframeRequest','pen','selectDisplay','fetchCatalog','activateApplication']} == {8,9,10,12,23,25,27,44,45,211,212,227}
    assert {kinds[n] for n in ['appIcon','appList','macMenu','cursorKind','applicationActivationResult']} == {4,5,24,50,228}
    app=(root/'iOSClient/SillApp.swift').read_text()
    gate=block(app,'private var interactiveEntryAllowed:')
    assert 'guard isOfficialApp, IPadInteractiveSceneFeature.enabled' in gate and 'guard case .normal = CanvasRuntime.launch' in gate
    assert 'if interactiveEntryAllowed' in app and 'WindowGroup("CCR Sill", id: "ipad-interactive", for: IPadSceneSlot.self)' in app
    assert 'Menu("저장된 Mac"' not in ui and 'private struct IPadSecondaryScene:' not in ui
    assert 'ContentView(client: client' in ui and 'InputOverlay(' not in ui
    content = (root/'iOSClient/ContentView.swift').read_text()
    screen = (root/'iOSClient/StreamScreen.swift').read_text()
    assert 'StreamScreen(client: client)' in content
    assert 'StateObject(wrappedValue: client ?? StreamClient())' in content
    assert 'slot ??' not in app and 'defaultValue: { .workspace(UUID()) }' in app
    assert '.onDisappear' not in block(ui, 'struct IPadInteractiveSceneRoot:')
    assert '.onAppear { scenes.claim' not in ui
    assert 'Button("새 원격 창"' in screen and '.disabled(!canOpenWorkspaceWindow)' in screen
    canvas=block(screen, 'private func openCanvasWorkspace(')
    assert screen.count('openCanvas: openCanvasWorkspace') == 2 and screen.count('canvasPresented = true') == 1
    assert canvas.index('guard !client.isSecondaryScene else { return }') < canvas.index('client.stopRecording(.cancel)') < canvas.index('client.stopRecording(.leftScreen)') < canvas.index('canvasPresented = true')
    assert 'guard !isSecondaryScene' in block(client, 'var canSelectIPadExtendedDesktop:')
    assert 'if open { openSettings() }' in block(screen, 'private func setSettings(')
    opening=block(screen, 'private func openSettings(')
    assert opening.index('guard !client.isSecondaryScene, !settingsOpen else { return }') < opening.index('settingsOpen = true')
    assert screen.count('settingsOpen = true') == 1
    remote = (root/'iOSClient/StreamClient+Remote.swift').read_text()
    assert 'stopWorkspaceCapacityRetry(reason: Goodbye.busy)' in block(remote,'func remoteDialFailed(')
    assert 'stopWorkspaceCapacityRetry(reason: goodbye?.reason)' in block(remote,'func sessionEnded(')
    assert 'workspaceCapacityHeld' in block(remote,'func dialSaved(')
    assert 'secondaryPeerIsAllowed' not in block(client,'private func handle(').split('switch header.kind')[0]
    select=block(client,'func selectDisplay(')
    assert select.index('link.setInputPermit(nil)') < select.index('noteSourceIntent()')
    assert 'renewInputPresentation()' in select
    renewal=block((root/names[5]).read_text(),'func renewInputPresentation()')
    assert 'readPresentation(ticket)' in renewal and 'rebuildNativeLayer' not in renewal and 'invalidateNativeMedia' not in renewal
    # Metadata unit fixture: a clean, isolated repository, never operational source identity.
    repo=out/'identity-fixture'; repo.mkdir(exist_ok=True)
    run('fixture-init',['git','-c','init.defaultBranch=fixture','init',repo])
    (repo/'fixture').write_text('isolated metadata policy\n')
    run('fixture-add',['git','-C',repo,'add','fixture'])
    run('fixture-commit',['git','-C',repo,'-c','core.hooksPath=/dev/null','-c','commit.gpgsign=false','-c','user.name=Fixture','-c','user.email=fixture@invalid','commit','-m','fixture'])
    base=out/'base.plist'; base.write_bytes(plistlib.dumps({'UIApplicationSceneManifest':{'UISceneConfigurations':{'preserved':[]}}}))
    metadata=[]
    for setting in [None,'YES','NO','1']:
        generated=out/('metadata-'+str(setting)+'.plist')
        e=dict(env); e.pop('CCR_INTERACTIVE_SCENES',None)
        if setting is not None: e['CCR_INTERACTIVE_SCENES']=setting
        run('metadata-'+str(setting),['python3','-B',root/names[6],'--repo',repo,'--base',base,'--output',generated,'--configuration','Release'],env=e)
        info=plistlib.loads(generated.read_bytes()); enabled=setting=='YES'
        assert info['UIApplicationSceneManifest']['UIApplicationSupportsMultipleScenes'] is enabled
        assert info['CCRInteractiveScenesEnabled'] is enabled and info['CCRSourceIdentityVerified'] is True
        assert info['UIApplicationSceneManifest']['UISceneConfigurations']=={'preserved':[]}
        run('verify-'+str(setting),['python3','-B',root/names[6],'--repo',repo,'--verify-built',generated])
        metadata.append(dict(setting=setting,multipleScenes=enabled,exactFixtureIdentity=True))
    (repo/'fixture').write_text('dirty fixture\n')
    run('dirty-release',['python3','-B',root/names[6],'--repo',repo,'--base',base,'--output',out/'denied.plist','--configuration','Release'],success=False)
    passed=True
finally:
    unchanged=all(hashlib.sha256((root/n).read_bytes()).hexdigest()==h for n,h in hashes.items())
    (out/'result.json').write_text(json.dumps(dict(passed=passed,sourceUnchanged=unchanged,sourceSHA256=hashes,commands=commands,
        scope='실제 policy/SessionLink/scene registry/ACK 코드와 불활성 의존성. metadata는 격리 Git fixture. 실제 UI·Host·TLS·입력·오디오 수용 아님.'),ensure_ascii=False,indent=2)+'\n')
assert unchanged
print(result+'; metadata and entry source guards PASS')
