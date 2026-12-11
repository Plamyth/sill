#!/usr/bin/env python3
"""무효과 검사. 모든 native 호출은 차단하고 앱/설정은 임시 fixture만 쓴다."""
from pathlib import Path
import contextlib
import hashlib
import copy
import datetime as dt
import importlib.util
import io
import json
import os
import plistlib
import shutil
import sys
import tempfile
import unittest
import subprocess
import select
from unittest.mock import patch

sys.dont_write_bytecode = True
REPO = Path(__file__).resolve().parents[3]
spec = importlib.util.spec_from_file_location('cutover249', REPO / 'Scripts/host-development-cutover249.py')
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


class SlotTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(dir=OUTPUT)
        self.root = Path(self.tmp.name).resolve()
        self.now = dt.datetime(2026, 12, 11, 8, 0, tzinfo=dt.timezone.utc)
        start = (self.now - dt.timedelta(seconds=10)).isoformat()
        end = (self.now + dt.timedelta(seconds=300)).isoformat()
        self.slot = dict(schema='ccr.host249-development-slot.v1', slotID='host249-mock-only',
                         status='granted', scope='development-inplace-test', startsAt=start, expiresAt=end,
                         ownerThread='mock-root', CoreOwnerThread='mock-core', iPadOwnerThread='mock-ipad',
                         userDecisionRef='mock-only-not-an-approval')
        self.slot['confirmations'] = {k: dict(ownerThread=self.slot[k], slotID=self.slot['slotID'],
                    userDecisionRef=self.slot['userDecisionRef'], confirmed=True, confirmationRef='mock-only')
                    for k in ('ownerThread', 'CoreOwnerThread', 'iPadOwnerThread')}
        self.slot['productSource'] = dict(repo=str(m.PRODUCT_REPO), commit=m.PRODUCT_COMMIT,
                                         tree=m.PRODUCT_TREE, receipt=self.ref('product', {}))
        self.slot['supportSource'] = dict(repo=str(m.SUPPORT_REPO), commit='a' * 40, tree='b' * 40,
                                         branch=m.SUPPORT_BRANCH, scriptSHA256=m.sha(Path(m.__file__)),
                                         receipt=self.ref('support', {}))
        self.slot['candidate'] = dict(m.CANDIDATE_PINS, path=str(m.CANDIDATE), inventorySHA256=m.CANDIDATE_INVENTORY)
        self.host = dict(pid=1136, ppid=1, executable=str(m.APP / m.MAIN), started='mock-start-247')
        self.slot['current247'] = dict(self.host, mainCDHash=m.OLD_CDHASH, inventorySHA256=m.OLD_INVENTORY)
        self.slot['rollback247'] = dict(path=str(m.ROLLBACK), mainCDHash=m.OLD_CDHASH,
                                       inventorySHA256=m.OLD_INVENTORY)
        for name in ('CoreMainSHA256', 'CoreVerifierSHA256', 'CoreRuntimeSourceFingerprint'):
            self.slot[name] = 'd' * 64
        self.slot.update(CoreCommit='e' * 40, CoreTree='f' * 40)
        common = dict(slotID=self.slot['slotID'], startsAt=start, expiresAt=end,
                      observedAtKST=self.now.isoformat())
        self.proof = dict(common, schema='ccr.core-loaded249-slot-readback.v1', ownerThread='mock-core',
                          recipientThread='mock-root', confirmationRef='mock-only', enabled=True,
                          leafCount=1, actualOfficialCLIReadOnly=True, loadedVerifierConfirmed=True,
                          scope='operating-core', runtimeSourceFingerprint='d' * 64,
                          mainSHA256='d' * 64, verifierSHA256='d' * 64, CoreCommit='e' * 40,
                          CoreTree='f' * 40, obsidianProcess=dict(pid=200, ppid=1,
                          executable=m.OBSIDIAN, started='mock-obsidian'), rendererProcess=dict(
                          pid=201, ppid=200, executable='/mock/renderer', started='mock-renderer'))
        pins = {k: m.CANDIDATE_PINS[k] for k in ('mainCDHash', 'helperSHA256', 'helperCDHash')}
        self.proof.update(activeVerifierPins=pins, rollbackVerifierPins=dict(pins, mainCDHash=m.OLD_CDHASH))
        self.slot['CoreReadbackReceipt'] = self.ref('core', self.proof)
        self.preservation = dict(common, schema='ccr.host249-preservation.v1', ownerThread='mock-root',
                stateDigest='0' * 64, **{k: True for k in ('singleWriterConfirmed', 'mediaLeaseKnown',
                'inputOwnerKnown', 'focusPreservationVerified', 'remotePreservationVerified',
                'voicePreservationVerified', 'pairingPreservationVerified')})
        self.recovery = dict(common, schema='ccr.host249-recovery.v1', ownerThread='mock-root',
                             independentRecoveryVerified=True, recoveryRef='mock-only', rollbackArtifactVerified=True)
        self.slot['preservationReceipt'] = self.ref('preservation', self.preservation)
        self.slot['recoveryReceipt'] = self.ref('recovery', self.recovery)

    def tearDown(self):
        self.tmp.cleanup()

    def ref(self, name, value):
        p = self.root / (name + '.json')
        p.write_text(json.dumps(value))
        return dict(path=str(p), sha256=m.sha(p))

    def validate(self):
        return m.validate_slot(self.slot, self.now)

    def media_preservation(self):
        value = dict(self.preservation, mediaDisposition=m.MEDIA_SHUTDOWN,
                     liveBindingObservation='unavailable', mediaLeaseKnown=False, inputOwnerKnown=False,
                     exactHostShutdownPlanConfirmed=True, durableIntent=dict(fixedpath=str(m.INTENT_FILE),
                     sha256='1' * 64, desired=dict(input=False, output=False, sentry=False, localMuted=True)))
        for area in m.PRESERVATION_AREAS:
            value.pop(area + 'PreservationVerified')
            value[area + 'PreservationPlanConfirmed'] = True
        common = {k: self.preservation[k] for k in ('slotID', 'startsAt', 'expiresAt', 'observedAtKST')}
        core = dict(common, ownerThread='mock-core', baselineKind='draft-voice-focus',
                    baselineCaptured=True, stateDigest='2' * 64)
        root = dict(common, ownerThread='mock-root', baselineKind='settings-and-intent',
                    baselineCaptured=True, stateDigest=value['stateDigest'], intentSHA256='1' * 64)
        value['baselineCaptured'] = dict(core=self.ref('baseline-core', core), root=self.ref('baseline-root', root))
        return value

    def test_249_rejects_prior247_slot_and_loaded_proof(self):
        original = copy.deepcopy(self.slot)
        for key, value in [('schema', 'ccr.host247-development-slot.v1'), ('slotID', 'host247-signature-20261211-01')]:
            self.slot = dict(original, **{key: value})
            with self.subTest(field=key), self.assertRaises(m.Held):
                self.validate()
        self.slot = original
        self.proof['schema'] = 'ccr.core-loaded247-slot-readback.v1'
        self.slot['CoreReadbackReceipt'] = self.ref('old-core', self.proof)
        with self.assertRaisesRegex(m.Held, 'new249-loaded-core-required'):
            self.validate()

    def test_249_candidate_inventory_is_exact_before_core(self):
        self.slot['candidate']['inventorySHA256'] = 'c' * 64
        with self.assertRaisesRegex(m.Held, 'candidate-mismatch'):
            self.validate()

    def test_249_native_generation_pair_is_fixed_before_inventory_or_command(self):
        native = m.Native()
        with patch.object(m, 'inventory') as inspect, patch.object(native, 'command') as command:
            for build, pin in [('249', m.OLD_CDHASH), ('247', m.CANDIDATE_PINS['mainCDHash']),
                               ('246', m.OLD_CDHASH), ('248', m.OLD_CDHASH)]:
                with self.subTest(build=build), self.assertRaisesRegex(m.Held, 'unsupported-development-generation'):
                    native.verify_app(m.APP, {}, build, pin)
            inspect.assert_not_called(); command.assert_not_called()

    def test_media_explicit_plan_accepts_unknown_without_future_success(self):
        value = self.media_preservation()
        self.slot['preservationReceipt'] = self.ref('preservation', value)
        self.validate()
        self.assertFalse(value['mediaLeaseKnown'])
        self.assertFalse(value['inputOwnerKnown'])
        self.assertTrue(all(area + 'PreservationVerified' not in value for area in m.PRESERVATION_AREAS))

    def test_media_disposition_unknown_and_false_plans_are_rejected(self):
        original = self.media_preservation()
        cases = [('mediaDisposition', 'force'), ('liveBindingObservation', 'inactive'),
                 ('mediaLeaseKnown', True), ('singleWriterConfirmed', False), ('inputOwnerKnown', None),
                 ('exactHostShutdownPlanConfirmed', False)]
        cases += [(area + 'PreservationPlanConfirmed', False) for area in m.PRESERVATION_AREAS]
        cases += [(area + 'PreservationVerified', True) for area in m.PRESERVATION_AREAS]
        for key, bad in cases:
            with self.subTest(field=key):
                self.slot['preservationReceipt'] = self.ref('preservation', dict(original, **{key: bad}))
                with self.assertRaises(m.Held):
                    self.validate()

    def test_media_baseline_refs_and_owner_time_are_required(self):
        for role in ('core', 'root'):
            value = self.media_preservation()
            path = Path(value['baselineCaptured'][role]['path'])
            observed = json.loads(path.read_text())
            for key, bad in (('ownerThread', 'wrong-owner'), ('baselineCaptured', False),
                             ('observedAtKST', (self.now + dt.timedelta(seconds=1)).isoformat())):
                value['baselineCaptured'][role] = self.ref('baseline-' + role, dict(observed, **{key: bad}))
                self.slot['preservationReceipt'] = self.ref('preservation', value)
                with self.subTest(role=role, field=key), self.assertRaises(m.Held):
                    self.validate()
        value = self.media_preservation()
        value['baselineCaptured'] = {}
        self.slot['preservationReceipt'] = self.ref('preservation', value)
        with self.assertRaisesRegex(m.Held, 'baseline-evidence-required'):
            self.validate()

    def test_media_durable_proof_rejects_wrong_path_hash_and_nonboolean(self):
        original = self.media_preservation()
        for key, bad in (('fixedpath', '/tmp/credential-key'), ('sha256', 'not-sha'),
                         ('desired', dict(input=0, output=False, sentry=False, localMuted=True))):
            value = copy.deepcopy(original)
            value['durableIntent'][key] = bad
            self.slot['preservationReceipt'] = self.ref('preservation', value)
            with self.subTest(field=key), self.assertRaisesRegex(m.Held, 'durable-intent-proof-invalid'):
                self.validate()

    def test_media_legacy_known_branch_still_requires_observed_flags(self):
        self.validate()
        value = dict(self.preservation, mediaDisposition='known-legacy')
        value['mediaLeaseKnown'] = False
        self.slot['preservationReceipt'] = self.ref('preservation', value)
        with self.assertRaisesRegex(m.Held, 'preservation-state-unknown'):
            self.validate()

    def test_separate_product_and_support_source(self):
        self.assertEqual(self.validate()['CoreCommit'], self.slot['CoreCommit'])
        self.slot['supportSource']['commit'] = m.PRODUCT_COMMIT
        with self.assertRaisesRegex(m.Held, 'support-source'):
            self.validate()

    def test_required_conditions(self):
        cases = [
            ('schema', 'ccr.core-loaded246-slot-readback.v1'), ('slotID', 'host246-old'),
            ('status', 'returned'), ('scope', 'encoder-selftest'), ('ownerThread', 'mock-core'),
            ('userDecisionRef', ''), ('startsAt', (self.now + dt.timedelta(seconds=1)).isoformat()),
            ('startsAt', self.now.replace(tzinfo=None).isoformat()),
            ('expiresAt', (self.now + dt.timedelta(seconds=90)).isoformat()),
            ('expiresAt', (self.now + dt.timedelta(minutes=11)).isoformat()),
            ('CoreMainSHA256', '0' * 64), ('CoreRuntimeSourceFingerprint', '0' * 64)]
        original = copy.deepcopy(self.slot)
        for key, value in cases:
            with self.subTest(key=key, value=value):
                self.slot = copy.deepcopy(original)
                self.slot[key] = value
                with self.assertRaises((m.Held, ValueError)):
                    self.validate()

    def test_each_owner_confirmation_required(self):
        for key in self.slot['confirmations']:
            with self.subTest(owner=key):
                self.slot['confirmations'][key]['confirmed'] = False
                with self.assertRaisesRegex(m.Held, 'confirmation'):
                    self.validate()
                self.slot['confirmations'][key]['confirmed'] = True

    def test_core_proof_boundaries(self):
        original = copy.deepcopy(self.proof)
        cases = [('schema', 'ccr.core-loaded246-slot-readback.v1'), ('scope', 'isolated-core'),
                 ('slotID', 'host246-old'), ('loadedVerifierConfirmed', False), ('enabled', False),
                 ('actualOfficialCLIReadOnly', False), ('leafCount', True), ('leafCount', 0),
                 ('activeVerifierPins', original['rollbackVerifierPins']), ('rollbackVerifierPins', {}),
                 ('observedAtKST', (self.now - dt.timedelta(seconds=121)).isoformat()),
                 ('observedAtKST', (self.now + dt.timedelta(seconds=1)).isoformat()),
                 ('obsidianProcess', {}), ('rendererProcess', {})]
        for key, value in cases:
            with self.subTest(key=key):
                proof = dict(original, **{key: value})
                self.slot['CoreReadbackReceipt'] = self.ref('core', proof)
                with self.assertRaises(m.Held):
                    self.validate()

    def test_unknown_media_input_focus_and_recovery_rejected(self):
        for key in ('mediaLeaseKnown', 'inputOwnerKnown', 'focusPreservationVerified',
                    'remotePreservationVerified', 'voicePreservationVerified', 'pairingPreservationVerified'):
            with self.subTest(key=key):
                self.slot['preservationReceipt'] = self.ref('preservation', dict(self.preservation, **{key: None}))
                with self.assertRaisesRegex(m.Held, 'preservation-state'):
                    self.validate()
        self.slot['preservationReceipt'] = self.ref('preservation', self.preservation)
        self.slot['recoveryReceipt'] = self.ref('recovery', dict(self.recovery, independentRecoveryVerified=False))
        with self.assertRaisesRegex(m.Held, 'independent-recovery'):
            self.validate()

    def test_evidence_tamper_rejected(self):
        Path(self.slot['CoreReadbackReceipt']['path']).write_text('{}')
        with self.assertRaisesRegex(m.Held, 'hash-mismatch'):
            self.validate()

    def test_known247_verifier_is_held_even_with_new_schema(self):
        self.slot['CoreVerifierSHA256'] = m.OLD_CORE_VERIFIER
        self.proof['verifierSHA256'] = m.OLD_CORE_VERIFIER
        self.slot['CoreReadbackReceipt'] = self.ref('core', self.proof)
        with self.assertRaisesRegex(m.Held, 'host249-verifier-not-loaded'):
            self.validate()

    def test_duplicate_and_nonfinite_json(self):
        for raw in ('{"x":1,"x":2}', '{"x":NaN}', '{"x":Infinity}'):
            with self.subTest(raw=raw), self.assertRaises(m.Held):
                m.parse(raw)

    def test_default_and_run_without_slot_have_no_native_effect(self):
        out, err = io.StringIO(), io.StringIO()
        with patch.object(m.Native, 'command', side_effect=AssertionError('native forbidden')), \
             contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            self.assertEqual(m.main([]), 0)
            self.assertEqual(m.main(['--run']), 2)
        self.assertEqual(json.loads(out.getvalue())['effects'], 0)
        self.assertIn('fresh-slot-required', err.getvalue())

    def test_native_stop_rechecks_start_identity_before_signal(self):
        native = m.Native()
        with patch.object(native, 'observe', return_value=dict(self.host, started='reused-pid')), \
             patch.object(os, 'kill') as kill:
            with self.assertRaisesRegex(m.Held, 'identity-changed'):
                native.exact_stop(self.host)
            kill.assert_not_called()

    def test_settings_semantic_journal_and_absence_preserved(self):
        a = plistlib.dumps({'remoteAccess': True, 'CCRHostAudioPrivacyJournal.v2': b'{"a":1,"b":2}'})
        b = plistlib.dumps({'remoteAccess': True, 'CCRHostAudioPrivacyJournal.v2': b'{"b":2,"a":1}'})
        self.assertEqual(m.preference_hashes(a), m.preference_hashes(b))
        changed = plistlib.dumps({'remoteAccess': False, 'CCRHostAudioPrivacyJournal.v2': b'{"a":1,"b":2}'})
        self.assertNotEqual(m.preference_hashes(a), m.preference_hashes(changed))
        self.assertEqual(a, a[:])
        self.assertNotEqual(m.preference_hashes(plistlib.dumps({})),
                            m.preference_hashes(plistlib.dumps({'remoteAccess': False})))

    def test_external_link_rejected(self):
        app = self.root / 'app'
        app.mkdir()
        (app / 'escape').symlink_to(self.root / 'core.json')
        with self.assertRaisesRegex(m.Held, 'link-escapes'):
            m.inventory(app)


    def test_native_core_checks_same_operating_instance_and_live_fingerprint(self):
        native = m.Native()
        rows = [self.proof['obsidianProcess'], self.proof['rendererProcess']]
        live = self.loaded_live()
        def observe(pid):
            return next((dict(r) for r in rows if r['pid'] == pid), None)
        with patch.object(m, 'sha', return_value='d' * 64), \
             patch.object(native, 'observe', side_effect=observe), \
             patch.object(native, 'processes', return_value=rows), \
             patch.object(native, 'command', return_value=(('=> ' + json.dumps(live)).encode(), b'')) as command:
            native.core(self.slot, self.proof)
            self.assertEqual(command.call_args.args[0], '/Applications/Obsidian.app/Contents/MacOS/obsidian-cli')
            live['fingerprint'] = '0' * 64
            command.return_value = (('=> ' + json.dumps(live)).encode(), b'')
            with self.assertRaisesRegex(m.Held, 'loaded-core-changed'):
                native.core(self.slot, self.proof)

    def loaded_live(self):
        return dict(fingerprint=self.slot['CoreRuntimeSourceFingerprint'], enabled=True,
                    leafCount=1, rendererPID=201, provider=dict(
                    runtimeSourceFingerprint=self.proof['runtimeSourceFingerprint'], verifier=dict(
                    moduleSHA256=self.proof['verifierSHA256'],
                    helperSHA256=m.CANDIDATE_PINS['helperSHA256'],
                    helperCodeDirectoryHash=m.CANDIDATE_PINS['helperCDHash'],
                    acceptedHostCodeDirectoryHashes=[m.OLD_CDHASH, m.CANDIDATE_PINS['mainCDHash'],
                    '6d87abcba414d2a43f6a64c3fe250cba39cbd043'])))

    def read_loaded(self, live):
        native = m.Native()
        rows = [self.proof['obsidianProcess'], self.proof['rendererProcess']]
        def observe(pid):
            return next((dict(r) for r in rows if r['pid'] == pid), None)
        def query(*args):
            result = live if 'provider:' in args[-1] else {k: v for k, v in live.items() if k != 'provider'}
            return ('result => ' + json.dumps(result)).encode(), b''
        with patch.object(m, 'sha', return_value=self.slot['CoreVerifierSHA256']), \
             patch.object(native, 'observe', side_effect=observe), \
             patch.object(native, 'processes', return_value=rows), \
             patch.object(native, 'command', side_effect=query) as command:
            native.core(self.slot, self.proof)
            code = command.call_args.args[-1]
            self.assertIn('provider:p?.commandGateway?.provider?.diagnostic?.()', code)
            self.assertNotIn('require(', code)

    def test_loaded_diagnostic_accepts_exact249_247_and_existing248(self):
        live = self.loaded_live()
        self.read_loaded(live)
        live['provider']['verifier']['acceptedHostCodeDirectoryHashes'].reverse()
        self.read_loaded(live)

    def test_loaded_diagnostic_rejects_memory_disk_mismatch(self):
        live = self.loaded_live()
        live['provider']['verifier']['moduleSHA256'] = m.OLD_CORE_VERIFIER
        with self.assertRaisesRegex(m.Held, 'loaded-verifier-module-mismatch'):
            self.read_loaded(live)

    def test_loaded_diagnostic_rejects_wrong_provider_fingerprint(self):
        live = self.loaded_live()
        live['provider']['runtimeSourceFingerprint'] = '0' * 64
        with self.assertRaisesRegex(m.Held, 'loaded-provider-changed'):
            self.read_loaded(live)

    def test_loaded_diagnostic_rejects_helper_mismatch(self):
        for key in ('helperSHA256', 'helperCodeDirectoryHash'):
            live = self.loaded_live()
            live['provider']['verifier'][key] = '0' * (64 if key == 'helperSHA256' else 40)
            with self.subTest(field=key), self.assertRaisesRegex(m.Held, 'loaded-verifier-helper-mismatch'):
                self.read_loaded(live)

    def test_loaded_diagnostic_requires_both_pins(self):
        for pins in ([m.OLD_CDHASH], [m.CANDIDATE_PINS['mainCDHash']], None, True, 'old247', ['invalid']):
            live = self.loaded_live()
            live['provider']['verifier']['acceptedHostCodeDirectoryHashes'] = pins
            with self.subTest(pins=pins), self.assertRaisesRegex(m.Held, 'host249-verifier-not-loaded'):
                self.read_loaded(live)

    def test_loaded_diagnostic_single_pin_shape_is_held_with_matching_disk_and_proof(self):
        self.slot['CoreMainSHA256'] = self.slot['CoreVerifierSHA256'] = m.OLD_CORE_VERIFIER
        self.proof['verifierSHA256'] = m.OLD_CORE_VERIFIER
        live = self.loaded_live()
        verifier = live['provider']['verifier']
        verifier.pop('acceptedHostCodeDirectoryHashes')
        verifier['hostCodeDirectoryHash'] = m.OLD_CDHASH
        with self.assertRaisesRegex(m.Held, 'host249-verifier-not-loaded'):
            self.read_loaded(live)

    def test_loaded_diagnostic_single_pin_precheck_needs_no_invented249_proof(self):
        self.slot['CoreMainSHA256'] = self.slot['CoreVerifierSHA256'] = m.OLD_CORE_VERIFIER
        self.proof['verifierSHA256'] = m.OLD_CORE_VERIFIER
        live = self.loaded_live()
        self.proof.pop('rollbackVerifierPins')
        verifier = live['provider']['verifier']
        verifier.pop('acceptedHostCodeDirectoryHashes')
        verifier['hostCodeDirectoryHash'] = m.OLD_CDHASH
        with self.assertRaisesRegex(m.Held, 'host249-verifier-not-loaded'):
            self.read_loaded(live)

    def test_loaded_diagnostic_missing_provider_or_verifier_is_held(self):
        for provider, reason in ((None, 'loaded-provider-changed'),
                                (dict(runtimeSourceFingerprint=self.proof['runtimeSourceFingerprint']),
                                 'loaded-verifier-diagnostic-missing')):
            live = self.loaded_live()
            live['provider'] = provider
            with self.subTest(provider=provider), self.assertRaisesRegex(m.Held, reason):
                self.read_loaded(live)

    def test_loaded_diagnostic_wrong_renderer_cannot_supply_valid_pins(self):
        live = self.loaded_live()
        live['rendererPID'] = 999
        with self.assertRaisesRegex(m.Held, 'loaded-core-changed'):
            self.read_loaded(live)

    def test_confirmation_references_must_be_nonempty_strings(self):
        for value in (None, '', '  ', True, 1, {'unresolved': True}, ['message-ref']):
            for owner in self.slot['confirmations']:
                self.slot['confirmations'][owner]['confirmationRef'] = value
                with self.subTest(owner=owner, value=value), self.assertRaisesRegex(m.Held, 'confirmation'):
                    self.validate()
                self.slot['confirmations'][owner]['confirmationRef'] = 'mock-only'
            self.proof['confirmationRef'] = value
            self.slot['CoreReadbackReceipt'] = self.ref('core', self.proof)
            with self.subTest(core=value), self.assertRaisesRegex(m.Held, 'core-owner-proof'):
                self.validate()
            self.proof['confirmationRef'] = 'mock-only'
            self.slot['CoreReadbackReceipt'] = self.ref('core', self.proof)
            self.slot['userDecisionRef'] = value
            with self.subTest(decision=value), self.assertRaisesRegex(m.Held, 'user-decision'):
                self.validate()
            self.slot['userDecisionRef'] = 'mock-only-not-an-approval'

    def test_confirmation_validation_is_not_owner_authentication(self):
        self.validate()
        self.slot['ownerThread'] = '  '
        with self.assertRaisesRegex(m.Held, 'three-current-owners'):
            self.validate()

    def test_core_pid_start_change_rejected_before_cli(self):
        native = m.Native()
        reused = dict(self.proof['obsidianProcess'], started='different-start')
        with patch.object(m, 'sha', return_value='d' * 64), \
             patch.object(native, 'observe', return_value=reused), \
             patch.object(native, 'command') as command:
            with self.assertRaisesRegex(m.Held, 'identity-changed'):
                native.core(self.slot, self.proof)
            command.assert_not_called()

    def test_native_sources_are_verified_separately(self):
        native = m.Native()
        for key, support in (('productSource', False), ('supportSource', True)):
            item = self.slot[key]
            def command(*args, **kw):
                if args[0] == '/Users/ambrion/.local/bin/codex-source-guard':
                    return b'{}', b''
                if args[-1] == 'HEAD':
                    return item['commit'].encode(), b''
                if args[-1] == 'HEAD^{tree}':
                    return item['tree'].encode(), b''
                if args[-1] == '--show-current':
                    return m.SUPPORT_BRANCH.encode(), b''
                return b'', b''
            with self.subTest(source=key), patch.object(native, 'command', side_effect=command) as mocked:
                native.source(item, support=support)
                verify = [c for c in mocked.call_args_list if c.args[0].endswith('codex-source-guard')]
                self.assertEqual(verify[0].args[3], item['repo'])
                self.assertEqual(verify[0].args[-1], item['receipt']['path'])

    def test_strict_signature_checks_team_and_requirement(self):
        native = m.Native()
        requirement = ('identifier "com.ambrion.sillcanvas.mac" and anchor apple generic and '
                       'certificate leaf[subject.CN] = "Apple Development: TAEWAN KANG (X6V8DN2VJ3)" and '
                       'certificate 1[field.1.2.840.113635.100.6.2.1] /* exists */')
        text = ('CodeDirectory v=1 flags=0x10000(runtime)\nIdentifier=' + m.BUNDLE +
                '\nTeamIdentifier=' + m.TEAM + '\nCDHash=' + m.CANDIDATE_PINS['mainCDHash'] +
                '\ndesignated => ' + requirement + '\n')
        with patch.object(native, 'command', side_effect=[(b'', b''), (b'', text.encode())]) as command:
            native.signature(m.CANDIDATE, m.CANDIDATE_PINS['mainCDHash'])
            self.assertIn('--strict', command.call_args_list[0].args)
            self.assertIn('--deep', command.call_args_list[0].args)
        with patch.object(native, 'command', side_effect=[(b'', b''), (b'', text.replace(m.TEAM, 'WRONG').encode())]):
            with self.assertRaisesRegex(m.Held, 'signature-mismatch'):
                native.signature(m.CANDIDATE, m.CANDIDATE_PINS['mainCDHash'])

    def test_native_timeout_remains_effect_unconfirmed(self):
        native = m.Native()
        timeout = subprocess.TimeoutExpired('mock-program', 20, stderr=b'mock-only')
        with patch.object(m.subprocess, 'run', side_effect=timeout):
            with self.assertRaisesRegex(m.Held, 'effect-unconfirmed') as error:
                native.command('/usr/bin/open', '-g', '-a', str(m.APP))
        self.assertTrue(error.exception.details['timedOut'])

    def test_command_failure_records_stderr_hash_without_text(self):
        native = m.Native()
        class Result:
            returncode = 7
            stdout = b''
            stderr = b'mock-sensitive-output'
        with patch.object(m.subprocess, 'run', return_value=Result()):
            with self.assertRaises(m.Held) as error:
                native.command('/usr/bin/codesign', '--verify', 'mock-only')
        self.assertEqual(error.exception.details['exitCode'], 7)
        self.assertNotIn('mock-sensitive-output', str(error.exception.details))
        self.assertEqual(len(error.exception.details['stderrSHA256']), 64)


