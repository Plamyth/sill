#!/usr/bin/env python3
"""Host256 후보와 정확255 원복의 전환 준비. 미확정 핀은 held이다.

255 지원 f892606d의 보호 상태기계를 재사용한다. 실제 실행 권한을 발행하지 않는다.
제품·서명 핀과 현 구간은 Root가 별도 검수 후 확정하며 옛 slot/journal은 재사용하지 않는다.
"""
from pathlib import Path
import argparse
from contextlib import contextmanager
import fcntl
import datetime as dt
import hashlib
import json
import os
import plistlib
import re
import signal
import stat
import subprocess
import sys
import time

APP = Path('/Applications/CCR Sill.app')
MAIN = 'Contents/MacOS/Sill'
HELPER = 'Contents/Helpers/ProviderPeerVerifier'
NODE = 'Contents/Resources/LocalAudioRelay/runtime/node/bin/node'
CORE = Path('/Users/ambrion/Documents/CARGO24_지식볼트/.obsidian/plugins/codex-control-room')
OBSIDIAN = '/Applications/Obsidian.app/Contents/MacOS/Obsidian'
EVIDENCE = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213/premove-readback/hidden-window-diagnosis/final256')
CANDIDATE = EVIDENCE / 'candidate256.app'
ROLLBACK = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213/premove-readback/final255/candidate255.app')
OUTPUT = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host256-development-cutover-20261213')
UPDATES = Path('/Users/ambrion/Library/Application Support/CCR Sill Updates')
APP_LOCK = UPDATES / 'ccr-sill-app-cutover.lock'
INTENT_FILE = Path('/Users/ambrion/Library/Application Support/CodexControlRoom/audio-forwarding/intent.json')
MEDIA_SHUTDOWN = 'authorized-exact-host-shutdown'
PRESERVATION_AREAS = ('focus', 'remote', 'voice', 'pairing')
PRODUCT_REPO = Path('/Users/ambrion/.codex/worktrees/host-confirmed-minimized-selection-20261213/sill')
SUPPORT_REPO = Path('/Users/ambrion/.codex/worktrees/host256-development-cutover-20261213/sill')
SUPPORT_BRANCH = 'codex/host256-development-cutover-20261213'
PRODUCT_COMMIT = '5d1595d667e341679126ddc686750e3c1e33b438'
PRODUCT_TREE = '0fcf69e04e9203450651095c3a354ff3f8bbddf4'
TEAM = 'ZPTXHJ866D'
BUNDLE = 'com.ambrion.sillcanvas.mac'
CANDIDATE_PINS = {'mainSHA256': '5dbb6c1d382a3ee142b0eecf8b0d092e7f4dd77d67dee2ddb7a208fedb7a4d63', 'mainCDHash': '19321f6e63239cd3179ce96f21ce2764c508b707', 'helperSHA256': '1438149a8959b375ee28b3599e88f5ec619a3bbf2131588b2d75835d8fdc7e38', 'helperCDHash': '267031d70be5079a06fd2aa59d7a805f6530e909'}
OLD_CDHASH = '783b93ae216f857cb53937f4e653ca469bb1bdd9'
OLD_CORE_VERIFIER = 'd8ed179278f25a19575fbed72464a81b86c33cf7d1be1bea32ec1ff2408fea99'
OLD_INVENTORY = '73bd251ba8115fdbc175df0c0137dd53a76ea29981f05b17f60f34a74338349f'
CANDIDATE_INVENTORY = '0eb41cea61474fae9cbe65b3ce87b5e08eab16eecb761bdbcfd3d8157a722695'
EVIDENCE_PINS = {'candidate256.json': '6c08d20669604ff4df14afe45d050e9ded1cb3035b27dc1c0f561e2cb507296b', 'candidate256-inventory.json': '6752fb2c3717bf836632371ceae1277c081f9e4926d52364d178edc317a2c5ed', 'rollback255-readback.json': 'b0fba5aecb18aadf14913ad6d430d011c103f411de1fd694399812df2b94240a', 'rollback255-inventory.json': '5b19cb07c798f47959bd14960df5533aa21f97e7964b2488817b01a561330457'}
PREFERENCE_KEYS = ('remoteAccess', 'remotePort', 'internetAccess', 'virtualDisplay',
                   'directWireless', 'remoteDevicesSeen', 'CCRHostAudioPrivacyJournal.v2',
                   'CCRHostSentryLatch.v1', 'CCRHostAudioPrivacyJournal.localReturnRecovery.v1')


class Held(RuntimeError):
    def __init__(self, code, details=None):
        super().__init__(code)
        self.details = details


def need(condition, code):
    if not condition:
        raise Held(code)


def utcnow():
    return dt.datetime.now(dt.timezone.utc)


def timestamp(value):
    need(isinstance(value, str), 'timestamp-missing')
    result = dt.datetime.fromisoformat(value)
    need(result.tzinfo is not None, 'timestamp-timezone-required')
    return result


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':'),
                                    allow_nan=False).encode()).hexdigest()


def sha(path):
    h = hashlib.sha256()
    with Path(path).open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest()


def unique(pairs):
    value = {}
    for key, item in pairs:
        need(key not in value, 'duplicate-json-key')
        value[key] = item
    return value


def parse(raw):
    return json.loads(raw, object_pairs_hook=unique,
                      parse_constant=lambda _: need(False, 'nonfinite-json'))


def regular(path):
    path = Path(path)
    need(path.is_absolute() and path.resolve() == path and path.is_file(), 'evidence-path-invalid')
    return path


def read_ref(ref):
    need(isinstance(ref, dict) and set(ref) == {'path', 'sha256'}, 'evidence-reference-invalid')
    path = regular(ref['path'])
    data = path.read_bytes()
    need(hashlib.sha256(data).hexdigest() == ref['sha256'], 'evidence-hash-mismatch')
    return parse(data)


def nonempty_text(value):
    return isinstance(value, str) and bool(value.strip())


def hash_text(value, length=64):
    return isinstance(value, str) and re.fullmatch('[0-9a-f]{%d}' % length, value) is not None


def require_exact_configuration():
    fields = {
        'PRODUCT_REPO': isinstance(PRODUCT_REPO, Path) and PRODUCT_REPO.is_absolute(),
        'PRODUCT_COMMIT': hash_text(PRODUCT_COMMIT, 40),
        'PRODUCT_TREE': hash_text(PRODUCT_TREE, 40),
        'EVIDENCE': isinstance(EVIDENCE, Path) and EVIDENCE.is_absolute(),
        'CANDIDATE': isinstance(CANDIDATE, Path) and CANDIDATE.is_absolute(),
        'CANDIDATE_INVENTORY': hash_text(CANDIDATE_INVENTORY),
        'OLD_CORE_VERIFIER': hash_text(OLD_CORE_VERIFIER),
    }
    for key, size in (('mainSHA256', 64), ('mainCDHash', 40),
                      ('helperSHA256', 64), ('helperCDHash', 40)):
        fields['CANDIDATE_PINS.' + key] = hash_text(CANDIDATE_PINS.get(key), size)
    for name in ('candidate256.json', 'candidate256-inventory.json',
                 'rollback255-readback.json', 'rollback255-inventory.json'):
        fields['EVIDENCE_PINS.' + name] = hash_text(EVIDENCE_PINS.get(name))
    missing = [name for name, valid in fields.items() if not valid]
    if missing:
        raise Held('exact256-configuration-incomplete', dict(missingPins=missing))
    need(PRODUCT_COMMIT != 'ca08da67748e89a72227176a3979705e64e56528' and
         CANDIDATE_PINS['mainCDHash'] != OLD_CDHASH and CANDIDATE != ROLLBACK,
         'candidate256-is-rollback255')


