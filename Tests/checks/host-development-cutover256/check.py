#!/usr/bin/env python3
"""256 지원 표면 영향 검사. 운영 프로세스·서명·신호를 호출하지 않는다."""
from pathlib import Path
import ast
import contextlib
import copy
import hashlib
import importlib.util
import io
import json
import os
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
REPO = Path(__file__).resolve().parents[3]
OUTPUT = Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host256-development-cutover-20261213')


def load(name, relative):
    spec = importlib.util.spec_from_file_location(name, REPO / relative)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


m = load('cutover256_fixture_only', 'Scripts/host-development-cutover256.py')
legacy = load('cutover249_retained_tests', 'Tests/checks/host-development-cutover249/check.py')
legacy.m = m
legacy.OUTPUT = OUTPUT


@contextlib.contextmanager
def fixture_configuration(root):
    bindings = dict(PRODUCT_REPO=root / 'product', PRODUCT_COMMIT='1' * 40, PRODUCT_TREE='2' * 40,
                    EVIDENCE=root / 'evidence', CANDIDATE=root / 'candidate',
                    CANDIDATE_INVENTORY='3' * 64, OLD_CORE_VERIFIER='4' * 64,
                    CANDIDATE_PINS=dict(m.CANDIDATE_PINS, mainSHA256='5' * 64, mainCDHash='6' * 40),
                    EVIDENCE_PINS={name: '7' * 64 for name in m.EVIDENCE_PINS})
    with patch.multiple(m, **bindings):
        yield


