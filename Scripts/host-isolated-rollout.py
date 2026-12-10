#!/usr/bin/env python3
"""고정 Host247/246 복사본의 파일 전환만 검증한다. 앱을 실행하지 않는다."""

import argparse
from dataclasses import dataclass
from datetime import datetime, timezone
from enum import Enum
import hashlib
import json
import os
from pathlib import Path
import plistlib
import stat
import subprocess
import sys


MAIN = 'Contents/MacOS/Sill'
IDENTIFIER = 'com.ambrion.sillcanvas.mac'
TEAM = 'ZPTXHJ866D'
RECEIPT_SHA = '00cfb2a388da939db34756a0b4ba1fc1fb2d708378d803a7f83ecc601471553f'
REVIEW_SHA = '822272cbf3d06e8e96f0cc091b3882c5c7cd9ce55ef629f12c2bdc6bcf450973'
INVENTORY_SHA = '34e34495cdf366bfdd6ad3862133a075f9928770d73df5ee8dafda949b914b84'
ROLLBACK_RECEIPT_SHA = '6e59d322104188c9104a24cfa89a2c2d81153a81831d7a862b2160947fa39e3c'
ARCHIVE_SHA = 'dab9ecd97050c5b2cb63ec5c8935514e37d059caca60d14d22691be08fb8c4df'


class Rejected(RuntimeError):
    pass


class InjectedFailure(RuntimeError):
    pass


def require(condition, message):
    if not condition:
        raise Rejected(message)


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def canonical(path, *, missing=False):
    path = Path(path)
    require(path.is_absolute() and '..' not in path.parts, '절대 정규 경로가 필요합니다.')
    parent = path.parent if missing else path
    require(parent.resolve(strict=True) == parent, 'symlink 경로를 거부합니다.')
    for item in [parent, *parent.parents]:
        require(not stat.S_ISLNK(item.lstat().st_mode), 'symlink 부모를 거부합니다.')
    if missing:
        require(not os.path.lexists(path), '기존 출력은 덮어쓰지 않습니다.')
    return path


def file_bytes(path):
    canonical(path)
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(fd, 'rb') as stream:
        before = os.fstat(stream.fileno())
        require(stat.S_ISREG(before.st_mode) and before.st_nlink == 1, '일반 단일 링크 파일만 읽습니다.')
        data = stream.read()
        require(stamp(before) == stamp(os.fstat(stream.fileno())), '읽는 중 파일이 변경됐습니다.')
        require(stamp(before) == stamp(path.lstat()), '읽는 중 파일이 교체됐습니다.')
    return data


def sha(path):
    return hashlib.sha256(file_bytes(path)).hexdigest()


def stamp(value):
    return [value.st_dev, value.st_ino, value.st_uid, value.st_gid,
            value.st_mode, value.st_size, value.st_mtime_ns, value.st_ctime_ns]


def inventory(root):
    canonical(root)
    require(root.is_dir(), '번들 디렉터리가 필요합니다.')
    rows, identities = {}, {'.': stamp(root.lstat())}
    for item in sorted(root.rglob('*')):
        info = item.lstat()
        require(stat.S_ISDIR(info.st_mode) or stat.S_ISREG(info.st_mode), '번들 내부 링크·특수 파일을 거부합니다.')
        name = str(item.relative_to(root))
        rows[name] = dict(mode=info.st_mode, size=info.st_size if item.is_file() else None,
                          link=None, sha256=sha(item) if item.is_file() else None)
        identities[name] = stamp(info)
    return rows, identities


def load_pinned(path, expected):
    data = file_bytes(path)
    require(hashlib.sha256(data).hexdigest() == expected, '영수증 또는 inventory 해시가 다릅니다.')
    return json.loads(data)


@dataclass(frozen=True)
class Artifact:
    build: str
    commit: str
    tree: str
    main_sha: str
    cdhash: str
    inventory_digest: str