def fresh(proof, slot, now):
    for key in ('slotID', 'startsAt', 'expiresAt'):
        need(proof.get(key) == slot[key], 'proof-slot-mismatch')
    observed = timestamp(proof.get('observedAtKST'))
    need(timestamp(slot['startsAt']) <= observed <= now and
         (now - observed).total_seconds() < 120, 'proof-stale')


def validate_slot(slot, now=None):
    require_exact_configuration()
    now = now or utcnow()
    need(slot.get('schema') == 'ccr.host256-development-slot.v1', 'new256-slot-required')
    need(isinstance(slot.get('slotID'), str) and
         re.fullmatch('host256-[A-Za-z0-9_-]{1,96}', slot['slotID']), 'slot-id-invalid')
    need(slot.get('status') == 'granted' and slot.get('scope') == 'development-inplace-test',
         'development-slot-not-granted')
    start, end = timestamp(slot.get('startsAt')), timestamp(slot.get('expiresAt'))
    need(start <= now and 90 < (end - now).total_seconds() and
         0 < (end - start).total_seconds() <= 600, 'finite-current-slot-required')
    owner_keys = ('ownerThread', 'CoreOwnerThread', 'iPadOwnerThread')
    owners = [slot.get(key) for key in owner_keys]
    need(all(nonempty_text(o) for o in owners) and len(set(owners)) == 3,
         'three-current-owners-required')
    decision = slot.get('userDecisionRef')
    need(nonempty_text(decision), 'current-user-decision-required')
    confirmations = slot.get('confirmations')
    need(isinstance(confirmations, dict), 'current-owner-confirmation-required')
    for key in owner_keys:
        confirmation = confirmations.get(key, {})
        need(isinstance(confirmation, dict), 'current-owner-confirmation-required')
        need(confirmation.get('ownerThread') == slot[key] and
             confirmation.get('slotID') == slot['slotID'] and
             confirmation.get('userDecisionRef') == decision and
             confirmation.get('confirmed') is True and nonempty_text(confirmation.get('confirmationRef')),
             'current-owner-confirmation-required')
    product, support = slot.get('productSource', {}), slot.get('supportSource', {})
    need(product.get('repo') == str(PRODUCT_REPO) and product.get('commit') == PRODUCT_COMMIT and
         product.get('tree') == PRODUCT_TREE, 'product-source-mismatch')
    need(support.get('repo') == str(SUPPORT_REPO) and support.get('branch') == SUPPORT_BRANCH and
         hash_text(support.get('commit'), 40) and hash_text(support.get('tree'), 40) and
         support['commit'] != PRODUCT_COMMIT and support.get('scriptSHA256') == sha(Path(__file__).resolve()),
         'support-source-mismatch')
    candidate = slot.get('candidate', {})
    need(candidate.get('path') == str(CANDIDATE) and
         all(candidate.get(k) == v for k, v in CANDIDATE_PINS.items()) and
         candidate.get('inventorySHA256') == CANDIDATE_INVENTORY, 'candidate-mismatch')
    for key, path in (('current255', APP), ('rollback255', ROLLBACK)):
        item = slot.get(key, {})
        need(item.get('mainCDHash') == OLD_CDHASH and item.get('inventorySHA256') == OLD_INVENTORY,
             'exact255-required')
        if key == 'rollback255':
            need(item.get('path') == str(path), 'rollback-path-mismatch')
    identity(slot['current255'], str(APP / MAIN))
    core = read_ref(slot.get('CoreReadbackReceipt'))
    need(core.get('schema') == 'ccr.core-loaded256-slot-readback.v1', 'new256-loaded-core-required')
    fresh(core, slot, now)
    need(core.get('ownerThread') == slot['CoreOwnerThread'] and
         core.get('recipientThread') == slot['ownerThread'] and nonempty_text(core.get('confirmationRef')),
         'core-owner-proof-required')
    need(core.get('enabled') is True and type(core.get('leafCount')) is int and core['leafCount'] == 1 and
         core.get('actualOfficialCLIReadOnly') is True and core.get('loadedVerifierConfirmed') is True and
         core.get('scope') == 'operating-core', 'operating-loaded-core-required')
    for proof_key, slot_key, size in (
        ('runtimeSourceFingerprint', 'CoreRuntimeSourceFingerprint', 64),
        ('mainSHA256', 'CoreMainSHA256', 64), ('verifierSHA256', 'CoreVerifierSHA256', 64),
        ('CoreCommit', 'CoreCommit', 40), ('CoreTree', 'CoreTree', 40)):
        need(hash_text(slot.get(slot_key), size) and core.get(proof_key) == slot[slot_key],
             'core-source-proof-mismatch')
    need(slot.get('CoreVerifierSHA256') != OLD_CORE_VERIFIER, 'host256-verifier-not-loaded')
    pins = {k: CANDIDATE_PINS[k] for k in ('mainCDHash', 'helperSHA256', 'helperCDHash')}
    need(core.get('activeVerifierPins') == pins and core.get('rollbackVerifierPins') ==
         dict(pins, mainCDHash=OLD_CDHASH), 'loaded-dual-verifier-proof-required')
    identity(core.get('obsidianProcess', {}), OBSIDIAN)
    identity(core.get('rendererProcess', {}))
    for key in ('productSource', 'supportSource'):
        read_ref(slot[key].get('receipt'))
    preservation = read_ref(slot.get('preservationReceipt'))
    recovery = read_ref(slot.get('recoveryReceipt'))
    for proof, schema in ((preservation, 'ccr.host256-preservation.v1'),
                          (recovery, 'ccr.host256-recovery.v1')):
        need(proof.get('schema') == schema and proof.get('ownerThread') == slot['ownerThread'],
             'preservation-or-recovery-proof-required')
        fresh(proof, slot, now)
    disposition = preservation.get('mediaDisposition', 'known-legacy')
    if disposition == 'known-legacy':
        for key in ('singleWriterConfirmed', 'mediaLeaseKnown', 'inputOwnerKnown',
                    'focusPreservationVerified', 'remotePreservationVerified',
                    'voicePreservationVerified', 'pairingPreservationVerified'):
            need(preservation.get(key) is True, 'preservation-state-unknown')
    else:
        need(disposition == MEDIA_SHUTDOWN and preservation.get('liveBindingObservation') == 'unavailable' and
             preservation.get('mediaLeaseKnown') is False, 'media-shutdown-disposition-invalid')
        need(preservation.get('singleWriterConfirmed') is True and
             type(preservation.get('inputOwnerKnown')) is bool and
             preservation.get('exactHostShutdownPlanConfirmed') is True, 'exact-host-shutdown-plan-required')
        for area in PRESERVATION_AREAS:
            need(preservation.get(area + 'PreservationPlanConfirmed') is True,
                 'preservation-plan-required')
            need(area + 'PreservationVerified' not in preservation or
                 preservation[area + 'PreservationVerified'] is False, 'future-preservation-result-forbidden')
        durable = preservation.get('durableIntent', {})
        need(isinstance(durable, dict) and durable.get('fixedpath') == str(INTENT_FILE) and
             hash_text(durable.get('sha256')) and isinstance(durable.get('desired'), dict) and
             set(durable['desired']) == {'input', 'output', 'sentry', 'localMuted'} and
             all(type(v) is bool for v in durable['desired'].values()), 'durable-intent-proof-invalid')
        baseline = preservation.get('baselineCaptured', {})
        need(isinstance(baseline, dict) and set(baseline) == {'core', 'root'}, 'baseline-evidence-required')
        for role, owner, kind in (('core', slot['CoreOwnerThread'], 'draft-voice-focus'),
                                  ('root', slot['ownerThread'], 'settings-and-intent')):
            captured = read_ref(baseline[role])
            need(isinstance(captured, dict) and captured.get('ownerThread') == owner and
                 captured.get('baselineKind') == kind and captured.get('baselineCaptured') is True and
                 hash_text(captured.get('stateDigest')), 'baseline-observation-invalid')
            fresh(captured, slot, now)
            if role == 'root':
                need(captured['stateDigest'] == preservation.get('stateDigest') and
                     captured.get('intentSHA256') == durable['sha256'], 'baseline-intent-mismatch')
    need(hash_text(preservation.get('stateDigest')), 'preservation-state-digest-required')
    need(recovery.get('independentRecoveryVerified') is True and nonempty_text(recovery.get('recoveryRef')) and
         recovery.get('rollbackArtifactVerified') is True, 'independent-recovery-required')
    return core


