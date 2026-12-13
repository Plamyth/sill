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
parser.add_argument('--activation-only', action='store_true')
parser.add_argument('--diagnostics-only', action='store_true')
parser.add_argument('--minimized-checks', action='store_true')
parser.add_argument('--restore-settle-checks', action='store_true')
parser.add_argument('--post-effect-checks', action='store_true')
parser.add_argument('--window-scope-checks', action='store_true')
parser.add_argument('--global-focus-checks', action='store_true')
parser.add_argument('--dock-boundary-checks', action='store_true')
parser.add_argument('--top-window-boundary-checks', action='store_true')
parser.add_argument('--selected-display-move-checks', action='store_true')
args = parser.parse_args()
assert not args.diagnostics_only or args.activation_only
assert not args.minimized_checks or args.activation_only
assert not args.restore_settle_checks or args.activation_only
assert not args.post_effect_checks or args.activation_only
assert not args.window_scope_checks or args.activation_only
assert not args.global_focus_checks or args.activation_only
assert not args.dock_boundary_checks or args.activation_only
assert not args.top_window_boundary_checks or args.activation_only
out = args.output.resolve()
base = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/display-scoped-activation-20261210')
extra = [Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision') / name for name in ('host247-activation-failure-20261211', 'host249-window-scope-20261211', 'host250-global-window-focus-20261211', 'host251-dock-front-20261212', 'host252-top-window-20261212', 'selected-display-window-move-20261213')]
assert base in out.parents or (args.activation_only and any(path in out.parents for path in extra))
out.mkdir(parents=True, exist_ok=True)
sdk = args.sdk_output.resolve()
assert base in sdk.parents or Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213') in sdk.parents
protocol = args.protocol_output.resolve() if args.protocol_output else sdk
assert base in protocol.parents or (args.activation_only and any(path in protocol.parents for path in extra))
flags = ['xcrun', 'swiftc', '-parse-as-library', '-module-cache-path', str((out if args.activation_only else sdk) / 'module-cache')]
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
run('helper', [str(out / 'helper')] + (['--diagnostics-only'] if args.diagnostics_only else []))
if args.post_effect_checks:
    run('helper-post-effect', [str(out / 'helper'), '--post-effect-only'])
native = (ROOT / 'Sources/SillHost/NativeDisplayApplicationActivation.swift').read_text()
native = '\n'.join(line for line in native.splitlines() if not line.startswith('import ')).replace('CGWindowListCopyWindowInfo(', 'inertCGWindowListCopyWindowInfo(')
fixture = (ROOT / 'Tests/checks/app-activation/NativeDisplayFixture.swift').read_text().replace('__PRODUCTION_NATIVE__', native)
(out / 'native.swift').write_text(fixture)
run('native-compile', flags + link + [str(ROOT / 'Sources/SillHost/WindowDisplayScope.swift'), str(helper), str(out / 'native.swift'), '-o', str(out / 'native')])
run('native', [str(out / 'native')] + (['--diagnostics-only'] if args.diagnostics_only else []))
if args.selected_display_move_checks:
    run('native-selected-display-move', [str(out / 'native'), '--selected-display-move-only'])
if args.top_window_boundary_checks:
    run('native-top-window-boundaries', [str(out / 'native'), '--top-window-boundaries-only'])
if args.dock_boundary_checks:
    run('native-dock-boundaries', [str(out / 'native'), '--dock-boundaries-only'])
if args.global_focus_checks:
    run('native-global-exact', [str(out / 'native'), '--global-exact-only'])
if args.window_scope_checks:
    run('native-window-scope', [str(out / 'native'), '--window-scope-only'])
if args.restore_settle_checks:
    run('native-restore-settle', [str(out / 'native'), '--restore-settle-only'])
if args.minimized_checks:
    run('native-minimized', [str(out / 'native'), '--minimized-only'])
    sizer = (ROOT / 'Sources/SillHost/WindowSizer.swift').read_text()
    start = sizer.index('    func minimizedElement(')
    end = sizer.index('    /// Resolves `window`', start)
    fixture = (ROOT / 'Tests/checks/app-activation/MinimizedMatcherFixture.swift').read_text().replace('__PRODUCTION_MINIMIZED_MATCHER__', sizer[start:end])
    (out / 'minimized-matcher.swift').write_text(fixture)
    run('minimized-matcher-compile', flags + [str(out / 'minimized-matcher.swift'), '-o', str(out / 'minimized-matcher')])
    run('minimized-matcher', [str(out / 'minimized-matcher')])
if args.diagnostics_only:
    lines = [line for line in (out / 'native.log').read_text().splitlines() if line.startswith('[AppActivation]')]
    expected = ['no-target-window', 'app-no-window-in-display', 'resolve', 'frame']
    assert lines == ['[AppActivation] requestID=00000000-0000-0000-0000-000000000247 reason=' + code + ' scope=app displayScoped=true windowID=- displayID=1' for code in expected] + ['[AppActivation] requestID=00000000-0000-0000-0000-000000000247 reason=window-not-found scope=window displayScoped=false windowID=1 displayID=-']
    print('native-fixed-log-contract 0', flush=True)
if args.activation_only:
    # Compile current production files against the real macOS SDK without running native APIs.
    support = out / 'sdk-support.swift'
    support.write_text("""import AppKit
import ApplicationServices
import ScreenCaptureKit
@MainActor enum WindowCatalog {
    static let ownPID: Int32 = 99
    static func isShareableWindow(_ window: SCWindow) -> Bool { false }
    static func shareableContent(excludingDesktopWindows: Bool, onScreenWindowsOnly: Bool, timeout: TimeInterval) async -> SCShareableContent? { nil }
}
""")
    production = [str(helper), str(ROOT / 'Sources/SillHost/NativeDisplayApplicationActivation.swift'), str(ROOT / 'Sources/SillHost/WindowSizer.swift'), str(ROOT / 'Sources/SillHost/WindowDisplayScope.swift')]
    run('source-parse', ['xcrun', 'swiftc', '-frontend', '-parse', *production])
    run('native-sdk-typecheck', flags + ['-typecheck', '-I', str(protocol), *production, str(support)])
    receipt = {'records': records, 'sourceSHA256': {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in [helper, ROOT / 'Sources/SillHost/NativeDisplayApplicationActivation.swift', ROOT / 'Tests/checks/app-activation/DisplayScopedChecks.swift', ROOT / 'Tests/checks/app-activation/NativeDisplayFixture.swift', ROOT / 'Sources/SillHost/WindowSizer.swift', ROOT / 'Tests/checks/app-activation/MinimizedMatcherFixture.swift', Path(__file__)]}, 'actualNativeEffects': 0, 'deviceOrHostInstall': 0, 'physicalAcceptance': False}
    (out / 'checks.json').write_text(json.dumps(receipt, indent=2) + '\n')
    raise SystemExit(0)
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