NEW = Artifact('247', '18a607788de08d6195e094cbfc72e576fafb2143',
               'cd715247815b07b2484b39304792b60fcbf658b5',
               '0d38d80ea93713b1b3d40fb92a6399521f7efe4e966abf55e230d8097cc4d578',
               '55723468c8cdd6ecdccdd28da528f8817a8f7da6',
               '8d32b0c6efed85d1247c998dd4a37dbfd5102a4586c5d022e07d66dac35631fb')
OLD = Artifact('246', 'b5bb9dd5ceeec403d7140d47dded4016401dcf3c',
               '758c5dbe9b107af14f63deb0afc5bcf5d0b65803',
               '92df18784bca426db15c5c359e5945971caa39114376ae6fa9a0dd03bb4e3a7e',
               'b99642014f0f36e2765cbd0be48d553924c70399',
               '75835ca1b37fb5128080144e0301946aaec835e3a72f9c02cd1af08254ba5df7')


def validate_candidate(record):
    require(record['schema'] == 'ccr.owner-host-candidate.v1', '후보 영수증 형식이 다릅니다.')
    require((record['build'], record['commit'], record['tree'], record['mainSHA256']) ==
            (NEW.build, NEW.commit, NEW.tree, NEW.main_sha), '고정 PR119 후보와 다릅니다.')
    require(record['signature']['CDHash'] == NEW.cdhash, '이전 동명247 후보를 거부합니다.')
    require(record['signature']['identifier'] == IDENTIFIER and record['signature']['team'] == TEAM,
            '서명 식별자가 다릅니다.')
    require(record['strictDeepSignatureVerified'] is True and record['installed'] is False
            and record['launched'] is False, '후보 준비 경계가 다릅니다.')


@dataclass(frozen=True)
class Inputs:
    artifact: Path
    rollback_artifact: Path
    receipt: Path
    package_inventory: Path
    review: Path
    rollback_receipt: Path
    rollback_archive: Path
    sandbox: Path
    out: Path

    def validate(self):
        for path in (self.artifact, self.rollback_artifact, self.receipt, self.package_inventory,
                     self.review, self.rollback_receipt, self.rollback_archive):
            canonical(path)
            require(not any(part in {'Applications', 'Library', 'System', 'usr', 'bin', 'sbin'}
                            for part in path.parts), '운영 경로를 입력으로 쓰지 않습니다.')
        require(self.artifact.parent != self.rollback_artifact.parent, '서로 다른 원본 번들이 필요합니다.')
        for path in (self.receipt, self.package_inventory, self.review, self.rollback_receipt, self.rollback_archive):
            require(path.parent == self.artifact.parent, '원본 package의 자료만 받습니다.')
        record = load_pinned(self.receipt, RECEIPT_SHA)
        validate_candidate(record)
        require(record['candidate'] == str(self.artifact), '영수증의 후보 경로와 다릅니다.')
        reviewed = load_pinned(self.review, REVIEW_SHA)
        require(reviewed['verdict'] == 'CLEAR' and reviewed['source']['commit'] == NEW.commit
                and reviewed['source']['tree'] == NEW.tree, '독립 package 검수의 출처가 다릅니다.')
        expected = load_pinned(self.package_inventory, INVENTORY_SHA)
        require(digest(expected) == NEW.inventory_digest, '전체 후보 inventory가 다릅니다.')
        rollback = load_pinned(self.rollback_receipt, ROLLBACK_RECEIPT_SHA)
        require(rollback['rollback'] == str(self.rollback_artifact)
                and rollback['rollbackInventorySHA256'] == OLD.inventory_digest
                and rollback['rollbackSignature']['CDHash'] == OLD.cdhash,
                '원복 영수증의 identity가 다릅니다.')
        require(sha(self.rollback_archive) == ARCHIVE_SHA, '원복 압축본이 변경됐습니다.')
        self.validate_output()
        return record, expected

    def validate_output(self):
        canonical(self.out, missing=True)
        require(self.out == self.artifact.parent / 'isolated-rollout', '출력은 package의 새 isolated-rollout만 허용합니다.')
        require(self.sandbox.parent == self.out and self.sandbox.name not in {'', '.', '..'}
                and self.sandbox.suffix != '.app', 'sandbox는 출력 안의 새 하위 디렉터리 하나여야 합니다.')
        require(not any(part.endswith('.app') for part in self.out.parts), '앱 내부에 쓰지 않습니다.')
        require(self.out.parent.stat().st_uid == os.geteuid()
                and not self.out.parent.stat().st_mode & 0o022, '출력 부모의 소유권 또는 쓰기 권한이 다릅니다.')
        require(self.out.parent.stat().st_dev != Path('/').stat().st_dev, '외장 scratch가 필요합니다.')