def identity(row, executable=None):
    need(isinstance(row, dict) and type(row.get('pid')) is int and row['pid'] > 1 and
         type(row.get('ppid')) is int and row['ppid'] >= 1 and
         isinstance(row.get('started'), str) and row['started'] and
         isinstance(row.get('executable'), str) and row['executable'].startswith('/'),
         'process-identity-required')
    need(executable is None or row['executable'] == executable, 'process-executable-mismatch')


def same_process(actual, expected):
    need(actual is not None and all(actual[k] == expected[k] for k in
         ('pid', 'started', 'executable')) and actual['ppid'] in {expected['ppid'], 1},
         'process-identity-changed')


def inventory(root):
    root = Path(root)
    need(root.is_dir() and root.resolve() == root, 'bundle-root-invalid')
    rows = {}
    for item in sorted(root.rglob('*')):
        mode = item.lstat().st_mode
        need(stat.S_ISREG(mode) or stat.S_ISDIR(mode) or stat.S_ISLNK(mode), 'bundle-special-file')
        if stat.S_ISLNK(mode):
            need(item.resolve().is_relative_to(root), 'bundle-link-escapes')
        rows[str(item.relative_to(root))] = {
            'mode': mode, 'size': item.lstat().st_size if stat.S_ISREG(mode) else None,
            'link': os.readlink(item) if stat.S_ISLNK(mode) else None,
            'sha256': sha(item) if stat.S_ISREG(mode) else None}
    return rows


def preference_hashes(raw):
    values = plistlib.loads(raw)
    result = {}
    for key in PREFERENCE_KEYS:
        value = {'present': key in values}
        if key in values:
            value['value'] = values[key]
        if key.startswith('CCRHost') and isinstance(values.get(key), bytes):
            value['value'] = parse(values[key])
            result[key] = digest(value)
        else:
            result[key] = hashlib.sha256(plistlib.dumps(value, fmt=plistlib.FMT_BINARY,
                                                       sort_keys=True)).hexdigest()
    return result


def preferences_preserved(before, after):
    return set(before) == set(after) and all(before[k] == after[k] for k in before if k != 'remoteDevicesSeen')


def inode(path):
    value = path.stat()
    return value.st_dev, value.st_ino


