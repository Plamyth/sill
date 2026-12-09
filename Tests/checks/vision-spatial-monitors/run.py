#!/usr/bin/env python3
"""Production geometry/registry/selection/pointer and extracted session/opener; inert I/O only."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys

root, out = map(lambda x: Path(x).resolve(), sys.argv[1:3])
out.mkdir(parents=True, exist_ok=False)
spec = importlib.util.spec_from_file_location('extract', root / 'Tests/checks/vision-display-selection/run.py')
extract = importlib.util.module_from_spec(spec)
spec.loader.exec_module(extract)
owner = (root / 'visionOSClient/VisionAppSession.swift').read_text()
view = (root / 'visionOSClient/SillVisionApp.swift').read_text()
lease = extract.block((root / 'visionOSClient/VisionCableBootstrap.swift').read_text(), 'struct VisionWindowLease:')
methods = '\n'.join(extract.block(owner, x) for x in [
    'static func issueDisplayOpening(', 'func openingTargets()', 'func openingScene(',
    'func claim(', 'func owns(', 'func release(', 'func suspendPresentation()', 'func trackWindowTarget('])
observer = extract.block(view, '.onChange(of: client.visionDisplaySelection.revision)')
observer = observer[observer.index('{ _, _ in') + len('{ _, _ in'):-1]
root_close = extract.block(extract.block(view, 'private struct SillVisionWindow: View'), '.onDisappear')
root_close = root_close[root_close.index('{'):]
fixture = '''import Foundation
import StreamProtocol
__LEASE__
enum VisionReleaseTestContext { static let usesSceneLifecycle = true }
final class FakeEvents { var claims = 0; var releases = 0; func claim() { claims += 1 }; func release() { releases += 1 } }
final class FakeInput { var allowed = true; var releases = 0; func releaseAll() { releases += 1 } }
enum VisionMicrophoneAdmission { enum Scene { case background } }
final class StreamClient {
    struct Session { var macID: String? }
    var session: Session? = .init(macID: "mac")
    var connected = true
    var visionDisplaySelection = VisionDisplaySelection()
    enum InputBinding { case awaiting, presented(VideoEpoch) }
    var visionInputBinding = InputBinding.awaiting
    var disconnects = 0
    var stoppedReconnects = 0
    func stopSavedMacAutoConnect() { stoppedReconnects += 1 }
    func disconnect() { disconnects += 1; connected = false }
    func admitVisionDisplays(lease: VisionWindowLease?, foreground: Bool) {
        visionDisplaySelection.admit(lease: lease, foreground: foreground)
    }
    func microphoneSceneChanged(lease: VisionWindowLease?, scene: VisionMicrophoneAdmission.Scene) {}
}
final class VisionAppSession {
    static var monitorWindows = VisionMonitorWindows()
    static var displayOpenings = VisionDisplaySelection.OpeningIntents()
    let scene: VisionMonitorWindows.SceneID
    let client = StreamClient()
    let input = FakeInput()
    let controlEvents = FakeEvents()
    var windowLease: VisionWindowLease?
    var windowOwner: UUID? { windowLease?.window }
    var foreground = true
    var message = ""
    init(scene: VisionMonitorWindows.SceneID = .primary) { self.scene = scene }
    func setForeground(_ value: Bool) { foreground = value; client.admitVisionDisplays(lease: windowLease, foreground: value) }
    __METHODS__
}
enum ScenePhase { case active, inactive }
struct Transition { var isPending = false }
final class Workspace {
    let session: VisionAppSession
    let client: StreamClient
    var phase = ScenePhase.active
    var transitions = Transition()
    var opened: [(String, VisionDisplaySelection.WindowTarget)] = []
    var windowTarget: VisionDisplaySelection.WindowTarget?
    let lease: VisionWindowLease
    var draftClears = 0
    var inputReleases = 0
    func clearDraft() { draftClears += 1 }
    func releaseInput() { inputReleases += 1 }
    func revisionChanged() { __OBSERVER__ }
    __PIN__
    func pin() { pinCurrentWindow() }
    init(_ session: VisionAppSession) { self.session = session; client = session.client; lease = session.windowLease!; windowTarget = client.visionDisplaySelection.windowTarget }
    func withWindowOwnership(_ action: () -> Void) { if session.windowLease != nil { action() } }
    func openWindow(id: String, value: VisionDisplaySelection.WindowTarget) { opened.append((id, value)) }
    __OPENER__
    func open(_ target: VisionDisplaySelection.WindowTarget) { openDisplayWindow(target) }
}

func rootClose(_ session: VisionAppSession, lease: VisionWindowLease) -> () -> Void { return __ROOT_CLOSE__ }
'''.replace('__ROOT_CLOSE__', root_close).replace('__LEASE__', lease).replace('__METHODS__', methods).replace('__OBSERVER__', observer).replace('__PIN__', extract.block(view, 'private func pinCurrentWindow()')).replace('__OPENER__', extract.block(view, 'private func openDisplayWindow('))
(out / 'Fixture.swift').write_text(fixture)
paths = ['visionOSClient/VisionDisplaySelection.swift', 'visionOSClient/VisionSpatialMonitorLayout.swift',
         'visionOSClient/VisionMonitorWindows.swift', 'visionOSClient/VisionPointer.swift', 'iOSClient/KeyChords.swift', 'visionOSClient/VisionRemoteAudioIntent.swift', 'visionOSClient/VisionRemoteAudioAuthority.swift',
         'Tests/checks/vision-spatial-monitors/main.swift']
protocol = sorted((root / 'Sources/StreamProtocol').glob('*.swift'))
tracked = [root / name for name in paths] + protocol + [root / 'visionOSClient/VisionAppSession.swift', root / 'visionOSClient/SillVisionApp.swift']
hashes = {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest() for p in tracked}
record = {'scope': 'actual production models, session claim/release and UI opener; fake transport/input/events; no Host/device/app/audio runtime', 'sources': hashes, 'commands': []}
env = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer')
base = ['/usr/bin/xcrun', 'swiftc', '-swift-version', '5', '-module-cache-path', str(out / 'cache')]
commands = [base + ['-package-name', 'Sill', '-emit-module', '-emit-library', '-module-name', 'StreamProtocol', *map(str, protocol), '-o', str(out / 'libStreamProtocol.dylib'), '-emit-module-path', str(out / 'StreamProtocol.swiftmodule')],
            base + ['-I', str(out), '-L', str(out), '-lStreamProtocol', '-Xlinker', '-rpath', '-Xlinker', str(out), str(out / 'Fixture.swift'), *[str(root / x) for x in paths], '-o', str(out / 'checks')],
            [str(out / 'checks')]]
for i, cmd in enumerate(commands):
    run = subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=120)
    log = run.stdout + run.stderr
    (out / f'{i}.log').write_text(log)
    record['commands'].append({'argv': cmd, 'exitCode': run.returncode})
    record['exitCode'] = run.returncode
    print(log[-5000:], end='')
    if run.returncode: break
record['sourceUnchanged'] = all(hashlib.sha256((root / p).read_bytes()).hexdigest() == h for p, h in hashes.items())
if not record['sourceUnchanged']: record['exitCode'] = 2
(out / 'result.json').write_text(json.dumps(record, indent=2) + '\n')
raise SystemExit(record['exitCode'])
