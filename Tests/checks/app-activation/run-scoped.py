from pathlib import Path
import argparse
import hashlib
import json
import os
import subprocess

ROOT = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--output', required=True, type=Path)
parser.add_argument('--sdk-output', required=True, type=Path)
parser.add_argument('--protocol-output', type=Path)
args = parser.parse_args()
out = args.output.resolve()
base = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/display-scoped-activation-20261210')
assert base in out.parents
out.mkdir(parents=True, exist_ok=True)
sdk = args.sdk_output.resolve()
assert base in sdk.parents
protocol = args.protocol_output.resolve() if args.protocol_output else sdk
assert base in protocol.parents
flags = ['xcrun', 'swiftc', '-parse-as-library', '-module-cache-path', str(sdk / 'module-cache')]
link = ['-I', str(protocol), '-L', str(protocol), '-lStreamProtocol', '-Xlinker', '-rpath', '-Xlinker', str(protocol)]
records = []
env = dict(os.environ, PYTHONDONTWRITEBYTECODE='1', SILL_TEST_LOOPBACK='1')
def run(name, command):
    log = out / (name + '.log')
    with log.open('w') as stream:
        p = subprocess.run(command, cwd=ROOT, env=env, stdout=stream, stderr=subprocess.STDOUT)
    records.append(dict(name=name, command=command, exitCode=p.returncode, sha256=hashlib.sha256(log.read_bytes()).hexdigest()))
    print(name, p.returncode, flush=True)
    if p.returncode:
        print(log.read_text()[-5000:])
        raise SystemExit(p.returncode)
helper = ROOT / 'Sources/SillHost/DisplayScopedApplicationActivation.swift'
run('helper-compile', flags + link + [str(helper), str(ROOT / 'Tests/checks/app-activation/DisplayScopedChecks.swift'), '-o', str(out / 'helper')])
run('helper', [str(out / 'helper')])
native = (ROOT / 'Sources/SillHost/NativeDisplayApplicationActivation.swift').read_text()
native = '\n'.join(line for line in native.splitlines() if not line.startswith('import ')).replace('CGWindowListCopyWindowInfo(', 'inertCGWindowListCopyWindowInfo(')
fixture = (ROOT / 'Tests/checks/app-activation/NativeDisplayFixture.swift').read_text().replace('__PRODUCTION_NATIVE__', native)
(out / 'native.swift').write_text(fixture)
run('native-compile', flags + link + [str(helper), str(out / 'native.swift'), '-o', str(out / 'native')])
run('native', [str(out / 'native')])
modules = next((sdk / 'sdk-contract').glob('*/debug/Modules'))
binary_dir = modules.parent
objects = sorted((binary_dir / 'StreamProtocol.build').glob('*.o')) + sorted((binary_dir / 'SillHostCore.build').glob('*.o')) + sorted((binary_dir / 'AudioSilence.build').rglob('*.o'))
description = json.loads((binary_dir / 'description.json').read_text())
arguments = next(c['otherArguments'] for c in description['swiftCommands'].values() if c['moduleName'] == 'SillHostCore')
package = arguments[arguments.index('-package-name') + 1]
fixture = (sdk / 'coordinator.swift').read_text()
support = fixture[:fixture.index('@main struct CoordinatorChecks')]
a = support.index('@MainActor final class Lane {')
b = support.index('final class Server {', a)
support = support[:a] + 'typealias Lane = PeerStreamSession\n' + support[b:]
support = support.replace('import StreamProtocol', 'import StreamProtocol\n@testable import SillHostCore', 1)
(out / 'real-session-support.swift').write_text(support)
sdkflags = flags + ['-package-name', package, '-I', str(modules), '-Xcc', '-fmodule-map-file=' + str(binary_dir / 'AudioSilence.build/module.modulemap')]
run('real-session-compile', sdkflags + [str(out / 'real-session-support.swift'), str(ROOT / 'Tests/checks/app-activation/SessionLaunchChecks.swift'), *map(str, objects), '-o', str(out / 'real-session')])
run('real-session', [str(out / 'real-session')])
program = (sdk / 'loopback.swift').read_text().replace('        let originalA = a.catalogs.last!, originalB = b.catalogs.last!', '        check(a.catalogs.last?.displayScopedAppActivation == nil, "synthetic hosts do not advertise scoped activation")\n        let originalA = a.catalogs.last!, originalB = b.catalogs.last!')
(out / 'loopback.swift').write_text(program)
run('loopback-compile', sdkflags + [str(out / 'loopback.swift'), *map(str, objects), '-o', str(out / 'loopback')])
run('loopback', [str(out / 'loopback')])

receipt = {'records': records, 'sourceSHA256': {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in [helper, ROOT / 'Sources/SillHost/NativeDisplayApplicationActivation.swift', *sorted((ROOT / 'Tests/checks/app-activation').glob('*'))] if p.is_file()}, 'actualNativeEffects': 0, 'deviceOrHostInstall': 0, 'physicalAcceptance': False}
(out / 'checks.json').write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + '\n')