class Native:
    def command(self, *args, timeout=30):
        try:
            result = subprocess.run(args, capture_output=True, timeout=timeout, check=False)
        except subprocess.TimeoutExpired as error:
            raise Held('native-command-effect-unconfirmed', dict(program=args[0], timedOut=True,
                       stderrSHA256=hashlib.sha256(error.stderr or b'').hexdigest())) from None
        if result.returncode != 0:
            raise Held('native-command-failed', dict(program=args[0], exitCode=result.returncode,
                       stderrSHA256=hashlib.sha256(result.stderr).hexdigest(),
                       stdoutSHA256=hashlib.sha256(result.stdout).hexdigest()))
        return result.stdout, result.stderr

    def processes(self):
        output, _ = self.command('/bin/ps', '-ww', '-ax', '-o', 'pid=,ppid=,comm=')
        rows = []
        for line in output.decode().splitlines():
            parts = line.strip().split(None, 2)
            if len(parts) == 3:
                rows.append(dict(pid=int(parts[0]), ppid=int(parts[1]), executable=parts[2]))
        return rows

    def observe(self, pid):
        rows = [r for r in self.processes() if r['pid'] == pid]
        if not rows:
            return None
        need(len(rows) == 1, 'ambiguous-pid')
        try:
            raw, _ = self.command('/bin/ps', '-p', str(pid), '-o', 'lstart=')
        except Held as error:
            details = error.details or {}
            empty = hashlib.sha256(b'').hexdigest()
            if (str(error) == 'native-command-failed' and details.get('program') == '/bin/ps' and
                details.get('exitCode') == 1 and details.get('stderrSHA256') == empty and
                details.get('stdoutSHA256') == empty):
                need(not any(r['pid'] == pid for r in self.processes()), 'process-exit-unconfirmed')
                return None
            raise
        need(bool(raw.decode().strip()), 'process-start-identity-missing')
        return dict(rows[0], started=raw.decode().strip())

    def hosts(self):
        return [self.observe(r['pid']) for r in self.processes() if r['executable'] == str(APP / MAIN)]

    def children(self, host, allow_empty=False):
        rows = [self.observe(r['pid']) for r in self.processes() if r['ppid'] == host['pid']]
        need((allow_empty and not rows) or
             (len(rows) == 1 and rows[0] is not None and rows[0]['executable'] == str(APP / NODE)),
             'host-child-set-unknown')
        return rows

    def exact_stop(self, row):
        actual = self.observe(row['pid'])
        if actual is not None:
            same_process(actual, row)
            os.kill(row['pid'], signal.SIGTERM)
            return True
        return False

    def wait_absent(self, rows):
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            if all(self.observe(r['pid']) is None for r in rows):
                return
            time.sleep(0.2)
        raise Held('owned-process-stop-unconfirmed')

    def intent(self, expected, baseline=None):
        need(expected.get('fixedpath') == str(INTENT_FILE) and
             INTENT_FILE.parent.resolve() == INTENT_FILE.parent, 'durable-intent-path-invalid')
        fd = os.open(INTENT_FILE, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
        try:
            before = os.fstat(fd)
            need(stat.S_ISREG(before.st_mode) and before.st_uid == os.getuid() and
                 before.st_nlink == 1 and before.st_mode & 0o077 == 0 and
                 before.st_size <= 65536, 'durable-intent-file-invalid')
            raw = os.read(fd, 65537)
            after = os.fstat(fd)
            fields = ('st_dev', 'st_ino', 'st_mode', 'st_uid', 'st_nlink', 'st_size', 'st_mtime_ns', 'st_ctime_ns')
            named = INTENT_FILE.lstat()
            need(all(getattr(before, k) == getattr(after, k) for k in fields) and
                 stat.S_ISREG(named.st_mode) and
                 (named.st_dev, named.st_ino) == (before.st_dev, before.st_ino) and len(raw) == before.st_size,
                 'durable-intent-read-raced')
        finally:
            os.close(fd)
        observation = dict(sha256=hashlib.sha256(raw).hexdigest())
        try:
            if baseline is None:
                need(observation['sha256'] == expected['sha256'], 'durable-intent-changed')
            state = parse(raw)
            intent = state.get('intent') if isinstance(state, dict) else None
            need(isinstance(intent, dict), 'durable-intent-format-invalid')
            identity_keys = ('pairedDeviceId', 'intentId', 'intentRevision', 'intentGeneration')
            need(all(nonempty_text(intent.get(k)) for k in identity_keys), 'durable-intent-identity-invalid')
            desired = {key: intent.get(key + 'Desired') for key in ('input', 'output', 'sentry', 'localMuted')}
            observation.update(intentDigest=digest(intent), intentIdentityDigest=digest({k: intent[k] for k in identity_keys}),
                               desired=desired)
            if baseline is not None:
                need(observation['intentDigest'] == baseline['intentDigest'], 'durable-user-intent-changed')
            need(all(type(v) is bool for v in desired.values()) and desired == expected['desired'],
                 'durable-intent-desired-mismatch')
            devices = state.get('devices')
            owner = intent['pairedDeviceId']
            need(isinstance(devices, dict) and isinstance(devices.get(owner), dict), 'durable-devices-invalid')
            peer = devices[owner]
            revision = peer.get('bindingRevision')
            transport = peer.get('transportId')
            need('transportId' in peer and isinstance(revision, str) and re.fullmatch(r'0|[1-9][0-9]{0,19}', revision) and
                 int(revision) <= 2**64 - 1 and (transport is None or isinstance(transport, str) and
                 re.fullmatch(r'[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}', transport)),
                 'durable-transport-metadata-invalid')
            protected = dict(state)
            protected['devices'] = dict(devices)
            protected['devices'][owner] = {k: v for k, v in peer.items() if k not in ('bindingRevision', 'transportId')}
            observation.update(protectedStateDigest=digest(protected), stateRevision=state.get('revision'),
                               bindingRevision=revision, transportIdDigest=digest(transport))
            if baseline is not None:
                need(observation['protectedStateDigest'] == baseline['protectedStateDigest'],
                     'durable-forwarding-state-changed')
                need(int(revision) >= int(baseline['bindingRevision']) and
                     (int(revision) > int(baseline['bindingRevision']) and transport is not None or
                      revision == baseline['bindingRevision'] and
                      observation['transportIdDigest'] == baseline['transportIdDigest']),
                     'durable-transport-metadata-regressed')
            return observation
        except (Held, ValueError, TypeError) as error:
            reason = str(error) if isinstance(error, Held) else 'durable-intent-format-invalid'
            raise Held(reason, observation) from None

    def preferences(self):
        raw, _ = self.command('/usr/bin/defaults', 'export', BUNDLE, '-')
        return preference_hashes(raw)

    def signature(self, app, expected, helper=False):
        self.command('/usr/bin/codesign', '--verify', '--deep', '--strict', str(app))
        out, err = self.command('/usr/bin/codesign', '-dv', '--verbose=4', '-r-', str(app))
        text = (out + err).decode()
        identifier = 'com.ambrion.sillcanvas.provider-peer-verifier' if helper else BUNDLE
        requirement = (f'identifier "{identifier}" and anchor apple generic and '
                       'certificate leaf[subject.CN] = "Apple Development: TAEWAN KANG (X6V8DN2VJ3)" and '
                       'certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */')
        for pattern, value in ((r'^CDHash=(.*)$', expected), (r'^Identifier=(.*)$', identifier),
                               (r'^TeamIdentifier=(.*)$', TEAM), (r'^designated => (.*)$', requirement)):
            matches = re.findall(pattern, text, re.M)
            need(matches == [value], 'strict-signature-mismatch')
        need(re.search(r'^CodeDirectory .*flags=0x10000\(runtime\)', text, re.M), 'runtime-signature-required')

    def core(self, slot, proof):
        need(sha(CORE / 'main.js') == slot['CoreMainSHA256'] and
             sha(CORE / 'provider-peer-verifier.js') == slot['CoreVerifierSHA256'], 'core-files-changed')
        for key in ('obsidianProcess', 'rendererProcess'):
            same_process(self.observe(proof[key]['pid']), proof[key])
        code = ("(()=>{const p=app.plugins.plugins['codex-control-room'];return "
                "{fingerprint:p?.runtimeSourceFingerprint,enabled:app.plugins.enabledPlugins.has('codex-control-room'),"
                "leafCount:app.workspace.getLeavesOfType('codex-control-room').length,rendererPID:process.pid,"
                "provider:p?.commandGateway?.provider?.diagnostic?.()??null}})()")
        raw, _ = self.command('/Applications/Obsidian.app/Contents/MacOS/obsidian-cli', 'eval',
                              'vault=CARGO24_지식볼트', 'code=' + code)
        raw = raw.decode()
        marker = raw.rfind('=> ')
        need(marker >= 0, 'official-core-readback-missing')
        live = parse(raw[marker + 3:].strip())
        expected = dict(fingerprint=slot['CoreRuntimeSourceFingerprint'], enabled=True,
                        leafCount=1, rendererPID=proof['rendererProcess']['pid'])
        need(isinstance(live, dict) and all(live.get(k) == v for k, v in expected.items()),
             'loaded-core-changed')
        provider = live.get('provider')
        need(isinstance(provider, dict) and provider.get('runtimeSourceFingerprint') ==
             proof['runtimeSourceFingerprint'] == live['fingerprint'], 'loaded-provider-changed')
        verifier = provider.get('verifier')
        need(isinstance(verifier, dict), 'loaded-verifier-diagnostic-missing')
        need(verifier.get('moduleSHA256') == proof['verifierSHA256'] == slot['CoreVerifierSHA256'],
             'loaded-verifier-module-mismatch')
        accepted = verifier.get('acceptedHostCodeDirectoryHashes')
        required = {CANDIDATE_PINS['mainCDHash'], OLD_CDHASH}
        need(isinstance(accepted, list) and all(hash_text(pin, 40) for pin in accepted) and
             required.issubset(accepted), 'host256-verifier-not-loaded')
        need(verifier.get('helperSHA256') == proof['activeVerifierPins']['helperSHA256'] ==
             proof['rollbackVerifierPins']['helperSHA256'] == CANDIDATE_PINS['helperSHA256'] and
             verifier.get('helperCodeDirectoryHash') == proof['activeVerifierPins']['helperCDHash'] ==
             proof['rollbackVerifierPins']['helperCDHash'] == CANDIDATE_PINS['helperCDHash'],
             'loaded-verifier-helper-mismatch')
        need(proof['activeVerifierPins']['mainCDHash'] in accepted and
             proof['rollbackVerifierPins']['mainCDHash'] in accepted, 'host256-verifier-not-loaded')
        rows = {r['pid']: r for r in self.processes()}
        cursor = proof['rendererProcess']['pid']
        seen = set()
        while cursor != proof['obsidianProcess']['pid']:
            need(cursor in rows and cursor not in seen, 'core-instance-lineage-mismatch')
            seen.add(cursor)
            cursor = rows[cursor]['ppid']
        for key in ('obsidianProcess', 'rendererProcess'):
            same_process(self.observe(proof[key]['pid']), proof[key])
        need(sha(CORE / 'main.js') == slot['CoreMainSHA256'] and
             sha(CORE / 'provider-peer-verifier.js') == slot['CoreVerifierSHA256'], 'core-files-changed')

    def source(self, item, support=False):
        repo = item['repo']
        for ref, expected in (('HEAD', item['commit']), ('HEAD^{tree}', item['tree'])):
            raw, _ = self.command('/usr/bin/git', '-C', repo, 'rev-parse', ref)
            need(raw.decode().strip() == expected, 'source-head-mismatch')
        raw, _ = self.command('/usr/bin/git', '-C', repo, 'status', '--porcelain=v1', '--untracked-files=all')
        need(not raw.strip(), 'source-dirty')
        if support:
            need(Path(__file__).resolve() == SUPPORT_REPO / 'Scripts/host-development-cutover256.py',
                 'support-script-path-mismatch')
            raw, _ = self.command('/usr/bin/git', '-C', repo, 'branch', '--show-current')
            need(raw.decode().strip() == SUPPORT_BRANCH and sha(Path(__file__).resolve()) ==
                 item['scriptSHA256'], 'support-source-changed')
        self.command('/Users/ambrion/.local/bin/codex-source-guard', 'verify', '--repo', repo,
                     '--receipt', item['receipt']['path'], timeout=60)

    def launch(self):
        self.command('/usr/bin/open', '-g', '-a', str(APP))

    def launched_identity(self):
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            hosts = self.hosts()
            if len(hosts) == 1 and hosts[0] is not None:
                return hosts[0]
            need(len(hosts) <= 1, 'launched-host-set-ambiguous')
            time.sleep(0.2)
        raise Held('launched-process-identity-unconfirmed')

    def ready(self, expected_inventory, build):
        deadline = time.monotonic() + 25
        while time.monotonic() < deadline:
            hosts = self.hosts()
            if len(hosts) == 1 and hosts[0] is not None:
                host = hosts[0]
                try:
                    children = self.children(host)
                    out, _ = self.command('/usr/sbin/lsof', '-nP', '-a', '-p', str(children[0]['pid']),
                                          '-iTCP@127.0.0.1:17648', '-sTCP:LISTEN', '-Fp')
                    need(re.fullmatch(r'p%d\nf[0-9]+\n?' % children[0]['pid'], out.decode()),
                         'listener-identity-mismatch')
                    info = plistlib.loads((APP / 'Contents/Info.plist').read_bytes())
                    need(info['CFBundleVersion'] == build and inventory(APP) == expected_inventory,
                         'runtime-source-mismatch')
                    same_process(self.observe(host['pid']), host)
                    same_process(self.observe(children[0]['pid']), children[0])
                    return host, children
                except Held:
                    pass
            time.sleep(0.25)
        raise Held('startup-readiness-unconfirmed')

    def copy_stage(self, source, target):
        self.command('/usr/bin/ditto', str(source), str(target), timeout=120)

    def verify_app(self, path, rows, build, cdhash):
        need((build, cdhash) in (('256', CANDIDATE_PINS['mainCDHash']), ('255', OLD_CDHASH)),
             'unsupported-development-generation')
        need(inventory(path) == rows, 'whole-inventory-mismatch')
        info = plistlib.loads((path / 'Contents/Info.plist').read_bytes())
        need(info.get('CFBundleVersion') == build and info.get('CFBundleIdentifier') == BUNDLE,
             'bundle-identity-mismatch')
        if build == '256':
            need(info.get('BTSourceCommit') == PRODUCT_COMMIT and info.get('BTSourceTree') == PRODUCT_TREE,
                 'product-metadata-mismatch')
        self.signature(path, cdhash)
        self.signature(path / HELPER, CANDIDATE_PINS['helperCDHash'], helper=True)
        need(sha(path / HELPER) == CANDIDATE_PINS['helperSHA256'], 'helper-bytes-mismatch')


class Journal:
    def __init__(self, directory, slot_sha):
        directory.mkdir(parents=True, exist_ok=False)
        self.path = directory / 'events.jsonl'
        self.state = dict(schema='ccr.host256-development-cutover.v1', slotSHA256=slot_sha,
                          installed=False, launched=False, physicalAccepted=False,
                          fullProductAccepted=False, runtimeRollbackVerified=False,
                          audioRouteCommandsSent=0, uiInputCommandsSent=0,
                          keychainReset=False, permissionsReset=False)
        self.event('intent-created')

    def event(self, name, **values):
        self.state.update(values)
        data = dict(self.state, event=name, atUTC=utcnow().isoformat())
        with self.path.open('ab') as stream:
            stream.write((json.dumps(data, sort_keys=True, allow_nan=False) + '\n').encode())
            stream.flush()
            os.fsync(stream.fileno())
        directory_fd = os.open(self.path.parent, os.O_RDONLY)
        try:
            os.fsync(directory_fd)
        finally:
            os.close(directory_fd)


def load_slot(path, expected_sha):
    require_exact_configuration()
    value = read_ref({'path': str(path), 'sha256': expected_sha})
    validate_slot(value)
    return value


def static_artifacts(slot):
    require_exact_configuration()
    for name, expected in EVIDENCE_PINS.items():
        need(sha(regular(EVIDENCE / name)) == expected, 'recorded-artifact-proof-changed')
    candidate = parse((EVIDENCE / 'candidate256.json').read_bytes())
    need(candidate.get('schema') == 'ccr.owner-host-candidate.v1' and candidate.get('build') == '256' and
         candidate.get('candidate') == str(CANDIDATE) and
         candidate.get('commit') == PRODUCT_COMMIT and candidate.get('tree') == PRODUCT_TREE and
         all(candidate.get(k) == CANDIDATE_PINS[k] for k in ('mainSHA256', 'helperSHA256')) and
         isinstance(candidate.get('signature'), dict) and
         candidate['signature'].get('CDHash') == CANDIDATE_PINS['mainCDHash'] and
         isinstance(candidate.get('helperSignature'), dict) and
         candidate['helperSignature'].get('CDHash') == CANDIDATE_PINS['helperCDHash'],
         'recorded-candidate-mismatch')
    new = parse((EVIDENCE / 'candidate256-inventory.json').read_bytes())
    rollback = parse((EVIDENCE / 'rollback255-readback.json').read_bytes())
    need(rollback.get('schema') == 'ccr.host255-rollback-readback.v1' and
         rollback.get('actual') == str(APP) and rollback.get('rollback') == str(ROLLBACK) and
         rollback.get('installedBuild') == '255' and
         rollback.get('sourceCommit') == 'ca08da67748e89a72227176a3979705e64e56528' and
         rollback.get('sourceTree') == 'bae9ad11ad4669e2195f9e8426bc4128ff85bc07' and
         rollback.get('sameFullInventory') is True and rollback.get('rollbackReadOnlyValidated') is True and
         rollback.get('runtimeRollbackVerified') is False and
         rollback.get('inventorySHA256') == OLD_INVENTORY == rollback.get('rollbackInventorySHA256') and
         all(isinstance(rollback.get(k), dict) and rollback[k].get('CDHash') == OLD_CDHASH
             for k in ('actualSignature', 'rollbackSignature')), 'recorded-rollback-mismatch')
    old = inventory(ROLLBACK)
    recorded_old = parse((EVIDENCE / 'rollback255-inventory.json').read_bytes())
    need(old == recorded_old, 'rollback-artifact-changed')
    need(digest(new) == slot['candidate']['inventorySHA256'] and digest(old) == OLD_INVENTORY,
         'artifact-inventory-digest-mismatch')
    need(inventory(CANDIDATE) == new, 'candidate-artifact-changed')
    return new, old



def resume_context(slot, slot_sha, reference):
    receipt = read_ref(reference)
    need(isinstance(receipt, dict) and receipt.get('schema') == 'ccr.host256-resume-after-verified-rollback.v1' and
         receipt.get('slotSHA256') == slot_sha, 'resume-receipt-invalid')
    fresh(receipt, slot, utcnow())
    for key in ('ownerThread', 'CoreOwnerThread', 'iPadOwnerThread', 'userDecisionRef'):
        need(receipt.get(key) == slot[key], 'resume-owner-or-decision-mismatch')
    path = OUTPUT / slot['slotID'] / 'events.jsonl'
    ref = receipt.get('journal', {})
    need(isinstance(ref, dict) and ref.get('path') == str(path), 'resume-journal-path-mismatch')
    raw = regular(path).read_bytes()
    need(raw.endswith(b'\n') and hashlib.sha256(raw).hexdigest() == ref.get('sha256') and
         hashlib.sha256(raw.splitlines(keepends=True)[-1]).hexdigest() == receipt.get('journalTailSHA256'),
         'resume-journal-changed')
    rows = [parse(line) for line in raw.splitlines()]
    need(rows and all(isinstance(r, dict) and isinstance(r.get('event'), str) for r in rows),
         'resume-journal-invalid')
    events = [r['event'] for r in rows]
    need(events.count('intent-created') == events.count('stop-intent') == events.count('cutover-failed') ==
         events.count('original255-runtime-restored') == events.count('staged-and-verified') == 1 and
         events[-1] == 'execution-held' and
         not any(e in events for e in ('candidate-installed', 'launch-intent', 'verified-rollback-resume-bound')),
         'resume-phase-not-eligible')
    failure = rows[events.index('cutover-failed')]
    cause = failure.get('commandFailure')
    tail = rows[-1]
    need(failure.get('failureType') == 'native-command-failed' and isinstance(cause, dict) and
         type(cause.get('exitCode')) is int and cause ==
         dict(program='/bin/ps', exitCode=1, stderrSHA256=hashlib.sha256(b'').hexdigest()) and
         events.index('staged-and-verified') < events.index('stop-intent') <
         events.index('original255-runtime-restored') < events.index('cutover-failed'),
         'resume-cause-not-eligible')
    need(all(r.get('installed') is False and r.get('launched') is False for r in rows) and
         tail.get('runtimeRollbackVerified') is True and tail.get('reconciliationRequired') is False and
         tail.get('rollbackFailureType') is None, 'resume-rollback-unverified')
    prior = read_ref(dict(path=tail['slotPath'], sha256=tail['slotSHA256']))
    for key in ('slotID', 'ownerThread', 'CoreOwnerThread', 'iPadOwnerThread', 'userDecisionRef', 'candidate', 'rollback255'):
        need(slot.get(key) == prior.get(key), 'resume-prior-scope-mismatch')
    need(tail.get('slotID') == slot['slotID'] and tail.get('oldInventorySHA256') == OLD_INVENTORY and
         all(slot['productSource'][k] == prior['productSource'][k] for k in ('repo', 'commit', 'tree')),
         'resume-prior-source-mismatch')
    recovery = read_ref(receipt.get('recoveryReadback'))
    need(isinstance(recovery, dict) and recovery.get('journalSHA256') == ref['sha256'] and recovery.get('runtimeRollbackVerified') is True and
         recovery.get('installedBuild') == '255' and recovery.get('fixedSettingsPreserved') is True and
         recovery.get('hostIdentities') == [tail['rollbackIdentity']] and
         recovery.get('relayIdentities') == [tail['rollbackRelayIdentities']], 'resume-recovery-readback-invalid')
    return receipt, tail, recovery


def verify_resume_current(native, slot, new, old, tail, recovery, stage, backup):
    need(not backup.exists() and stage.is_dir() and str(stage) == tail['stagePath'] and
         str(backup) == tail['backupPath'] and tuple(tail['stagedInode']) == inode(stage) and
         tuple(tail['originalInode']) == inode(APP), 'resume-stage-or-original-changed')
    native.verify_app(APP, old, '255', OLD_CDHASH)
    native.verify_app(stage, new, '256', CANDIDATE_PINS['mainCDHash'])
    current = native.observe(slot['current255']['pid'])
    same_process(current, slot['current255'])
    same_process(current, tail['rollbackIdentity'])
    need(native.hosts() == [current] and native.children(current) == tail['rollbackRelayIdentities'],
         'resume-current-processes-changed')
    ready, relay = native.ready(old, '255')
    same_process(ready, current)
    need(relay == tail['rollbackRelayIdentities'] and
         preferences_preserved(tail['preferencesBefore'], native.preferences()), 'resume-preservation-changed')
    preservation = read_ref(slot['preservationReceipt'])
    need(preservation.get('mediaDisposition') == MEDIA_SHUTDOWN, 'resume-media-scope-invalid')
    now = native.intent(preservation['durableIntent'])
    need(now['intentDigest'] == tail['intentDigest'] and
         now['intentIdentityDigest'] == tail['intentIdentityDigest'] and now['desired'] == tail['durableDesired'],
         'resume-user-intent-changed')
    native.intent(preservation['durableIntent'], baseline=recovery['intent'])


def run_transaction(native, slot, refresh, new, old, journal, stage, backup, reuse_stage=False):
    """Fixed native backend in CLI; tests supply only a temporary in-memory backend."""
    old_host = native.observe(slot['current255']['pid'])
    same_process(old_host, slot['current255'])
    need(native.hosts() == [old_host], 'host-set-changed')
    old_children = native.children(old_host)
    preservation = read_ref(slot['preservationReceipt']) if 'preservationReceipt' in slot else {}
    durable = preservation.get('durableIntent') if preservation.get('mediaDisposition') == MEDIA_SHUTDOWN else None

    intent_baseline = None

    def check_intent(phase):
        nonlocal intent_baseline
        if durable is not None:
            strict = phase in ('before-staging', 'before-host-stop')
            try:
                observed = native.intent(durable, baseline=None if strict else intent_baseline)
            except Held as error:
                journal.event('durable-intent-comparison-failed', intentPhase=phase,
                              intentObservation=error.details, intentFailure=str(error))
                raise
            intent_baseline = observed
            journal.event('durable-intent-verified', intentPhase=phase, intentSHA256=observed['sha256'],
                          intentDigest=observed['intentDigest'], intentIdentityDigest=observed['intentIdentityDigest'],
                          forwardingStateRevision=observed['stateRevision'], bindingRevision=observed['bindingRevision'],
                          transportIdDigest=observed['transportIdDigest'], durableDesired=observed['desired'],
                          intentRawSHAChanged=observed['sha256'] != durable['sha256'])

    if durable is not None:
        journal.event('authorized-owned-host-shutdown-plan', mediaLeaseKnown=False,
                      inputOwnerKnown=preservation['inputOwnerKnown'],
                      baselineCaptured=preservation['baselineCaptured'],
                      exactHostShutdownPlanConfirmed=True,
                      **{area + 'PreservationPlanConfirmed': True for area in PRESERVATION_AREAS},
                      **{area + 'PreservationVerified': False for area in PRESERVATION_AREAS},
                      cleanupCompletionVerified=False, microphoneRestoreVerified=False,
                      actualReconnectVerified=False, audibleIOVerified=False)
    before = native.preferences()
    journal.event('preferences-baseline-observed', preferencesBefore=before)
    need(set(before) == set(PREFERENCE_KEYS), 'preference-observation-incomplete')

    def check_preferences(phase, reason):
        observed = native.preferences()
        preserved = preferences_preserved(before, observed)
        journal.event('preferences-observed', preferencesPhase=phase, preferenceHashes=observed,
                      remoteDevicesSeenChanged=observed.get('remoteDevicesSeen') != before['remoteDevicesSeen'],
                      nonCachePreferencesPreserved=preserved)
        need(preserved, reason)
        return observed
    need(not backup.exists() and (stage.is_dir() if reuse_stage else not stage.exists()),
         'own-staging-already-exists')
    native.verify_app(APP, old, '255', OLD_CDHASH)
    native.verify_app(ROLLBACK, old, '255', OLD_CDHASH)
    native.verify_app(CANDIDATE, new, '256', CANDIDATE_PINS['mainCDHash'])
    refresh()
    check_intent('before-staging')
    if not reuse_stage:
        stage.parent.mkdir(parents=True, exist_ok=False)
        native.copy_stage(CANDIDATE, stage)
    native.verify_app(stage, new, '256', CANDIDATE_PINS['mainCDHash'])
    need(APP.stat().st_dev == stage.stat().st_dev, 'staging-volume-mismatch')
    original_inode, staged_inode = inode(APP), inode(stage)
    journal.event('staged-and-verified', preferencesBefore=before, oldProcessIdentity=old_host,
                  oldRelayIdentities=old_children, originalInode=original_inode, stagedInode=staged_inode,
                  stagePath=str(stage), backupPath=str(backup), oldInventorySHA256=digest(old),
                  candidateInventorySHA256=digest(new))
    refresh()
    native.verify_app(APP, old, '255', OLD_CDHASH)
    native.verify_app(stage, new, '256', CANDIDATE_PINS['mainCDHash'])
    check_preferences('before-host-stop', 'preferences-changed')
    need(native.children(old_host) == old_children, 'preservation-or-children-changed')
    refresh()
    same_process(native.observe(old_host['pid']), old_host)
    attempted = False
    new_host = None
    new_children = []
    failure = None
    rollback_failure = None
    failure_details = rollback_details = None
    try:
        check_intent('before-host-stop')
        journal.event('stop-intent')
        attempted = True
        requested = native.exact_stop(old_host)
        native.wait_absent([old_host, *old_children])
        journal.event('old-processes-stopped')
        if durable is not None:
            journal.event('owned-host-shutdown-observed', normalShutdownRequested=requested is True,
                          oldOwnedProcessesAbsent=True)
        check_intent('old-host-and-relay-absent')
        refresh()
        need(inode(APP) == original_inode, 'original-bundle-identity-changed')
        os.rename(APP, backup)
        native.verify_app(backup, old, '255', OLD_CDHASH)
        os.rename(stage, APP)
        native.verify_app(APP, new, '256', CANDIDATE_PINS['mainCDHash'])
        journal.event('candidate-installed', installed=True)
        refresh()
        need(not native.hosts(), 'host-appeared-before-launch')
        journal.event('launch-intent')
        native.launch()
        new_host = native.launched_identity()
        ready_host, new_children = native.ready(new, '256')
        same_process(ready_host, new_host)
        check_intent('new-ready')
        native.verify_app(APP, new, '256', CANDIDATE_PINS['mainCDHash'])
        after = check_preferences('new-ready', 'preferences-changed')
        refresh()
        check_intent('before-startup-result')
        journal.event('development-startup-verified', launched=True, processIdentity=new_host,
                      nodeIdentities=new_children, preferencesAfter=after, startupReadiness=True)
        return
    except BaseException as error:
        failure = str(error) if isinstance(error, Held) else type(error).__name__
        failure_details = getattr(error, 'details', None)
        if attempted:
            try:
                if backup.exists():
                    need(inode(backup) == original_inode, 'rollback-original-identity-changed')
                    native.verify_app(backup, old, '255', OLD_CDHASH)
                    if APP.exists():
                        need(inode(APP) == staged_inode, 'rollback-candidate-identity-changed')
                        hosts = native.hosts()
                        need(len(hosts) <= 1, 'rollback-host-set-ambiguous')
                        if hosts:
                            need(new_host is not None, 'launched-process-identity-unconfirmed')
                            same_process(hosts[0], new_host)
                            new_children = native.children(new_host, allow_empty=True)
                            for row in [*new_children, new_host]:
                                native.exact_stop(row)
                            native.wait_absent([new_host, *new_children])
                        need(not stage.exists(), 'rollback-stage-occupied')
                        os.rename(APP, stage)
                    os.rename(backup, APP)
                else:
                    observed = native.observe(old_host['pid'])
                    if observed is not None:
                        same_process(observed, old_host)
                    need(inode(APP) == original_inode, 'rollback-original-identity-changed')
                    native.verify_app(APP, old, '255', OLD_CDHASH)
                    for row in old_children:
                        native.exact_stop(row)
                    native.wait_absent([old_host, *old_children])
                native.verify_app(APP, old, '255', OLD_CDHASH)
                need(not native.hosts(), 'rollback-host-appeared-before-launch')
                native.launch()
                restored, relay = native.ready(old, '255')
                native.verify_app(APP, old, '255', OLD_CDHASH)
                check_intent('rollback-ready')
                check_preferences('rollback-ready', 'rollback-preferences-reconciliation-required')
                journal.event('original255-runtime-restored', installed=False, launched=False,
                              runtimeRollbackVerified=True, rollbackIdentity=restored,
                              rollbackRelayIdentities=relay)
            except BaseException as error:
                rollback_failure = str(error) if isinstance(error, Held) else type(error).__name__
                rollback_details = getattr(error, 'details', None)
        try:
            journal.event('cutover-failed', failureType=failure,
                          reconciliationRequired=rollback_failure is not None,
                          rollbackFailureType=rollback_failure, commandFailure=failure_details,
                          rollbackCommandFailure=rollback_details)
        except BaseException:
            print('held: receipt-write-failed; intent와 journal 보존, 재실행 금지.', file=sys.stderr)
        raise Held('cutover-failed-reconciliation-required' if rollback_failure else 'cutover-failed') from None


@contextmanager
def app_lock(path=None):
    path = APP_LOCK if path is None else Path(path)
    need(path.is_absolute() and path.parent.resolve() == path.parent and path.parent.is_dir(),
         'app-resource-lock-parent-unavailable')
    descriptor = os.open(path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600)
    try:
        observed = os.fstat(descriptor)
        need(stat.S_ISREG(observed.st_mode) and observed.st_uid == os.getuid() and
             observed.st_nlink == 1, 'app-resource-lock-file-invalid')
        try:
            fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Held('app-resource-busy') from None
        need(inode(path) == (observed.st_dev, observed.st_ino), 'app-resource-lock-file-changed')
        yield
    finally:
        os.close(descriptor)


def execute(slot_path, slot_sha, resume_ref=None):
    require_exact_configuration()
    with app_lock():
        if resume_ref is not None:
            return _execute_locked(slot_path, slot_sha, resume_ref)
        return _execute_locked(slot_path, slot_sha)


def _execute_locked(slot_path, slot_sha, resume_ref=None):
    require_exact_configuration()
    slot = load_slot(slot_path, slot_sha)
    native = Native()

    def refresh():
        current = load_slot(slot_path, slot_sha)
        need(current == slot, 'slot-changed')
        proof = validate_slot(current)
        native.source(current['productSource'])
        native.source(current['supportSource'], support=True)
        native.core(current, proof)
        need(load_slot(slot_path, slot_sha) == slot, 'slot-changed')

    refresh()
    new, old = static_artifacts(slot)
    routed, _ = native.command('/Users/ambrion/.local/bin/storage-route', 'path', 'development-output',
                               '--project', 'CCR-Vision')
    route = parse(routed)
    need(isinstance(route, dict) and 'error' not in route and
         route.get('category') == 'development-output' and nonempty_text(route.get('path')),
         'output-route-invalid')
    base = Path(route['path'])
    need(base == OUTPUT.parent and base.resolve() == base and base.is_dir(), 'output-route-mismatch')
    output = base / OUTPUT.name
    need(output == OUTPUT and output.resolve() == output and
         (not output.exists() or output.is_dir()), 'output-route-mismatch')
    output.mkdir(parents=True, exist_ok=True)
    work = UPDATES / slot['slotID']
    if resume_ref is None:
        journal = Journal(output / slot['slotID'], slot_sha)
    else:
        receipt, tail, recovered = resume_context(slot, slot_sha, resume_ref)
        stage, backup = work / 'candidate/CCR Sill.app', work / 'original255.app'
        verify_resume_current(native, slot, new, old, tail, recovered, stage, backup)
        refresh()
        need(sha(Path(receipt['journal']['path'])) == receipt['journal']['sha256'], 'resume-journal-changed')
        journal = Journal.__new__(Journal)
        journal.path = Path(receipt['journal']['path'])
        journal.state = {k: v for k, v in tail.items() if k not in ('event', 'atUTC')}
        journal.event('verified-rollback-resume-bound', priorJournalSHA256=receipt['journal']['sha256'],
                      priorJournalTailSHA256=receipt['journalTailSHA256'], resumeReceipt=resume_ref,
                      previousSlotSHA256=tail['slotSHA256'], slotSHA256=slot_sha,
                      previousRuntimeRollbackVerified=True, runtimeRollbackVerified=False,
                      failureType=None, commandFailure=None, reason=None, rollbackFailureType=None)
    try:
        journal.event('source-and-slot-bound', slotID=slot['slotID'], slotPath=str(slot_path),
                      ownerThread=slot['ownerThread'], CoreOwnerThread=slot['CoreOwnerThread'],
                      iPadOwnerThread=slot['iPadOwnerThread'], productSource=slot['productSource'],
                      supportSource=slot['supportSource'], candidate=slot['candidate'],
                      CoreProofSHA256=slot['CoreReadbackReceipt']['sha256'],
                      preservationProofSHA256=slot['preservationReceipt']['sha256'],
                      recoveryProofSHA256=slot['recoveryReceipt']['sha256'])
        need(UPDATES.is_dir() and UPDATES.resolve() == UPDATES and
             (work.is_dir() if resume_ref is not None else not work.exists()), 'own-workspace-unavailable')
        if resume_ref is None:
            run_transaction(native, slot, refresh, new, old, journal,
                            work / 'candidate/CCR Sill.app', work / 'original255.app')
        else:
            run_transaction(native, slot, refresh, new, old, journal,
                            work / 'candidate/CCR Sill.app', work / 'original255.app', reuse_stage=True)
    except BaseException as error:
        reason = str(error) if isinstance(error, Held) else type(error).__name__
        try:
            journal.event('execution-held', reason=reason, commandFailure=getattr(error, 'details', None))
        except BaseException:
            print('held: intent 보존, receipt 쓰기 실패, 재실행 금지.', file=sys.stderr)
        raise Held(reason) from None
    return journal.state


def main(argv=None):
    parser = argparse.ArgumentParser(description='Host256 개발 후보 준비. 정확 핀 확정 전 held입니다.')
    parser.add_argument('--slot', type=Path)
    parser.add_argument('--slot-sha256')
    parser.add_argument('--run', action='store_true')
    parser.add_argument('--resume-after-verified-rollback', type=Path)
    parser.add_argument('--resume-receipt-sha256')
    args = parser.parse_args(argv)
    try:
        require_exact_configuration()
        need(bool(args.slot) == bool(args.slot_sha256), 'slot-and-hash-pair-required')
        need(bool(args.resume_after_verified_rollback) == bool(args.resume_receipt_sha256),
             'resume-receipt-and-hash-pair-required')
        need(args.resume_after_verified_rollback is None or args.run, 'explicit-resume-run-required')
        if args.run:
            need(args.slot is not None, 'fresh-slot-required')
            if args.resume_after_verified_rollback is None:
                result = execute(args.slot, args.slot_sha256)
            else:
                result = execute(args.slot, args.slot_sha256,
                                 dict(path=str(args.resume_after_verified_rollback), sha256=args.resume_receipt_sha256))
        elif args.slot:
            slot = load_slot(args.slot, args.slot_sha256)
            static_artifacts(slot)
            result = dict(status='static-validated', effects=0, nativeChecksRun=False,
                          runEligible=False, slotID=slot['slotID'])
        else:
            result = dict(status='held', reason='fresh-jointSlot256-and-operating-loaded-core-proof-required',
                          effects=0, runEligible=False, productCommit=PRODUCT_COMMIT,
                          productTree=PRODUCT_TREE, supportScriptSHA256=sha(Path(__file__).resolve()),
                          contract='Tests/checks/host-development-cutover256/CONTRACT.md')
        print(json.dumps(result, sort_keys=True))
        return 0
    except (Held, OSError, ValueError, KeyError, TypeError) as error:
        reason = str(error) if isinstance(error, Held) else type(error).__name__
        result = dict(status='held', reason=reason, runEligible=False,
                      commandFailure=getattr(error, 'details', None))
        if reason in ('exact256-configuration-incomplete', 'candidate256-is-rollback255'):
            result.update(effects=0, nativeChecksRun=False)
        print(json.dumps(result), file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
