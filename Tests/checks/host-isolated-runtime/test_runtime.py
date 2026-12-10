import importlib.util
import json
from pathlib import Path
import signal
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.dont_write_bytecode = True
SCRIPT = Path(__file__).resolve().parents[3] / 'Scripts/host-isolated-runtime.py'
spec = importlib.util.spec_from_file_location('isolated_runtime', SCRIPT)
r = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = r
spec.loader.exec_module(r)

GOOD = '== launch probe (what SillHost does at startup)\n   hardware encoder responds\n== hardware HEVC\n   150 frames encoded, watchdog fired: false\n== software HEVC\n   19 frames encoded, watchdog fired: false\n'


class EncoderAndPins(unittest.TestCase):
    def test_real_prototype_output(self):
        value = r.parse_encoder(GOOD, complete=True)
        self.assertTrue(value['complete'])
        self.assertEqual(value['encoders']['hardware']['frames'], 150)

    def test_zero_hung_create_and_missing_software(self):
        for text in [GOOD.replace('150 frames', '0 frames'), GOOD.replace('fired: false', 'fired: true'),
                     GOOD + 'could not create: error', GOOD.split('== software')[0],
                     GOOD.replace('encoder responds', 'encoder does not respond')]:
            with self.subTest(text=text), self.assertRaises(r.Rejected):
                r.parse_encoder(text, complete=True)

    def test_wrong_receipt_and_past247_reject_statically(self):
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder) / 'receipt.json'
            file.write_text('{}')
            with self.assertRaises(r.Rejected):
                r.files.load_pinned(file, '0' * 64)
        candidate = dict(schema='ccr.owner-host-candidate.v1', build='247', commit=r.files.NEW.commit,
                         tree=r.files.NEW.tree, mainSHA256=r.files.NEW.main_sha,
                         signature=dict(CDHash='016a825f4ea2206a5e5baf577784e9c8ebcb7829',
                                        identifier=r.files.IDENTIFIER, team=r.files.TEAM))
        with self.assertRaises(r.Rejected):
            r.files.validate_candidate(candidate)

    def test_invalid_bundle_static_reject_no_signing_or_execution(self):
        with tempfile.TemporaryDirectory() as folder:
            app = Path(folder) / 'invalid.app'
            app.mkdir()
            (app / 'marker').write_text('not an app')
            with patch.object(r, 'command') as command, self.assertRaises(r.Rejected):
                r.inspect(app, r.files.NEW)
            command.assert_not_called()

    def test_profile_has_exact_exec_and_no_home(self):
        profile = r.sandbox_profile(Path('/artifacts/exact/Sill'), Path('/artifacts/exact'), Path('/scratch/g1'))
        for text in ['(deny network*)', '(deny process-exec)', '(deny file-read* file-write*)',
                     'com.apple.securityd', 'com.apple.cfprefsd.agent', 'com.apple.windowserver.active']:
            self.assertIn(text, profile)
        self.assertEqual(profile.count('(allow process-exec'), 1)
        self.assertNotIn('HOME', profile)

    def test_no_run_on_existing_or_wrong_output(self):
        for out in [Path('/Applications/runtime'), r.OUT.parent]:
            with self.subTest(out=out), patch.object(r.files, 'canonical') as canonical, self.assertRaises(r.Rejected):
                r.run(out)
            canonical.assert_not_called()

    def test_accept_rejects_broader_claim_without_execution(self):
        for field in r.FALSE_FLAGS:
            with self.subTest(field=field), tempfile.TemporaryDirectory() as folder:
                receipt = Path(folder) / 'runtime-receipt.json'
                value = dict(schema=r.SCHEMA, scope='encoder-selftest', **{key: False for key in r.FALSE_FLAGS})
                value[field] = True
                receipt.write_text(json.dumps(value))
                with patch.object(r.subprocess, 'run') as run, self.assertRaises(r.Rejected):
                    r.check(receipt)
                run.assert_not_called()

    def test_accept_rejects_whole_host_scope_without_execution(self):
        with tempfile.TemporaryDirectory() as folder:
            receipt = Path(folder) / 'runtime-receipt.json'
            receipt.write_text(json.dumps(dict(schema=r.SCHEMA, scope='whole-host')))
            with patch.object(r.subprocess, 'run') as run, self.assertRaises(r.Rejected):
                r.check(receipt)
            run.assert_not_called()