class UnconfiguredTests(unittest.TestCase):
    def test_frozen_configuration_does_not_supply_slot_or_loaded_proof(self):
        self.assertEqual(m.EVIDENCE, Path('/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213/premove-readback/hidden-window-diagnosis/final256'))
        self.assertEqual(m.CANDIDATE, m.EVIDENCE / 'candidate256.app')
        m.require_exact_configuration()
        with patch.object(m, 'app_lock') as lock, patch.object(m, 'read_ref') as read, \
             patch.object(m.Native, 'command') as native:
            out, err = io.StringIO(), io.StringIO()
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                code = m.main([])
            value = json.loads(out.getvalue())
            self.assertEqual(code, 0)
            self.assertEqual(err.getvalue(), '')
            self.assertEqual(value['status'], 'held')
            self.assertEqual(value['reason'], 'fresh-jointSlot256-and-operating-loaded-core-proof-required')
            self.assertFalse(value['runEligible'])
            self.assertEqual(value['effects'], 0)
            lock.assert_not_called(); read.assert_not_called(); native.assert_not_called()

    @patch.dict(m.CANDIDATE_PINS, {'mainCDHash': None})
    def test_default_slot_run_and_resume_are_held_before_effects(self):
        argv_cases = ([], ['--slot', '/fixture/missing', '--slot-sha256', '0' * 64],
                      ['--run', '--slot', '/fixture/missing', '--slot-sha256', '0' * 64],
                      ['--run', '--resume-after-verified-rollback', '/fixture/old',
                       '--resume-receipt-sha256', '0' * 64])
        for argv in argv_cases:
            with self.subTest(argv=argv), patch.object(m, 'app_lock') as lock, \
                 patch.object(m, 'read_ref') as read, patch.object(m.Native, 'command') as native:
                out, err = io.StringIO(), io.StringIO()
                with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                    code = m.main(argv)
                value = json.loads(err.getvalue())
                self.assertEqual(code, 2)
                self.assertEqual(value['reason'], 'exact256-configuration-incomplete')
                self.assertEqual(value['effects'], 0)
                self.assertFalse(value['runEligible'])
                self.assertFalse(value['nativeChecksRun'])
                self.assertIn('CANDIDATE_PINS.mainCDHash', value['commandFailure']['missingPins'])
                self.assertEqual(out.getvalue(), '')
                lock.assert_not_called(); read.assert_not_called(); native.assert_not_called()

    @patch.dict(m.CANDIDATE_PINS, {'mainCDHash': None})
    def test_direct_entries_are_held_before_lock_slot_or_artifact_reads(self):
        with patch.object(m, 'app_lock') as lock, patch.object(m, 'read_ref') as read, \
             patch.object(m, 'inventory') as inventory:
            calls = (lambda: m.execute(Path('/fixture/missing'), '0' * 64),
                     lambda: m._execute_locked(Path('/fixture/missing'), '0' * 64),
                     lambda: m.load_slot(Path('/fixture/missing'), '0' * 64),
                     lambda: m.static_artifacts({}), lambda: m.validate_slot({}))
            for call in calls:
                with self.assertRaisesRegex(m.Held, 'configuration-incomplete'):
                    call()
            lock.assert_not_called(); inventory.assert_not_called()
            # load_slot must reject before touching a caller-supplied file.
            read.assert_not_called()

    def test_one_missing_pin_still_blocks_a_synthetic_complete_configuration(self):
        with tempfile.TemporaryDirectory(dir=OUTPUT) as tmp, fixture_configuration(Path(tmp)):
            m.require_exact_configuration()
            for key in ('PRODUCT_COMMIT', 'PRODUCT_TREE', 'CANDIDATE_INVENTORY', 'OLD_CORE_VERIFIER'):
                with self.subTest(key=key), patch.object(m, key, None):
                    with self.assertRaisesRegex(m.Held, 'configuration-incomplete'):
                        m.require_exact_configuration()
            for group, key in (('CANDIDATE_PINS', 'mainSHA256'), ('CANDIDATE_PINS', 'mainCDHash'),
                               *[('EVIDENCE_PINS', k) for k in m.EVIDENCE_PINS]):
                with self.subTest(group=group, key=key), patch.dict(getattr(m, group), {key: None}):
                    with self.assertRaisesRegex(m.Held, 'configuration-incomplete'):
                        m.require_exact_configuration()

    def test_candidate_cannot_be_the_255_rollback(self):
        with tempfile.TemporaryDirectory(dir=OUTPUT) as tmp, fixture_configuration(Path(tmp)):
            for key, value in (('PRODUCT_COMMIT', 'ca08da67748e89a72227176a3979705e64e56528'),
                               ('CANDIDATE', m.ROLLBACK)):
                with self.subTest(key=key), patch.object(m, key, value):
                    with self.assertRaisesRegex(m.Held, 'candidate256-is-rollback255'):
                        m.require_exact_configuration()
            with patch.dict(m.CANDIDATE_PINS, mainCDHash=m.OLD_CDHASH):
                with self.assertRaisesRegex(m.Held, 'candidate256-is-rollback255'):
                    m.require_exact_configuration()

    def test_post_effect_failure_is_not_reported_as_zero_effects(self):
        with tempfile.TemporaryDirectory(dir=OUTPUT) as tmp, fixture_configuration(Path(tmp)), \
             patch.object(m, 'execute', side_effect=m.Held('cutover-failed')):
            out, err = io.StringIO(), io.StringIO()
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                code = m.main(['--run', '--slot', '/fixture/only', '--slot-sha256', '0' * 64])
            self.assertEqual(code, 2)
            value = json.loads(err.getvalue())
            self.assertNotIn('effects', value)
            self.assertNotIn('nativeChecksRun', value)

    def test_shared_app_lock_key_and_unmodified_guard_bodies(self):
        self.assertEqual(m.APP_LOCK,
                         Path('/Users/ambrion/Library/Application Support/CCR Sill Updates/ccr-sill-app-cutover.lock'))
        before = ast.parse((REPO / 'Scripts/host-development-cutover255.py').read_text())
        after = ast.parse(Path(m.__file__).read_text())
        def bodies(tree):
            result = {}
            for node in tree.body:
                if isinstance(node, ast.FunctionDef): result[node.name] = node
                elif isinstance(node, ast.ClassDef):
                    for item in node.body:
                        if isinstance(item, ast.FunctionDef): result[node.name + '.' + item.name] = item
            return result
        old, new = bodies(before), bodies(after)
        retained = ('inventory', 'preference_hashes', 'preferences_preserved', 'app_lock',
                    'Native.observe', 'Native.exact_stop', 'Native.wait_absent', 'Native.intent',
                    'Native.signature', 'Native.ready', 'Native.copy_stage', 'Native.command',
                    'Native.processes', 'same_process', 'identity', 'Journal.event', 'fresh')
        for name in retained:
            with self.subTest(name=name):
                self.assertEqual(ast.dump(old[name]), ast.dump(new[name]))