class Workspace:
    def __init__(self, inputs):
        inputs.validate_output()
        self.out, self.root = inputs.out, inputs.sandbox
        self.sources = {inputs.artifact, inputs.rollback_artifact}
        self.ancestors = {path: (path.stat().st_dev, path.stat().st_ino, path.stat().st_uid,
                                 path.stat().st_mode) for path in [self.out.parent, *self.out.parent.parents]}
        self.out_fd = self.root_fd = self.events_fd = None
        parent_fd = os.open(self.out.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            os.mkdir(self.out.name, mode=0o700, dir_fd=parent_fd)
            self.out_fd = os.open(self.out.name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent_fd)
            os.mkdir(self.root.name, mode=0o700, dir_fd=self.out_fd)
            self.root_fd = os.open(self.root.name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=self.out_fd)
            self.check()
            self.events_fd = os.open('events.jsonl', os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                                     0o600, dir_fd=self.out_fd)
            self.command_index = 0
        except BaseException:
            self.close()
            raise
        finally:
            os.close(parent_fd)

    def check(self):
        for path, identity in self.ancestors.items():
            current = path.lstat()
            require((current.st_dev, current.st_ino, current.st_uid, current.st_mode) == identity,
                    'sandbox 부모가 교체됐습니다.')
        for path, fd in [(self.out, self.out_fd), (self.root, self.root_fd)]:
            canonical(path)
            actual, held = path.lstat(), os.fstat(fd)
            require((actual.st_dev, actual.st_ino) == (held.st_dev, held.st_ino)
                    and actual.st_uid == os.geteuid() and stat.S_IMODE(actual.st_mode) == 0o700,
                    '새 디렉터리의 정체성·소유권·권한이 다릅니다.')
        require(self.root.parent == self.out and self.root.stat().st_dev == self.out.stat().st_dev,
                'sandbox 경계가 다릅니다.')

    def write(self, name, value):
        self.check()
        require(Path(name).name == name, '출력 파일명만 허용합니다.')
        data = json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2).encode() + b'\n'
        fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=self.out_fd)
        with os.fdopen(fd, 'wb') as output:
            output.write(data)
            output.flush()
            os.fsync(output.fileno())

    def event(self, name, **values):
        self.check()
        row = dict(atUTC=datetime.now(timezone.utc).isoformat(), event=name, **values)
        data = json.dumps(row, ensure_ascii=False, sort_keys=True).encode() + b'\n'
        require(os.write(self.events_fd, data) == len(data), '이벤트 기록이 불완전합니다.')
        os.fsync(self.events_fd)

    def command(self, args):
        self.check()
        prefixes = [['/usr/bin/codesign', '--verify', '--deep', '--strict', '--verbose=2'],
                    ['/usr/bin/codesign', '--display', '--verbose=4'],
                    ['/usr/bin/codesign', '--display', '-r-'],
                    ['/usr/bin/codesign', '--display', '--entitlements', ':-']]
        allowed = any(args[:-1] == prefix for prefix in prefixes)
        if args[:4] == ['/usr/bin/ditto', '--rsrc', '--extattr', '--acl'] and len(args) == 6:
            allowed = Path(args[4]) in self.sources and Path(args[5]) in {
                self.root / 'active.app', self.root / 'candidate247.app'}
            canonical(Path(args[5]), missing=True)
        elif allowed:
            path = canonical(Path(args[-1]))
            allowed = path in self.sources or path in {
                self.root / name for name in ('active.app', 'candidate247.app', 'rollback246.app')}
        require(allowed, 'ditto와 읽기 전용 codesign만 허용합니다.')
        result = subprocess.run(args, capture_output=True, check=False)
        self.command_index += 1
        self.write(f'command-{self.command_index:03}.json', dict(argv=args, exitCode=result.returncode,
                    stdout=result.stdout.decode(errors='replace'), stderr=result.stderr.decode(errors='replace')))
        require(result.returncode == 0, '외부 읽기/복사 명령이 실패했습니다.')
        return result

    def copy(self, source, name):
        self.check()
        destination = self.root / name
        canonical(destination, missing=True)
        self.command(['/usr/bin/ditto', '--rsrc', '--extattr', '--acl', str(source), str(destination)])
        self.check()
        canonical(destination)
        self.event('copy_created', source=str(source), destination=name)

    def rename(self, source, destination):
        self.check()
        require((source, destination) in {('active.app', 'rollback246.app'), ('candidate247.app', 'active.app'),
                                        ('active.app', 'candidate247.app'), ('rollback246.app', 'active.app')},
                '고정 두 번들의 전환·원복만 허용합니다.')
        canonical(self.root / source)
        require((self.root / source).is_dir(), '번들 슬롯이 아닙니다.')
        canonical(self.root / destination, missing=True)
        os.rename(source, destination, src_dir_fd=self.root_fd, dst_dir_fd=self.root_fd)
        os.fsync(self.root_fd)
        self.check()

    def close(self):
        for fd in (self.events_fd, self.root_fd, self.out_fd):
            if fd is not None:
                os.close(fd)


