import contextlib
import copy
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
import resume_release as resume


def build_run():
    return {'id': 123, 'event': 'push', 'path': '.github/workflows/main.yml',
            'head_sha': 'a' * 40, 'head_branch': 'v1.18.4-rc.1',
            'status': 'completed', 'conclusion': 'failure',
            'repository': {'full_name': resume.release.REPOSITORY}}


def passed_jobs():
    return [{'name': name, 'status': 'completed', 'conclusion': 'success'}
            for name in sorted(resume.REQUIRED_JOBS)] + [
        {'name': 'Release', 'status': 'completed', 'conclusion': 'failure'},
        {'name': 'Build / Manual_Quality', 'status': 'completed', 'conclusion': 'skipped'}]


def git(root, *args):
    return subprocess.check_output(
        ['git', '-C', str(root), '-c', 'user.name=Fixture',
         '-c', 'user.email=fixture@example.invalid', '-c', 'commit.gpgsign=false',
         '-c', 'core.autocrlf=false', *args], stderr=subprocess.PIPE, timeout=30).decode().strip()


class RecoverySourceTests(unittest.TestCase):
    def test_new_gates_are_required_only_for_sources_that_committed_the_policy(self):
        policy = {'required_jobs': ['Security / Rust 锁定依赖漏洞扫描', 'Verify_Packages']}
        jobs = passed_jobs()
        resume.validate_build_run(build_run(), jobs, 123)
        with self.assertRaisesRegex(ValueError, 'gate did not pass'):
            resume.validate_build_run(build_run(), jobs, 123, policy=policy)
        extra = [{'name': name, 'status': 'completed', 'conclusion': 'success'} for name in policy['required_jobs']]
        resume.validate_build_run(build_run(), jobs + extra, 123, policy=policy)
        for name in policy['required_jobs']:
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, 'gate did not pass'):
                resume.validate_build_run(build_run(), jobs + [job | {'conclusion': 'skipped'}
                                          if job['name'] == name else job for job in extra], 123, policy=policy)

    def test_only_completed_same_repository_tag_builds_are_eligible(self):
        run = build_run()
        self.assertEqual(resume.validate_build_run(run, passed_jobs(), 123), run)
        for change in ({'id': 124}, {'event': 'workflow_dispatch'}, {'event': 'pull_request'},
                       {'head_branch': 'main'}, {'head_branch': 'v1.18.4\n'},
                       {'head_sha': 'short'}, {'path': '.github/workflows/build.yml'},
                       {'status': 'in_progress'}, {'conclusion': 'cancelled'},
                       {'repository': {'full_name': 'other/repository'}}, {'repository': None}):
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, 'completed tagged'):
                resume.validate_build_run(run | change, passed_jobs(), 123)

    def test_missing_failed_skipped_duplicate_or_running_required_jobs_block_recovery(self):
        jobs = passed_jobs()
        for name in resume.REQUIRED_JOBS:
            for conclusion in ('failure', 'cancelled', 'skipped', None):
                changed = [job | {'conclusion': conclusion} if job['name'] == name else job for job in jobs]
                with self.subTest(name=name, conclusion=conclusion), self.assertRaisesRegex(ValueError, 'gate did not pass'):
                    resume.validate_build_run(build_run(), changed, 123)
        for changed in (jobs[1:], jobs + [jobs[0]], [jobs[0] | {'status': 'in_progress'}, *jobs[1:]]):
            with self.assertRaises(ValueError):
                resume.validate_build_run(build_run(), changed, 123)
        with self.assertRaisesRegex(ValueError, 'Only a failed publishing job'):
            resume.validate_build_run(build_run(), jobs + [
                {'name': 'Another gate', 'status': 'completed', 'conclusion': 'failure'}], 123)

    def test_tooling_changes_cannot_hide_runtime_version_staged_or_untracked_changes(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            git(root, 'init', '-q')
            for name in ('CHANGELOG.md', 'pubspec.yaml', 'main.dart'):
                (root / name).write_text('original\n')
            git(root, 'add', '.')
            git(root, 'commit', '-qm', 'fixture')
            run = build_run() | {'head_sha': git(root, 'rev-parse', 'HEAD')}
            (root / 'CHANGELOG.md').write_text('Tooling repair\n')
            for name in (
                'ENGINEERING_CHANGELOG.md', '.github/scripts/release_notes.py',
                '.github/scripts/validate_release.py', '.github/scripts/tests/test_release_notes.py',
                '.github/scripts/tests/test_validate_release.py', '.github/workflows/pr_build.yml',
                '.github/workflows/windows_flutter_sdk.yml',
            ):
                target = root / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text('Reviewed release tooling\n')
            git(root, 'add', '.')
            git(root, 'commit', '-qm', 'tooling')
            def api(*args):
                return json.dumps([{'jobs': passed_jobs()[:8]}, {'jobs': passed_jobs()[8:]}]
                                  if '/jobs?' in args[-1] else run)
            with patch.object(resume.release, 'gh', side_effect=api):
                self.assertEqual(resume.original_build(root, 123), (run, git(root, 'rev-parse', 'HEAD')))
                for name in ('main.dart', 'pubspec.yaml'):
                    (root / name).write_text('uncommitted change\n')
                    git(root, 'add', name)
                    with self.assertRaisesRegex(ValueError, 'uncommitted'):
                        resume.original_build(root, 123)
                    git(root, 'commit', '-qm', 'runtime drift')
                    with self.assertRaisesRegex(ValueError, 'must not change runtime'):
                        resume.original_build(root, 123)
                    (root / name).write_text('original\n')
                    git(root, 'add', name)
                    git(root, 'commit', '-qm', 'restore fixture')
                unexpected = root / '.github/scripts/unreviewed.py'
                unexpected.write_text('Unexpected tooling\n')
                git(root, 'add', str(unexpected.relative_to(root)))
                git(root, 'commit', '-qm', 'unreviewed tooling')
                with self.assertRaisesRegex(ValueError, 'must not change runtime'):
                    resume.original_build(root, 123)
                unexpected.unlink()
                git(root, 'add', '.github/scripts/unreviewed.py')
                git(root, 'commit', '-qm', 'restore reviewed tooling')
                (root / 'untracked.dart').write_text('unexpected source\n')
                with self.assertRaisesRegex(ValueError, 'untracked'):
                    resume.original_build(root, 123)

    def test_recovery_notes_allow_only_removal_of_the_original_tag_guide_footer(self):
        expected = {'release_commit': 'a' * 40, 'tag': 'v1.20.0'}
        summary = '### 修复\n\n- 修复更新提示。'
        footer = (
            '鸿蒙安装指南 / HarmonyOS installation: '
            '[简体中文](https://github.com/CyrilPeng/Venera-Next/blob/v1.20.0/doc/distribution/harmonyos-reader.zh.md) · '
            '[English](https://github.com/CyrilPeng/Venera-Next/blob/v1.20.0/doc/distribution/harmonyos-reader.en.md)'
        )
        notes = summary + '\n\n' + footer
        for body in (notes, summary, summary.replace('\n', '\r\n')):
            with self.subTest(body=body):
                resume.check_identity_and_notes({'target_commitish': 'a' * 40, 'body': body}, expected, notes)
        for remote in (
            {'target_commitish': 'b' * 40, 'body': summary},
            {'target_commitish': 'a' * 40, 'body': summary.replace('修复更新提示', '其他改动')},
            {'target_commitish': 'a' * 40, 'body': summary + '\n\n' + footer.replace('v1.20.0', 'main')},
        ):
            with self.subTest(remote=remote), self.assertRaisesRegex(ValueError, 'source or notes differ'):
                resume.check_identity_and_notes(remote, expected, notes)

    def test_independent_beta_skips_only_the_harmonyos_gate(self):
        jobs = [job | {'conclusion': 'skipped'} if job['name'] == 'HarmonyOS / unsigned-hap'
                else job for job in passed_jobs()]
        self.assertEqual(resume.validate_build_run(build_run(), jobs, 123, bundled_harmonyos=False), build_run())
        with self.assertRaisesRegex(ValueError, 'gate did not pass'):
            resume.validate_build_run(build_run(), jobs, 123)
        for name in resume.REQUIRED_JOBS - {'HarmonyOS / unsigned-hap'}:
            changed = [job | {'conclusion': 'skipped'} if job['name'] == name else job for job in jobs]
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, 'gate did not pass'):
                resume.validate_build_run(build_run(), changed, 123, bundled_harmonyos=False)
        failed = [job | {'conclusion': 'failure'} if job['name'] == 'HarmonyOS / unsigned-hap'
                  else job for job in jobs]
        with self.assertRaisesRegex(ValueError, 'Only a failed publishing job'):
            resume.validate_build_run(build_run(), failed, 123, bundled_harmonyos=False)

    def test_distribution_is_read_from_the_original_commit_and_legacy_stays_bundled(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            git(root, 'init', '-q')
            (root / 'CHANGELOG.md').write_text('Original release\n')
            git(root, 'add', '.')
            git(root, 'commit', '-qm', 'legacy source')
            legacy = git(root, 'rev-parse', 'HEAD')
            pin = root / resume.release.NEXT_PIN
            pin.parent.mkdir()
            pin.write_text(json.dumps({'schema': 3, 'source_mode': 'release_commit',
                                       'distribution': 'independent_beta'}))
            git(root, 'add', '.')
            git(root, 'commit', '-qm', 'independent source')
            independent = git(root, 'rev-parse', 'HEAD')
            pin.write_text(json.dumps({'distribution': 'bundled'}))
            self.assertTrue(resume.source_bundles_harmonyos(root, legacy))
            self.assertFalse(resume.source_bundles_harmonyos(root, independent))
        for pin in ({'schema': 2, 'distribution': 'independent_beta'},
                    {'schema': 3, 'source_mode': 'main', 'distribution': 'independent_beta'},
                    {'distribution': 'disabled'}):
            with self.subTest(pin=pin), self.assertRaisesRegex(ValueError, 'distribution mode'):
                resume.release.bundles_harmonyos(pin)


class RecoveryArtifactTests(unittest.TestCase):
    def populate(self, root):
        for name in resume.RELEASE_ARTIFACTS:
            directory = root / name
            directory.mkdir(parents=True)
            (directory / (name + '.bin')).write_bytes(name.encode())

    def test_collection_keeps_hap_separate_and_ignores_diagnostic_packages(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.populate(root / 'downloaded')
            diagnostic = root / 'downloaded/android-saf-provider-evidence'
            diagnostic.mkdir()
            (diagnostic / 'probe.apk').write_bytes(b'Not a release package')
            resume.collect_artifacts(root / 'downloaded', root / 'outputs')
            self.assertFalse((root / 'outputs/probe.apk').exists())
            self.assertEqual((root / 'outputs/harmonyos/harmonyos-release.bin').read_bytes(), b'harmonyos-release')
            self.assertEqual(len(list((root / 'outputs').rglob('*.bin'))), len(resume.RELEASE_ARTIFACTS))

    def test_missing_empty_and_duplicate_artifacts_cannot_be_published(self):
        for mode in ('missing', 'empty', 'duplicate'):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                self.populate(root / 'downloaded')
                directory = root / 'downloaded/windows_build'
                if mode in ('missing', 'empty'):
                    (directory / 'windows_build.bin').unlink()
                    if mode == 'missing':
                        directory.rmdir()
                else:
                    (directory / 'ios_build.bin').write_bytes(b'Conflicting name')
                with self.assertRaisesRegex(ValueError, 'Missing|Empty|Duplicate'):
                    resume.collect_artifacts(root / 'downloaded', root / 'outputs')

    def test_independent_collection_still_requires_every_standard_platform_artifact(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.populate(root / 'downloaded')
            (root / 'downloaded/harmonyos-release/harmonyos-release.bin').unlink()
            (root / 'downloaded/harmonyos-release').rmdir()
            resume.collect_artifacts(root / 'downloaded', root / 'outputs', bundled_harmonyos=False)
            self.assertFalse((root / 'outputs/harmonyos').exists())
            self.assertEqual(len(list((root / 'outputs').rglob('*.bin'))), len(resume.RELEASE_ARTIFACTS) - 1)
            (root / 'downloaded/windows_build/windows_build.bin').unlink()
            with self.assertRaisesRegex(ValueError, 'Empty original build artifact'):
                resume.collect_artifacts(root / 'downloaded', root / 'missing-output', bundled_harmonyos=False)


class RecoveryPublicationTests(unittest.TestCase):
    def exercise(self, *, ready=True, failure=None, version='1.18.4-rc.1',
                 policy='stable_required', verify_runtime=False):
        with tempfile.TemporaryDirectory() as temporary, contextlib.ExitStack() as stack:
            root = Path(temporary)
            packages = root / 'outputs'
            hap = packages / 'harmonyos'
            hap.mkdir(parents=True)
            package = packages / 'linux~rc.deb'
            package.write_bytes(b'Original compiler bytes')
            notes, receipt = root / 'notes.md', root / 'receipt.json'
            notes.write_text('Original tag notes\n')
            expected = {'schema': 3, 'tagged': True, 'preview': False, 'release_commit': 'a' * 40,
                        'source_commit': 'a' * 40, 'tag': 'v' + version, 'version': version, 'build': 250,
                        'guide_delivery': 'repository', 'runtime_acceptance': policy}
            release_files, hap_assets = [package], {}
            if verify_runtime:
                for name in resume.release.asset_names(version, guide_delivery='repository').values():
                    path = hap / name
                    path.write_bytes(('Original compiler bytes ' + name).encode())
                    release_files.append(path)
                hap_assets = resume.release.release_file_records(release_files[1:])
            records = resume.release.release_file_records(release_files)
            remote = {'id': 456, 'tag_name': expected['tag'], 'target_commitish': 'a' * 40,
                      'draft': True, 'prerelease': '-' in version, 'body': 'Original tag notes\r\n',
                      'assets': [{'name': name, 'size': record['bytes'], 'state': 'uploaded',
                                  'digest': 'sha256:' + record['sha256']}
                                 for name, record in resume.release.github_release_file_records(records).items()]}
            published = copy.deepcopy(remote) | {'draft': False, 'html_url': 'https://example.invalid/release'}
            if failure == 'notes':
                remote['body'] = 'Unexpected notes'
            elif failure == 'source':
                remote['target_commitish'] = 'b' * 40
            elif failure == 'digest':
                remote['assets'][0]['digest'] = 'sha256:' + '0' * 64
            elif failure == 'published_digest':
                published['assets'][0]['digest'] = 'sha256:' + '0' * 64
            argv = ['resume_release.py', 'publish', '--run', '123', '--source-root', str(root),
                    '--artifacts', str(hap), '--notes-file', str(notes),
                    '--release-files', *map(str, release_files), '--receipt', str(receipt)]
            run = build_run() | {'head_branch': expected['tag']}
            stack.enter_context(patch.object(sys, 'argv', argv))
            stack.enter_context(patch.dict(os.environ, {'GITHUB_RUN_ID': '999', 'GITHUB_SHA': 'b' * 40}))
            stack.enter_context(patch.object(resume, 'original_build', return_value=(run, 'c' * 40)))
            stack.enter_context(patch.object(resume, 'source_policy', return_value=None))
            context = stack.enter_context(patch.object(resume.release, 'context', return_value=expected))
            stack.enter_context(patch.object(resume.release, 'verify_bundle', return_value=hap_assets))
            stack.enter_context(patch.object(resume.delivery, 'download_files', return_value=1))
            lookup = [remote, published]
            if verify_runtime:
                lookup = lambda *args, **kwargs: copy.deepcopy(published if kwargs['published'] else remote)
            stack.enter_context(patch.object(resume.release, 'read_remote_release', side_effect=lookup))
            stack.enter_context(patch.object(resume.release, 'blob', return_value=f'version: {version}+250'.encode()))
            android = stack.enter_context(patch.object(resume.android, 'verify_release'))
            runtime_patch = (patch.object(resume.release, 'check_runtime', wraps=resume.release.check_runtime)
                             if verify_runtime else patch.object(resume.release, 'check_runtime', return_value=ready))
            runtime = stack.enter_context(runtime_patch)
            github = stack.enter_context(patch.object(resume.release, 'gh'))
            if failure == 'android':
                android.side_effect = ValueError('Invalid original Android catalog')
            if failure == 'runtime':
                runtime.side_effect = ValueError('Failed device acceptance report')
            stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
            if failure:
                with self.assertRaises(ValueError):
                    resume.main()
                self.assertFalse(receipt.exists())
                if failure != 'published_digest':
                    github.assert_not_called()
                return
            resume.main()
            value = json.loads(receipt.read_text())
            self.assertEqual(value['original_run'], 123)
            self.assertEqual(value['recovery_run'], '999')
            self.assertEqual(value['source_commit'], 'a' * 40)
            self.assertEqual(value['published'], ready)
            self.assertEqual(value['files'], records)
            self.assertEqual(value['github_files']['linux.rc.deb'], records['linux~rc.deb'])
            self.assertEqual(context.call_args.args[2], resume.original_environment(run))
            self.assertEqual(android.call_args.args[2]['GITHUB_SHA'], 'a' * 40)
            if ready:
                options = ['--latest=false'] if '-' in version else []
                github.assert_called_once_with('release', 'edit', expected['tag'], '--repo',
                                               resume.release.REPOSITORY, '--draft=false', *options)
                self.assertEqual(runtime.call_count, 2)
            else:
                github.assert_not_called()

    def test_publish_binds_original_run_preserves_packages_and_does_not_advance_stable(self):
        self.exercise()

    def test_missing_required_acceptance_retains_the_draft(self):
        self.exercise(ready=False)

    def test_optional_stable_and_prerelease_recovery_publishes_original_packages_without_a_report(self):
        for version in ('1.18.4', '1.18.4-rc.1'):
            with self.subTest(version=version):
                self.exercise(version=version, policy='optional', verify_runtime=True)

    def test_source_notes_assets_android_and_runtime_failures_stop_publication(self):
        for failure in ('notes', 'source', 'digest', 'android', 'runtime', 'published_digest'):
            with self.subTest(failure=failure):
                self.exercise(failure=failure)


if __name__ == '__main__':
    unittest.main()
