from pathlib import Path
import argparse
import hashlib
import json
import subprocess
import os

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--output', type=Path, required=True)
parser.add_argument('--protocol-output', type=Path, required=True)
args = parser.parse_args()
out = args.output.resolve(); protocol = args.protocol_output.resolve()
base = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213')
assert base in out.parents and base in protocol.parents
out.mkdir(parents=True, exist_ok=True)
host = (root / 'Sources/SillHost/StreamServer.swift').read_text()
def block(marker):
    start = host.index(marker); end = host.index('{', start) + 1; depth = 1
    while depth:
        depth += (host[end] == '{') - (host[end] == '}'); end += 1
    return host[start:end].replace('private ', '')
methods = ['private func currentVideoAdmission(', 'private func requestKeyframe(', 'private func receiveKeyframeRequest(',
           'private func remoteKeyframeDue(_ now: TimeInterval, for client:', 'private func remoteKeyframeDue(_ now: TimeInterval)',
           'private func noteKeyframeRequest(', 'private func admissionIsCurrent(']
constants = '\n'.join(line.strip() for line in host.splitlines() if 'static let remoteKeyframeSpacing' in line)
deliver = block('if header.kind == .keyframeRequest {')
fixture = (root / 'Tests/checks/app-activation/KeyframeRequestFixture.swift').read_text()
for name, value in {'__PUBLICATION__': block('final class SourcePublicationAdmission:'), '__ROLE__': (root / 'Sources/SillHost/StreamPeerRole.swift').read_text(),
                    '__LANE__': block('private enum VideoLane:'), '__METHODS__': '\n'.join(block(m) for m in methods).replace('Date().timeIntervalSince1970', 'fixtureNow'),
                    '__CONSTANTS__': constants, '__DELIVER__': deliver}.items():
    fixture = fixture.replace(name, value)
source = out / 'keyframe.swift'; source.write_text(fixture)
command = ['xcrun', 'swiftc', '-parse-as-library', '-module-cache-path', str(out / 'cache'), '-I', str(protocol), '-L', str(protocol), '-lStreamProtocol',
           '-Xlinker', '-rpath', '-Xlinker', str(protocol), str(source), '-o', str(out / 'keyframe')]
records = []
for name, cmd in [('compile', command), ('run', [str(out / 'keyframe')]), ('server-parse', ['xcrun', 'swiftc', '-frontend', '-parse', str(root / 'Sources/SillHost/StreamServer.swift')])]:
    log = out / (name + '.log')
    with log.open('w') as f:
        result = subprocess.run(cmd, cwd=root, stdout=f, stderr=subprocess.STDOUT, env=dict(os.environ, PYTHONDONTWRITEBYTECODE='1'))
    records.append(dict(name=name, command=cmd, exit=result.returncode, sha256=hashlib.sha256(log.read_bytes()).hexdigest()))
    (out / 'result.json').write_text(json.dumps(dict(records=records, generatedSourceSha256=hashlib.sha256(source.read_bytes()).hexdigest(), sourceSha256=hashlib.sha256(host.encode()).hexdigest(), actualEffects=0), indent=2) + '\n')
    print(name, result.returncode, flush=True)
    if result.returncode:
        print(log.read_text()[-3500:]); raise SystemExit(result.returncode)
