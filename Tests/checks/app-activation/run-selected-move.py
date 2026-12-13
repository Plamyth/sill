from pathlib import Path
import hashlib
import json
import os
import subprocess
import argparse

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--baseline', action='store_true')
args = parser.parse_args()
out = args.output.resolve()
assert Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213') in out.parents
out.mkdir(parents=True, exist_ok=True)
records = []
env = dict(os.environ, PYTHONDONTWRITEBYTECODE='1')
def run(name, cmd):
    log = out / (name + '.log')
    with log.open('w') as f:
        result = subprocess.run(cmd, cwd=root, env=env, stdout=f, stderr=subprocess.STDOUT)
    records.append(dict(name=name, command=cmd, exit=result.returncode, sha256=hashlib.sha256(log.read_bytes()).hexdigest()))
    (out / 'result.json').write_text(json.dumps(records, indent=2) + '\n')
    print(name, result.returncode, flush=True)
    if result.returncode:
        print(log.read_text()[-3000:])
        raise SystemExit(result.returncode)
protocol = sorted((root / 'Sources/StreamProtocol').glob('*.swift'))
if args.baseline:
    snapshot = out / 'base-protocol'; snapshot.mkdir(exist_ok=True)
    for path in protocol:
        (snapshot / path.name).write_bytes(subprocess.check_output(['git', 'show', 'ccbd20293155ca3e9a88ad664daec1495b517178:' + str(path.relative_to(root))], cwd=root))
    protocol = sorted(snapshot.glob('*.swift'))
flags = ['xcrun', 'swiftc', '-module-cache-path', str(out / 'cache')]
run('protocol-module', flags + ['-emit-module', '-emit-library', '-module-name', 'StreamProtocol', '-emit-module-path', str(out / 'StreamProtocol.swiftmodule'), '-o', str(out / 'libStreamProtocol.dylib'), *map(str, protocol)])
link = ['-I', str(out), '-L', str(out), '-lStreamProtocol', '-Xlinker', '-rpath', '-Xlinker', str(out)]
run('wire-compile', flags + link + [str(root / 'Tests/checks/app-activation/protocol.swift'), '-o', str(out / 'wire')])
run('wire', [str(out / 'wire')])
if not args.baseline:
    run('move-compile', flags + link + ['-parse-as-library', str(root / 'Sources/SillHost/DisplayScopedApplicationActivation.swift'), str(root / 'Tests/checks/app-activation/SelectedDisplayMoveChecks.swift'), '-o', str(out / 'move')])
    run('move', [str(out / 'move')])
