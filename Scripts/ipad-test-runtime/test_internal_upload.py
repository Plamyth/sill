import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

import adapter
import internal_upload as uploader


class InternalUploadTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.archive = self.root / 'candidate.xcarchive'
        app = self.archive / 'Products/Applications/Sill.app'
        app.mkdir(parents=True)
        (app / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleShortVersionString': '0.5.1'}))
        self.export_archive_digest = adapter.digest_value(adapter.artifact_files(self.archive))
        self.config = self.root / 'config.json'
        self.config.write_text('{}')
        self.verified = {'candidatePreflightPassed': True, 'scope': 'internal-testflight-candidate-only',
                         'export': {'internalOnly': True}, 'source': {'commit': 'a' * 40, 'tree': 'b' * 40},
                         'bundleIdentifier': 'com.ambrion.sillcanvas.ipad', 'team': 'ZPTXHJ866D',
                         'build': '91', 'ipaSHA256': 'c' * 64, 'inputSHA256': {}}
        self.options = {'testFlightInternalTestingOnly': True, 'manageAppVersionAndBuildNumber': False,
                        'destination': 'export'}
        for name, value in [
            ('preflight', lambda *args: self.verified),
            ('source_identity', lambda *args: self.verified['source']),
            ('pinned', self.pinned),
        ]:
            mock = patch.object(uploader.testflight, name, value)
            mock.start()
            self.addCleanup(mock.stop)
        journal = patch.object(uploader, 'JOURNAL', self.root / 'journal')
        journal.start()
        self.addCleanup(journal.stop)

    def pinned(self, config, name):
        if name in ('exportResult', 'exportIntent'):
            return self.root, json.dumps({'archive': str(self.archive),
                                         'archiveManifestSHA256': self.export_archive_digest}).encode()
        if name == 'exportOptions':
            return self.root, plistlib.dumps(self.options)
        return self.root, b'{}'

    def test_default_is_read_only_preflight(self):
        with patch.object(uploader.subprocess, 'run') as run:
            result = uploader.upload(self.config, self.root)
        self.assertEqual(result['uploadCalls'], 0)
        run.assert_not_called()

    def test_failed_preflight_never_uploads(self):
        with (patch.object(uploader.testflight, 'preflight', side_effect=adapter.Held('held')),
              patch.object(uploader.subprocess, 'run') as run):
            with self.assertRaises(adapter.Held):
                uploader.upload(self.config, self.root, True)
            run.assert_not_called()

    def test_external_or_version_managing_options_refused(self):
        for key, value in [('testFlightInternalTestingOnly', False), ('manageAppVersionAndBuildNumber', True)]:
            with (self.subTest(key=key), patch.dict(self.options, {key: value}),
                  patch.object(uploader.subprocess, 'run') as run):
                with self.assertRaises(adapter.Held):
                    uploader.upload(self.config, self.root, True)
                run.assert_not_called()

    def test_native_upload_receipt_requires_asc_processing_readback(self):
        def native(command, **kwargs):
            options = plistlib.loads(Path(command[-1]).read_bytes())
            self.assertIs(options['testFlightInternalTestingOnly'], True)
            self.assertEqual(options['destination'], 'upload')
            self.assertNotIn('-allowProvisioningUpdates', command)
            return type('Result', (), {'returncode': 0})()
        with patch.object(uploader.subprocess, 'run', side_effect=native) as run:
            result = uploader.upload(self.config, self.root, True)
            self.assertEqual(result['status'], 'transport-accepted')
            self.assertFalse(result['ascProcessingVerified'])
            self.verified['ipaSHA256'] = 'd' * 64
            with self.assertRaisesRegex(adapter.Held, 'existing_upload_requires_asc_readback'):
                uploader.upload(self.config, self.root, True)
            self.assertEqual(run.call_count, 1)

    def test_uncertain_upload_not_retried(self):
        with patch.object(uploader.subprocess, 'run', side_effect=OSError('offline')) as run:
            with self.assertRaises(OSError):
                uploader.upload(self.config, self.root, True)
            second_output = self.root / 'different-output'
            second_output.mkdir()
            with self.assertRaisesRegex(adapter.Held, 'existing_upload_requires_asc_readback'):
                uploader.upload(self.config, second_output, True)
            self.assertEqual(run.call_count, 1)
        receipts = [json.loads(p.read_text()) for p in (self.root / 'journal').glob('*.json')]
        self.assertEqual(len(receipts), 1)
        self.assertEqual(receipts[0]['status'], 'uncertain')

    def test_same_info_with_changed_archive_code_is_refused(self):
        (self.archive / 'Products/Applications/Sill.app/Sill').write_bytes(b'other executable')
        with patch.object(uploader.subprocess, 'run') as run:
            with self.assertRaisesRegex(adapter.Held, 'native_export_archive_manifest_required'):
                uploader.upload(self.config, self.root, True)
            run.assert_not_called()


if __name__ == '__main__':
    unittest.main()