class SlotSurfaceTests(unittest.TestCase):
    ref = legacy.SlotTests.ref
    validate = legacy.SlotTests.validate
    media_preservation = legacy.SlotTests.media_preservation
    loaded_live = legacy.SlotTests.loaded_live
    read_loaded = legacy.SlotTests.read_loaded

    def setUp(self):
        self.scope = contextlib.ExitStack()
        self.addCleanup(self.scope.close)
        temporary = self.scope.enter_context(tempfile.TemporaryDirectory(dir=OUTPUT))
        self.scope.enter_context(fixture_configuration(Path(temporary)))
        legacy.SlotTests.setUp(self)
        self.addCleanup(legacy.SlotTests.tearDown, self)
        self.slot['schema'] = 'ccr.host256-development-slot.v1'
        self.slot['slotID'] = 'host256-mock-only'
        self.slot['current255'] = self.slot.pop('current247')
        self.slot['rollback255'] = self.slot.pop('rollback247')
        for value in self.slot['confirmations'].values(): value['slotID'] = self.slot['slotID']
        self.proof.update(schema='ccr.core-loaded256-slot-readback.v1', slotID=self.slot['slotID'])
        self.preservation.update(schema='ccr.host256-preservation.v1', slotID=self.slot['slotID'])
        self.recovery.update(schema='ccr.host256-recovery.v1', slotID=self.slot['slotID'])
        for field, name, value in (('CoreReadbackReceipt', 'core', self.proof),
                                   ('preservationReceipt', 'preservation', self.preservation),
                                   ('recoveryReceipt', 'recovery', self.recovery)):
            self.slot[field] = self.ref(name, value)

    def test_only_fresh256_slot_and_loaded_schema_are_admitted(self):
        self.validate()
        for schema, prefix in (('ccr.host255-development-slot.v1', 'host255-'),
                               ('ccr.host247-development-slot.v1', 'host247-')):
            for key, value in (('schema', schema), ('slotID', prefix + 'old')):
                with self.subTest(key=key, value=value), patch.dict(self.slot, {key: value}):
                    with self.assertRaises(m.Held): self.validate()
        with patch.dict(self.proof, schema='ccr.core-loaded255-slot-readback.v1'):
            self.slot['CoreReadbackReceipt'] = self.ref('prior-core', self.proof)
            with self.assertRaisesRegex(m.Held, 'new256-loaded-core-required'): self.validate()

    def test_baseline255_verifier_is_not_a_new256_loaded_proof(self):
        self.slot['CoreVerifierSHA256'] = m.OLD_CORE_VERIFIER
        self.proof['verifierSHA256'] = m.OLD_CORE_VERIFIER
        self.slot['CoreReadbackReceipt'] = self.ref('old-verifier-core', self.proof)
        with self.assertRaisesRegex(m.Held, 'host256-verifier-not-loaded'):
            self.validate()

    def test_candidate_scope_and_current_rollback_generation_are_exact(self):
        for field in ('candidate', 'current255', 'rollback255'):
            for key in ('mainCDHash', 'inventorySHA256'):
                with self.subTest(field=field, key=key), patch.dict(self.slot[field], {key: '0' * 64}):
                    with self.assertRaises(m.Held): self.validate()

    def test_live_loaded256_and255_are_both_required_existing_pins_are_kept(self):
        live = self.loaded_live()
        self.read_loaded(live)
        values = live['provider']['verifier']['acceptedHostCodeDirectoryHashes']
        self.assertIn(m.CANDIDATE_PINS['mainCDHash'], values)
        self.assertIn(m.OLD_CDHASH, values)
        for pins in ([m.OLD_CDHASH], [m.CANDIDATE_PINS['mainCDHash']], None, []):
            with self.subTest(pins=pins):
                bad = copy.deepcopy(live)
                bad['provider']['verifier']['acceptedHostCodeDirectoryHashes'] = pins
                with self.assertRaisesRegex(m.Held, 'host256-verifier-not-loaded'): self.read_loaded(bad)

    def test_native_generation_pair_is_checked_before_inventory_and_signature(self):
        native = m.Native()
        with patch.object(m, 'inventory') as inspect, patch.object(native, 'command') as command:
            for build, pin in (('255', m.CANDIDATE_PINS['mainCDHash']), ('256', m.OLD_CDHASH),
                               ('247', m.OLD_CDHASH), ('248', m.OLD_CDHASH)):
                with self.subTest(build=build), self.assertRaisesRegex(m.Held, 'unsupported-development-generation'):
                    native.verify_app(m.APP, {}, build, pin)
            inspect.assert_not_called(); command.assert_not_called()


