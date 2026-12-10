#!/usr/bin/env python3
"""Exact signed encoder-selftest child recovery; never deploys or accepts a Host."""

import argparse
from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import pty
import re
import select
import signal
import stat
import subprocess
import sys
import time
import uuid

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('host_file_rollout', HERE / 'host-isolated-rollout.py')
files = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = files
spec.loader.exec_module(files)
require, Rejected = files.require, files.Rejected
ROOT = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision')
PACKAGE = ROOT / 'host247-pr119-signed-20261210'
PROTOTYPE = ROOT / 'host247-isolated-runtime-20261210/encoder-prototype'
OUT = ROOT / 'host247-isolated-runtime-20261210/runtime-candidate/runtime'
APPS = {'247': PACKAGE / 'candidate247.app', '246': ROOT / 'host-freshness246-root-release-20261106/candidate246.app'}
ARTIFACTS = {'247': files.NEW, '246': files.OLD}
SCHEMA = 'ccr.host-isolated-runtime.v1'
SOURCE_PATHS = ('Scripts/host-isolated-runtime.py', 'Scripts/host-runtime-identity.swift', 'Scripts/host-isolated-rollout.py')
FALSE_FLAGS = ('wholeHostRuntimeRollbackVerified', 'actualHostAccepted', 'physicalAccepted', 'testAccepted', 'productionEligible')
PINS = {'candidate247.json': files.RECEIPT_SHA, 'independent-package-review.json': files.REVIEW_SHA,
        'candidate247-inventory.json': files.INVENTORY_SHA, 'rollback246-readback.json': files.ROLLBACK_RECEIPT_SHA}
PROTO_PINS = {'result.json': 'a089781368c7d5afb965bf5b3ae95f0c3bc636c444d827b8bcdc3788250e60c4',
              'stdout.log': '87498e56321cbbd57f7bc3dcdd8f74183670cb9b2a81617bcfe54cf2d63d23f6',
              'encoder.sb': '5bd279792c1e49ee850401c9a3dbdbad987a8eace64dce2cfa02e270927c52f2'}


def now():
    return datetime.now(timezone.utc).isoformat()


def sha(path):
    return files.sha(Path(path))


BOUNDARY = None
MACH_SERVICES = ('com.apple.securityd', 'com.apple.cfprefsd.agent', 'com.apple.cfprefsd.daemon',
                 'com.apple.windowserver', 'com.apple.windowserver.active')