class EvidenceAndOutputBoundary(unittest.TestCase):
    def test_handwritten_receipt_outside_official_output_rejected(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'runtime-receipt.json'
            path.write_text('{}')
            with patch.object(r.subprocess, 'run') as run, self.assertRaises(r.Rejected):
                r.check(path)
            run.assert_not_called()

    def test_fixed_output_handwritten_receipt_without_required_evidence_rejected(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder).resolve() / 'runtime'
            out.mkdir(mode=0o700)
            path = out / 'runtime-receipt.json'
            source = dict(sourceCommit='a'*40, sourceTree='b'*40,
                          sourceHashes={key: 'c'*64 for key in r.SOURCE_PATHS}, clean=True)
            invocation = source | dict(id='12345678-1234-1234-1234-123456789abc', adapterPID=123,
                                       argv=[str(r.HERE / 'host-isolated-runtime.py'), 'run', '--out', str(out)])
            receipt = dict(schema=r.SCHEMA, scope='encoder-selftest', error=None,
                           processRecoveryVerified=True, operatingEnvironmentUnchanged=True,
                           sourceArtifactsUnchanged=True, inputEvidence={}, invocation=invocation,
                           evidenceHashes={}, **{key: False for key in r.FALSE_FLAGS})
            path.write_text(json.dumps(receipt))
            with patch.object(r, 'OUT', out), patch.object(r, 'validate_receipts', return_value={}), \
                 patch.object(r, 'source_identity', return_value=source), \
                 self.assertRaisesRegex(r.Rejected, '필수 폐쇄 실행 근거'):
                r.check(path)
            receipt['invocation']['sourceCommit'] = 'not-a-commit'
            path.write_text(json.dumps(receipt))
            with patch.object(r, 'OUT', out), patch.object(r, 'validate_receipts', return_value={}), \
                 patch.object(r, 'source_identity', return_value=source), \
                 self.assertRaisesRegex(r.Rejected, '지원 commit/tree'):
                r.check(path)

    def test_parent_swap_stops_before_write(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            parent, other = base / 'parent', base / 'other'
            parent.mkdir(mode=0o700)
            other.mkdir(mode=0o700)
            boundary = r.OutputBoundary(parent / 'runtime', create=True)
            try:
                parent.rename(base / 'saved')
                parent.symlink_to(other, target_is_directory=True)
                with self.assertRaises(r.Rejected):
                    boundary.open(parent / 'runtime' / 'wrong')
                self.assertFalse((other / 'runtime').exists())
                self.assertFalse((base / 'saved/runtime/wrong').exists())
            finally:
                boundary.close()

    def test_failed_preservation_keeps_both_snapshots_and_refuses(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder).resolve() / 'runtime'
            boundary = r.OutputBoundary(out, create=True)
            try:
                receipt = {}
                before = {'inventory': 'same', 'ctime': 1}
                after = {'inventory': 'same', 'ctime': 2}
                with patch.object(r, 'BOUNDARY', boundary), self.assertRaisesRegex(r.Rejected, 'readback 불일치'):
                    r.record_preservation(out, receipt, {'hostPID': 1}, {'hostPID': 1}, before, after)
                self.assertTrue(receipt['operatingEnvironmentUnchanged'])
                self.assertFalse(receipt['sourceArtifactsUnchanged'])
                evidence = json.loads((out / 'preservation.json').read_text())
                self.assertEqual(evidence['sourcesBefore'], before)
                self.assertEqual(evidence['sourcesAfter'], after)
            finally:
                boundary.close()

    def test_inherited_parent_fd_rejects_replaced_directory_before_creation(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            parent = base / 'parent'
            parent.mkdir(mode=0o700)
            fd = r.os.open(parent, r.os.O_RDONLY | r.os.O_DIRECTORY)
            try:
                parent.rename(base / 'preserved-parent')
                parent.mkdir(mode=0o700)
                with self.assertRaisesRegex(r.Rejected, '출력 부모가 교체'):
                    r.OutputBoundary(parent / 'runtime', create=True, parent_fd=fd)
                self.assertFalse((parent / 'runtime').exists())
                self.assertFalse((base / 'preserved-parent/runtime').exists())
            finally:
                r.os.close(fd)

    def test_generation_swap_stops_and_preserves_unknown(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder).resolve() / 'runtime'
            boundary = r.OutputBoundary(out, create=True)
            try:
                child = out / 'generation-1-246'
                boundary.directory(child, create=True)
                child.rename(out / 'preserved')
                child.mkdir(mode=0o700)
                with self.assertRaises(r.Rejected):
                    boundary.open(child / 'wrong')
                self.assertFalse((child / 'wrong').exists())
            finally:
                boundary.close()

    def test_secure_file_rejects_symlink_and_existing_data(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder).resolve() / 'runtime'
            boundary = r.OutputBoundary(out, create=True)
            try:
                with boundary.open(out / 'original') as stream:
                    stream.write(b'preserved')
                (out / 'link').symlink_to(out / 'original')
                for name in ['link', 'original']:
                    with self.assertRaises(OSError):
                        boundary.open(out / name)
                self.assertEqual((out / 'original').read_bytes(), b'preserved')
            finally:
                boundary.close()

    def test_mach_absent_and_partial_results_are_not_policy_denial(self):
        row = dict(outsideWriteDenied=True, outsideReadDenied=True, loopbackTCPDenied=True,
                   otherExecDenied=True, machLookupResults={name: {'status': 1100, 'denied': True}
                                                          for name in r.MACH_SERVICES})
        r.validate_negative(row)
        for name in r.MACH_SERVICES:
            bad = row | {'machLookupResults': row['machLookupResults'] | {name: {'status': 1102, 'denied': False}}}
            with self.subTest(service=name), self.assertRaises(r.Rejected):
                r.validate_negative(bad)
        with self.assertRaises(r.Rejected):
            r.validate_negative(row | {'machLookupResults': {}})


class Ownership(unittest.TestCase):
    def setUp(self):
        self.process = Mock(pid=2345, returncode=None)
        self.process.poll.return_value = None
        self.row = dict(pid=2345, parentPID=r.os.getpid(), startSeconds=1000, startMicroseconds=1,
                        executable='/exact/Sill')
        self.runtime = r.Runtime(Path('/scratch'), Path('/helper'), observe=Mock(return_value=self.row.copy()))
        self.generation = r.Generation('g1', self.process, self.row, -1, Mock(), Mock())
        self.runtime.current = self.generation
        self.runtime.finish = Mock()

    def test_only_owned_current_child_is_terminated_and_waited(self):
        self.runtime.stop('g1', 'injected-probe-failure')
        self.process.send_signal.assert_called_once_with(signal.SIGTERM)
        self.process.wait.assert_called_once_with(timeout=3)
        self.runtime.finish.assert_called_once_with(self.generation, 'injected-probe-failure')

    def test_late_callback_no_signal(self):
        with self.assertRaises(r.Rejected):
            self.runtime.stop('g0', 'late')
        self.process.send_signal.assert_not_called()
        self.process.wait.assert_not_called()

    def test_pid_parent_birth_path_mismatch_preserves(self):
        for key, value in [('pid', 3456), ('parentPID', 1), ('startSeconds', 2000),
                           ('startMicroseconds', 99), ('executable', '/Applications/CCR Sill.app/Contents/MacOS/Sill')]:
            with self.subTest(key=key):
                self.runtime.observe.return_value = self.row | {key: value}
                with self.assertRaises(r.Rejected):
                    self.runtime.stop('g1', 'failure')
                self.process.send_signal.assert_not_called()
                self.process.wait.assert_not_called()

    def test_reaped_child_never_signalled(self):
        self.process.returncode = 0
        with self.assertRaises(r.Rejected):
            self.runtime.stop('g1', 'late')
        self.process.send_signal.assert_not_called()

    def test_timeout_rechecks_before_kill(self):
        self.process.wait.side_effect = [r.subprocess.TimeoutExpired('child', 3), -9]
        self.runtime.stop('g1', 'timeout')
        self.assertEqual(self.runtime.observe.call_count, 2)
        self.process.kill.assert_called_once()

    def test_timeout_mismatch_never_kills(self):
        self.process.wait.side_effect = r.subprocess.TimeoutExpired('child', 3)
        self.runtime.observe.side_effect = [self.row, self.row | {'startSeconds': 2000}]
        with self.assertRaises(r.Rejected):
            self.runtime.stop('g1', 'timeout')
        self.process.kill.assert_not_called()

    def test_exception_cleanup_targets_same_generation(self):
        self.runtime.cleanup()
        self.runtime.finish.assert_called_once_with(self.generation, 'exception-cleanup')

    def test_ready_timeout_cleanup(self):
        self.runtime.drain = Mock()
        with self.assertRaises(r.Rejected):
            self.runtime.ready('g1', timeout=0)
        self.runtime.cleanup()
        self.process.send_signal.assert_called_once_with(signal.SIGTERM)

    def test_naturally_exited_child_only_waited(self):
        self.process.poll.return_value = 0
        self.runtime.stop('g1', 'already-exited')
        self.process.send_signal.assert_not_called()
        self.process.kill.assert_not_called()
        self.runtime.finish.assert_called_once()


if __name__ == '__main__':
    unittest.main()