# Reuse the existing tests against the new module; no legacy 99-test rerun.
for name in ('test_each_owner_confirmation_required', 'test_confirmation_references_must_be_nonempty_strings',
             'test_required_conditions', 'test_core_proof_boundaries',
             'test_media_explicit_plan_accepts_unknown_without_future_success',
             'test_media_disposition_unknown_and_false_plans_are_rejected',
             'test_media_baseline_refs_and_owner_time_are_required',
             'test_loaded_diagnostic_rejects_memory_disk_mismatch',
             'test_loaded_diagnostic_rejects_helper_mismatch',
             'test_loaded_diagnostic_wrong_renderer_cannot_supply_valid_pins'):
    setattr(SlotSurfaceTests, name, getattr(legacy.SlotTests, name))


class Fake256Native(legacy.FakeNative):
    def launch(self):
        build = (self.app / 'build').read_text()
        self.launches.append(build)
        if build == '255' and self.fail_rollback: raise m.Held('mock-rollback-launch-failed')
        self.host = self.row(200 if build == '256' else 300, 'mock' + build)
        self.child = self.childrow(self.host['pid'] + 1, self.host)

    def ready(self, rows, build):
        if build == '256' and self.fail_ready: raise m.Held('mock-readiness-failed')
        return dict(self.host), [dict(self.child)]


class TransactionSurfaceTests(unittest.TestCase):
    tearDown = legacy.TransactionTests.tearDown
    refresh = legacy.TransactionTests.refresh
    run_tx = legacy.TransactionTests.run_tx
    enable_media = legacy.TransactionTests.enable_media
    resume_metadata = legacy.TransactionTests.resume_metadata

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(dir=OUTPUT)
        self.root = Path(self.tmp.name).resolve()
        self.app, self.candidate, self.rollback = (self.root / n for n in ('app', 'candidate', 'rollback'))
        for path, build in ((self.app, '255'), (self.candidate, '256'), (self.rollback, '255')):
            (path / 'Contents/MacOS').mkdir(parents=True)
            (path / m.MAIN).write_text('mock-binary-' + build)
            (path / 'build').write_text(build)
        self.old, self.new = m.inventory(self.app), m.inventory(self.candidate)
        self.native = Fake256Native(self.app, self.candidate, self.rollback, self.old, self.new)
        self.slot = dict(current255=copy.deepcopy(self.native.host))
        self.stage = self.root / 'work/candidate/CCR Sill.app'
        self.backup = self.root / 'work/original255.app'
        self.journal = m.Journal(self.root / 'journal', 'mock-only-slot-sha')
        self.refresh_calls = 0
        self.patches = [patch.object(m, 'APP', self.app), patch.object(m, 'CANDIDATE', self.candidate),
                        patch.object(m, 'ROLLBACK', self.rollback)]
        for binding in self.patches: binding.start()

    def test_temporary256_success_preserves255_and_leaves_acceptance_false(self):
        self.enable_media(); self.run_tx()
        self.assertEqual(self.native.launches, ['256'])
        self.assertEqual(m.inventory(self.backup), self.old)
        self.assertEqual(m.inventory(self.app), self.new)
        for key in ('fullProductAccepted', 'physicalAccepted', 'audibleIOVerified', 'actualReconnectVerified'):
            self.assertFalse(self.journal.state[key])

    def test_failed256_restores_exact255_and_keeps_failure(self):
        self.enable_media(); self.native.fail_ready = True
        with self.assertRaisesRegex(m.Held, '^cutover-failed$'): self.run_tx()
        self.assertEqual(self.native.launches, ['256', '255'])
        self.assertEqual(m.inventory(self.app), self.old)
        self.assertTrue(self.journal.state['runtimeRollbackVerified'])
        self.assertEqual(self.journal.state['failureType'], 'mock-readiness-failed')
        rows = [json.loads(line) for line in self.journal.path.read_text().splitlines()]
        self.assertIn('original255-runtime-restored', [r['event'] for r in rows])

    def test_prior255_resume_schema_is_never_a256_execution_authority(self):
        p = self.root / 'old-resume.json'
        p.write_text(json.dumps(dict(schema='ccr.host255-resume-after-verified-rollback.v1')))
        with self.assertRaisesRegex(m.Held, 'resume-receipt-invalid'):
            m.resume_context({}, 'mock-slot-sha', dict(path=str(p), sha256=m.sha(p)))

    def test_resume_transport_forward_progress_keeps_canonical_intent(self):
        intent, durable = self.enable_media()
        original = self.native.ready
        def resume(rows, build):
            result = original(rows, build)
            if build == '256':
                self.resume_metadata(intent)
            return result
        with patch.object(self.native, 'ready', resume):
            self.run_tx()
        self.assertNotEqual(m.sha(intent), durable['sha256'])
        self.assertTrue(self.journal.state['intentRawSHAChanged'])
        rows = [json.loads(line) for line in self.journal.path.read_text().splitlines()]
        observations = [r for r in rows if r['event'] == 'durable-intent-verified']
        self.assertEqual(len({r['intentDigest'] for r in observations}), 1)
        self.assertEqual(observations[-1]['bindingRevision'], '11')
        self.assertEqual(observations[-1]['forwardingStateRevision'], '7')

    def test_flock_blocks_a_second_slot_before_any_slot_read(self):
        lock = self.root / 'shared-app.lock'
        with patch.object(m, 'require_exact_configuration'), patch.object(m, 'APP_LOCK', lock), \
             patch.object(m, 'load_slot') as read:
            with m.app_lock(lock):
                with self.assertRaisesRegex(m.Held, 'app-resource-busy'):
                    m.execute(self.root / 'different-slot', '0' * 64)
            read.assert_not_called()


