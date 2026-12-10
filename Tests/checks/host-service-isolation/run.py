#!/usr/bin/env python3
"""Source-bound loopback service fixture; never starts the installed Sill app."""
import argparse
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[3]
OUT = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host247-service-isolation-20261210')
OWNER = '01a13005-ff61-7780-b0e8-6dc171de1c9d'
SERVICE = 'ccr-sill-host-service-isolation'
LIFECYCLE = '/Users/ambrion/.local/bin/bt-service-lifecycle'
REGISTRY = Path('/Users/ambrion/.config/service-lifecycle/services.json')
BASE = '18a607788de08d6195e094cbfc72e576fafb2143'
BOUNDARY = None


def require(value, reason):
    if not value:
        raise RuntimeError(reason)


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def save(path, value):
    require(BOUNDARY is not None, 'output boundary required')
    data = (json.dumps(value, ensure_ascii=False, indent=2) + '\n').encode()
    with BOUNDARY.open(path) as stream:
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())
    BOUNDARY.check()


def git(*args):
    return subprocess.check_output(['/usr/bin/git', '-C', str(ROOT), *args], text=True).strip()


def product_files():
    old = json.loads((OUT / 'product-source-before-build.json').read_text())
    require(old['baseCommit'] == BASE and all(sha(ROOT / path) == value for path, value in old['files'].items()),
            'product source changed')
    return old


def profile(binary, scratch):
    lines = ['(version 1)', '(allow default)', '(deny file-read* file-write*)', '(allow file-read-metadata)',
             '(deny network*)', '(allow network-bind network-inbound (local ip "127.0.0.1:*"))',
             '(allow network-outbound (remote ip "127.0.0.1:*"))', '(deny hid-control appleevent-send)',
             '(deny process-exec)', f'(allow process-exec (literal {json.dumps(str(binary))}))']
    for item in ['/System', '/usr', '/bin', '/sbin', '/Library/Apple', '/private/etc', '/etc',
                 '/private/var/db/dyld', '/private/var/db/timezone']:
        lines.append(f'(allow file-read* (subpath {json.dumps(item)}))')
    lines += ['(allow file-read* (literal "/dev/urandom") (literal "/dev/random") (literal "/dev/null"))',
              '(allow file-write* (literal "/dev/null") (subpath "/dev/fd"))',
              f'(allow file-read* (literal {json.dumps(str(binary))}))',
              f'(allow file-read* file-write* (subpath {json.dumps(str(scratch))}))']
    for name in ['com.apple.securityd', 'com.apple.cfprefsd.agent', 'com.apple.cfprefsd.daemon']:
        lines.append(f'(deny mach-lookup (global-name {json.dumps(name)}))')
    return '\n'.join(lines) + '\n'


def prepare():
    product_files()
    build = json.loads((OUT / 'build-host-core-result.json').read_text())
    require(build['exitCode'] == 0 and build['productSourceUnchanged'], 'host core build missing')
    modules = next((OUT / 'spm').glob('*/release/Modules'))
    output = modules.parent
    objects = sorted((output / 'StreamProtocol.build').glob('*.o')) + sorted((output / 'SillHostCore.build').glob('*.o')) + sorted((output / 'AudioSilence.build').rglob('*.o'))
    description = json.loads((output / 'description.json').read_text())
    args = next(command['otherArguments'] for command in description['swiftCommands'].values() if command['moduleName'] == 'SillHostCore')
    package = args[args.index('-package-name') + 1]
    binary = OUT / 'service-check'
    require(not binary.exists(), 'existing link output preserved')
    command = ['/usr/bin/xcrun', 'swiftc', '-O', '-parse-as-library', '-package-name', package, '-I', str(modules),
               '-Xcc', '-fmodule-map-file=' + str(output / 'AudioSilence.build/module.modulemap'),
               str(Path(__file__).with_name('main.swift')), *map(str, objects), '-o', str(binary)]
    main_before = sha(Path(__file__).with_name('main.swift'))
    runner_before = sha(__file__)
    BOUNDARY.check()
    with BOUNDARY.open(OUT / 'link.log') as log:
        completed = subprocess.run(command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT)
    require(completed.returncode == 0, 'fixture link failed; see link.log')
    BOUNDARY.check()
    require(main_before == sha(Path(__file__).with_name('main.swift')) and runner_before == sha(__file__), 'link source changed during compilation')
    scratch = OUT / 'runtime'
    BOUNDARY.directory(scratch, create=True)
    os.mkdir('tmp', mode=0o700, dir_fd=BOUNDARY.fds[scratch])
    BOUNDARY.check()
    sandbox = OUT / 'service.sb'
    with BOUNDARY.open(sandbox) as stream:
        stream.write(profile(binary, scratch).encode())
    save(OUT / 'prepared.json', dict(productSource=BASE, conditionalEntry='PEER_STREAM_CONTRACT',
         binary=str(binary), binarySHA256=sha(binary), mainSHA256=sha(Path(__file__).with_name('main.swift')),
         runnerSHA256=sha(__file__), profile=str(sandbox), profileSHA256=sha(sandbox),
         objectSHA256={str(path): sha(path) for path in objects},
         actualServiceExecuted=False, fullProductAccepted=False))