class OutputBoundary:
    def __init__(self, out, *, create, parent_fd=None):
        self.out, self.fds, self.ancestors = out, {}, {}
        files.canonical(out, missing=create)
        for path in [out.parent, *out.parent.parents]:
            value = path.lstat()
            require(stat.S_ISDIR(value.st_mode), '출력 부모가 디렉터리가 아닙니다.')
            self.ancestors[path] = self.identity(value)
        parent = out.parent.lstat()
        require(parent.st_uid == os.geteuid() and not parent.st_mode & 0o022,
                '출력 부모 소유권/권한 불일치')
        fd = os.dup(parent_fd) if parent_fd is not None else os.open(out.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            require(self.identity(os.fstat(fd)) == self.ancestors[out.parent], '출력 부모가 교체됐습니다.')
            self.parent_identity = dict(device=os.fstat(fd).st_dev, inode=os.fstat(fd).st_ino)
            if create:
                os.mkdir(out.name, mode=0o700, dir_fd=fd)
            self.fds[out] = os.open(out.name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            self.check()
        except BaseException:
            self.close()
            raise
        finally:
            os.close(fd)

    @staticmethod
    def identity(value):
        return value.st_dev, value.st_ino, value.st_uid, value.st_mode

    def check(self):
        for path, identity in self.ancestors.items():
            require(self.identity(path.lstat()) == identity, '출력 부모가 교체됐습니다.')
        for path, fd in self.fds.items():
            value, held = path.lstat(), os.fstat(fd)
            require(stat.S_ISDIR(value.st_mode) and self.identity(value) == self.identity(held)
                    and value.st_uid == os.geteuid() and stat.S_IMODE(value.st_mode) == 0o700,
                    '출력 디렉터리의 identity/권한이 변경됐습니다.')

    def directory(self, path, *, create=False):
        self.check()
        if path not in self.fds:
            require(path.parent == self.out, '출력의 직접 하위 디렉터리만 허용합니다.')
            if create:
                os.mkdir(path.name, mode=0o700, dir_fd=self.fds[self.out])
            self.fds[path] = os.open(path.name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW,
                                     dir_fd=self.fds[self.out])
        self.check()
        return self.fds[path]

    def open(self, path):
        fd = self.directory(path.parent)
        output = os.open(path.name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                         0o600, dir_fd=fd)
        try:
            self.check()
            require(os.fstat(output).st_nlink == 1, '출력 링크 수 불일치')
        except BaseException:
            os.close(output)
            raise
        return os.fdopen(output, 'wb')

    def close(self):
        for fd in self.fds.values():
            os.close(fd)
        self.fds.clear()


def guard():
    if BOUNDARY is not None:
        BOUNDARY.check()


def make_directory(path):
    require(BOUNDARY is not None, '출력 경계가 필요합니다.')
    BOUNDARY.directory(path, create=True)


def output_file(path):
    require(BOUNDARY is not None, '출력 경계가 필요합니다.')
    return BOUNDARY.open(path)


def write(path, data):
    with output_file(path) as stream:
        stream.write(data if isinstance(data, bytes) else (json.dumps(data, sort_keys=True, indent=2) + '\n').encode())
        stream.flush()
        os.fsync(stream.fileno())
    guard()


def command(argv, **kwargs):
    guard()
    result = subprocess.run(argv, capture_output=True, timeout=60, **kwargs)
    guard()
    require(result.returncode == 0, f'읽기/검사 도구 실패: {argv[0]}')
    return result


def source_identity():
    repo = HERE.parent
    def git(*args):
        return command(['/usr/bin/git', '-C', str(repo), *args]).stdout.decode().strip()
    return dict(sourceCommit=git('rev-parse', 'HEAD'), sourceTree=git('rev-parse', 'HEAD^{tree}'),
                sourceHashes={p: sha(repo / p) for p in SOURCE_PATHS}, clean=not git('status', '--porcelain'))


def validate_receipts():
    loaded = {name: files.load_pinned(PACKAGE / name, pin) for name, pin in PINS.items()}
    files.validate_candidate(loaded['candidate247.json'])
    require(loaded['candidate247.json']['candidate'] == str(APPS['247']), '정확한 원본247만 실행합니다.')
    review = loaded['independent-package-review.json']
    require(review['verdict'] == 'CLEAR' and review['source']['commit'] == files.NEW.commit
            and review['source']['tree'] == files.NEW.tree, '독립 검수 출처 불일치')
    require(files.digest(loaded['candidate247-inventory.json']) == files.NEW.inventory_digest, '247 inventory 불일치')
    old = loaded['rollback246-readback.json']
    require(old['rollback'] == str(APPS['246']) and old['rollbackSignature']['CDHash'] == files.OLD.cdhash
            and old['rollbackInventorySHA256'] == files.OLD.inventory_digest, '246 identity 불일치')
    for name, pin in PROTO_PINS.items():
        require(sha(PROTOTYPE / name) == pin, 'prototype 근거 불일치')
    prototype = json.loads(files.file_bytes(PROTOTYPE / 'result.json'))
    require(prototype['exitCode'] == 0 and prototype['candidateSourceCommit'] == files.NEW.commit
            and prototype['mainSHA256'] == files.NEW.main_sha, 'prototype 후보 불일치')
    parse_encoder((PROTOTYPE / 'stdout.log').read_text(), complete=True)
    return {str(PACKAGE / k): v for k, v in PINS.items()} | {str(PROTOTYPE / k): v for k, v in PROTO_PINS.items()}


def inspect(app, artifact):
    rows, identities = files.inventory(app)
    require(files.digest(rows) == artifact.inventory_digest and rows[files.MAIN]['sha256'] == artifact.main_sha,
            '원본 전체 inventory/main 불일치')
    info = files.plistlib.loads(files.file_bytes(app / 'Contents/Info.plist'))
    require((info['CFBundleVersion'], info['BTSourceCommit'], info['BTSourceTree'], info['CFBundleIdentifier']) ==
            (artifact.build, artifact.commit, artifact.tree, files.IDENTIFIER), '원본 source 불일치')
    command(['/usr/bin/codesign', '--verify', '--deep', '--strict', '--verbose=2', str(app)])
    shown = command(['/usr/bin/codesign', '--display', '--verbose=4', str(app)])
    fields = dict(line.split('=', 1) for line in shown.stderr.decode().splitlines() if '=' in line)
    require((fields.get('Identifier'), fields.get('TeamIdentifier'), fields.get('CDHash')) ==
            (files.IDENTIFIER, files.TEAM, artifact.cdhash), '정확한 정적 서명 불일치')
    return dict(inventorySHA256=files.digest(rows), identities=identities, mainSHA256=artifact.main_sha,
                CDHash=artifact.cdhash, sourceCommit=artifact.commit, sourceTree=artifact.tree)


def parse_encoder(text, *, complete):
    require(not re.search(r'could not create|no pixel buffer pool|watchdog fired: true|does not respond', text),
            '인코더 실패 출력')
    probe = bool(re.search(r'^\s*hardware encoder responds\s*$', text, re.M))
    values = {}
    for mode, frames, watchdog in re.findall(
            r'== (hardware|software) HEVC\s+(\d+) frames encoded, watchdog fired: (true|false)', text):
        require(mode not in values and int(frames) > 0 and watchdog == 'false', '인코더 frames/watchdog 불일치')
        values[mode] = dict(frames=int(frames), watchdog=False)
    if complete:
        require(probe and set(values) == {'hardware', 'software'}, '두 인코더의 실제 출력이 필요합니다.')
    return dict(hardwareProbeReady=probe, encoders=values, complete=probe and len(values) == 2)


def sandbox_profile(executable, readable, scratch):
    def quoted(path):
        return json.dumps(str(path))
    base = ['(version 1)', '(allow default)', '(deny file-read* file-write*)', '(allow file-read-metadata)']
    for path in ['/System', '/usr', '/bin', '/sbin', '/Library/Apple', '/private/etc', '/etc',
                 '/private/var/db/dyld', '/private/var/db/timezone', str(readable)]:
        base.append(f'(allow file-read* (subpath {quoted(path)}))')
    base += ['(allow file-read* (literal "/dev/urandom") (literal "/dev/random") (literal "/dev/null"))',
             '(allow file-write* (literal "/dev/null") (subpath "/dev/fd"))',
             f'(allow file-read* file-write* (subpath {quoted(scratch)}))',
             '(deny network*)', '(deny process-exec)', f'(allow process-exec (literal {quoted(executable)}))']
    for name in MACH_SERVICES:
        base.append(f'(deny mach-lookup (global-name {quoted(name)}))')
    for path in readable.parents:
        base.append(f'(allow file-read* (literal {quoted(path)}))')
    return '\n'.join(base) + '\n'


def read_process(helper, pid, *, signed=False):
    result = subprocess.run([str(helper), '--identity' if signed else '--metadata', str(pid)],
                            capture_output=True, timeout=5, env={'PATH': '/usr/bin:/bin'})
    require(result.returncode == 0, '프로세스 identity 미확인')
    return json.loads(result.stdout)


def same_birth(left, right):
    return all(left[k] == right[k] for k in ('pid', 'parentPID', 'startSeconds', 'startMicroseconds'))


@dataclass
class Generation:
    generation_id: str
    process: object
    row: dict
    master: int
    output: object
    stderr: object
    text: str = ''


class Runtime:
    def __init__(self, out, helper, observe=read_process):
        self.out, self.helper, self.observe = out, helper, observe
        self.current = None
        self.children = []
        self.rows = []

    def start(self, build):
        require(self.current is None, '이전 generation 회수가 필요합니다.')
        artifact, app = ARTIFACTS[build], APPS[build]
        identity = inspect(app, artifact)
        folder = self.out / f'generation-{len(self.children) + 1}-{build}'
        make_directory(folder)
        exe = app / files.MAIN
        profile = folder / 'encoder.sb'
        write(profile, sandbox_profile(exe, app, folder).encode())
        master, slave = pty.openpty()
        os.set_blocking(master, False)
        output, stderr = output_file(folder / 'stdout.log'), output_file(folder / 'stderr.log')
        argv = ['/usr/bin/sandbox-exec', '-f', str(profile), str(exe), '--encoder-selftest',
                '-SillLogFile', str(folder / 'host.log')]
        row = dict(generationID=str(uuid.uuid4()), build=build, executable=str(exe), staticIdentity=identity,
                   argv=argv, sandboxProfile=str(profile), sandboxProfileSHA256=sha(profile),
                   startedAtUTC=now(), readiness=None, termination=None, exitCode=None, pidAbsentAfterWait=False)
        try:
            guard()
            process = subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=slave, stderr=stderr,
                                       cwd=folder, env={'PATH': '/usr/bin:/bin', 'TMPDIR': str(folder)}, close_fds=True)
        except BaseException:
            os.close(master)
            output.close()
            stderr.close()
            raise
        finally:
            os.close(slave)
        row.update(pid=process.pid, parentPID=os.getpid())
        generation = Generation(row['generationID'], process, row, master, output, stderr)
        self.current = generation
        self.children.append(generation)
        self.rows.append(row)
        guard()
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            if process.poll() is not None:
                raise Rejected('identity 확인 전에 자식이 종료됐습니다.')
            try:
                observed = self.observe(self.helper, process.pid)
            except Rejected:
                time.sleep(0.02)
                continue
            require(observed['parentPID'] == os.getpid(), '소유 child parent 불일치')
            if 'startSeconds' in row:
                require(same_birth(row, observed), '시작 중 PID identity 변경')
            else:
                row.update(startSeconds=observed['startSeconds'], startMicroseconds=observed['startMicroseconds'])
            require(observed['executable'] in {'/usr/bin/sandbox-exec', str(exe)}, '예상 밖 executable')
            if observed['executable'] == str(exe):
                signed = self.observe(self.helper, process.pid, signed=True)
                require(same_birth(row, signed) and signed['executable'] == str(exe), '서명 관측 중 identity 변경')
                signature = signed['signature']
                require(signature == dict(CDHash=artifact.cdhash, identifier=files.IDENTIFIER,
                                          team=files.TEAM, dynamicValidityVerified=True), '실제 guest 서명 불일치')
                row['signature'] = signature
                self.ready(generation.generation_id, timeout=8)
                return generation
            time.sleep(0.02)
        raise Rejected('자식 exec/서명 관측 시간 초과')

    def active(self, token):
        require(self.current is not None and self.current.generation_id == token, '늦은 generation callback 거부')
        require(self.current.process.returncode is None, 'reaped child 조작 거부')
        return self.current

    def drain(self, generation):
        while select.select([generation.master], [], [], 0)[0]:
            try:
                chunk = os.read(generation.master, 16384)
            except OSError as error:
                if error.errno == 5:
                    break
                raise
            if not chunk:
                break
            generation.output.write(chunk)
            generation.output.flush()
            generation.text += chunk.decode(errors='replace').replace('\r\n', '\n')

    def ready(self, token, timeout):
        generation = self.active(token)
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            self.drain(generation)
            readiness = parse_encoder(generation.text, complete=False)
            if readiness['hardwareProbeReady']:
                require(generation.process.poll() is None, 'readiness 이후 살아 있는 child가 필요합니다.')
                signed = self.observe(self.helper, generation.process.pid, signed=True)
                require(same_birth(generation.row, signed) and signed['signature'] == generation.row['signature']
                        and signed['executable'] == generation.row['executable'], 'readiness identity 불일치')
                generation.row['readiness'] = readiness | {'observedAtUTC': now(), 'livePIDVerified': True}
                return
            require(generation.process.poll() is None, 'readiness 전 조기 종료')
            time.sleep(0.02)
        raise Rejected('readiness timeout')

    def finish(self, generation, reason, timeout=20):
        deadline = time.monotonic() + timeout
        while generation.process.poll() is None:
            self.drain(generation)
            if time.monotonic() >= deadline:
                self.stop(generation.generation_id, 'timeout')
                raise Rejected('encoder completion timeout')
            time.sleep(0.02)
        self.drain(generation)
        generation.row.update(exitCode=generation.process.wait(), termination=reason, finishedAtUTC=now())
        generation.row['pidAbsentAfterWait'] = pid_absent(generation.process.pid)
        generation.output.close()
        generation.stderr.close()
        os.close(generation.master)
        self.current = None
        require(generation.row['pidAbsentAfterWait'], 'wait 이후 PID 부재 미확인')

    def stop(self, token, reason):
        generation = self.active(token)
        if generation.process.poll() is None:
            observed = self.observe(self.helper, generation.process.pid)
            require(same_birth(generation.row, observed) and observed['parentPID'] == os.getpid()
                    and observed['executable'] in {generation.row['executable'], '/usr/bin/sandbox-exec'},
                    'PID 불일치: 보존하고 reconciliation 필요')
            generation.process.send_signal(signal.SIGTERM)
            try:
                generation.process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                observed = self.observe(self.helper, generation.process.pid)
                require(same_birth(generation.row, observed) and observed['executable'] == generation.row['executable'],
                        '강제 종료 전 identity 불명: 보존')
                generation.process.kill()
                generation.process.wait(timeout=3)
        self.finish(generation, reason)

    def cleanup(self):
        if self.current is not None:
            self.stop(self.current.generation_id, 'exception-cleanup')


def pid_absent(pid):
    result = subprocess.run(['/bin/ps', '-p', str(pid), '-o', 'pid='], capture_output=True, timeout=5)
    return result.returncode == 1 and not result.stdout.strip()


def operating_snapshot():
    app = Path('/Applications/CCR Sill.app')
    rows, identities = files.inventory(app)
    listing = command(['/bin/ps', '-axo', 'pid=,ppid=,lstart=,comm=']).stdout.decode()
    matches = [line.strip() for line in listing.splitlines() if line.rstrip().endswith(str(app / files.MAIN))]
    return dict(application=str(app), inventorySHA256=files.digest(rows), identities=identities, hostProcesses=matches)


def record_preservation(out, receipt, before, after, source_before, source_after):
    receipt['operatingEnvironmentUnchanged'] = before == after
    receipt['sourceArtifactsUnchanged'] = source_before == source_after
    write(out / 'preservation.json', dict(before=before, after=after,
                                        sourcesBefore=source_before, sourcesAfter=source_after))
    require(before == after and source_before == source_after, '원본/운영 readback 불일치')


def negative_check(out, helper):
    scratch = out / 'negative'
    make_directory(scratch)
    sentinel = out / 'denied-read-sentinel'
    write(sentinel, b'nonsecret-isolation-sentinel\n')
    outside = out / 'denied-write-target'
    profile = scratch / 'negative.sb'
    write(profile, sandbox_profile(helper, helper, scratch).encode())
    result = command(['/usr/bin/sandbox-exec', '-f', str(profile), str(helper), '--negative',
                      str(outside), str(sentinel)], env={'PATH': '/usr/bin:/bin'}, cwd=scratch)
    row = json.loads(result.stdout)
    write(scratch / 'stdout.log', result.stdout)
    write(scratch / 'stderr.log', result.stderr)
    validate_negative(row)
    require(not outside.exists(), '격리 밖 쓰기가 발생했습니다.')
    write(scratch / 'result.json', row)
    return row | {'profile': str(profile), 'profileSHA256': sha(profile)}


def validate_negative(row):
    require(set(row) == {'outsideWriteDenied', 'outsideReadDenied', 'loopbackTCPDenied',
                         'otherExecDenied', 'machLookupResults'}, '격리 부정 검사 항목 불일치')
    require(all(row[key] is True for key in ('outsideWriteDenied', 'outsideReadDenied',
                'loopbackTCPDenied', 'otherExecDenied')), '격리 부정 검사 실패')
    mach = row['machLookupResults']
    require(set(mach) == set(MACH_SERVICES), 'Mach 부정 검사 누락')
    require(all(value == {'status': 1100, 'denied': True} for value in mach.values()),
            '서비스 부재/오류를 정책 거부로 수용하지 않습니다.')


def run(out):
    global BOUNDARY
    require(BOUNDARY is None, '중복 runtime 경계를 거부합니다.')
    require(out == OUT, '고정 storage-route runtime-candidate/runtime만 허용합니다.')
    inherited = os.environ.get('CCR_SILL_OUTPUT_PARENT_FD', '')
    require(inherited.isdecimal() and int(inherited) > 2, '공식 adapter의 고정 출력 부모 fd가 필요합니다.')
    BOUNDARY = OutputBoundary(out, create=True, parent_fd=int(inherited))
    try:
        return run_guarded(out)
    finally:
        BOUNDARY.close()
        BOUNDARY = None


def run_guarded(out):
    guard()
    require(out.parent.stat().st_dev != Path('/').stat().st_dev, '외장 출력이 필요합니다.')
    route = json.loads(command(['/Users/ambrion/.local/bin/storage-route', 'path', 'development-output',
                                '--project', 'CCR-Vision']).stdout)
    require(Path(route['path']) == ROOT, 'storage-route 경로 불일치')
    identity = source_identity()
    require(identity['clean'], 'clean source commit이 필요합니다.')
    inputs = validate_receipts()
    source_before = {build: inspect(app, ARTIFACTS[build]) for build, app in APPS.items()}
    before = operating_snapshot()
    helper = out / 'host-runtime-identity'
    compiled = command(['/usr/bin/xcrun', 'swiftc', str(HERE / 'host-runtime-identity.swift'),
                        '-module-cache-path', str(out / 'module-cache'), '-o', str(helper)])
    write(out / 'helper-build.json', {'exitCode': compiled.returncode, 'helperSHA256': sha(helper),
                                    'sourceSHA256': sha(HERE / 'host-runtime-identity.swift'),
                                    'argv': ['/usr/bin/xcrun', 'swiftc', str(HERE / 'host-runtime-identity.swift'),
                                             '-module-cache-path', str(out / 'module-cache'), '-o', str(helper)]})
    receipt = dict(schema=SCHEMA, scope='encoder-selftest', startedAtUTC=now(),
                   invocation=dict(id=str(uuid.uuid4()), adapterPID=os.getpid(), argv=sys.argv,
                                   outputParentIdentity=BOUNDARY.parent_identity, toolSHA256=sha(HERE / 'host-isolated-runtime.py'),
                                   **identity), inputEvidence=inputs, helperSHA256=sha(helper),
                   prototypeReused=True, processRecoveryVerified=False, generations=[],
                   **{name: False for name in FALSE_FLAGS})
    runtime = Runtime(out, helper)
    error = None
    try:
        receipt['sandboxNegativeChecks'] = negative_check(out, helper)
        initial = runtime.start('246')
        runtime.stop(initial.generation_id, 'transition-to-247')
        candidate = runtime.start('247')
        runtime.stop(candidate.generation_id, 'injected-probe-failure')
        recovered = runtime.start('246')
        runtime.finish(recovered, 'encoder-selftest-complete')
        recovered.row['readiness'] = recovered.row['readiness'] | parse_encoder(recovered.text, complete=True)
        require(recovered.row['exitCode'] == 0, '복구246 exit 실패')
        receipt['processRecoveryVerified'] = True
    except BaseException as caught:
        error = type(caught).__name__ + ': ' + str(caught)
    finally:
        try:
            runtime.cleanup()
        except BaseException as caught:
            receipt['reconciliationRequired'] = type(caught).__name__ + ': ' + str(caught)
            receipt['processRecoveryVerified'] = False
        receipt['generations'] = runtime.rows
        try:
            after = operating_snapshot()
            source_after = {build: inspect(app, ARTIFACTS[build]) for build, app in APPS.items()}
            record_preservation(out, receipt, before, after, source_before, source_after)
        except BaseException as caught:
            error = type(caught).__name__ + ': ' + str(caught)
            receipt['processRecoveryVerified'] = False
        receipt['finishedAtUTC'] = now()
        receipt['error'] = error
        receipt['evidenceHashes'] = {str(path.relative_to(out)): sha(path) for path in sorted(out.rglob('*'))
                                     if path.is_file() and 'module-cache' not in path.parts}
        write(out / 'runtime-receipt.json', receipt)
    require(error is None and receipt['processRecoveryVerified'], error or '격리 복구 미완료')
    return check(out / 'runtime-receipt.json')


def check(path):
    global BOUNDARY
    require(path == OUT / 'runtime-receipt.json', '공식 고정 실행 영수증만 확인합니다.')
    owned = BOUNDARY is None
    if owned:
        BOUNDARY = OutputBoundary(path.parent, create=False)
    try:
        return check_guarded(path)
    finally:
        if owned:
            BOUNDARY.close()
            BOUNDARY = None


def check_guarded(path):
    guard()
    receipt = json.loads(files.file_bytes(path))
    require(receipt['schema'] == SCHEMA and receipt['scope'] == 'encoder-selftest', 'runtime 스키마/범위 불일치')
    require(all(receipt[name] is False for name in FALSE_FLAGS), '제품/운영 수용 확대 거부')
    require(receipt['error'] is None and not receipt.get('reconciliationRequired')
            and receipt['processRecoveryVerified'] is True and receipt['operatingEnvironmentUnchanged'] is True
            and receipt['sourceArtifactsUnchanged'] is True, '복구/보존 미수용')
    for name, pin in receipt['inputEvidence'].items():
        require(sha(Path(name)) == pin, '입력 근거 변경')
    require(receipt['inputEvidence'] == validate_receipts(), '고정 근거 집합 불일치')
    current = source_identity()
    require(current['clean'] is True and all(receipt['invocation'][key] == current[key]
            for key in ('sourceCommit', 'sourceTree', 'sourceHashes', 'clean')), '지원 commit/tree/소스 불일치')
    invocation = receipt['invocation']
    require(str(uuid.UUID(invocation['id'])) == invocation['id'] and type(invocation['adapterPID']) is int
            and invocation['adapterPID'] > 0 and invocation['argv'] ==
            [str(HERE / 'host-isolated-runtime.py'), 'run', '--out', str(OUT)], '공식 실행 출처 불일치')
    required = {'host-runtime-identity', 'helper-build.json', 'preservation.json', 'denied-read-sentinel',
                'negative/negative.sb', 'negative/result.json', 'negative/stdout.log', 'negative/stderr.log'}
    for index, build in enumerate(('246', '247', '246'), 1):
        required.update(f'generation-{index}-{build}/{name}' for name in ('encoder.sb', 'stdout.log', 'stderr.log'))
    evidence = receipt['evidenceHashes']
    actual = {str(item.relative_to(path.parent)) for item in path.parent.rglob('*')
              if item.is_file() and 'module-cache' not in item.parts and item != path}
    optional = {f'generation-{index}-{build}/host.log' for index, build in enumerate(('246', '247', '246'), 1)}
    require(required <= set(evidence) and set(evidence) == actual and set(evidence) <= required | optional,
            '필수 폐쇄 실행 근거 집합 불일치')
    require(invocation.get('outputParentIdentity') == BOUNDARY.parent_identity, '고정 부모 fd 출처 불일치')
    helper = path.parent / 'host-runtime-identity'
    build = json.loads(files.file_bytes(path.parent / 'helper-build.json'))
    require(receipt['helperSHA256'] == sha(helper) == build['helperSHA256'] and build['exitCode'] == 0
            and build['sourceSHA256'] == current['sourceHashes']['Scripts/host-runtime-identity.swift']
            and build['argv'] == ['/usr/bin/xcrun', 'swiftc', str(HERE / 'host-runtime-identity.swift'),
                                 '-module-cache-path', str(path.parent / 'module-cache'), '-o', str(helper)],
            'helper 실제 파일/빌드/소스 불일치')
    preserved = json.loads(files.file_bytes(path.parent / 'preservation.json'))
    require(preserved['before'] == preserved['after'] and preserved['sourcesBefore'] == preserved['sourcesAfter']
            and preserved['before']['application'] == '/Applications/CCR Sill.app'
            and preserved['before']['inventorySHA256'] == files.OLD.inventory_digest, '보존 근거 불일치')
    for build, artifact in ARTIFACTS.items():
        source = preserved['sourcesBefore'][build]
        require(source['CDHash'] == artifact.cdhash and source['mainSHA256'] == artifact.main_sha
                and source['inventorySHA256'] == artifact.inventory_digest
                and source['sourceCommit'] == artifact.commit and source['sourceTree'] == artifact.tree,
                '원본 보존 identity 불일치')
    negative = json.loads(files.file_bytes(path.parent / 'negative/result.json'))
    validate_negative(negative)
    negative_profile = path.parent / 'negative/negative.sb'
    require(receipt['sandboxNegativeChecks'] == negative | {'profile': str(negative_profile),
            'profileSHA256': sha(negative_profile)} and negative_profile.read_text() ==
            sandbox_profile(helper, helper, negative_profile.parent)
            and json.loads(files.file_bytes(path.parent / 'negative/stdout.log')) == negative,
            '부정 결과/프로파일 출처 불일치')
    for name, pin in receipt['invocation']['sourceHashes'].items():
        require(sha(HERE.parent / name) == pin, 'adapter 소스 변경')
    require(receipt['invocation']['toolSHA256'] == sha(HERE / 'host-isolated-runtime.py'), 'adapter SHA 불일치')
    for name, pin in receipt['evidenceHashes'].items():
        relative = Path(name)
        require(not relative.is_absolute() and '..' not in relative.parts, '근거 경로 이탈')
        require(sha(path.parent / relative) == pin, '실행 근거 해시 불일치')
    generations = receipt['generations']
    require([row['build'] for row in generations] == ['246', '247', '246'], '3세대 순서 불일치')
    require(len({row['pid'] for row in generations}) == 3 and len({row['generationID'] for row in generations}) == 3,
            '새 PID/generation이 필요합니다.')
    require([row['termination'] for row in generations] ==
            ['transition-to-247', 'injected-probe-failure', 'encoder-selftest-complete'], '실패/복구 lifecycle 불일치')
    for index, row in enumerate(generations, 1):
        guard()
        require(Path(row['sandboxProfile']).parent == path.parent / f"generation-{index}-{row['build']}",
                '세대 출력 경로 불일치')
        artifact = ARTIFACTS[row['build']]
        require(row['signature'] == dict(CDHash=artifact.cdhash, identifier=files.IDENTIFIER,
                                        team=files.TEAM, dynamicValidityVerified=True), '실제 프로세스 서명 불일치')
        require(row['executable'] == str(APPS[row['build']] / files.MAIN)
                and row['parentPID'] == receipt['invocation']['adapterPID'] and row['pid'] > 0
                and row['pidAbsentAfterWait'] is True and row['startSeconds'] > 0
                and row['readiness']['hardwareProbeReady'] is True and row['readiness']['livePIDVerified'] is True,
                'owned PID/readiness 미수용')
        profile = Path(row['sandboxProfile'])
        require(row['argv'] == ['/usr/bin/sandbox-exec', '-f', str(profile), row['executable'],
                                '--encoder-selftest', '-SillLogFile', str(profile.parent / 'host.log')],
                '정확한 selftest argv가 아닙니다.')
        require(profile.parent.parent == path.parent and sha(profile) == row['sandboxProfileSHA256']
                and profile.read_text() == sandbox_profile(Path(row['executable']), APPS[row['build']], profile.parent),
                '프로파일 불일치')
        parsed = parse_encoder((profile.parent / 'stdout.log').read_text(), complete=row is generations[-1])
        require(parsed['hardwareProbeReady'], '실제 probe 출력이 없습니다.')
    require(generations[0]['finishedAtUTC'] <= generations[1]['startedAtUTC']
            and generations[1]['finishedAtUTC'] <= generations[2]['startedAtUTC'], '프로세스 세대가 겹칩니다.')
    require(generations[-1]['exitCode'] == 0 and all(row['exitCode'] in {-signal.SIGTERM, 0} for row in generations[:2]),
            '프로세스 종료 상태 불일치')
    require(all(receipt['sandboxNegativeChecks'][key] is True for key in
                ('outsideWriteDenied', 'outsideReadDenied', 'loopbackTCPDenied', 'otherExecDenied')), '격리 부정 검사 누락')
    guard()
    return dict(schema=SCHEMA, scope='encoder-selftest', state='verified', processRecoveryVerified=True,
                receipt=str(path), receiptSHA256=sha(path), **{name: False for name in FALSE_FLAGS})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('run').add_argument('--out', type=Path, required=True)
    sub.add_parser('check').add_argument('--receipt', type=Path, required=True)
    args = parser.parse_args()
    try:
        result = run(args.out) if args.action == 'run' else check(args.receipt)
        print(json.dumps(result, sort_keys=True))
    except (Rejected, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(json.dumps(dict(schema=SCHEMA, state='refused', reason=str(error))), file=sys.stderr)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main())