for name in ('test_resume_null_transport_key_cannot_be_deleted',
             'test_resume_transport_regression_or_invalid_metadata_is_rejected',
             'test_media_late_change_before_signal_has_no_host_effect',
             'test_media_rollback_start_failure_stays_unverified'):
    setattr(TransactionSurfaceTests, name, getattr(legacy.TransactionTests, name))


class StaticSurfaceTests(unittest.TestCase):
    def setUp(self):
        self.scope = contextlib.ExitStack()
        self.addCleanup(self.scope.close)
        root = Path(self.scope.enter_context(tempfile.TemporaryDirectory(dir=OUTPUT)))
        self.scope.enter_context(fixture_configuration(root))
        self.scope.enter_context(patch.object(m, 'APP', root / 'app'))
        self.scope.enter_context(patch.object(m, 'ROLLBACK', root / 'rollback'))
        m.EVIDENCE.mkdir()
        for path, text in ((m.CANDIDATE, 'mock256'), (m.ROLLBACK, 'mock255')):
            path.mkdir()
            (path / 'only-fixture').write_text(text)
        self.new, self.old = m.inventory(m.CANDIDATE), m.inventory(m.ROLLBACK)
        self.scope.enter_context(patch.object(m, 'CANDIDATE_INVENTORY', m.digest(self.new)))
        self.scope.enter_context(patch.object(m, 'OLD_INVENTORY', m.digest(self.old)))
        self.candidate = dict(schema='ccr.owner-host-candidate.v1', build='256', candidate=str(m.CANDIDATE),
                              commit=m.PRODUCT_COMMIT, tree=m.PRODUCT_TREE,
                              mainSHA256=m.CANDIDATE_PINS['mainSHA256'],
                              helperSHA256=m.CANDIDATE_PINS['helperSHA256'],
                              signature=dict(CDHash=m.CANDIDATE_PINS['mainCDHash']),
                              helperSignature=dict(CDHash=m.CANDIDATE_PINS['helperCDHash']))
        self.rollback = dict(schema='ccr.host255-rollback-readback.v1', actual=str(m.APP),
                             rollback=str(m.ROLLBACK), installedBuild='255',
                             sourceCommit='ca08da67748e89a72227176a3979705e64e56528',
                             sourceTree='bae9ad11ad4669e2195f9e8426bc4128ff85bc07',
                             sameFullInventory=True, rollbackReadOnlyValidated=True,
                             runtimeRollbackVerified=False, inventorySHA256=m.OLD_INVENTORY,
                             rollbackInventorySHA256=m.OLD_INVENTORY,
                             actualSignature=dict(CDHash=m.OLD_CDHASH),
                             rollbackSignature=dict(CDHash=m.OLD_CDHASH))
        self.slot = dict(candidate=dict(inventorySHA256=m.CANDIDATE_INVENTORY))
        self.write_receipts()

    def write_receipts(self):
        for name, value in (('candidate256.json', self.candidate), ('candidate256-inventory.json', self.new),
                            ('rollback255-readback.json', self.rollback), ('rollback255-inventory.json', self.old)):
            path = m.EVIDENCE / name
            path.write_text(json.dumps(value))
            m.EVIDENCE_PINS[name] = m.sha(path)

    def test_synthetic256_candidate_and_exact255_rollback_use_separate_sources(self):
        self.assertEqual(m.static_artifacts(self.slot), (self.new, self.old))
        for field in ('signature', 'helperSignature'):
            original = copy.deepcopy(self.candidate[field])
            self.candidate[field]['CDHash'] = '0' * 40
            self.write_receipts()
            with self.subTest(field=field), self.assertRaisesRegex(m.Held, 'candidate-mismatch'):
                m.static_artifacts(self.slot)
            self.candidate[field] = original

    def test_prior247_rollback_and_future_runtime_success_are_rejected(self):
        for key, value in (('installedBuild', '247'), ('runtimeRollbackVerified', True),
                            ('sourceCommit', m.PRODUCT_COMMIT), ('sameFullInventory', False)):
            with self.subTest(key=key), patch.dict(self.rollback, {key: value}):
                self.write_receipts()
                with self.assertRaisesRegex(m.Held, 'rollback-mismatch'):
                    m.static_artifacts(self.slot)


