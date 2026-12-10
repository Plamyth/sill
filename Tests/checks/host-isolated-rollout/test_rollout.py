import importlib.util
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[3] / 'Scripts/host-isolated-rollout.py'
spec = importlib.util.spec_from_file_location('host_isolated_rollout', SCRIPT)
probe = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = probe
spec.loader.exec_module(probe)


def candidate_record():
    return dict(schema='ccr.owner-host-candidate.v1', build='247',
                commit='18a607788de08d6195e094cbfc72e576fafb2143',
                tree='cd715247815b07b2484b39304792b60fcbf658b5',
                mainSHA256='0d38d80ea93713b1b3d40fb92a6399521f7efe4e966abf55e230d8097cc4d578',
                signature=dict(CDHash='55723468c8cdd6ecdccdd28da528f8817a8f7da6',
                               identifier='com.ambrion.sillcanvas.mac', team='ZPTXHJ866D'),
                strictDeepSignatureVerified=True, installed=False, launched=False)


class FixtureBase(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.base = Path(self.temp.name).resolve()
        self.source = self.base / 'package'
        self.source.mkdir()
        self.artifact = self.source / 'candidate247.app'
        self.artifact.mkdir()
        self.out = self.source / 'isolated-rollout'
        self.inputs = probe.Inputs(self.artifact, self.base / 'rollback/candidate246.app',
                                  self.source / 'candidate247.json', self.source / 'inventory.json',
                                  self.source / 'review.json', self.source / 'rollback.json',
                                  self.source / 'rollback.zip', self.out / 'scratch', self.out)

    def tearDown(self):
        self.temp.cleanup()


class InputTests(FixtureBase):
    def test_receipt_hash_rejects_valid_json_with_wrong_bytes(self):
        path = self.source / 'receipt.json'
        path.write_text(json.dumps(candidate_record()))
        with self.assertRaisesRegex(probe.Rejected, '해시'):
            probe.load_pinned(path, probe.RECEIPT_SHA)

    def test_current_candidate_record(self):
        probe.validate_candidate(candidate_record())

    def test_old_same_number_candidate_is_rejected(self):
        value = candidate_record()
        value['signature']['CDHash'] = '016a825f4ea2206a5e5baf577784e9c8ebcb7829'
        with self.assertRaisesRegex(probe.Rejected, '이전 동명247'):
            probe.validate_candidate(value)

    def test_commit_tree_and_binary_are_independently_pinned(self):
        for key in ('commit', 'tree', 'mainSHA256'):
            with self.subTest(key=key):
                value = candidate_record()
                value[key] = '0' * len(value[key])
                with self.assertRaisesRegex(probe.Rejected, 'PR119'):
                    probe.validate_candidate(value)

    def test_inventory_detects_content_mode_and_added_files(self):
        item = self.artifact / 'main'
        item.write_bytes(b'original')
        before = probe.inventory(self.artifact)[0]
        item.write_bytes(b'changed!')
        self.assertNotEqual(probe.digest(before), probe.digest(probe.inventory(self.artifact)[0]))
        item.write_bytes(b'original')
        item.chmod(0o700)
        self.assertNotEqual(before, probe.inventory(self.artifact)[0])
        item.chmod(before['main']['mode'] & 0o777)
        (self.artifact / 'extra').write_bytes(b'extra')
        self.assertNotEqual(before, probe.inventory(self.artifact)[0])

    def test_symlink_file_and_parent_are_rejected(self):
        actual = self.source / 'original'
        actual.write_bytes(b'preserved')
        link = self.artifact / 'escape'
        link.symlink_to(actual)
        with self.assertRaises(probe.Rejected):
            probe.inventory(self.artifact)
        with self.assertRaises(probe.Rejected):
            probe.file_bytes(link)
        parent = self.base / 'linked-package'
        parent.symlink_to(self.source, target_is_directory=True)
        with self.assertRaises(probe.Rejected):
            probe.canonical(parent / 'original')
        self.assertEqual(actual.read_bytes(), b'preserved')

    def test_hardlink_is_rejected(self):
        original = self.source / 'original'
        original.write_bytes(b'preserved')
        os.link(original, self.artifact / 'alias')
        with self.assertRaisesRegex(probe.Rejected, '단일 링크'):
            probe.inventory(self.artifact)

    def test_existing_out_is_never_reused(self):
        self.out.mkdir()
        marker = self.out / 'marker'
        marker.write_bytes(b'preserve')
        with self.assertRaisesRegex(probe.Rejected, '기존 출력'):
            self.inputs.validate_output()
        self.assertEqual(marker.read_bytes(), b'preserve')

    def test_source_parent_and_existing_app_cannot_be_output(self):
        for out in (self.source, self.artifact):
            with self.subTest(out=out), self.assertRaises(probe.Rejected):
                probe.Inputs(**{**vars(self.inputs), 'out': out, 'sandbox': out / 'scratch'}).validate_output()

    def test_sandbox_cannot_escape_or_be_an_app(self):
        for sandbox in (self.base / 'scratch', self.artifact, self.out / 'target.app', self.out / '..'):
            with self.subTest(sandbox=sandbox), self.assertRaises(probe.Rejected):
                probe.Inputs(**{**vars(self.inputs), 'sandbox': sandbox}).validate_output()

    def test_symlink_out_and_parent_are_rejected(self):
        self.out.symlink_to(self.artifact, target_is_directory=True)
        with self.assertRaises(probe.Rejected):
            self.inputs.validate_output()
        alias = self.base / 'alias'
        alias.symlink_to(self.source, target_is_directory=True)
        with self.assertRaises(probe.Rejected):
            probe.canonical(alias / 'missing', missing=True)

    def test_group_writable_package_is_rejected(self):
        self.source.chmod(0o777)
        with self.assertRaisesRegex(probe.Rejected, '소유권'):
            self.inputs.validate_output()
        self.source.chmod(0o755)

    def test_creation_cannot_follow_a_substituted_out_symlink(self):
        unrelated = self.base / 'unrelated'
        unrelated.mkdir()
        original_mkdir = probe.os.mkdir

        def substitute_out(name, mode=0o777, *, dir_fd=None):
            if name == 'scratch':
                self.out.rename(self.source / 'retained-output')
                self.out.symlink_to(unrelated, target_is_directory=True)
            return original_mkdir(name, mode, dir_fd=dir_fd)

        with patch.object(probe.Inputs, 'validate_output'), patch.object(probe.os, 'mkdir', side_effect=substitute_out):
            with self.assertRaises(probe.Rejected):
                probe.Workspace(self.inputs)
        self.assertEqual(list(unrelated.iterdir()), [])
        self.assertTrue((self.source / 'retained-output/scratch').is_dir())


class TransactionTests(FixtureBase):
    def setUp(self):
        super().setUp()
        with patch.object(probe.Inputs, 'validate_output'):
            self.workspace = probe.Workspace(self.inputs)
        for name, content in [('active.app', b'old246'), ('candidate247.app', b'new247')]:
            bundle = self.workspace.root / name
            bundle.mkdir()
            (bundle / 'marker').write_bytes(content)
        self.transaction = probe.Transaction(self.workspace, self.inspect)

    def tearDown(self):
        self.workspace.close()
        super().tearDown()

    def inspect(self, path, artifact, workspace):
        expected = b'old246' if artifact.build == '246' else b'new247'
        probe.require((path / 'marker').read_bytes() == expected, 'fixture bundle changed')
        return probe.inventory(path)

    def assert_restored(self):
        self.assertEqual((self.workspace.root / 'active.app/marker').read_bytes(), b'old246')
        self.assertEqual((self.workspace.root / 'candidate247.app/marker').read_bytes(), b'new247')
        self.assertFalse((self.workspace.root / 'rollback246.app').exists())
        self.assertEqual(self.transaction.observed_phase(), probe.Phase.OLD_READY)

    def test_normal_and_both_injected_failures_reuse_same_copies(self):
        inodes = dict(self.transaction.inodes)
        for failure in (None, probe.Phase.OLD_MOVED, probe.Phase.NEW_INSTALLED):
            with self.subTest(failure=failure):
                result = self.transaction.exercise(failure)
                self.assertEqual(result['injected'], failure is not None)
                self.assert_restored()
                self.assertEqual(self.transaction.inodes, inodes)
        events = [json.loads(line)['event'] for line in (self.out / 'events.jsonl').read_text().splitlines()]
        self.assertEqual(events.count('new_readback'), 1)
        self.assertEqual(events.count('failure_injected'), 2)
        self.assertEqual(events.count('rollback_readback'), 3)

    def test_exception_after_rename_syscall_still_recovers(self):
        original = self.workspace.rename

        def fail_after_rename(source, destination):
            original(source, destination)
            if source == 'candidate247.app':
                raise OSError('post-rename failure')

        with patch.object(self.workspace, 'rename', side_effect=fail_after_rename):
            with self.assertRaisesRegex(OSError, 'post-rename'):
                self.transaction.exercise()
        self.assert_restored()

    def test_event_failure_does_not_leave_new_installed(self):
        original = self.workspace.event

        def fail_event(name, **values):
            if name == 'new_installed':
                raise OSError('event unavailable')
            return original(name, **values)

        with patch.object(self.workspace, 'event', side_effect=fail_event):
            with self.assertRaisesRegex(OSError, 'event unavailable'):
                self.transaction.exercise()
        self.assert_restored()

    def test_failed_candidate_readback_restores_old_and_preserves_candidate(self):
        original = self.transaction.inspect

        def corrupt_on_new_readback(path, artifact, workspace):
            if path.name == 'active.app' and artifact.build == '247':
                (path / 'marker').write_bytes(b'changed247')
            return original(path, artifact, workspace)

        self.transaction.inspect = corrupt_on_new_readback
        with self.assertRaisesRegex(probe.Rejected, 'fixture bundle changed'):
            self.transaction.exercise()
        self.assertEqual((self.workspace.root / 'active.app/marker').read_bytes(), b'old246')
        self.assertEqual((self.workspace.root / 'candidate247.app/marker').read_bytes(), b'changed247')
        self.assertFalse((self.workspace.root / 'rollback246.app').exists())

    def test_replaced_sandbox_is_rejected(self):
        self.workspace.root.rename(self.out / 'retained')
        self.workspace.root.mkdir(mode=0o700)
        with self.assertRaisesRegex(probe.Rejected, '정체성'):
            self.workspace.check()

    def test_writable_sandbox_and_wrong_owner_are_rejected(self):
        self.workspace.root.chmod(0o777)
        with self.assertRaises(probe.Rejected):
            self.workspace.check()
        self.workspace.root.chmod(0o700)
        with patch.object(probe.os, 'geteuid', return_value=-1):
            with self.assertRaises(probe.Rejected):
                self.workspace.check()

    def test_slot_symlink_cannot_redirect_recovery(self):
        (self.workspace.root / 'candidate247.app').rename(self.workspace.root / 'retained247.app')
        target = self.base / 'unrelated.app'
        target.mkdir()
        (target / 'marker').write_bytes(b'preserve')
        (self.workspace.root / 'candidate247.app').symlink_to(target, target_is_directory=True)
        with self.assertRaises(probe.Rejected):
            self.transaction.exercise()
        self.assertEqual((target / 'marker').read_bytes(), b'preserve')
        self.assertEqual((self.workspace.root / 'active.app/marker').read_bytes(), b'old246')

    def test_command_boundary_rejects_process_launch_and_signing(self):
        for argv in (['/usr/bin/open', str(self.artifact)],
                     ['/usr/bin/codesign', '--force', '--sign', '-', str(self.artifact)],
                     ['/usr/bin/ditto', '--rsrc', '--extattr', '--acl', str(self.artifact), str(self.base / 'outside')]):
            with self.subTest(argv=argv), patch.object(probe.subprocess, 'run') as invoked:
                with self.assertRaises(probe.Rejected):
                    self.workspace.command(argv)
                invoked.assert_not_called()


if __name__ == '__main__':
    unittest.main()