class ObserveRaceTests(unittest.TestCase):
    def row(self):
        return dict(pid=42, ppid=1, executable='/mock/owned')

    def failed(self, code=1, stdout=b'', stderr=b''):
        return m.Held('native-command-failed', dict(program='/bin/ps', exitCode=code,
                      stdoutSHA256=hashlib.sha256(stdout).hexdigest(),
                      stderrSHA256=hashlib.sha256(stderr).hexdigest()))

    def test_exit1_empty_rechecks_process_list_before_absence(self):
        native = m.Native()
        with patch.object(native, 'processes', side_effect=[[self.row()], []]) as listing, \
             patch.object(native, 'command', side_effect=self.failed()):
            self.assertIsNone(native.observe(42))
        self.assertEqual(listing.call_count, 2)

    def test_pid_present_or_reused_after_exit1_is_rejected(self):
        for row in (self.row(), dict(self.row(), executable='/mock/reused')):
            native = m.Native()
            with patch.object(native, 'processes', side_effect=[[self.row()], [row]]), \
                 patch.object(native, 'command', side_effect=self.failed()):
                with self.assertRaisesRegex(m.Held, 'process-exit-unconfirmed'):
                    native.observe(42)

    def test_other_exit_nonempty_output_or_stderr_is_not_absence(self):
        for error in (self.failed(2), self.failed(stdout=b'partial'), self.failed(stderr=b'error')):
            native = m.Native()
            with patch.object(native, 'processes', return_value=[self.row()]) as listing, \
                 patch.object(native, 'command', side_effect=error):
                with self.assertRaisesRegex(m.Held, 'native-command-failed'):
                    native.observe(42)
                self.assertEqual(listing.call_count, 1)

    def test_second_process_list_error_is_not_absence(self):
        native = m.Native()
        with patch.object(native, 'processes', side_effect=[[self.row()], self.failed(2)]), \
             patch.object(native, 'command', side_effect=self.failed()):
            with self.assertRaisesRegex(m.Held, 'native-command-failed'):
                native.observe(42)

    def test_empty_success_start_identity_is_rejected(self):
        native = m.Native()
        with patch.object(native, 'processes', return_value=[self.row()]), \
             patch.object(native, 'command', return_value=(b'', b'')):
            with self.assertRaisesRegex(m.Held, 'process-start-identity-missing'):
                native.observe(42)

    def test_real_command_envelope_keeps_empty_stdout_evidence(self):
        result = type('Result', (), dict(returncode=1, stdout=b'', stderr=b''))()
        native = m.Native()
        with patch.object(native, 'processes', side_effect=[[self.row()], []]), \
             patch.object(m.subprocess, 'run', return_value=result):
            self.assertIsNone(native.observe(42))