def inspect_bundle(path, artifact, workspace):
    rows, identities = inventory(path)
    require(digest(rows) == artifact.inventory_digest, '번들 전체 inventory가 고정 artifact와 다릅니다.')
    require(rows[MAIN]['sha256'] == artifact.main_sha, 'main SHA가 다릅니다.')
    info = plistlib.loads(file_bytes(path / 'Contents/Info.plist'))
    require((info['CFBundleVersion'], info['BTSourceCommit'], info['BTSourceTree'], info['CFBundleIdentifier']) ==
            (artifact.build, artifact.commit, artifact.tree, IDENTIFIER), '번들 source identity가 다릅니다.')
    workspace.command(['/usr/bin/codesign', '--verify', '--deep', '--strict', '--verbose=2', str(path)])
    shown = workspace.command(['/usr/bin/codesign', '--display', '--verbose=4', str(path)])
    fields = dict(line.split('=', 1) for line in shown.stderr.decode().splitlines() if '=' in line)
    require((fields.get('Identifier'), fields.get('TeamIdentifier'), fields.get('CDHash')) ==
            (IDENTIFIER, TEAM, artifact.cdhash), '실제 서명 식별자가 다릅니다.')
    requirement = workspace.command(['/usr/bin/codesign', '--display', '-r-', str(path)])
    rights = workspace.command(['/usr/bin/codesign', '--display', '--entitlements', ':-', str(path)])
    require(plistlib.loads(rights.stdout) == {'com.apple.security.get-task-allow': True}, 'entitlement가 다릅니다.')
    after, after_identities = inventory(path)
    require(rows == after and identities == after_identities, '서명 검사 중 번들이 변경됐습니다.')
    workspace.write(f'readback-{workspace.command_index:03}.json', dict(path=str(path), build=artifact.build,
                    commit=artifact.commit, tree=artifact.tree, inventory=rows, fileIdentities=identities,
                    inventorySHA256=digest(rows), mainSHA256=artifact.main_sha, CDHash=artifact.cdhash,
                    designatedRequirement=requirement.stdout.decode(errors='replace') + requirement.stderr.decode(errors='replace'),
                    strictDeepSignatureVerified=True))
    return rows, identities


class Phase(Enum):
    OLD_READY = 'old-ready'
    OLD_MOVED = 'old-moved'
    NEW_INSTALLED = 'new-installed'