def register_lease_policy():
    row = dict(id=SERVICE, project='bt-ccr-sill-host', host='macbook', lifecycle='leased',
               singletonGroup=SERVICE, defaultTtlSeconds=120, maxTtlSeconds=300,
               notes='Original owner ' + OWNER + '; source-bound loopback synthetic HostCore service fixture only; no operational Sill/Core/audio/device use.')
    lock = Path('/Users/ambrion/.local/state/service-lifecycle/lifecycle.lock')
    with lock.open('a') as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        before = REGISTRY.read_bytes()
        value = json.loads(before)
        existing = [item for item in value['services'] if item['id'] == SERVICE]
        require(not existing or existing == [row], 'different service registration exists')
        if not existing:
            value['services'].append(row)
            fd, temporary = tempfile.mkstemp(dir=REGISTRY.parent, prefix='.sill-service-')
            with os.fdopen(fd, 'wb') as stream:
                os.fchmod(stream.fileno(), REGISTRY.stat().st_mode & 0o777)
                stream.write((json.dumps(value, ensure_ascii=False, indent=2) + '\n').encode())
                stream.flush()
                os.fsync(stream.fileno())
            require(REGISTRY.read_bytes() == before, 'service registry changed')
            os.replace(temporary, REGISTRY)
        require(json.loads(REGISTRY.read_text()) == value, 'service registry readback mismatch')
    return dict(service=SERVICE, otherServiceRowsUnchanged=True, registeredNew=not bool(existing))


