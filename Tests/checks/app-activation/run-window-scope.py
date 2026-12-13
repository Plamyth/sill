from pathlib import Path
import argparse
import hashlib
import json
import os
import subprocess

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--protocol-output', type=Path)
args = parser.parse_args()
out = args.output.resolve()
assert any((Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision') / name) in out.parents for name in ('host249-window-scope-20261211', 'host250-global-window-focus-20261211', 'selected-display-window-move-20261213'))
out.mkdir(parents=True, exist_ok=True)
protocol = args.protocol_output.resolve() if args.protocol_output else out.parent / 'protocol'
env = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer', PYTHONDONTWRITEBYTECODE='1')

def function(source, signature):
    start = source.index(signature)
    end = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end].replace('private func ', 'func ', 1)

catalog = (root / 'Sources/SillHost/WindowCatalog.swift').read_text()
coordinator = (root / 'Sources/SillHost/StreamCoordinator.swift').read_text()
peer = (root / 'Sources/SillHost/PeerStreamSession.swift').read_text()
server = (root / 'Sources/SillHost/StreamServer.swift').read_text()
template = (root / 'Tests/checks/app-activation/WindowScopeCatalogFixture.swift').read_text()
replacements = {
    '__CATALOG_FRAMES__': function(catalog, 'func activationDisplayFrames(').replace('CGDisplayBounds(', 'fixtureDisplayBounds('),
    '__CATALOG_IDS__': function(catalog, 'func activationWindowIDs('),
    '__CATALOG_REFRESH__': function(catalog, 'func refreshWindows()'),
    '__PEER_DECORATE__': function(peer, 'func decorate('),
    '__PRIMARY_LIST__': function(coordinator, 'private func listMessage()'),
    '__ACTIVATION_DECORATE__': function(coordinator, 'private func decorateActivationWindows('),
    '__PEER_CATALOG__': function(coordinator, 'private func peerCatalog('),
    '__MICROPHONE_CATALOG__': function(coordinator, 'private func microphoneCatalog('),
    '__SCOPE_CALLBACK__': next(line.strip() for line in coordinator.splitlines() if 'catalog.onActivationWindowScopeChanged =' in line),
    '__SERVER_REENCODE__': function(server, 'if header.kind == .windowList,\n           var catalog = Wire.decode'),
}
for name, value in replacements.items():
    template = template.replace(name, value)
(out / 'catalog.swift').write_text(template)
flags = ['xcrun', 'swiftc', '-parse-as-library', '-module-cache-path', str(out.parent / 'module-cache'),
         '-I', str(protocol), '-L', str(protocol), '-lStreamProtocol', '-Xlinker', '-rpath', '-Xlinker', str(protocol)]
commands = [
    ('geometry-compile', flags + ['-D', 'FRAME_SCOPE', str(root / 'Sources/SillHost/WindowDisplayScope.swift'), str(root / 'Sources/SillHost/DisplayScopedApplicationActivation.swift'), str(root / 'Tests/checks/app-activation/WindowScopeChecks.swift'), '-o', str(out / 'geometry')]),
    ('geometry-run', [str(out / 'geometry')]),
    ('catalog-compile', flags + [str(root / 'Sources/SillHost/WindowDisplayScope.swift'), str(root / 'Sources/SillHost/DisplayInventory.swift'), str(out / 'catalog.swift'), '-o', str(out / 'catalog')]),
    ('catalog-run', [str(out / 'catalog')]),
]
records = []
for name, command in commands:
    log = out / (name + '.log')
    with log.open('w') as stream:
        result = subprocess.run(command, cwd=root, env=env, stdout=stream, stderr=subprocess.STDOUT)
    records.append(dict(name=name, exitCode=result.returncode, command=command, sha256=hashlib.sha256(log.read_bytes()).hexdigest()))
    print(name, result.returncode, flush=True)
    if result.returncode:
        print(log.read_text()[-5000:])
        raise SystemExit(result.returncode)
(out / 'result.json').write_text(json.dumps(dict(records=records, actualHostGUIAudioEffects=0), indent=2) + '\n')