class Transaction:
    ACTIVE = 'active.app'
    CANDIDATE = 'candidate247.app'
    BACKUP = 'rollback246.app'

    def __init__(self, workspace, inspect=inspect_bundle):
        self.workspace, self.inspect = workspace, inspect
        self.phase = Phase.OLD_READY
        self.inodes = {}
        for name, artifact in [(self.ACTIVE, OLD), (self.CANDIDATE, NEW)]:
            self.verify(name, artifact)
            value = (workspace.root / name).stat()
            self.inodes[artifact.build] = (value.st_dev, value.st_ino)

    def verify(self, name, artifact):
        path = self.workspace.root / name
        result = self.inspect(path, artifact, self.workspace)
        if artifact.build in self.inodes:
            value = path.stat()
            require((value.st_dev, value.st_ino) == self.inodes[artifact.build], '복사본 inode가 교체됐습니다.')
        return result

    def observed_phase(self):
        slots = {}
        for name in (self.ACTIVE, self.CANDIDATE, self.BACKUP):
            path = self.workspace.root / name
            if os.path.lexists(path):
                canonical(path)
                value = path.stat()
                require(path.is_dir(), '슬롯이 디렉터리가 아닙니다.')
                slots[name] = (value.st_dev, value.st_ino)
        old, new = self.inodes[OLD.build], self.inodes[NEW.build]
        layouts = [(Phase.OLD_READY, {self.ACTIVE: old, self.CANDIDATE: new}),
                   (Phase.OLD_MOVED, {self.BACKUP: old, self.CANDIDATE: new}),
                   (Phase.NEW_INSTALLED, {self.BACKUP: old, self.ACTIVE: new})]
        for phase, layout in layouts:
            if slots == layout:
                return phase
        raise Rejected('슬롯의 파일 identity가 바뀌어 자동 원복할 수 없습니다.')

    def recover(self):
        self.phase = self.observed_phase()
        if self.phase != Phase.OLD_READY:
            self.verify(self.BACKUP, OLD)
        if self.phase == Phase.NEW_INSTALLED:
            self.workspace.rename(self.ACTIVE, self.CANDIDATE)
            self.phase = Phase.OLD_MOVED
        if self.phase == Phase.OLD_MOVED:
            self.workspace.rename(self.BACKUP, self.ACTIVE)
            self.phase = Phase.OLD_READY
        self.workspace.event('old_restored', phase=self.phase.value)
        self.verify(self.ACTIVE, OLD)
        self.verify(self.CANDIDATE, NEW)
        require(not os.path.lexists(self.workspace.root / self.BACKUP), '백업 슬롯이 남았습니다.')
        self.workspace.event('rollback_readback', phase=self.phase.value, candidatePreserved=True)

    def exercise(self, failure=None):
        require(self.phase == Phase.OLD_READY, '246 복구 상태에서만 시작합니다.')
        require(failure in {None, Phase.OLD_MOVED, Phase.NEW_INSTALLED}, '지원하지 않는 실패 지점입니다.')
        injected = False
        self.workspace.event('transaction_started', injection=failure.value if failure else None)
        try:
            self.verify(self.ACTIVE, OLD)
            self.verify(self.CANDIDATE, NEW)
            self.workspace.rename(self.ACTIVE, self.BACKUP)
            self.phase = Phase.OLD_MOVED
            self.workspace.event('old_moved', phase=self.phase.value)
            if failure == self.phase:
                raise InjectedFailure(self.phase.value)
            self.workspace.rename(self.CANDIDATE, self.ACTIVE)
            self.phase = Phase.NEW_INSTALLED
            self.workspace.event('new_installed', phase=self.phase.value)
            if failure == self.phase:
                raise InjectedFailure(self.phase.value)
            self.verify(self.ACTIVE, NEW)
            self.workspace.event('new_readback', phase=self.phase.value)
        except InjectedFailure as error:
            injected = True
            self.workspace.event('failure_injected', phase=str(error))
        finally:
            self.recover()
        require(injected == (failure is not None), '실패 주입이 관측되지 않았습니다.')
        return dict(injection=failure.value if failure else None, injected=injected,
                    restored246=True, candidate247Preserved=True)


