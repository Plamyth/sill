#!/usr/bin/env python3
"""검증된 내부 전용 TestFlight 후보만 기존 Xcode 계정으로 업로드한다."""
import argparse
import datetime as dt
import fcntl
import hashlib
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile

import adapter
import testflight

JOURNAL = Path.home() / '.local/state/release-convergence/projects/bt-ccr-ipad/internal-testflight-uploads'


def upload(config_path, output, perform=False):
    config_path = testflight.regular(config_path)
    config_bytes = config_path.read_bytes()
    config = testflight.json_bytes(config_bytes)
    adapter.require(output.is_dir() and not output.is_symlink(), 'output_directory_required')
    JOURNAL.mkdir(parents=True, exist_ok=True, mode=0o700)
    adapter.require(not any(p.is_symlink() for p in (JOURNAL, *JOURNAL.parents)), 'regular_upload_journal_required')
    with (JOURNAL / 'upload.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        _, result_bytes = testflight.pinned(config, 'exportResult')
        exported = testflight.json_bytes(result_bytes)
        _, intent_bytes = testflight.pinned(config, 'exportIntent')
        exported_intent = testflight.json_bytes(intent_bytes)
        archive = Path(exported['archive']).absolute()
        adapter.require(archive.is_dir() and not any(p.is_symlink() for p in (archive, *archive.parents)),
                        'regular_archive_required')
        archive_files = adapter.artifact_files(archive)
        archive_digest = adapter.digest_value(archive_files)
        adapter.require(exported_intent.get('archiveManifestSHA256') ==
                        exported.get('archiveManifestSHA256') == archive_digest,
                        'native_export_archive_manifest_required')
        with tempfile.TemporaryDirectory(prefix='internal-preflight-', dir=output) as work:
            verified = testflight.preflight(config, Path(work))
        adapter.require(verified.get('candidatePreflightPassed') is True and
                        verified.get('scope') == 'internal-testflight-candidate-only' and
                        verified.get('export', {}).get('internalOnly') is True,
                        'internal_candidate_preflight_required')
        _, option_bytes = testflight.pinned(config, 'exportOptions')
        options = plistlib.loads(option_bytes)
        options['destination'] = 'upload'
        adapter.require(options.get('testFlightInternalTestingOnly') is True and
                        options.get('manageAppVersionAndBuildNumber') is False,
                        'internal_only_upload_options_required')
        identity = {key: verified[key] for key in ('source', 'bundleIdentifier', 'team', 'build', 'ipaSHA256')}
        identity['archiveManifestSHA256'] = adapter.digest_value(archive_files)
        identity['version'] = plistlib.loads(testflight.regular(
            archive / 'Products/Applications/Sill.app/Info.plist').read_bytes())['CFBundleShortVersionString']
        operation = {key: identity[key] for key in ('bundleIdentifier', 'team', 'version', 'build')}
        key = hashlib.sha256(json.dumps(operation, sort_keys=True).encode()).hexdigest()
        receipt = JOURNAL / (key + '.json')
        if not perform:
            return {'status': 'ready', 'uploadCalls': 0, 'candidate': identity}
        adapter.require(not receipt.exists(), 'existing_upload_requires_asc_readback:' + str(receipt))
        options_path = output / (key + '-options.plist')
        options_path.write_bytes(plistlib.dumps(options))
        options_path.chmod(0o600)
        adapter.require(config_path.read_bytes() == config_bytes and
                        adapter.artifact_files(archive) == archive_files,
                        'upload_input_changed')
        for name in verified['inputSHA256']:
            testflight.pinned(config, name)
        adapter.require(testflight.source_identity(config, testflight.json_bytes(
                        testflight.pinned(config, 'sourceCapture')[1])) == verified['source'],
                        'source_changed_before_upload')
        intent = {'schema': 'ccr.internal-testflight-upload/v1', 'candidate': identity,
                  'externalTestersAllowed': False, 'productionEligibilityChanged': False,
                  'status': 'started', 'uploadCalls': 1,
                  'startedAt': dt.datetime.now(dt.timezone.utc).isoformat()}
        adapter.write(receipt, intent)
        log = output / (key + '-upload.log')
        try:
            with log.open('wb') as stream:
                log.chmod(0o600)
                result = subprocess.run([
                    'xcodebuild', '-exportArchive', '-archivePath', str(archive),
                    '-exportPath', str(output / (key + '-native-upload')),
                    '-exportOptionsPlist', str(options_path),
                ], env=adapter.ENV, stdout=stream, stderr=subprocess.STDOUT, timeout=1800)
            intent.update(status='transport-accepted' if result.returncode == 0 else 'uncertain',
                          exitCode=result.returncode, logSHA256=testflight.file_hash(log),
                          ascProcessingVerified=False, deviceInstallationVerified=False)
        except (OSError, subprocess.SubprocessError):
            intent.update(status='uncertain', ascProcessingVerified=False,
                          deviceInstallationVerified=False)
            adapter.write(receipt, intent)
            raise
        adapter.write(receipt, intent)
        adapter.require(result.returncode == 0, 'upload_outcome_requires_asc_readback:' + str(receipt))
        return {**intent, 'receipt': str(receipt)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--config', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--upload', action='store_true')
    args = parser.parse_args()
    try:
        print(json.dumps(upload(args.config, args.output, args.upload), ensure_ascii=False))
    except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError) as error:
        reason = str(error) if isinstance(error, adapter.Held) else type(error).__name__
        print(json.dumps({'status': 'held', 'reason': reason, 'automaticRetry': False}, ensure_ascii=False))
        return 2
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
