from pathlib import Path
import argparse
import hashlib
import json
import os
import subprocess

ROOT = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
base = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/dock-activate-preserve-20261209')
out = args.output.resolve()
assert base in out.parents
out.mkdir(parents=True, exist_ok=True)
review = base / 'independent-source-review.json'
review_hash = hashlib.sha256(review.read_bytes()).hexdigest()
assert review_hash == '1977cb910eb721a8b8779c6a809cdc57f3f2c96a6e31d139b2bae322d04a3ff3'
prior = json.loads((base / 'final-pure/checks.json').read_text())
for name, sha in prior['source'].items():
    if name.startswith('Sources/StreamProtocol/'):
        assert hashlib.sha256((ROOT / name).read_bytes()).hexdigest() == sha
protocol = base / 'final-pure'
flags = ['xcrun', 'swiftc', '-module-cache-path', str(out / 'module-cache'), '-parse-as-library']
link = ['-I', str(protocol), '-L', str(protocol), '-lStreamProtocol', '-Xlinker', '-rpath', '-Xlinker', str(protocol)]
env = dict(os.environ, PYTHONDONTWRITEBYTECODE='1', SILL_TEST_LOOPBACK='1')
records = []
def run(name, command):
    with (out / (name + '.log')).open('w') as log:
        result = subprocess.run(command, cwd=ROOT, env=env, stdout=log, stderr=subprocess.STDOUT)
    records.append({'name': name, 'exitCode': result.returncode})
    print(name, result.returncode, flush=True)
    if result.returncode:
        print((out / (name + '.log')).read_text()[-5000:])
        raise SystemExit(result.returncode)

controller = ROOT / 'Sources/SillHost/ApplicationActivationController.swift'
run('controller-compile', flags + link + [str(controller), str(ROOT / 'Tests/checks/app-activation/ControllerChecks.swift'), '-o', str(out / 'controller')])
run('controller', [str(out / 'controller')])
coordinator = (ROOT / 'Sources/SillHost/StreamCoordinator.swift').read_text()
start = coordinator.index('    private enum ApplicationActivationParticipation:')
end = coordinator.index('    private func sourcePeerIsLive(', start)
fixture = (ROOT / 'Tests/checks/app-activation/CoordinatorFixture.swift').read_text().replace('__PRODUCTION_ACTIVATION__', coordinator[start:end])
(out / 'coordinator.swift').write_text(fixture)
run('coordinator-compile', flags + link + [str(controller), str(ROOT / 'Sources/SillHost/SourceInputFence.swift'), str(ROOT / 'Sources/SillHost/SentryAdmission.swift'), str(out / 'coordinator.swift'), '-o', str(out / 'coordinator')])
run('coordinator', [str(out / 'coordinator')])
for mode, scratch, extra in [('normal', base / 'sdk', []), ('contract', base / 'sdk-contract', ['--build-system', 'native', '-Xswiftc', '-enable-testing', '-Xswiftc', '-DPEER_STREAM_CONTRACT'])]:
    run('sdk-' + mode, ['swift', 'build', '--target', 'SillHostCore', '--scratch-path', str(scratch), '--cache-path', str(base / ('cache-' + mode)), '--config-path', str(base / ('config-' + mode)), '--security-path', str(base / ('security-' + mode)), '--manifest-cache', 'none', *extra])
modules = next((base / 'sdk-contract').glob('*/debug/Modules'))
binary_dir = modules.parent
objects = sorted((binary_dir / 'StreamProtocol.build').glob('*.o')) + sorted((binary_dir / 'SillHostCore.build').glob('*.o')) + sorted((binary_dir / 'AudioSilence.build').rglob('*.o'))
description = json.loads((binary_dir / 'description.json').read_text())
arguments = next(c['otherArguments'] for c in description['swiftCommands'].values() if c['moduleName'] == 'SillHostCore')
package = arguments[arguments.index('-package-name') + 1]
support = fixture[:fixture.index('@main struct CoordinatorChecks')]
a = support.index('@MainActor final class Lane {')
b = support.index('final class Server {', a)
support = support[:a] + 'typealias Lane = PeerStreamSession\n' + support[b:]
support = support.replace('import StreamProtocol', 'import StreamProtocol\n@testable import SillHostCore', 1)
(out / 'real-session-support.swift').write_text(support)
sdkflags = flags + ['-package-name', package, '-I', str(modules), '-Xcc', '-fmodule-map-file=' + str(binary_dir / 'AudioSilence.build/module.modulemap')]
run('session-compile', sdkflags + [str(out / 'real-session-support.swift'), str(ROOT / 'Tests/checks/app-activation/SessionLaunchChecks.swift'), *map(str, objects), '-o', str(out / 'session')])
run('session', [str(out / 'session')])
run('loopback-compile', sdkflags + [str(base / 'loopback.swift'), *map(str, objects), '-o', str(out / 'loopback')])
run('loopback', [str(out / 'loopback')])
assert hashlib.sha256(review.read_bytes()).hexdigest() == review_hash
sources = [controller, ROOT / 'Sources/SillHost/StreamCoordinator.swift', ROOT / 'Sources/SillHost/PeerStreamSession.swift', *sorted((ROOT / 'Tests/checks/app-activation').glob('*'))]
receipt = {'records': records, 'reviewSHA256Preserved': review_hash, 'sourceSHA256': {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in sources if p.is_file()}, 'priorProtocolSDKReusedWithSourceHashMatch': True, 'scope': {'actualPeerStreamSession': True, 'productionCoordinatorFunctions': True, 'workspaceAndAuthorityFakes': True, 'normalAndContractSDK': True, 'actualOSOpenFocusAX': 0, 'sharedPreferencesEffects': 0, 'installationOrRestart': 0, 'uiAccepted': False, 'independentDeltaReview': 'parent pending'}}
(out / 'delta-checks.json').write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + '\n')
print('PASS delta checks; original review preserved')