def reader():
    path = Path('/Users/ambrion/.codex/worktrees/host247-preservation-failure-evidence-20261210/sill/Scripts/host-isolated-runtime.py')
    require(sha(path) == '4a1b7b2392bc0b43a453711650fe8ad4166b9555b50f45ed04155d353c985157', 'snapshot reader changed')
    spec = importlib.util.spec_from_file_location('service_snapshot_reader', path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def snapshot():
    # Reuse the reviewed reader; never run its encoder experiment.
    return reader().operating_snapshot()


def validate_prepared():
    committed = json.loads(git('show', 'HEAD:Tests/checks/host-service-isolation/fixture-manifest.json'))
    prepared_path = OUT / 'prepared.json'
    require(sha(prepared_path) == committed['preparedSHA256'], 'prepared manifest is not source-pinned')
    prepared = json.loads(prepared_path.read_text())
    require(prepared['binary'] == str(OUT / 'service-check') and prepared['profile'] == str(OUT / 'service.sb'),
            'fixed binary/profile paths required')
    require(sha(prepared['binary']) == prepared['binarySHA256'] == committed['binarySHA256'] and
            sha(prepared['profile']) == prepared['profileSHA256'] and
            Path(prepared['profile']).read_text() == profile(OUT / 'service-check', OUT / 'runtime') and
            sha(__file__) == prepared['runnerSHA256'] and
            sha(Path(__file__).with_name('main.swift')) == prepared['mainSHA256'], 'prepared bytes changed')
    return prepared


def validate_fixture(value):
    require(value.get('schema') == 'ccr.host-service-isolation.v1' and value.get('state') == 'passed'
            and value.get('error') is None, 'fixture schema/state/error invalid')
    require(all(value.get(k) is True for k in ('passed', 'inputInjectorDryRun',
                'captureStoppedAndEncoderReleased', 'sentryValidSourceChangeAfterRecovery')), 'fixture positive evidence missing')
    require(all(value.get(k) is False for k in ('fullProductAccepted', 'actualHostAccepted',
                'physicalAccepted', 'productionEligible', 'operatingSystemInputPosted',
                'keychainOrPairingCopied', 'remoteAccessOrCoreBootstrapStarted', 'decoderAccepted',
                'encoderDrainCompletionObserved')), 'fixture scope/side-effect boundary changed')
    require(value.get('logicalInputAdmissions') == 6 and value.get('dryOSPostAttempts') == 12
            and value.get('in.dry') == 12, 'logical/dry input evidence missing')
    media, epochs = value.get('media', {}), value.get('epochs', {})
    names = {'A', 'B', 'A2', 'recovery', 'Bprotected'}
    require(set(media) == names == set(epochs) and len(set(epochs.values())) == 5, 'independent/recovered epoch evidence missing')
    for name in names:
        row = media[name]
        require(row.get('epoch') == epochs[name] and isinstance(row.get('generation'), str)
                and bool(row['generation']) and all(type(row.get(k)) is int and row[k] > 0
                    for k in ('frames', 'bytes', 'parameterSetMessages')), 'HEVC media evidence missing')
    require(len({row['generation'] for row in media.values()}) == 5, 'generation identities reused')
    clients, untrusted = value.get('clients', []), value.get('untrusted', {})
    require(len(clients) == 4 and all(all(clients[i].get(k) is True for k in
                ('tlsReady', 'tls13', 'hostPinAndALPNVerified')) for i in (0, 1, 3)), 'TLS/paired reconnect evidence missing')
    require(untrusted.get('messageCount') == 0 and untrusted.get('cancelledLocally') is False
            and (untrusted.get('remoteEOF') is True or bool(untrusted.get('actualErrors'))), 'untrusted rejection evidence missing')
    require(type(value.get('encodedFrames')) is int and value['encodedFrames'] > 0
            and type(value.get('encodedBytes')) is int and value['encodedBytes'] > 0, 'encoded media missing')
    require(type(value.get('checkCount')) is int and value['checkCount'] == len(value.get('checks', []))
            and value['checkCount'] > 0, 'fixture checks missing')


def lease_rows():
    rows = {}
    for path in Path('/Users/ambrion/.local/state/service-lifecycle/leases').glob('*.json'):
        if path.is_symlink():
            continue
        row = json.loads(path.read_text())
        if row.get('serviceId') == SERVICE:
            rows[row['leaseId']] = row
    return rows


def execute():
    require(not git('status', '--porcelain'), 'clean source required')
    product_files()
    proof = json.loads((OUT / 'support-sourceguard.json').read_text())
    require(proof['commit'] == git('rev-parse', 'HEAD') and proof['tree'] == git('rev-parse', 'HEAD^{tree}') and proof['source_worktree'] == str(ROOT), 'source receipt mismatch')
    verified = subprocess.run(['/Users/ambrion/.local/bin/codex-source-guard', 'verify', '--repo', str(ROOT), '--receipt', str(OUT / 'support-sourceguard.json')], capture_output=True, text=True, timeout=30)
    require(verified.returncode == 0 and json.loads(verified.stdout).get('ok') is True, 'sourceguard held')
    prepared = validate_prepared()
    require(not (OUT / 'execution-intent.json').exists(), 'one execution intent only; reconcile existing attempt')
    generation = git('rev-parse', 'HEAD')
    save(OUT / 'execution-intent.json', dict(sourceCommit=generation, sourceTree=git('rev-parse', 'HEAD^{tree}'),
         scope='production HostCore contract entry, temporary mutual TLS, synthetic capture, dry physical input',
         productSource=BASE, operatingHostAppStarted=False, fullProductAccepted=False))
    policy = register_lease_policy()
    before = snapshot()
    save(OUT / 'preservation-before.json', before)
    scratch = OUT / 'runtime'
    with BOUNDARY.open(OUT / 'service-stdout.log') as stdout, BOUNDARY.open(OUT / 'service-stderr.log') as stderr:
        read_fd = os.open('service-stdout.log', os.O_RDONLY | os.O_NOFOLLOW, dir_fd=BOUNDARY.fds[OUT])
        child = ['/usr/bin/env', '-i', 'PATH=/usr/bin:/bin', 'SILL_TEST_LOOPBACK=1', 'SILL_TEST_INPUT_LOG=1',
                 'TMPDIR=' + str(scratch / 'tmp'), '/usr/bin/sandbox-exec', '-f', prepared['profile'], prepared['binary']]
        command = [LIFECYCLE, 'start', SERVICE, '--owner', OWNER, '--ttl', '120', '--generation', generation,
                   '--stdout', '/dev/fd/' + str(stdout.fileno()), '--stderr', '/dev/fd/' + str(stderr.fileno()), '--', *child]
        before_leases = set(lease_rows())
        lease, physical, release = None, None, None
        try:
            BOUNDARY.check()
            validate_prepared()
            result = subprocess.run(command, capture_output=True, text=True, timeout=15,
                                    pass_fds=(stdout.fileno(), stderr.fileno()))
            if result.returncode == 0:
                lease = json.loads(result.stdout)
            save(OUT / 'lifecycle-start.json', dict(exitCode=result.returncode, stdout=result.stdout, stderr=result.stderr))
            require(result.returncode == 0, 'service start refused; do not resubmit')
            save(OUT / 'lease.json', lease)
            deadline = time.monotonic() + 45
            while time.monotonic() < deadline:
                BOUNDARY.check()
                lines = os.pread(read_fd, 4 * 1024 * 1024, 0).decode(errors='replace').splitlines()
                reports = [line[len('CCR_SERVICE_RESULT '):] for line in lines if line.startswith('CCR_SERVICE_RESULT ')]
                require(len(reports) <= 1, 'multiple fixture results')
                if reports:
                    physical = json.loads(reports[0])
                    validate_fixture(physical)
                    save(OUT / 'fixture-readback.json', physical)
                    break
                time.sleep(0.1)
            require(physical is not None, 'fixture result missing')
        finally:
            os.close(read_fd)
            # Parse/reconcile the owned lease before any receipt write can prevent cleanup.
            if lease is None:
                candidates = [row for key, row in lease_rows().items() if key not in before_leases
                              and row.get('owner') == OWNER and row.get('generation') == generation
                              and row.get('argv') == child]
                require(len(candidates) <= 1, 'ambiguous owned lease; preserve for reconciliation')
                if candidates:
                    lease = candidates[0]
            if lease is not None:
                require(lease.get('owner') == OWNER and lease.get('generation') == generation and
                        lease.get('serviceId') == SERVICE and lease.get('argv') == child and
                        lease.get('leaseId') not in before_leases, 'lease ownership mismatch; preserve')
                release = subprocess.run([LIFECYCLE, 'release', lease['leaseId'], '--owner', OWNER], capture_output=True, text=True, timeout=15)
            after = snapshot()
            # Release has already run even if these evidence writes now fail.
            if release is not None:
                save(OUT / 'lifecycle-release.json', dict(exitCode=release.returncode, stdout=release.stdout, stderr=release.stderr))
            save(OUT / 'preservation-after.json', after)
            save(OUT / 'preservation.json', dict(before=before, after=after, unchanged=before == after))
    require(release is not None and release.returncode == 0 and before == after, 'cleanup or preservation failed')
    validate_fixture(physical)
    save(OUT / 'result.json', dict(schema='ccr.host-service-isolation-result.v1', scope='isolated-source-service',
         sourceCommit=generation, productSource=BASE, fixture=physical, leasePolicy=policy,
         operatingEnvironmentUnchanged=True, fullProductAccepted=False, actualHostAccepted=False,
         physicalAccepted=False, testAccepted=False, productionEligible=False))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['prepare', 'run'])
    args = parser.parse_args()
    require(Path(json.loads(subprocess.check_output(['/Users/ambrion/.local/bin/storage-route', 'path', 'development-output', '--project', 'CCR-Vision']))['path']) == OUT.parent, 'storage route mismatch')
    BOUNDARY = reader().OutputBoundary(OUT, create=False)
    try:
        prepare() if args.action == 'prepare' else execute()
    finally:
        BOUNDARY.close()