def run(inputs):
    receipt, expected = inputs.validate()
    before = {str(path): inventory(path) for path in (inputs.artifact, inputs.rollback_artifact)}
    require(before[str(inputs.artifact)][0] == expected, '원본 후보 inventory가 다릅니다.')
    workspace = Workspace(inputs)
    result = dict(schema='ccr.host-isolated-file-rollout.v1', fileTransactionAccepted=False,
                  sourceCommit=NEW.commit, sourceTree=NEW.tree, sourceReceiptSHA256=RECEIPT_SHA,
                  packageReviewSHA256=REVIEW_SHA, toolSHA256=sha(Path(__file__).resolve()),
                  onboarding=False, testAccepted=False, productionEligible=False, runtimeAccepted=False,
                  corePolicyAccepted=False, physicalAccepted=False,
                  effects=dict(installedAppWrites=0, appLaunches=0, processStops=0, coreRequests=0,
                               networkRequests=0, audioOperations=0, keyOrPermissionChanges=0,
                               globalRegistryWrites=0), cases=[])
    try:
        workspace.write('source-before.json', {path: dict(inventory=rows, fileIdentities=identities)
                                               for path, (rows, identities) in before.items()})
        new_rows, _ = inspect_bundle(inputs.artifact, NEW, workspace)
        inspect_bundle(inputs.rollback_artifact, OLD, workspace)
        require(new_rows == expected and receipt['signature']['CDHash'] == NEW.cdhash, '원본 대조가 다릅니다.')
        workspace.copy(inputs.rollback_artifact, Transaction.ACTIVE)
        workspace.copy(inputs.artifact, Transaction.CANDIDATE)
        transaction = Transaction(workspace)
        for injection in (None, Phase.OLD_MOVED, Phase.NEW_INSTALLED):
            result['cases'].append(transaction.exercise(injection))
        result['fileTransactionAccepted'] = True
    except BaseException as error:
        result['failureType'] = type(error).__name__
        result['failure'] = str(error)
        raise
    finally:
        try:
            after = {str(path): inventory(path) for path in (inputs.artifact, inputs.rollback_artifact)}
            result['sourceImmutable'] = after == before
            result['inputEvidenceImmutable'] = all(sha(path) == pin for path, pin in (
                (inputs.receipt, RECEIPT_SHA), (inputs.package_inventory, INVENTORY_SHA),
                (inputs.review, REVIEW_SHA), (inputs.rollback_receipt, ROLLBACK_RECEIPT_SHA),
                (inputs.rollback_archive, ARCHIVE_SHA)))
            result['fileTransactionAccepted'] &= result['sourceImmutable'] and result['inputEvidenceImmutable']
            workspace.write('source-after.json', {path: dict(inventory=rows, fileIdentities=identities)
                                                 for path, (rows, identities) in after.items()})
            workspace.write('result.json', result)
            workspace.event('probe_finished', fileTransactionAccepted=result['fileTransactionAccepted'])
            require(result['sourceImmutable'] and result['inputEvidenceImmutable'], '원본 불변 검사가 실패했습니다.')
        finally:
            workspace.close()
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in Inputs.__dataclass_fields__:
        parser.add_argument('--' + name.replace('_', '-'), type=Path, required=True)
    arguments = parser.parse_args()
    try:
        result = run(Inputs(**vars(arguments)))
    except (Rejected, OSError, ValueError, KeyError) as error:
        print(f'격리 검사 실패: {error}', file=sys.stderr)
        return 1
    print(json.dumps({key: result[key] for key in ('fileTransactionAccepted', 'sourceImmutable',
          'runtimeAccepted', 'testAccepted', 'productionEligible')}, ensure_ascii=False))
    return 0


if __name__ == '__main__':
    sys.exit(main())
