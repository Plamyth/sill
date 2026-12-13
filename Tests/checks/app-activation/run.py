from pathlib import Path
import argparse
import hashlib
import json
import os
import re
import subprocess

ROOT = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--sdk', action='store_true')
args = parser.parse_args()
out = args.output.resolve()
expected = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/dock-activate-preserve-20261209')
scoped = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/display-scoped-activation-20261210')
assert Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213') in out.parents or out == expected or expected in out.parents or scoped in out.parents
out.mkdir(parents=True, exist_ok=True)
env = dict(os.environ, PYTHONDONTWRITEBYTECODE='1', SILL_TEST_LOOPBACK='1')
records = []
def run(name, command):
    with (out / (name + '.log')).open('w') as log:
        result = subprocess.run(command, cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT)
    records.append({'name': name, 'exit': result.returncode})
    print(name, result.returncode, flush=True)
    if result.returncode:
        print((out / (name + '.log')).read_text()[-6000:])
        raise SystemExit(result.returncode)

protocol = sorted((ROOT / 'Sources/StreamProtocol').glob('*.swift'))
cache = out / 'module-cache'
flags = ['xcrun', 'swiftc', '-module-cache-path', str(cache)]
run('protocol-module', flags + ['-emit-module', '-emit-library', '-module-name', 'StreamProtocol', '-emit-module-path', str(out / 'StreamProtocol.swiftmodule'), '-o', str(out / 'libStreamProtocol.dylib'), *map(str, protocol)])
link = ['-I', str(out), '-L', str(out), '-lStreamProtocol', '-Xlinker', '-rpath', '-Xlinker', str(out)]
run('protocol-compile', flags + link + [str(ROOT / 'Tests/checks/app-activation/protocol.swift'), '-o', str(out / 'protocol')])
run('protocol', [str(out / 'protocol')])
controller = ROOT / 'Sources/SillHost/ApplicationActivationController.swift'
run('controller-compile', flags + link + ['-parse-as-library', str(controller), str(ROOT / 'Tests/checks/app-activation/ControllerChecks.swift'), '-o', str(out / 'controller')])
run('controller', [str(out / 'controller')])
run('dock-compile', flags + link + ['-parse-as-library', str(ROOT / 'Sources/SillHost/DockAppSnapshot.swift'), str(ROOT / 'Tests/checks/app-activation/DockChecks.swift'), '-o', str(out / 'dock')])
run('dock', [str(out / 'dock')])
coordinator = (ROOT / 'Sources/SillHost/StreamCoordinator.swift').read_text()
start = coordinator.index('    private enum ApplicationActivationParticipation:')
end = coordinator.index('    private func sourcePeerIsLive(', start)
methods = coordinator[start:end]
assert not any(term in methods for term in ['reserveSourceIntent(', 'lane.select(', 'beginLaunch('])
assert not re.search(r'\b(?:pendingLaunch|selectionRevision|videoEpoch)\s*=(?!=)', methods)
assert coordinator.index('if message.kind == .activateApplication') < coordinator.index('if independentStreamsEnabled {', coordinator.index('private func handle('))
assert 'self.applicationActivation.disconnect(id)' in coordinator
assert 'if !synthetic { watchDockApplications(true) }' in coordinator
assert 'NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification' in coordinator
fixture = (ROOT / 'Tests/checks/app-activation/CoordinatorFixture.swift').read_text().replace('__PRODUCTION_ACTIVATION__', methods)
assert '__PRODUCTION_' not in fixture
(out / 'coordinator.swift').write_text(fixture)
run('coordinator-compile', flags + link + ['-parse-as-library', str(controller), str(ROOT / 'Sources/SillHost/SourceInputFence.swift'), str(ROOT / 'Sources/SillHost/SentryAdmission.swift'), str(ROOT / 'Sources/SillHost/WindowDisplayScope.swift'), str(out / 'coordinator.swift'), '-o', str(out / 'coordinator')])
run('coordinator', [str(out / 'coordinator')])
dock_start = coordinator.index('    private func dockApps() -> [AppInfo] {')
dock_end = coordinator.index('    package func retryMicrophoneCleanup', dock_start)
dock_methods = coordinator[dock_start:dock_end]
dock_fixture = (ROOT / 'Tests/checks/app-activation/DockGetterFixture.swift').read_text().replace('__PRODUCTION_DOCK__', dock_methods)
(out / 'dock-getter.swift').write_text(dock_fixture)
run('dock-getter-compile', flags + link + ['-parse-as-library', str(ROOT / 'Sources/SillHost/DockAppSnapshot.swift'), str(out / 'dock-getter.swift'), '-o', str(out / 'dock-getter')])
run('dock-getter', [str(out / 'dock-getter')])
if args.sdk:
    scratch = out / 'sdk-contract'
    run('sdk-build', ['swift', 'build', '--build-system', 'native', '--target', 'SillHostCore', '--scratch-path', str(scratch), '--cache-path', str(out / 'cache'), '--config-path', str(out / 'config'), '--security-path', str(out / 'security'), '--manifest-cache', 'none', '-Xswiftc', '-enable-testing', '-Xswiftc', '-DPEER_STREAM_CONTRACT'])
    modules = next(scratch.glob('*/debug/Modules'))
    binary_dir = modules.parent
    objects = sorted((binary_dir / 'StreamProtocol.build').glob('*.o')) + sorted((binary_dir / 'SillHostCore.build').glob('*.o')) + sorted((binary_dir / 'AudioSilence.build').rglob('*.o'))
    description = json.loads((binary_dir / 'description.json').read_text())
    arguments = next(c['otherArguments'] for c in description['swiftCommands'].values() if c['moduleName'] == 'SillHostCore')
    package = arguments[arguments.index('-package-name') + 1]
    program = (ROOT / 'Tests/checks/peer-coordinator/main.swift').read_text()
    program = program.replace('    var catalogs: [WindowList]', '    var activationResults: [ApplicationActivationResult] { lock.lock(); defer { lock.unlock() }; return messages.filter { $0.kind == .applicationActivationResult }.compactMap { Wire.decode(ApplicationActivationResult.self, from: $0.payload) } }\n    var catalogs: [WindowList]', 1)
    extra = '''
        check(a.catalogs.last?.appActivation == nil, "synthetic hosts do not advertise activation")
        let originalA = a.catalogs.last!, originalB = b.catalogs.last!
        b.send(.activateApplication, ActivateApplication(requestID: UUID(), bundleID: "com.example.inert", generation: eb.generation, videoEpoch: eb.id))
        try await wait("actual coordinator refuses nonproduction authority") { !b.activationResults.isEmpty }
        check(b.activationResults.last?.status == .refused, "plain synthetic loopback cannot acquire app activation authority")
        check(a.catalogs.last?.active == originalA.active && a.catalogs.last?.videoEpoch == originalA.videoEpoch && a.catalogs.last?.selectionRevision == originalA.selectionRevision && b.catalogs.last?.active == originalB.active && b.catalogs.last?.videoEpoch == originalB.videoEpoch && b.catalogs.last?.selectionRevision == originalB.selectionRevision, "rejected activation leaves both actual peer sessions unchanged")
'''
    program = program.replace('        a.connection.cancel()\n', extra + '        a.connection.cancel()\n', 1)
    (out / 'loopback.swift').write_text(program)
    binary = out / 'loopback'
    run('loopback-compile', flags + ['-parse-as-library', '-package-name', package, '-I', str(modules), '-Xcc', '-fmodule-map-file=' + str(binary_dir / 'AudioSilence.build/module.modulemap'), str(out / 'loopback.swift'), *map(str, objects), '-o', str(binary)])
    run('loopback', [str(binary)])
receipt = {'records': records, 'coordinatorMethodsSHA256': hashlib.sha256(methods.encode()).hexdigest(), 'source': {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in [*protocol, controller, ROOT / 'Sources/SillHost/DockAppSnapshot.swift', ROOT / 'Sources/SillHost/StreamCoordinator.swift']}, 'scope': {'helperFakeAuthority': True, 'coordinatorExtractedMethods': True, 'realCoordinatorLoopback': args.sdk, 'productionPairedTLSAcceptance': False, 'actualOSOpenFocus': 0, 'sharedPreferencesReads': 0, 'deviceInstallation': False, 'uiAccepted': False}}
(out / 'checks.json').write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + '\n')
print('PASS isolated source checks; receipt', out / 'checks.json')