class StaticReceiptTests(unittest.TestCase):
    def setUp(self):
        self.raw = (m.EVIDENCE / 'candidate249.json').read_bytes()
        self.assertEqual(hashlib.sha256(self.raw).hexdigest(), m.EVIDENCE_PINS['candidate249.json'])
        self.receipt = json.loads(self.raw)
        self.new = m.parse((m.EVIDENCE / 'candidate249-inventory.json').read_bytes())
        self.old = m.parse((m.EVIDENCE / 'rollback247-inventory.json').read_bytes())
        self.slot = dict(candidate=dict(inventorySHA256=m.digest(self.new)))

    def consume(self, receipt):
        parse, digest = m.parse, m.digest
        def fixture_parse(raw):
            return copy.deepcopy(receipt) if raw == self.raw else parse(raw)
        def fixture_inventory(path):
            self.assertIn(path, (m.ROLLBACK, m.CANDIDATE))
            return self.old if path == m.ROLLBACK else self.new
        with patch.object(m, 'parse', side_effect=fixture_parse), \
             patch.object(m, 'inventory', side_effect=fixture_inventory), \
             patch.object(m, 'digest', side_effect=lambda rows: m.OLD_INVENTORY if rows is self.old else digest(rows)):
            return m.static_artifacts(self.slot)

    def test_actual_nested_signed_receipt_is_consumed(self):
        self.assertNotIn('mainCDHash', self.receipt)
        self.assertNotIn('helperCDHash', self.receipt)
        self.assertEqual(self.consume(self.receipt), (self.new, self.old))

    def test_nested_cdhash_tampering_is_rejected_despite_correct_flat_fields(self):
        for field in ('signature', 'helperSignature'):
            receipt = copy.deepcopy(self.receipt)
            receipt.update(mainCDHash=m.CANDIDATE_PINS['mainCDHash'], helperCDHash=m.CANDIDATE_PINS['helperCDHash'])
            receipt[field]['CDHash'] = '0' * 40
            with self.subTest(field=field), self.assertRaisesRegex(m.Held, 'recorded-candidate-mismatch'):
                self.consume(receipt)

    def test_missing_or_invalid_nested_signature_is_rejected(self):
        for field in ('signature', 'helperSignature'):
            for bad in ('missing-cdhash', 'missing-signature', None, []):
                receipt = copy.deepcopy(self.receipt)
                if bad == 'missing-cdhash':
                    receipt[field].pop('CDHash')
                elif bad == 'missing-signature':
                    receipt.pop(field)
                else:
                    receipt[field] = bad
                with self.subTest(field=field, bad=bad), self.assertRaisesRegex(m.Held, 'recorded-candidate-mismatch'):
                    self.consume(receipt)

    def test_top_level_executable_sha_pins_remain_required(self):
        for field in ('mainSHA256', 'helperSHA256'):
            receipt = copy.deepcopy(self.receipt)
            receipt[field] = '0' * 64
            with self.subTest(field=field), self.assertRaisesRegex(m.Held, 'recorded-candidate-mismatch'):
                self.consume(receipt)


    def test_249_rollback_record_has_its_own_source_and_no_runtime_success(self):
        raw = (m.EVIDENCE / 'rollback247-readback.json').read_bytes()
        original = json.loads(raw)
        for field, bad in [('installedBuild', '246'), ('sourceCommit', m.PRODUCT_COMMIT),
                           ('runtimeRollbackVerified', True), ('sameFullInventory', False),
                           ('inventorySHA256', '0' * 64), ('rollback', str(m.CANDIDATE)),
                           ('actualSignature', {}), ('rollbackSignature', None)]:
            changed = dict(original, **{field: bad})
            parse = m.parse
            def altered(data):
                return changed if data == raw else parse(data)
            with self.subTest(field=field), patch.object(m, 'parse', side_effect=altered), \
                 self.assertRaisesRegex(m.Held, 'recorded-rollback-mismatch'):
                self.consume(self.receipt)


class AppLockTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(dir=OUTPUT)
        self.root = Path(self.tmp.name).resolve()
        self.lock = self.root / 'fixed-app.lock'

    def tearDown(self):
        self.tmp.cleanup()

    def child(self, hold=False):
        return subprocess.Popen([sys.executable, '-B', str(Path(__file__).resolve()),
                    '--lock-child' if hold else '--lock-probe', str(self.lock)],
                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    def probe(self):
        child = self.child()
        stdout, stderr = child.communicate(timeout=5)
        self.assertEqual(child.returncode, 2, stderr)
        self.assertEqual(stdout.strip(), 'app-resource-busy')

    def test_lock_excludes_another_process_and_slot_before_validation(self):
        holder = self.child(hold=True)
        try:
            readable, _, _ = select.select([holder.stdout], [], [], 5)
            self.assertTrue(readable, 'fixture child handshake missing')
            self.assertEqual(holder.stdout.readline().strip(), 'locked')
            with patch.object(m, 'APP_LOCK', self.lock), patch.object(m, 'load_slot') as validate:
                for slot in ('host249-slotA', 'host249-slotB'):
                    with self.subTest(slot=slot), self.assertRaisesRegex(m.Held, 'app-resource-busy'):
                        m.execute(self.root / slot, 'mock-only')
                validate.assert_not_called()
            self.probe()
        finally:
            holder.communicate(input='release\n', timeout=5)
        self.assertEqual(holder.returncode, 0)

    def test_no_ttl_break_or_new_nonce_and_process_exit_releases_same_inode(self):
        holder = self.child(hold=True)
        try:
            readable, _, _ = select.select([holder.stdout], [], [], 5)
            self.assertTrue(readable)
            self.assertEqual(holder.stdout.readline().strip(), 'locked')
            original = m.inode(self.lock)
            os.utime(self.lock, (1, 1))
            self.probe()
            self.assertEqual(m.inode(self.lock), original)
        finally:
            holder.communicate(input='release\n', timeout=5)
        with m.app_lock(self.lock):
            self.assertEqual(m.inode(self.lock), original)
        self.assertTrue(self.lock.exists())

    def test_execute_holds_lock_through_rollback_and_settlement(self):
        phases = []
        def action(*args):
            for phase in ('first-validation', 'effect-boundary', 'rollback', 'failure-settlement'):
                phases.append(phase)
                self.probe()
            raise m.Held('mock-settled-failure')
        with patch.object(m, 'APP_LOCK', self.lock), patch.object(m, '_execute_locked', side_effect=action):
            with self.assertRaisesRegex(m.Held, 'mock-settled-failure'):
                m.execute(self.root / 'host249-new-slot', 'mock-only')
        self.assertEqual(len(phases), 4)
        with m.app_lock(self.lock):
            self.assertTrue(self.lock.exists())

    def test_resume_delegation_stays_inside_same_app_lock(self):
        reference = dict(path='mock-only',sha256='mock-only')
        def action(*args):
            self.assertEqual(args, ('mock-slot','mock-sha',reference))
            with self.assertRaisesRegex(m.Held,'app-resource-busy'):
                with m.app_lock(self.lock):
                    self.fail('resume released resource lock early')
            return 'mock-settled'
        with patch.object(m,'APP_LOCK',self.lock),patch.object(m,'_execute_locked',side_effect=action):
            self.assertEqual(m.execute('mock-slot','mock-sha',reference),'mock-settled')

    def test_symlink_cannot_change_resource_lock(self):
        target = self.root / 'other'
        target.write_text('fixture-only')
        self.lock.symlink_to(target)
        with self.assertRaises(OSError):
            with m.app_lock(self.lock):
                self.fail('symlink lock accepted')
        self.assertEqual(target.read_text(), 'fixture-only')


class StorageRouteTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(dir=OUTPUT)
        self.root = Path(self.tmp.name).resolve()
        self.base = self.root / 'CCR-Vision'
        self.output = self.base / 'host249-development-cutover-20261211'
        self.output.mkdir(parents=True)
        self.target = self.output
        self.evidence = self.output / 'existing-evidence.json'
        self.evidence.write_text('mock-existing-evidence')
        self.updates = self.root / 'updates'
        self.updates.mkdir()
        self.slot = dict(slotID='host249-storage-mock', ownerThread='mock-root',
                         CoreOwnerThread='mock-core', iPadOwnerThread='mock-ipad',
                         productSource={}, supportSource={}, candidate={},
                         CoreReadbackReceipt={'sha256': '0' * 64},
                         preservationReceipt={'sha256': '0' * 64}, recoveryReceipt={'sha256': '0' * 64})
        self.native = unittest.mock.Mock()
        self.dispatch = unittest.mock.Mock(side_effect=m.Held('mock-stop-before-host-effects'))

    def tearDown(self):
        self.tmp.cleanup()

    def response(self, payload, command_error=None):
        def command(*args, **kwargs):
            if command_error:
                raise command_error
            return (payload if isinstance(payload, bytes) else json.dumps(payload).encode()), b''
        self.native.command.side_effect = command
        with patch.object(m, 'OUTPUT', self.target), patch.object(m, 'UPDATES', self.updates), \
             patch.object(m, 'load_slot', return_value=self.slot), \
             patch.object(m, 'validate_slot', return_value={}), \
             patch.object(m, 'static_artifacts', return_value=({}, {})), \
             patch.object(m, 'Native', return_value=self.native), \
             patch.object(m, 'run_transaction', self.dispatch):
            return m._execute_locked(self.root / 'mock-slot.json', 'mock-slot-sha')

    def good(self):
        return dict(category='development-output', path=str(self.target.parent), source_retained=True)

    def assert_before_intent_and_effects(self):
        self.dispatch.assert_not_called()
        self.assertFalse((self.output / self.slot['slotID']).exists())
        self.assertEqual(self.evidence.read_text(), 'mock-existing-evidence')

    def test_existing_output_uses_base_route_and_preserves_evidence(self):
        with self.assertRaisesRegex(m.Held, 'mock-stop-before-host-effects'):
            self.response(self.good())
        self.native.command.assert_called_once_with('/Users/ambrion/.local/bin/storage-route',
                    'path', 'development-output', '--project', 'CCR-Vision')
        self.dispatch.assert_called_once()
        self.assertEqual(self.evidence.read_text(), 'mock-existing-evidence')
        self.assertTrue((self.output / self.slot['slotID'] / 'events.jsonl').is_file())

    def test_exit0_destination_exists_error_is_held_without_keyerror(self):
        with self.assertRaisesRegex(m.Held, 'output-route-'):
            self.response(dict(error='DESTINATION_EXISTS', originals_preserved=True))
        self.assert_before_intent_and_effects()

    def test_errors_uuid_missing_path_wrong_base_or_types_are_rejected(self):
        cases = [dict(error='UUID_MISMATCH', originals_preserved=True),
                 dict(self.good(), error='UUID_MISMATCH'),
                 dict(category='development-output'), dict(self.good(), path=None),
                 dict(self.good(), path=True), dict(self.good(), path=13),
                 dict(self.good(), path='relative'), dict(self.good(), path=str(self.root)),
                 dict(self.good(), category='asset'), [], None]
        for payload in cases:
            with self.subTest(payload=payload), self.assertRaisesRegex(m.Held, 'output-route-'):
                self.response(payload)
            self.assert_before_intent_and_effects()

    def test_malformed_json_and_command_failure_are_rejected(self):
        with self.assertRaises(ValueError):
            self.response(b'not-json')
        self.assert_before_intent_and_effects()
        with self.assertRaisesRegex(m.Held, 'native-command-failed'):
            self.response(self.good(), command_error=m.Held('native-command-failed'))
        self.assert_before_intent_and_effects()

    def test_missing_base_and_symlink_output_are_rejected(self):
        self.target = self.root / 'missing-base' / self.output.name
        with self.assertRaisesRegex(m.Held, 'output-route-'):
            self.response(self.good())
        self.assertFalse(self.target.parent.exists())
        self.assert_before_intent_and_effects()
        self.target = self.base / 'output-alias'
        self.target.symlink_to(self.output, target_is_directory=True)
        with self.assertRaisesRegex(m.Held, 'output-route-'):
            self.response(self.good())
        self.assert_before_intent_and_effects()
        alias = self.root / 'base-alias'
        alias.symlink_to(self.base, target_is_directory=True)
        self.target = alias / self.output.name
        with self.assertRaisesRegex(m.Held, 'output-route-'):
            self.response(self.good())
        self.assert_before_intent_and_effects()
        self.target = self.base / 'output-file'
        self.target.write_text('mock-original-file')
        with self.assertRaisesRegex(m.Held, 'output-route-'):
            self.response(self.good())
        self.assertEqual(self.target.read_text(), 'mock-original-file')
        self.assert_before_intent_and_effects()

    def test_same_failed_slot_intent_is_preserved_and_cannot_repeat(self):
        with self.assertRaisesRegex(m.Held, 'mock-stop-before-host-effects'):
            self.response(self.good())
        journal = self.output / self.slot['slotID'] / 'events.jsonl'
        before = journal.read_bytes()
        self.dispatch.reset_mock()
        with self.assertRaises(FileExistsError):
            self.response(self.good())
        self.dispatch.assert_not_called()
        self.assertEqual(journal.read_bytes(), before)
        self.assertEqual(self.evidence.read_text(), 'mock-existing-evidence')


class FakeNative:
    def __init__(self, app, candidate, rollback, old, new):
        self.app, self.candidate, self.rollback = app, candidate, rollback
        self.old, self.new = old, new
        self.host = self.row(100, 'mock247')
        self.child = self.childrow(101, self.host)
        self.prefs = {k: 'mock-hash' for k in m.PREFERENCE_KEYS}
        self.stops, self.launches = [], []
        self.fail_ready = False
        self.fail_rollback = False
        self.change_prefs = False
        self.reuse_pid = False
        self.tamper_copy = False

    def row(self, pid, start):
        return dict(pid=pid, ppid=1, executable=str(self.app / m.MAIN), started=start)

    def childrow(self, pid, host):
        return dict(pid=pid, ppid=host['pid'], executable=str(self.app / m.NODE), started=host['started'] + '-relay')

    def observe(self, pid):
        if self.host and self.host['pid'] == pid:
            return dict(self.host, started='pid-reused') if self.reuse_pid else dict(self.host)
        if self.child and self.child['pid'] == pid:
            return dict(self.child)
        return None

    def hosts(self):
        return [dict(self.host)] if self.host else []

    def children(self, host, allow_empty=False):
        m.same_process(self.host, host)
        return [dict(self.child)]

    def preferences(self):
        return dict(self.prefs)

    def verify_app(self, path, rows, build, cdhash):
        m.need(m.inventory(path) == rows, 'whole-inventory-mismatch')

    def exact_stop(self, row):
        actual = self.observe(row['pid'])
        if actual:
            m.same_process(actual, row)
            self.stops.append(row['pid'])
            if row['executable'] == str(self.app / m.MAIN):
                self.host = None
                self.child = None
            else:
                self.child = None
            return True
        return False

    def wait_absent(self, rows):
        m.need(all(self.observe(r['pid']) is None for r in rows), 'process-remains')

    def copy_stage(self, source, target):
        shutil.copytree(source, target)
        if self.tamper_copy:
            (target / m.MAIN).write_text('corrupted')

    def launch(self):
        build = (self.app / 'build').read_text()
        self.launches.append(build)
        if build == '247' and self.fail_rollback:
            raise m.Held('mock-rollback-launch-failed')
        self.host = self.row(200 if build == '249' else 300, 'mock' + build)
        self.child = self.childrow(self.host['pid'] + 1, self.host)
        if build == '249' and self.change_prefs:
            self.prefs['remoteAccess'] = 'changed'

    def launched_identity(self):
        return dict(self.host)

    def ready(self, rows, build):
        if build == '249' and self.fail_ready:
            raise m.Held('mock-readiness-failed')
        return dict(self.host), [dict(self.child)]


class TransactionTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(dir=OUTPUT)
        self.root = Path(self.tmp.name).resolve()
        self.app, self.candidate, self.rollback = (self.root / n for n in ('app', 'candidate', 'rollback'))
        for path, build in ((self.app, '247'), (self.candidate, '249'), (self.rollback, '247')):
            (path / 'Contents/MacOS').mkdir(parents=True)
            (path / m.MAIN).write_text('mock-binary-' + build)
            (path / 'build').write_text(build)
        self.old, self.new = m.inventory(self.app), m.inventory(self.candidate)
        self.native = FakeNative(self.app, self.candidate, self.rollback, self.old, self.new)
        self.slot = dict(current247=copy.deepcopy(self.native.host))
        self.stage = self.root / 'work/candidate/CCR Sill.app'
        self.backup = self.root / 'work/original247.app'
        self.journal = m.Journal(self.root / 'journal', 'mock-slot-hash')
        self.refresh_calls = 0
        self.patches = [patch.object(m, 'APP', self.app), patch.object(m, 'CANDIDATE', self.candidate),
                        patch.object(m, 'ROLLBACK', self.rollback)]
        for p in self.patches:
            p.start()

    def tearDown(self):
        for p in reversed(self.patches):
            p.stop()
        self.tmp.cleanup()

    def refresh(self):
        self.refresh_calls += 1

    def run_tx(self):
        m.run_transaction(self.native, self.slot, self.refresh, self.new, self.old,
                          self.journal, self.stage, self.backup)

    def enable_media(self):
        intent = self.root / 'intent.json'
        owner = 'a' * 64
        state = dict(schemaVersion=1, revision='7', intent=dict(pairedDeviceId=owner,
                     intentId='11111111-1111-4111-8111-111111111111', intentRevision='2',
                     intentGeneration='22222222-2222-4222-8222-222222222222', inputDesired=False,
                     outputDesired=False, sentryDesired=False, localMutedDesired=True),
                     devices={owner:dict(pairingGeneration='33333333-3333-4333-8333-333333333333',
                     intentRevision='2', requestHash='b' * 64, bindingRevision='10',
                     transportId='44444444-4444-4444-8444-444444444444')})
        intent.write_text(json.dumps(state))
        intent.chmod(0o600)
        self.patches.append(patch.object(m, 'INTENT_FILE', intent))
        self.patches[-1].start()
        durable = dict(fixedpath=str(intent), sha256=m.sha(intent),
                       desired=dict(input=False, output=False, sentry=False, localMuted=True))
        preservation = dict(mediaDisposition=m.MEDIA_SHUTDOWN, durableIntent=durable,
                            inputOwnerKnown=False, baselineCaptured=dict(core='mock-ref', root='mock-ref'))
        path = self.root / 'preservation.json'
        path.write_text(json.dumps(preservation))
        self.slot['preservationReceipt'] = dict(path=str(path), sha256=m.sha(path))
        self.native.intent = m.Native().intent
        return intent, durable

    def resume_metadata(self, intent, revision='11'):
        state = json.loads(intent.read_text())
        peer = state['devices'][state['intent']['pairedDeviceId']]
        peer.update(bindingRevision=revision, transportId='55555555-5555-4555-8555-555555555555')
        intent.write_text(json.dumps(state, sort_keys=True))

    def test_resume_recent_connection_cache_is_metadata_at_every_phase(self):
        self.enable_media()
        original = self.native.preferences
        count = 0
        def cache_changed():
            nonlocal count
            count += 1
            self.native.prefs['remoteDevicesSeen'] = 'mock-cache-' + str(count)
            return original()
        with patch.object(self.native, 'preferences', cache_changed):
            self.run_tx()
        self.assertTrue(self.journal.state['startupReadiness'])
        self.assertTrue(self.journal.state['remoteDevicesSeenChanged'])
        self.assertTrue(self.journal.state['nonCachePreferencesPreserved'])
        rows = [json.loads(line) for line in self.journal.path.read_text().splitlines()]
        snapshots = [r['preferenceHashes'] for r in rows if r['event'] == 'preferences-observed']
        self.assertTrue(snapshots)
        self.assertTrue(all(set(v) == set(m.PREFERENCE_KEYS) for v in snapshots))
        self.assertNotEqual(self.native.prefs['remoteDevicesSeen'], self.journal.state['preferencesBefore']['remoteDevicesSeen'])

    def test_resume_transport_forward_progress_keeps_canonical_intent(self):
        intent, durable = self.enable_media()
        original = self.native.ready
        def resume(rows, build):
            result = original(rows, build)
            if build == '249':
                self.resume_metadata(intent)
            return result
        with patch.object(self.native, 'ready', resume):
            self.run_tx()
        self.assertNotEqual(m.sha(intent), durable['sha256'])
        self.assertTrue(self.journal.state['intentRawSHAChanged'])
        self.assertTrue(self.journal.state['startupReadiness'])
        rows = [json.loads(line) for line in self.journal.path.read_text().splitlines()]
        observations = [r for r in rows if r['event'] == 'durable-intent-verified']
        self.assertEqual(len({r['intentDigest'] for r in observations}), 1)
        self.assertEqual(observations[-1]['bindingRevision'], '11')
        self.assertEqual(observations[-1]['forwardingStateRevision'], '7')

    def test_resume_metadata_during_failed_candidate_allows_verified_rollback(self):
        intent, durable = self.enable_media()
        original = self.native.ready
        def resume(rows, build):
            if build == '249':
                self.resume_metadata(intent)
                raise m.Held('mock-readiness-failed')
            self.resume_metadata(intent, '12')
            self.native.prefs['remoteDevicesSeen'] = 'mock-reconnected-cache'
            return original(rows, build)
        with patch.object(self.native, 'ready', resume), self.assertRaisesRegex(m.Held, '^cutover-failed$'):
            self.run_tx()
        self.assertTrue(self.journal.state['runtimeRollbackVerified'])
        self.assertTrue(self.journal.state['remoteDevicesSeenChanged'])
        self.assertNotEqual(m.sha(intent), durable['sha256'])
        self.assertEqual(self.journal.state['intentPhase'], 'rollback-ready')

    def test_resume_user_intent_identity_revision_generation_and_desired_changes_are_rejected(self):
        intent, durable = self.enable_media()
        original = json.loads(intent.read_text())
        baseline = self.native.intent(durable)
        changes = [('pairedDeviceId', 'c' * 64), ('intentId', '66666666-6666-4666-8666-666666666666'),
                   ('intentRevision', '3'), ('intentGeneration', '77777777-7777-4777-8777-777777777777'),
                   ('inputDesired', True), ('outputDesired', True), ('sentryDesired', True), ('localMutedDesired', False)]
        for key, value in changes:
            state = copy.deepcopy(original)
            state['intent'][key] = value
            intent.write_text(json.dumps(state))
            with self.subTest(field=key), self.assertRaisesRegex(m.Held, 'durable-user-intent-changed') as failure:
                self.native.intent(durable, baseline=baseline)
            self.assertEqual(failure.exception.details['sha256'], m.sha(intent))
            self.assertNotEqual(failure.exception.details['intentDigest'], baseline['intentDigest'])

    def test_resume_user_intent_change_after_ready_is_reconciled_without_overwrite(self):
        intent, durable = self.enable_media()
        original = self.native.ready
        def change(rows, build):
            result = original(rows, build)
            if build == '249':
                state = json.loads(intent.read_text())
                state['intent']['intentRevision'] = '3'
                intent.write_text(json.dumps(state))
            return result
        with patch.object(self.native, 'ready', change), self.assertRaisesRegex(m.Held, 'reconciliation-required'):
            self.run_tx()
        self.assertEqual(json.loads(intent.read_text())['intent']['intentRevision'], '3')
        self.assertFalse(self.journal.state['runtimeRollbackVerified'])
        self.assertEqual(self.journal.state['rollbackFailureType'], 'durable-user-intent-changed')
        self.assertIsNotNone(self.journal.state['intentObservation']['sha256'])

    def test_resume_unknown_state_or_pairing_changes_remain_strict(self):
        intent, durable = self.enable_media()
        original = json.loads(intent.read_text())
        baseline = self.native.intent(durable)
        for change in ('state-revision', 'pairing-generation', 'request-hash', 'new-device', 'provider-actions'):
            state = copy.deepcopy(original)
            peer = state['devices'][state['intent']['pairedDeviceId']]
            if change == 'state-revision':
                state['revision'] = '8'
            elif change == 'pairing-generation':
                peer['pairingGeneration'] = '88888888-8888-4888-8888-888888888888'
            elif change == 'request-hash':
                peer['requestHash'] = 'c' * 64
            elif change == 'new-device':
                state['devices']['d' * 64] = copy.deepcopy(peer)
            else:
                state['providerActions'] = []
            intent.write_text(json.dumps(state))
            with self.subTest(change=change), self.assertRaisesRegex(m.Held, 'durable-forwarding-state-changed'):
                self.native.intent(durable, baseline=baseline)

    def test_resume_transport_regression_or_invalid_metadata_is_rejected(self):
        intent, durable = self.enable_media()
        original = json.loads(intent.read_text())
        baseline = self.native.intent(durable)
        for revision, transport in [('9','55555555-5555-4555-8555-555555555555'),
                                    ('10','55555555-5555-4555-8555-555555555555'),
                                    ('11',None), ('11','invalid'), ('-1',None)]:
            state = copy.deepcopy(original)
            state['devices'][state['intent']['pairedDeviceId']].update(bindingRevision=revision, transportId=transport)
            intent.write_text(json.dumps(state))
            with self.subTest(revision=revision, transport=transport), self.assertRaises(m.Held):
                self.native.intent(durable, baseline=baseline)

    def test_resume_null_transport_key_cannot_be_deleted(self):
        intent, durable = self.enable_media()
        state = json.loads(intent.read_text())
        peer = state['devices'][state['intent']['pairedDeviceId']]
        peer.update(bindingRevision='0', transportId=None)
        intent.write_text(json.dumps(state))
        durable['sha256'] = m.sha(intent)
        baseline = self.native.intent(durable)
        self.assertEqual(baseline['bindingRevision'], '0')
        self.assertEqual(baseline['transportIdDigest'], m.digest(None))
        del peer['transportId']
        intent.write_text(json.dumps(state))
        with self.assertRaisesRegex(m.Held, 'durable-transport-metadata-invalid'):
            self.native.intent(durable, baseline=baseline)

    def test_resume_reordered_json_keeps_semantics_and_records_new_raw_sha(self):
        intent, durable = self.enable_media()
        baseline = self.native.intent(durable)
        state = json.loads(intent.read_text())
        intent.write_text(json.dumps(state, sort_keys=True, indent=2))
        observed = self.native.intent(durable, baseline=baseline)
        self.assertNotEqual(observed['sha256'], baseline['sha256'])
        self.assertEqual(observed['intentDigest'], baseline['intentDigest'])
        self.assertEqual(observed['protectedStateDigest'], baseline['protectedStateDigest'])

    def test_resume_final_observation_cannot_regress_from_latest_transport(self):
        intent, durable = self.enable_media()
        original_ready, original_refresh = self.native.ready, self.refresh
        def resumed(rows, build):
            result = original_ready(rows, build)
            if build == '249':
                self.resume_metadata(intent, '11')
            return result
        def regressed():
            original_refresh()
            if self.native.host and self.native.host['pid'] == 200:
                self.resume_metadata(intent, '10')
        with patch.object(self.native, 'ready', resumed), patch.object(self, 'refresh', regressed):
            with self.assertRaisesRegex(m.Held, 'reconciliation-required'):
                self.run_tx()
        self.assertFalse(self.journal.state['runtimeRollbackVerified'])
        self.assertEqual(self.journal.state['rollbackFailureType'], 'durable-transport-metadata-regressed')

    def test_resume_raw_metadata_change_before_host_effect_still_stops(self):
        intent, durable = self.enable_media()
        original = self.refresh
        def resume_before_stop():
            original()
            if self.refresh_calls == 3:
                self.resume_metadata(intent)
        with patch.object(self, 'refresh', resume_before_stop), self.assertRaisesRegex(m.Held, '^cutover-failed$'):
            self.run_tx()
        self.assertEqual(self.native.stops, [])
        self.assertEqual(self.native.launches, [])

    def test_media_normal_shutdown_keeps_unknown_and_only_observed_results(self):
        intent, durable = self.enable_media()
        self.run_tx()
        self.assertEqual(m.sha(intent), durable['sha256'])
        self.assertTrue(self.journal.state['normalShutdownRequested'])
        self.assertTrue(self.journal.state['oldOwnedProcessesAbsent'])
        self.assertFalse(self.journal.state['mediaLeaseKnown'])
        self.assertFalse(self.journal.state['inputOwnerKnown'])
        for field in ('cleanupCompletionVerified', 'microphoneRestoreVerified', 'actualReconnectVerified', 'audibleIOVerified'):
            self.assertFalse(self.journal.state[field])
        self.assertTrue(all(self.journal.state[a + 'PreservationVerified'] is False for a in m.PRESERVATION_AREAS))
        rows = [json.loads(line) for line in self.journal.path.read_text().splitlines()]
        phases = [r['intentPhase'] for r in rows if r['event'] == 'durable-intent-verified']
        self.assertEqual(phases, ['before-staging', 'before-host-stop', 'old-host-and-relay-absent',
                                  'new-ready', 'before-startup-result'])

    def test_media_changed_intent_before_staging_has_no_host_effect(self):
        intent, durable = self.enable_media()
        intent.write_text('{}')
        with self.assertRaisesRegex(m.Held, 'durable-intent-changed'):
            self.run_tx()
        self.assertEqual(self.native.stops, [])
        self.assertEqual(self.native.launches, [])
        self.assertFalse(self.stage.exists())
        self.assertEqual(intent.read_text(), '{}')

    def test_media_late_change_before_signal_has_no_host_effect(self):
        intent, durable = self.enable_media()
        original = self.refresh
        def changed():
            original()
            if self.refresh_calls == 3:
                intent.write_text('{}')
        with patch.object(self, 'refresh', changed), self.assertRaisesRegex(m.Held, '^cutover-failed$'):
            self.run_tx()
        self.assertEqual(self.native.stops, [])
        self.assertFalse(self.journal.state['runtimeRollbackVerified'])

    def test_media_change_after_old_exit_restores_but_never_overwrites_intent(self):
        intent, durable = self.enable_media()
        original = self.native.wait_absent
        def changed(rows):
            original(rows)
            intent.write_text('{}')
        with patch.object(self.native, 'wait_absent', changed), self.assertRaisesRegex(m.Held, 'reconciliation-required'):
            self.run_tx()
        self.assertEqual(m.inventory(self.app), self.old)
        self.assertEqual(intent.read_text(), '{}')
        self.assertFalse(self.journal.state['runtimeRollbackVerified'])
        self.assertEqual(self.journal.state['rollbackFailureType'], 'durable-intent-format-invalid')

    def test_media_change_after_new_ready_forces_rollback_reconciliation(self):
        intent, durable = self.enable_media()
        original = self.native.ready
        def changed(rows, build):
            result = original(rows, build)
            if build == '249':
                intent.write_text('{}')
            return result
        with patch.object(self.native, 'ready', changed), self.assertRaisesRegex(m.Held, 'reconciliation-required'):
            self.run_tx()
        self.assertEqual(m.inventory(self.app), self.old)
        self.assertEqual(intent.read_text(), '{}')
        self.assertFalse(self.journal.state['runtimeRollbackVerified'])

    def test_media_change_during_final_refresh_cannot_be_success(self):
        intent, durable = self.enable_media()
        original = self.refresh
        def changed():
            original()
            if self.native.host and self.native.host['pid'] == 200:
                intent.write_text('{}')
        with patch.object(self, 'refresh', changed), self.assertRaisesRegex(m.Held, 'reconciliation-required'):
            self.run_tx()
        self.assertEqual(m.inventory(self.app), self.old)
        self.assertFalse(self.journal.state['launched'])
        self.assertFalse(self.journal.state['runtimeRollbackVerified'])

    def test_media_ready_failure_with_unchanged_intent_verifies_rollback(self):
        intent, durable = self.enable_media()
        self.native.fail_ready = True
        with self.assertRaisesRegex(m.Held, '^cutover-failed$'):
            self.run_tx()
        self.assertTrue(self.journal.state['runtimeRollbackVerified'])
        self.assertEqual(m.sha(intent), durable['sha256'])
        self.assertEqual(self.journal.state['intentPhase'], 'rollback-ready')

    def test_media_rollback_start_failure_stays_unverified(self):
        self.enable_media()
        self.native.fail_ready = self.native.fail_rollback = True
        with self.assertRaisesRegex(m.Held, 'reconciliation-required'):
            self.run_tx()
        self.assertFalse(self.journal.state['runtimeRollbackVerified'])

    def test_media_native_reader_rejects_atomic_replacement_during_read(self):
        intent, durable = self.enable_media()
        original = os.read
        def replace(fd, size):
            body = original(fd, size)
            intent.rename(self.root / 'old-intent.json')
            intent.write_bytes(body)
            intent.chmod(0o600)
            return body
        with patch.object(os, 'read', replace), self.assertRaisesRegex(m.Held, 'read-raced'):
            self.native.intent(durable)

    def test_media_desired_true_is_an_observation_and_not_lease_knowledge(self):
        intent, durable = self.enable_media()
        state = json.loads(intent.read_text())
        state['intent'].update(inputDesired=True, outputDesired=True, sentryDesired=True, localMutedDesired=True)
        intent.write_text(json.dumps(state))
        durable['sha256'] = m.sha(intent)
        durable['desired'] = dict(input=True, output=True, sentry=True, localMuted=True)
        observed = self.native.intent(durable)
        self.assertEqual(observed['desired'], durable['desired'])
        self.assertNotIn('mediaLeaseKnown', observed)

    def test_media_native_reader_rejects_path_symlink_mode_and_desired_mismatch(self):
        intent, durable = self.enable_media()
        with self.assertRaisesRegex(m.Held, 'path-invalid'):
            self.native.intent(dict(durable, fixedpath='/tmp/credential-key'))
        intent.chmod(0o644)
        with self.assertRaisesRegex(m.Held, 'file-invalid'):
            self.native.intent(durable)
        intent.chmod(0o600)
        wrong = dict(durable, desired=dict(input=True, output=False, sentry=False, localMuted=True))
        with self.assertRaisesRegex(m.Held, 'desired-mismatch'):
            self.native.intent(wrong)
        actual = self.root / 'saved-intent.json'
        intent.rename(actual)
        intent.symlink_to(actual)
        with self.assertRaises(OSError):
            self.native.intent(durable)

    def resume_fixture(self):
        self.enable_media()
        now = m.utcnow()
        start, end = (now - dt.timedelta(seconds=5)).isoformat(), (now + dt.timedelta(seconds=300)).isoformat()
        old = dict(self.slot, slotID='host249-resume-mock', ownerThread='mock-root', CoreOwnerThread='mock-core',
                   iPadOwnerThread='mock-ipad', userDecisionRef='mock-only', candidate=dict(m.CANDIDATE_PINS),
                   rollback247=dict(path=str(m.ROLLBACK)), supportSource=dict(repo='mock-support'),
                   CoreReadbackReceipt={'sha256':'mock-core-sha'}, recoveryReceipt={'sha256':'mock-recovery-sha'},
                   productSource=dict(repo='mock-repo', commit=m.PRODUCT_COMMIT, tree=m.PRODUCT_TREE),
                   startsAt=(now-dt.timedelta(minutes=20)).isoformat(), expiresAt=(now-dt.timedelta(minutes=10)).isoformat())
        prior = self.root / 'prior-slot.json'
        prior.write_text(json.dumps(old))
        self.native.host = self.native.row(300, 'restored247')
        self.native.child = self.native.childrow(301, self.native.host)
        slot = dict(old, startsAt=start, expiresAt=end, current247=dict(self.native.host))
        output, updates = self.root / 'output', self.root / 'updates'
        self.stage = updates / slot['slotID'] / 'candidate/CCR Sill.app'
        self.backup = updates / slot['slotID'] / 'original247.app'
        self.stage.parent.mkdir(parents=True)
        shutil.copytree(self.candidate, self.stage)
        for key, path in (('OUTPUT', output), ('UPDATES', updates)):
            self.patches.append(patch.object(m, key, path)); self.patches[-1].start()
        journal = m.Journal(output / slot['slotID'], m.sha(prior))
        observed = self.native.intent(json.loads(Path(slot['preservationReceipt']['path']).read_text())['durableIntent'])
        journal.event('source-and-slot-bound', slotID=slot['slotID'], slotPath=str(prior),
                      stagePath=str(self.stage), backupPath=str(self.backup),
                      oldInventorySHA256=m.OLD_INVENTORY, slotSHA256=m.sha(prior),
                      rollbackIdentity=dict(self.native.host), rollbackRelayIdentities=[dict(self.native.child)],
                      preferencesBefore=dict(self.native.prefs), intentDigest=observed['intentDigest'],
                      intentIdentityDigest=observed['intentIdentityDigest'], durableDesired=observed['desired'])
        journal.event('staged-and-verified', originalInode=m.inode(self.app), stagedInode=m.inode(self.stage))
        journal.event('stop-intent')
        journal.event('original247-runtime-restored', runtimeRollbackVerified=True)
        journal.event('cutover-failed', failureType='native-command-failed', reconciliationRequired=False,
                      rollbackFailureType=None, commandFailure=dict(program='/bin/ps',exitCode=1,
                      stderrSHA256=hashlib.sha256(b'').hexdigest()))
        journal.event('execution-held', commandFailure=None)
        recovery = dict(journalSHA256=m.sha(journal.path), runtimeRollbackVerified=True, installedBuild='247',
                        fixedSettingsPreserved=True, hostIdentities=[dict(self.native.host)],
                        relayIdentities=[[dict(self.native.child)]], intent=observed)
        recovery_path = self.root / 'recovery.json'
        recovery_path.write_text(json.dumps(recovery))
        receipt = {k:slot[k] for k in ('slotID','startsAt','expiresAt','ownerThread','CoreOwnerThread','iPadOwnerThread','userDecisionRef')}
        receipt.update(schema='ccr.host249-resume-after-verified-rollback.v1', slotSHA256='fresh-slot-sha',
                       observedAtKST=now.isoformat(), journal=dict(path=str(journal.path),sha256=m.sha(journal.path)),
                       journalTailSHA256=hashlib.sha256(journal.path.read_bytes().splitlines(keepends=True)[-1]).hexdigest(),
                       recoveryReadback=dict(path=str(recovery_path),sha256=m.sha(recovery_path)))
        receipt_path = self.root / 'resume.json'
        receipt_path.write_text(json.dumps(receipt))
        ref = dict(path=str(receipt_path),sha256=m.sha(receipt_path))
        return slot, receipt, receipt_path, ref, journal

    def test_verified_resume_accepts_fresh_same_slot_and_uses_actual_failure_event(self):
        slot, receipt, path, ref, journal = self.resume_fixture()
        r, tail, recovered = m.resume_context(slot, 'fresh-slot-sha', ref)
        self.assertIsNone(tail['commandFailure'])
        self.assertTrue(tail['runtimeRollbackVerified'])
        m.verify_resume_current(self.native,slot,self.new,self.old,tail,recovered,self.stage,self.backup)
        self.assertTrue(self.stage.exists())
        self.assertEqual(self.native.stops, [])

    def test_verified_resume_rejects_changed_tail_other_failure_and_forbidden_phase(self):
        slot, receipt, path, ref, journal = self.resume_fixture()
        original = journal.path.read_bytes()
        rows = [json.loads(line) for line in original.splitlines()]
        for kind in ('tail', 'other-failure', 'launch-intent', 'unverified-rollback'):
            changed = copy.deepcopy(rows)
            updated = copy.deepcopy(receipt)
            if kind == 'tail':
                journal.path.write_bytes(original + b'\n')
            else:
                if kind == 'other-failure':
                    changed[-2]['commandFailure']['program']='/usr/bin/open'
                elif kind == 'launch-intent':
                    changed[2]['event']='launch-intent'
                else:
                    changed[-1]['runtimeRollbackVerified']=False
                journal.path.write_text(''.join(json.dumps(r)+'\n' for r in changed))
                updated['journal']['sha256']=m.sha(journal.path)
                updated['journalTailSHA256']=hashlib.sha256(journal.path.read_bytes().splitlines(keepends=True)[-1]).hexdigest()
            path.write_text(json.dumps(updated))
            with self.subTest(kind=kind), self.assertRaises(m.Held):
                m.resume_context(slot,'fresh-slot-sha',dict(path=str(path),sha256=m.sha(path)))
        journal.path.write_bytes(original)

    def test_verified_resume_keeps_owner_product_candidate_and_time_guards(self):
        slot, receipt, path, ref, journal = self.resume_fixture()
        for field in ('ownerThread','candidate','rollback247','userDecisionRef'):
            bad = copy.deepcopy(slot)
            bad[field] = 'changed'
            with self.subTest(field=field), self.assertRaises(m.Held):
                m.resume_context(bad,'fresh-slot-sha',ref)
        stale = dict(receipt, observedAtKST=(m.utcnow()-dt.timedelta(minutes=3)).isoformat())
        path.write_text(json.dumps(stale))
        with self.assertRaisesRegex(m.Held,'proof-stale'):
            m.resume_context(slot,'fresh-slot-sha',dict(path=str(path),sha256=m.sha(path)))

    def test_verified_resume_current_pid_stage_or_backup_change_is_rejected(self):
        slot, receipt, path, ref, journal = self.resume_fixture()
        _,tail,recovered = m.resume_context(slot,'fresh-slot-sha',ref)
        changed = dict(tail, rollbackIdentity=dict(tail['rollbackIdentity'],started='reused-pid'))
        with self.assertRaisesRegex(m.Held,'identity-changed'):
            m.verify_resume_current(self.native,slot,self.new,self.old,changed,recovered,self.stage,self.backup)
        self.backup.mkdir()
        with self.assertRaisesRegex(m.Held,'stage-or-original-changed'):
            m.verify_resume_current(self.native,slot,self.new,self.old,tail,recovered,self.stage,self.backup)

    def test_verified_resume_execute_appends_existing_journal_and_rebinds_source(self):
        slot, receipt, path, ref, journal = self.resume_fixture()
        before = journal.path.read_bytes()
        self.native.source = unittest.mock.Mock()
        self.native.core = unittest.mock.Mock()
        self.native.command = unittest.mock.Mock(return_value=(json.dumps(dict(category='development-output',path=str(m.OUTPUT.parent))).encode(),b''))
        with patch.object(m,'load_slot',return_value=slot),patch.object(m,'validate_slot',return_value={}), \
             patch.object(m,'static_artifacts',return_value=(self.new,self.old)),patch.object(m,'Native',return_value=self.native), \
             patch.object(self.native,'copy_stage',side_effect=AssertionError('resume must not copy')):
            result=m._execute_locked('mock-slot','fresh-slot-sha',ref)
        self.assertTrue(journal.path.read_bytes().startswith(before))
        self.assertTrue(result['previousRuntimeRollbackVerified'])
        self.assertFalse(result['runtimeRollbackVerified'])
        self.assertEqual(result['slotSHA256'],'fresh-slot-sha')
        self.assertTrue(result['installed'])
        self.assertTrue(result['launched'])
        rows=[json.loads(line) for line in journal.path.read_text().splitlines()]
        self.assertEqual(sum(r['event']=='intent-created' for r in rows),1)
        self.assertEqual(sum(r['event']=='verified-rollback-resume-bound' for r in rows),1)

    def test_verified_resume_reuses_stage_without_copy_or_deleting_history(self):
        slot, receipt, path, ref, journal = self.resume_fixture()
        before = journal.path.read_bytes()
        _,tail,recovered = m.resume_context(slot,'fresh-slot-sha',ref)
        m.verify_resume_current(self.native,slot,self.new,self.old,tail,recovered,self.stage,self.backup)
        journal.event('verified-rollback-resume-bound',runtimeRollbackVerified=False)
        with patch.object(self.native,'copy_stage',side_effect=AssertionError('new stage forbidden')):
            m.run_transaction(self.native,slot,lambda:None,self.new,self.old,journal,self.stage,self.backup,reuse_stage=True)
        self.assertTrue(journal.path.read_bytes().startswith(before))
        self.assertTrue(journal.state['installed'])
        self.assertTrue(journal.state['launched'])
        self.assertEqual(m.inventory(self.app),self.new)
        with self.assertRaises(m.Held):
            m.resume_context(slot,'fresh-slot-sha',ref)

    def test_success_preserves_original_candidate_and_backed_up247(self):
        self.run_tx()
        self.assertEqual(m.inventory(self.app), self.new)
        self.assertEqual(m.inventory(self.backup), self.old)
        self.assertEqual(m.inventory(self.candidate), self.new)
        self.assertTrue(self.journal.state['startupReadiness'])
        self.assertFalse(self.journal.state['fullProductAccepted'])
        self.assertFalse(self.journal.state['physicalAccepted'])
        self.assertEqual(self.native.stops, [100])
        self.assertGreaterEqual(self.refresh_calls, 4)

    def test_readiness_failure_restores_exact247_and_records_failure(self):
        self.native.fail_ready = True
        with self.assertRaisesRegex(m.Held, '^cutover-failed$'):
            self.run_tx()
        self.assertEqual(m.inventory(self.app), self.old)
        self.assertEqual(m.inventory(self.stage), self.new)
        self.assertTrue(self.journal.state['runtimeRollbackVerified'])
        self.assertEqual(self.native.launches, ['249', '247'])
        self.assertEqual(self.journal.state['failureType'], 'mock-readiness-failed')

    def test_rollback_failure_remains_reconciliation_required(self):
        self.native.fail_ready = self.native.fail_rollback = True
        with self.assertRaisesRegex(m.Held, 'reconciliation-required'):
            self.run_tx()
        self.assertFalse(self.journal.state['runtimeRollbackVerified'])
        self.assertTrue(self.journal.state['reconciliationRequired'])
        self.assertEqual(self.journal.state['rollbackFailureType'], 'mock-rollback-launch-failed')

    def test_settings_mismatch_never_overwrites_settings(self):
        self.native.change_prefs = True
        with self.assertRaisesRegex(m.Held, 'reconciliation-required'):
            self.run_tx()
        self.assertEqual(m.inventory(self.app), self.old)
        self.assertEqual(self.native.prefs['remoteAccess'], 'changed')
        self.assertFalse(self.journal.state['runtimeRollbackVerified'])
        self.assertIn('preferences', self.journal.state['rollbackFailureType'])

    def test_pid_reuse_has_no_stop_or_launch(self):
        self.native.reuse_pid = True
        with self.assertRaisesRegex(m.Held, 'identity-changed'):
            self.run_tx()
        self.assertEqual(self.native.stops, [])
        self.assertEqual(self.native.launches, [])
        self.assertEqual(m.inventory(self.app), self.old)

    def test_staged_copy_corruption_no_host_mutation(self):
        self.native.tamper_copy = True
        with self.assertRaisesRegex(m.Held, 'inventory-mismatch'):
            self.run_tx()
        self.assertEqual(self.native.stops, [])
        self.assertEqual(m.inventory(self.app), self.old)

    def test_slot_expiry_after_staging_does_not_stop_host(self):
        def expire():
            self.refresh_calls += 1
            if self.refresh_calls == 2:
                raise m.Held('finite-current-slot-required')
        with patch.object(self, 'refresh', expire), self.assertRaisesRegex(m.Held, 'finite-current-slot'):
            self.run_tx()
        self.assertEqual(self.native.stops, [])
        self.assertEqual(m.inventory(self.app), self.old)

    def test_receipt_failure_after_stop_attempts_rollback(self):
        original = self.journal.event
        def fail_once(name, **values):
            if name == 'old-processes-stopped':
                raise OSError('mock-disk-error')
            return original(name, **values)
        with patch.object(self.journal, 'event', fail_once), self.assertRaisesRegex(m.Held, '^cutover-failed$'):
            self.run_tx()
        self.assertTrue(self.journal.state['runtimeRollbackVerified'])
        self.assertEqual(m.inventory(self.app), self.old)

    def test_cross_volume_stage_cannot_stop_host(self):
        original = Path.stat
        stage = self.stage
        def stat_with_other_volume(path, *args, **kwargs):
            value = original(path, *args, **kwargs)
            if path == stage:
                fields = list(value)
                fields[2] += 1
                return os.stat_result(fields)
            return value
        with patch.object(Path, 'stat', stat_with_other_volume), self.assertRaisesRegex(m.Held, 'volume-mismatch'):
            self.run_tx()
        self.assertEqual(self.native.stops, [])

    def test_stop_identity_race_does_not_touch_reused_process_or_children(self):
        original = self.native.exact_stop
        def replaced(row):
            if row['pid'] == 100:
                self.native.host['started'] = 'reused-after-preflight'
            original(row)
        with patch.object(self.native, 'exact_stop', replaced), self.assertRaisesRegex(m.Held, 'reconciliation-required'):
            self.run_tx()
        self.assertEqual(self.native.stops, [])
        self.assertEqual(self.native.launches, [])
        self.assertEqual(m.inventory(self.app), self.old)

    def test_unconfirmed_launch_is_not_adopted_for_rollback(self):
        original = self.native.launch
        def unknown():
            original()
            raise m.Held('native-command-effect-unconfirmed')
        with patch.object(self.native, 'launch', unknown), self.assertRaisesRegex(m.Held, 'reconciliation-required'):
            self.run_tx()
        self.assertEqual(self.native.stops, [100])
        self.assertEqual(m.inventory(self.backup), self.old)
        self.assertFalse(self.journal.state['runtimeRollbackVerified'])
        self.assertEqual(self.journal.state['rollbackFailureType'], 'launched-process-identity-unconfirmed')

    def test_existing_intent_and_staging_cannot_be_reused(self):
        with self.assertRaises(FileExistsError):
            m.Journal(self.root / 'journal', 'different-nonce-forbidden')
        self.stage.mkdir(parents=True)
        with self.assertRaisesRegex(m.Held, 'already-exists'):
            self.run_tx()
        self.assertEqual(self.native.stops, [])


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] in ('--lock-child', '--lock-probe'):
        lock = Path(sys.argv[2])
        if not lock.is_absolute() or not lock.parent.resolve().is_relative_to(m.OUTPUT):
            raise SystemExit('temporary fixture path required')
        with patch.object(m.subprocess, 'run', side_effect=AssertionError('native subprocess forbidden')), \
             patch.object(os, 'kill', side_effect=AssertionError('real signal forbidden')):
            try:
                with m.app_lock(lock):
                    print('locked', flush=True)
                    if sys.argv[1] == '--lock-child':
                        sys.stdin.readline()
            except m.Held as error:
                print(str(error), flush=True)
                raise SystemExit(2)
        raise SystemExit(0)
    if len(sys.argv) not in (2, 3) or len(sys.argv) == 3 and sys.argv[2] not in ('--findings', '--storage', '--media', '--resume'):
        raise SystemExit('usage: check.py STORAGE_ROUTED_OUTPUT_DIRECTORY [--findings|--storage|--media|--resume]')
    resume = len(sys.argv) == 3 and sys.argv[2] == '--resume'
    media = len(sys.argv) == 3 and sys.argv[2] == '--media'
    storage = len(sys.argv) == 3 and sys.argv[2] == '--storage'
    findings = len(sys.argv) == 3 and sys.argv[2] == '--findings'
    OUTPUT = Path(sys.argv[1]).resolve()
    sys.argv[1:] = []
    if OUTPUT != m.OUTPUT or not OUTPUT.is_dir():
        raise SystemExit('storage-route output directory required')
    with patch.object(m.subprocess, 'run', side_effect=AssertionError('real native subprocess forbidden')), \
         patch.object(os, 'kill', side_effect=AssertionError('real signal forbidden')):
        if resume:
            suite = unittest.TestSuite(TransactionTests(n) for n in dir(TransactionTests)
                    if n.startswith(('test_resume_', 'test_media_')))
            for name in ('test_success_preserves_original_candidate_and_backed_up247',
                         'test_readiness_failure_restores_exact247_and_records_failure',
                         'test_rollback_failure_remains_reconciliation_required',
                         'test_settings_mismatch_never_overwrites_settings'):
                suite.addTest(TransactionTests(name))
            result = unittest.TextTestRunner(verbosity=2).run(suite)
            raise SystemExit(0 if result.wasSuccessful() else 1)
        if media:
            suite = unittest.TestSuite()
            for case in (SlotTests, TransactionTests):
                suite.addTests(case(n) for n in dir(case) if n.startswith('test_media_'))
            for name in ('test_success_preserves_original_candidate_and_backed_up247',
                         'test_readiness_failure_restores_exact247_and_records_failure',
                         'test_rollback_failure_remains_reconciliation_required',
                         'test_settings_mismatch_never_overwrites_settings'):
                suite.addTest(TransactionTests(name))
            result = unittest.TextTestRunner(verbosity=2).run(suite)
            raise SystemExit(0 if result.wasSuccessful() else 1)
        if storage:
            suite = unittest.defaultTestLoader.loadTestsFromTestCase(StorageRouteTests)
            result = unittest.TextTestRunner(verbosity=2).run(suite)
            raise SystemExit(0 if result.wasSuccessful() else 1)
        if findings:
            names = [name for name in dir(SlotTests) if name.startswith(('test_loaded_', 'test_confirmation_'))]
            names += ['test_native_core_checks_same_operating_instance_and_live_fingerprint',
                      'test_core_pid_start_change_rejected_before_cli', 'test_required_conditions',
                      'test_each_owner_confirmation_required', 'test_core_proof_boundaries',
                      'test_default_and_run_without_slot_have_no_native_effect']
            suite = unittest.TestSuite(SlotTests(name) for name in names)
            suite.addTests(unittest.defaultTestLoader.loadTestsFromTestCase(AppLockTests))
            result = unittest.TextTestRunner(verbosity=2).run(suite)
            raise SystemExit(0 if result.wasSuccessful() else 1)
        unittest.main(verbosity=2)