class FrozenArtifactTests(unittest.TestCase):
    def test_exact_signed256_and_255_rollback_static_read_is_unchanged(self):
        paths = [m.EVIDENCE / name for name in m.EVIDENCE_PINS]
        for app in (m.CANDIDATE, m.ROLLBACK):
            paths.extend(app / name for name in (m.MAIN, m.HELPER, 'Contents/Info.plist',
                                                 'Contents/_CodeSignature/CodeResources'))
        before = {str(path): m.sha(path) for path in paths}
        with patch.object(m, 'app_lock') as lock, patch.object(m.Native, 'command') as native:
            new, old = m.static_artifacts(dict(candidate=dict(inventorySHA256=m.CANDIDATE_INVENTORY)))
            self.assertEqual(m.digest(new), m.CANDIDATE_INVENTORY)
            self.assertEqual(m.digest(old), m.OLD_INVENTORY)
            self.assertEqual(m.sha(m.CANDIDATE / m.MAIN), m.CANDIDATE_PINS['mainSHA256'])
            self.assertEqual(m.sha(m.CANDIDATE / m.HELPER), m.CANDIDATE_PINS['helperSHA256'])
            self.assertEqual(m.sha(m.ROLLBACK / m.MAIN),
                             '93e76040f71dce1deb82fb40a0de868d686e0aa6aabd545faef779dd1af48510')
            self.assertEqual(m.inventory(m.CANDIDATE), new)
            self.assertEqual(m.inventory(m.ROLLBACK), old)
            lock.assert_not_called(); native.assert_not_called()
        self.assertEqual({str(path): m.sha(path) for path in paths}, before)


if __name__ == '__main__':
    if len(sys.argv) != 2 or Path(sys.argv[1]) != OUTPUT or not OUTPUT.is_dir():
        raise SystemExit('usage: check.py STORAGE_ROUTED_CCR_VISION_HOST256_OUTPUT')
    sys.argv[1:] = []
    with patch.object(m.subprocess, 'run', side_effect=AssertionError('native subprocess forbidden')), \
         patch.object(m.subprocess, 'Popen', side_effect=AssertionError('new process forbidden')), \
         patch.object(os, 'kill', side_effect=AssertionError('OS signal forbidden')), \
         patch.object(m.Native, 'command', side_effect=AssertionError('native command forbidden')):
        unittest.main(verbosity=2)
