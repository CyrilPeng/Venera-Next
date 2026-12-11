import hashlib
import json
import struct
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

from ci_full_app import ASSET_PREFIX, METADATA_ASSET, audit_full_hap, export_install_guides
from prepare_full_app import (EXTRA_LIBRARIES, FULL_CONFIG, ROOT, PROJECT_PACKAGES,
                              NATIVE_NOTICE_ASSET, NATIVE_NOTICE_SOURCE, check_hosted_baseline,
                              configure_pubspec, patch_pdfium_hook, patch_so_loader,
                              patch_sqlite_loader, patch_webview_native_profile,
                              patch_webview_environment_api)
from prepare_probe import LIBRARIES
from release_context import build_inputs, reader_purpose, validate_context, validate_version
import prepare_full_app
import full_native_build
import ci_full_app
from app_labels import APP_LABEL
from test_app_labels import label_index, label_module
import release_context


def elf():
    value = bytearray(64)
    value[:6] = b'\x7fELF\x02\x01'
    struct.pack_into('<HH', value, 16, 3, 183)
    return bytes(value)


class PinnedGitDependencyTests(unittest.TestCase):
    def setUp(self):
        directory = ROOT / 'build'
        directory.mkdir(exist_ok=True)
        self.temporary = tempfile.TemporaryDirectory(prefix='harmony-pinned-git-', dir=directory)
        self.root = Path(self.temporary.name).resolve()
        self.addCleanup(self.clean_directory)
        self.source = self.root / 'source'
        self.source.mkdir()
        self.git('init', '--quiet')
        self.git('config', 'core.autocrlf', 'false')
        for revision in range(3):
            (self.source / 'asset.txt').write_text(f'version {revision}\n', encoding='utf-8')
            self.git('add', 'asset.txt')
            self.git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid',
                     'commit', '--quiet', '-m', f'fixture {revision}')
            if revision == 1:
                self.revision = self.git('rev-parse', 'HEAD')
                self.git('tag', 'pinned')
        self.base = self.root / 'prepared'
        self.base.mkdir()
        self.dependencies = self.base / 'full-deps'
        self.spec = {'repository': self.source.as_uri(), 'ref': 'pinned', 'revision': self.revision}
        self.enterContext(patch.object(prepare_full_app, 'BASE', self.base))
        self.enterContext(patch.object(prepare_full_app, 'DEPS', self.dependencies))
        self.enterContext(patch.object(prepare_full_app.time, 'sleep'))

    def clean_directory(self):
        if not self.root.is_relative_to((ROOT / 'build').resolve()):
            raise ValueError('Fixture cleanup escaped the workspace build directory')
        self.temporary.cleanup()

    def git(self, *args, repository=None):
        return subprocess.check_output(
            ['git', '-C', str(repository or self.source), *args],
            text=True, stderr=subprocess.PIPE).strip()

    def test_exports_only_the_pinned_commit_with_complete_objects(self):
        destination = prepare_full_app.export_git('sample', self.spec)
        repository = self.base / 'full-repositories/sample'
        self.assertEqual((destination / 'asset.txt').read_text(encoding='utf-8'), 'version 1\n')
        self.assertEqual(self.git('rev-parse', 'HEAD', repository=repository), self.revision)
        self.assertEqual(self.git('rev-list', '--count', 'HEAD', repository=repository), '1')
        self.assertEqual(self.git('rev-parse', '--is-shallow-repository', repository=repository), 'true')
        configuration = self.git('config', '--local', '--list', repository=repository)
        self.assertNotIn('promisor', configuration)
        self.assertNotIn('partialclonefilter', configuration)

    def test_verified_checkout_can_be_exported_again_without_network(self):
        prepare_full_app.export_git('sample', self.spec)
        original = prepare_full_app.command
        with patch.object(prepare_full_app, 'command', wraps=original) as commands:
            destination = prepare_full_app.export_git('sample', self.spec)
        self.assertFalse(any('fetch' in call.args[0] for call in commands.call_args_list))
        self.assertEqual((destination / 'asset.txt').read_text(encoding='utf-8'), 'version 1\n')

    def test_fetch_retries_without_replacing_the_pinned_revision(self):
        original = prepare_full_app.command
        attempts = 0

        def intermittent(args, **kwargs):
            nonlocal attempts
            if 'fetch' in args:
                attempts += 1
                if attempts < 3:
                    raise subprocess.CalledProcessError(128, args)
            return original(args, **kwargs)

        with patch.object(prepare_full_app, 'command', side_effect=intermittent):
            destination = prepare_full_app.export_git('sample', self.spec)
        self.assertEqual(attempts, 3)
        self.assertEqual((destination / 'asset.txt').read_text(encoding='utf-8'), 'version 1\n')

    def test_exhausted_fetch_stops_and_a_later_run_can_resume_the_owned_checkout(self):
        original = prepare_full_app.command
        attempts = 0

        def unavailable(args, **kwargs):
            nonlocal attempts
            if 'fetch' in args:
                attempts += 1
                raise subprocess.CalledProcessError(128, args)
            return original(args, **kwargs)

        with patch.object(prepare_full_app, 'command', side_effect=unavailable), \
                self.assertRaises(subprocess.CalledProcessError):
            prepare_full_app.export_git('sample', self.spec)
        self.assertEqual(attempts, 3)
        self.assertFalse((self.dependencies / 'sample').exists())
        destination = prepare_full_app.export_git('sample', self.spec)
        self.assertEqual((destination / 'asset.txt').read_text(encoding='utf-8'), 'version 1\n')

    def test_changed_origin_or_revision_is_rejected(self):
        prepare_full_app.export_git('sample', self.spec)
        with self.assertRaisesRegex(ValueError, 'Unexpected pinned sample revision'):
            prepare_full_app.export_git('sample', self.spec | {'revision': self.git('rev-parse', 'HEAD')})
        repository = self.base / 'full-repositories/sample'
        self.git('remote', 'set-url', 'origin', (self.root / 'other').as_uri(), repository=repository)
        with self.assertRaisesRegex(ValueError, 'Unexpected pinned sample repository'):
            prepare_full_app.export_git('sample', self.spec)

    def test_unknown_directory_is_preserved_and_rejected(self):
        repository = self.base / 'full-repositories/sample'
        repository.mkdir(parents=True)
        marker = repository / 'unrelated.txt'
        marker.write_text('keep', encoding='utf-8')
        with self.assertRaisesRegex(ValueError, 'Refusing an unknown dependency checkout'):
            prepare_full_app.export_git('sample', self.spec)
        self.assertEqual(marker.read_text(encoding='utf-8'), 'keep')


class FullAppTests(unittest.TestCase):
    def test_repository_guides_are_not_exported_but_legacy_snapshots_remain_available(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            guides = root / 'doc/distribution'
            guides.mkdir(parents=True)
            for language in ('zh', 'en'):
                (guides / f'harmonyos-reader.{language}.md').write_text(
                    '# Guide\n[English](harmonyos-reader.en.md)\n', encoding='utf-8')
            with patch.object(ci_full_app, 'ROOT', root):
                for mode, release, expected in (
                    ('repository', {'guide_delivery': 'repository'}, set()),
                    ('legacy', {}, {'harmonyos-install.zh.md', 'harmonyos-install.en.md'}),
                    ('branch', None, {'install.zh.md', 'install.en.md'}),
                ):
                    with self.subTest(mode=mode):
                        destination = root / mode
                        destination.mkdir()
                        export_install_guides(destination, release)
                        self.assertEqual({path.name for path in destination.iterdir()}, expected)
                        for path in destination.iterdir():
                            self.assertNotIn('](harmonyos-reader.', path.read_text(encoding='utf-8'))

    def test_mainline_context_requires_one_commit_and_one_version_even_for_preview(self):
        changelog = '# Changes\n\n## v1.18.3\n\nMainline notes.\n'
        context = {'schema': 3, 'source_mode': 'release_commit', 'channel': 'harmonyos-beta',
                   'source_commit': '1' * 40, 'release_commit': '1' * 40,
                   'version': '1.18.3', 'build': 245, 'tag': 'v1.18.3', 'run_id': '123',
                   'tagged': False, 'preview': True, 'caller_version': '1.18.3', 'caller_build': 245,
                   'changelog': changelog, 'changelog_sha256': hashlib.sha256(changelog.encode()).hexdigest()}
        environment = {'GITHUB_SHA': '1' * 40, 'GITHUB_RUN_ID': '123', 'GITHUB_REF_TYPE': 'branch'}
        self.assertEqual(validate_context(context, '1' * 40, environment), context)
        repository_guides = context | {'guide_delivery': 'repository'}
        self.assertEqual(validate_context(repository_guides, '1' * 40, environment), repository_guides)
        for policy in ('optional', 'required', 'stable_required'):
            with self.subTest(runtime_acceptance=policy):
                device_acceptance = repository_guides | {'runtime_acceptance': policy}
                self.assertEqual(validate_context(device_acceptance, '1' * 40, environment), device_acceptance)
        for mode in ('bundled', 'independent_beta'):
            with self.subTest(distribution=mode):
                distribution = repository_guides | {'distribution': mode}
                self.assertEqual(validate_context(distribution, '1' * 40, environment), distribution)
        official = repository_guides | {'distribution': 'bundled', 'channel': 'harmonyos',
                                        'runtime_acceptance': 'optional'}
        self.assertEqual(validate_context(official, '1' * 40, environment), official)
        self.assertEqual(reader_purpose(official), 'full_reader')
        self.assertEqual(reader_purpose(context), 'full_reader_experiment')
        for change in ({'distribution': 'independent_beta'}, {'channel': 'stable'}, {'schema': 2}):
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, 'source-bound'):
                validate_context(official | change, '1' * 40, environment)
        for invalid in ('disabled', '', False, None):
            with self.subTest(distribution=invalid), self.assertRaisesRegex(ValueError, 'source-bound'):
                validate_context(context | {'distribution': invalid}, '1' * 40, environment)
        for invalid in ('disabled', '', False, None):
            with self.subTest(runtime_acceptance=invalid), self.assertRaisesRegex(ValueError, 'source-bound'):
                validate_context(context | {'runtime_acceptance': invalid}, '1' * 40, environment)
        for invalid in ('disabled', '', False, None):
            with self.assertRaises(ValueError):
                validate_context(context | {'guide_delivery': invalid}, '1' * 40, environment)
        for change in ({'source_commit': '2' * 40}, {'release_commit': '2' * 40},
                       {'source_mode': 'main'}, {'main_baseline': '1' * 40},
                       {'caller_build': 246}, {'caller_version': '1.18.2'}, {'schema': True}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                validate_context(context | change, '1' * 40, environment)

    def test_build_inputs_cannot_change_the_channel_of_the_committed_source_policy(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            changelog = '# Changes\n\n## v1.18.5\n\nRelease notes.\n'
            (root / 'release.json').write_text('{"version": "1.18.5", "build": 254}', encoding='utf-8')
            (root / 'CHANGELOG.md').write_text(changelog, encoding='utf-8')
            policy = root / '.github/harmonyos-next.json'
            policy.parent.mkdir()
            policy.write_text('{"schema": 3, "source_mode": "release_commit", "first_release_build": 245, '
                              '"release_enabled": true, "distribution": "bundled", "channel": "harmonyos", '
                              '"runtime_acceptance": "optional"}', encoding='utf-8')
            context = {'schema': 3, 'source_mode': 'release_commit', 'channel': 'harmonyos',
                       'distribution': 'bundled', 'runtime_acceptance': 'optional',
                       'source_commit': '1' * 40, 'release_commit': '1' * 40,
                       'version': '1.18.5', 'build': 254, 'tag': 'v1.18.5', 'run_id': '123',
                       'tagged': False, 'preview': True, 'caller_version': '1.18.5', 'caller_build': 254,
                       'changelog': changelog, 'changelog_sha256': hashlib.sha256(changelog.encode()).hexdigest()}
            path = root / 'context.json'
            path.write_text(json.dumps(context), encoding='utf-8')
            environment = {'HARMONYOS_RELEASE_CONTEXT': str(path), 'GITHUB_SHA': '1' * 40,
                           'GITHUB_RUN_ID': '123', 'GITHUB_REF_TYPE': 'branch'}
            with patch.object(release_context, 'ROOT', root), \
                    patch.object(release_context.subprocess, 'check_output', return_value='1' * 40), \
                    patch.object(release_context.os, 'environ', dict(release_context.os.environ) | environment):
                self.assertEqual(build_inputs()['release']['channel'], 'harmonyos')
                path.write_text(json.dumps(context | {'channel': 'harmonyos-beta'}), encoding='utf-8')
                with self.assertRaisesRegex(ValueError, 'channel must match'):
                    build_inputs()
                legacy = json.loads(policy.read_text(encoding='utf-8'))
                del legacy['channel']
                policy.write_text(json.dumps(legacy), encoding='utf-8')
                self.assertEqual(build_inputs()['release']['channel'], 'harmonyos-beta')

    def test_project_digest_ignores_build_outputs_and_detects_changed_or_missing_inputs(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            package = root / 'packages/example'
            package.mkdir(parents=True)
            source = package / 'owned.txt'
            source.write_text('reviewed')
            subprocess.run(['git', 'init', str(root)], check=True, capture_output=True)
            subprocess.run(['git', '-C', str(root), 'add', '--', 'packages/example/owned.txt'], check=True)
            subprocess.run(['git', '-C', str(root), '-c', 'user.name=fixture', '-c', 'user.email=fixture@example.test',
                            'commit', '-m', 'test(harmonyos): 固定源码摘要夹具'], check=True, capture_output=True)
            with patch.object(prepare_full_app, 'ROOT', root):
                original = prepare_full_app.project_tree_digest(package)
                (package / 'build').mkdir()
                (package / 'build/output').write_text('compiler cache')
                self.assertEqual(prepare_full_app.project_tree_digest(package), original)
                source.write_text('changed')
                with self.assertRaisesRegex(ValueError, 'Uncommitted'):
                    prepare_full_app.project_tree_digest(package)
                source.unlink()
                with self.assertRaisesRegex(ValueError, 'Missing'):
                    prepare_full_app.project_tree_digest(package)

    def test_source_and_package_digests_use_git_blobs_with_crlf_checkout_rules(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            fixtures = {'.gitattributes': b'*.ps1 text eol=crlf\n',
                        'pubspec.yaml': b'name: fixture\n', 'pubspec.lock': b'packages: {}\n',
                        'CHANGELOG.md': b'# Fixture changes\n', 'release.json': b'{}\n',
                        'lib/main.dart': b'void main() {}\n', 'assets/init.js': b'const fixture = true;\n',
                        prepare_full_app.LABEL_SOURCE: b'APP_LABEL = "VeneraNext"\n',
                        'packages/example/tool.ps1': b'Write-Output reviewed\r\n',
                        'packages/example/data.bin': b'\x00\xff\r\n\x80'}
            for name, data in fixtures.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)
            subprocess.run(['git', 'init', str(root)], check=True, capture_output=True)
            subprocess.run(['git', '-C', str(root), 'add', '.'], check=True, capture_output=True)
            subprocess.run(['git', '-C', str(root), '-c', 'user.name=fixture', '-c', 'user.email=fixture@example.test',
                            'commit', '-m', 'test(harmonyos): 记录换行与二进制摘要夹具'], check=True, capture_output=True)
            script = 'packages/example/tool.ps1'
            canonical = subprocess.check_output(['git', '-C', str(root), 'show', 'HEAD:' + script])
            self.assertEqual(canonical, b'Write-Output reviewed\n')
            self.assertNotEqual((root / script).read_bytes(), canonical)
            expected = hashlib.sha256()
            for name in sorted(name for name in fixtures if name.startswith('packages/example/')):
                expected.update(name.removeprefix('packages/example/').encode() + b'\0')
                expected.update(subprocess.check_output(['git', '-C', str(root), 'show', 'HEAD:' + name]))
            with patch.object(prepare_full_app, 'ROOT', root):
                digest = prepare_full_app.project_tree_digest(root / 'packages/example')
                self.assertEqual(digest, expected.hexdigest())
                self.assertEqual(prepare_full_app.app_source_manifest()[script], hashlib.sha256(canonical).hexdigest())
                label = prepare_full_app.LABEL_SOURCE
                self.assertEqual(prepare_full_app.app_source_manifest()[label], hashlib.sha256(fixtures[label]).hexdigest())
                (root / label).write_text('APP_LABEL = "changed"\n')
                with self.assertRaisesRegex(ValueError, 'Uncommitted'):
                    prepare_full_app.app_source_manifest()
                (root / label).write_bytes(fixtures[label])
                (root / script).write_bytes(canonical)
                self.assertEqual(prepare_full_app.project_tree_digest(root / 'packages/example'), digest)
                self.assertEqual(prepare_full_app.app_source_manifest()[script], hashlib.sha256(canonical).hexdigest())

    def test_manifest_cannot_hide_modified_or_staged_source_behind_committed_hashes(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / 'lib/main.dart'
            source.parent.mkdir(parents=True)
            source.write_text('void main() {}\n')
            subprocess.run(['git', 'init', str(root)], check=True, capture_output=True)
            subprocess.run(['git', '-C', str(root), 'add', '.'], check=True, capture_output=True)
            subprocess.run(['git', '-C', str(root), '-c', 'user.name=fixture', '-c', 'user.email=fixture@example.test',
                            'commit', '-m', 'test(harmonyos): 固定拒绝源码漂移夹具'], check=True, capture_output=True)
            source.write_text('void changed() {}\n')
            with patch.object(prepare_full_app, 'ROOT', root):
                with self.assertRaisesRegex(ValueError, 'Uncommitted'):
                    prepare_full_app.app_source_manifest()
                subprocess.run(['git', '-C', str(root), 'add', 'lib/main.dart'], check=True, capture_output=True)
                with self.assertRaisesRegex(ValueError, 'Uncommitted'):
                    prepare_full_app.app_source_manifest()

    def test_webview_exit_api_comes_from_the_mainline_pin_without_faking_events(self):
        pin = FULL_CONFIG['webview_api']['revision']
        self.assertEqual(FULL_CONFIG['webview_api']['ref'], pin)
        self.assertIn(f'ref: {pin}', (ROOT / 'pubspec.yaml').read_text(encoding='utf-8'))
        with tempfile.TemporaryDirectory() as temporary:
            destination, upstream = (Path(temporary) / name for name in ('fork', 'upstream'))
            facade = 'flutter_inappwebview/lib/src/webview_environment/webview_environment.dart'
            interface = 'flutter_inappwebview_platform_interface/lib/src/webview_environment/platform_webview_environment.dart'
            types = 'flutter_inappwebview_platform_interface/lib/src/types/'
            fixtures = {
                facade: ('  ///{@macro flutter_inappwebview_platform_interface.PlatformWebViewEnvironment.onBrowserProcessExited}\n'
                         '  set onBrowserProcessExited(void Function(BrowserProcessExitedDetail detail)? value) =>\n'
                         '      platform.onBrowserProcessExited = value;\n'),
                interface: ('  ///{@template flutter_inappwebview_platform_interface.PlatformWebViewEnvironment.onBrowserProcessExited}\n'
                            '  ///Only a real browser exit may complete the owner.\n'
                            '  void Function(BrowserProcessExitedDetail detail)? onBrowserProcessExited;\n'),
            }
            for name, text in fixtures.items():
                path = upstream / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
                path = destination / name
                path.parent.mkdir(parents=True, exist_ok=True)
                kind = 'macro' if name == facade else 'template'
                path.write_text("import '../types/disposable.dart';\n" +
                                '  ///{@' + kind + ' flutter_inappwebview_platform_interface.PlatformWebViewEnvironment.dispose}\n')
            for name in ('browser_process_exit_kind.dart', 'browser_process_exit_kind.g.dart',
                         'browser_process_exited_detail.dart', 'browser_process_exited_detail.g.dart', 'enum_method.dart'):
                path = upstream / (types + name)
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text('original upstream ' + name)
            (destination / types).mkdir(parents=True, exist_ok=True)
            (destination / (types + 'main.dart')).write_text("export 'disposable.dart';\n")
            patch_webview_environment_api(destination, upstream)
            self.assertIn(fixtures[facade].strip(), (destination / facade).read_text())
            self.assertIn(fixtures[interface].strip(), (destination / interface).read_text())
            self.assertEqual((destination / (types + 'browser_process_exited_detail.g.dart')).read_bytes(),
                             (upstream / (types + 'browser_process_exited_detail.g.dart')).read_bytes())
            self.assertIn("export 'browser_process_exited_detail.dart';", (destination / (types + 'main.dart')).read_text())
            with self.assertRaisesRegex(ValueError, 'only be applied once'):
                patch_webview_environment_api(destination, upstream)
            (upstream / facade).write_text('upstream API changed')
            with self.assertRaisesRegex(ValueError, 'API changed'):
                patch_webview_environment_api(destination, upstream)

    def test_overlays_preserve_the_real_application_and_main_version(self):
        original = (ROOT / 'pubspec.yaml').read_text(encoding='utf-8')
        prepared = configure_pubspec(original)
        self.assertIn('name: venera_next\n', prepared)
        identity = build_inputs()
        self.assertIn(f"version: {identity['version_name']}+{identity['version_code']}\n", prepared)
        for name in PROJECT_PACKAGES:
            if name not in prepare_full_app.WEBVIEW_PACKAGES:
                self.assertIn(f'path: ../../../packages/{name}', prepared)
        overrides = prepared.split('dependency_overrides:\n', 1)[1].split('\nflutter:', 1)[0]
        for name in prepare_full_app.WEBVIEW_PACKAGES:
            self.assertEqual(overrides.count(f'  {name}:\n'), 1)
            self.assertIn(f'  {name}:\n    path: ../full-deps/webview/{name}\n', overrides)
        self.assertNotIn('packages/flutter_inappwebview_windows', overrides)
        self.assertNotIn('scrollable_positioned_list', PROJECT_PACKAGES)
        self.assertIn('scrollable_positioned_list: ^0.3.8', prepared)
        self.assertNotIn('      url:', overrides)
        self.assertIn('    path: ../full-deps/sqlite3', prepared)
        self.assertIn('    path: ../full-deps/webview/flutter_inappwebview_ohos', prepared)
        self.assertNotIn('full-deps/lodepng_flutter', prepared)
        self.assertNotIn('full-deps/flutter_7zip', prepared)
        self.assertIn('    - ' + NATIVE_NOTICE_ASSET, prepared)
        self.assertIn('    - assets/init.js', prepared)
        self.assertIn('hooks:\n  user_defines:\n    pdfium_dart:\n      venera_harmonyos_experiment: true', prepared)
        self.assertEqual((ROOT / 'pubspec.yaml').read_text(encoding='utf-8'), original)

    def test_duplicate_main_webview_override_requires_explicit_review(self):
        original = (ROOT / 'pubspec.yaml').read_text(encoding='utf-8')
        duplicate = original.replace('dependency_overrides:\n',
            'dependency_overrides:\n  flutter_inappwebview_windows:\n    path: duplicate\n')
        with self.assertRaisesRegex(ValueError, 'Duplicate main dependency override'):
            configure_pubspec(duplicate)

    def test_native_loaders_patch_only_the_reviewed_default(self):
        original = 'if (Platform.isAndroid || Platform.isLinux) { return lib; }'
        self.assertIn("Platform.operatingSystem == 'ohos'", patch_so_loader(original))
        self.assertIn("DynamicLibrary.open('libsqlite3.so')", patch_sqlite_loader('DynamicLibrary _defaultOpen() { return linux; }'))
        for value in ('', original + original, patch_so_loader(original)):
            with self.assertRaises(ValueError):
                patch_so_loader(value)

    def test_pdfium_hook_explicitly_leaves_ohos_unsupported(self):
        original = 'if (!input.config.buildCodeAssets) return;\nif (input.config.code.targetOS == OS.iOS) return;'
        result = patch_pdfium_hook(original)
        self.assertIn('targetOS == OS.ohos) return;', result)
        self.assertIn("input.userDefines['venera_harmonyos_experiment'] == true) return;", result)
        self.assertIn('targetOS == OS.iOS) return;', result)
        with self.assertRaises(ValueError):
            patch_pdfium_hook(result)

    def test_webview_helper_uses_the_independent_native_build(self):
        original = '''  "buildOption": {
    "externalNativeOptions": {
      "path": "./src/main/cpp/CMakeLists.txt",
      "arguments": "",
      "cppFlags": "",
    }
  },'''
        result = patch_webview_native_profile(original)
        self.assertEqual(result, '  "buildOption": {},')
        with self.assertRaises(ValueError):
            patch_webview_native_profile(result)

    def test_hosted_sources_still_match_the_main_lock(self):
        lock = (ROOT / 'pubspec.lock').read_text(encoding='utf-8')
        for name, spec in FULL_CONFIG['hosted'].items():
            check_hosted_baseline(name, spec, lock)
            with self.assertRaises(ValueError):
                check_hosted_baseline(name, {**spec, 'sha256': '0' * 64}, lock)

    def make_hap(self, root, *, metadata_change=None, app_change=None, omit=None, corrupt_library=False, extra=None,
                 official=False):
        data = elf()
        checksum = hashlib.sha256(data).hexdigest()
        identity = build_inputs()
        context = {'channel': 'harmonyos'} if official else identity['release']
        metadata = {'purpose': reader_purpose(context), 'release': context, 'reader_integrated': True,
                    'runtime_verified': False, 'signed': False, 'entrypoint': 'lib/main.dart',
                    'bundle_name': FULL_CONFIG['bundle_name'], 'version_name': identity['version_name'],
                    'hap_version_name': identity['hap_version_name'],
                    'version_code': identity['version_code'], 'device_types': ['phone', 'tablet'],
                    'app_label': APP_LABEL,
                    'native_libraries': {name: checksum for name in (*LIBRARIES, *EXTRA_LIBRARIES)}}
        packed = {**metadata, **(metadata_change or {})}
        app = {'bundleName': metadata['bundle_name'], 'versionName': metadata['hap_version_name'],
               'versionCode': metadata['version_code'], 'minAPIVersion': 260000026, 'targetAPIVersion': 260000026}
        app.update(app_change or {})
        labels = label_module()
        app.update(labels['app'])
        path = root / 'reader-unsigned.hap'
        with zipfile.ZipFile(path, 'w') as archive:
            archive.writestr('module.json', json.dumps({'app': app, 'module': {
                **labels['module'], 'deviceTypes': ['phone', 'tablet']}}))
            archive.writestr('resources.index', label_index())
            archive.writestr(METADATA_ASSET, json.dumps(packed))
            archive.writestr(ASSET_PREFIX + 'assets/init.js', b'real source asset')
            if omit != NATIVE_NOTICE_ASSET:
                archive.writestr(ASSET_PREFIX + NATIVE_NOTICE_ASSET, NATIVE_NOTICE_SOURCE.read_bytes())
            for name in (*LIBRARIES, *EXTRA_LIBRARIES, 'libapp.so', 'libflutter.so'):
                if name != omit:
                    archive.writestr('libs/arm64-v8a/' + name, b'invalid' if corrupt_library else data)
            if extra:
                archive.writestr('libs/arm64-v8a/' + extra, data)
        return path, metadata, {'assets/init.js': hashlib.sha256(b'real source asset').hexdigest(),
                                NATIVE_NOTICE_ASSET: hashlib.sha256(NATIVE_NOTICE_SOURCE.read_bytes()).hexdigest()}

    def test_full_reader_packaging_requires_all_real_native_libraries(self):
        with tempfile.TemporaryDirectory() as temporary:
            path, metadata, assets = self.make_hap(Path(temporary))
            result = audit_full_hap(path, metadata, assets)
            self.assertEqual(result['bundle_name'], FULL_CONFIG['bundle_name'])
            self.assertEqual(result['version_name'], build_inputs()['hap_version_name'])
            self.assertEqual(len(result['libraries']), 9)
            for name in EXTRA_LIBRARIES:
                path, metadata, assets = self.make_hap(Path(temporary), omit=name)
                with self.assertRaises(ValueError):
                    audit_full_hap(path, metadata, assets)

    def test_official_reader_packaging_preserves_unsigned_unverified_and_library_guards(self):
        with tempfile.TemporaryDirectory() as temporary:
            path, metadata, assets = self.make_hap(Path(temporary), official=True)
            audit_full_hap(path, metadata, assets)
            self.assertEqual(metadata['purpose'], 'full_reader')
            self.assertFalse(metadata['signed'])
            self.assertFalse(metadata['runtime_verified'])
            for change in ({'purpose': 'full_reader_experiment'}, {'signed': True}, {'runtime_verified': True}):
                path, metadata, assets = self.make_hap(Path(temporary), official=True, metadata_change=change)
                with self.subTest(change=change), self.assertRaises(ValueError):
                    audit_full_hap(path, metadata | change, assets)
            path, metadata, assets = self.make_hap(Path(temporary), official=True, corrupt_library=True)
            with self.assertRaises(ValueError):
                audit_full_hap(path, metadata, assets)

    def test_next_candidate_never_omits_the_reviewed_codec_notice(self):
        with tempfile.TemporaryDirectory() as temporary:
            path, metadata, assets = self.make_hap(Path(temporary), omit=NATIVE_NOTICE_ASSET)
            with self.assertRaises((ValueError, KeyError)):
                audit_full_hap(path, metadata, assets)
            path, metadata, assets = self.make_hap(Path(temporary))
            del assets[NATIVE_NOTICE_ASSET]
            with self.assertRaisesRegex(ValueError, 'notice'):
                audit_full_hap(path, metadata, assets)

    def test_native_numeric_version_is_exact_and_separate_from_dart_prerelease(self):
        self.assertRegex(build_inputs()['hap_version_name'], r'^\d+\.\d+\.\d+$')
        self.assertGreater(build_inputs()['version_code'], 3)
        with tempfile.TemporaryDirectory() as temporary:
            for name in ('1.18.2-harmony.3', '1.18.2.1', '0.0.0'):
                path, metadata, assets = self.make_hap(Path(temporary), app_change={'versionName': name})
                with self.assertRaisesRegex(ValueError, 'versionName'):
                    audit_full_hap(path, metadata, assets)

    def test_caller_version_override_keeps_dependencies_and_original_source(self):
        original = (ROOT / 'pubspec.yaml').read_text(encoding='utf-8')
        prepared = configure_pubspec(original, {'version_name': '1.19.0-rc.1', 'version_code': 245})
        self.assertIn('version: 1.19.0-rc.1+245\n', prepared)
        self.assertIn('archive: ^4.6.0', prepared)
        self.assertEqual((ROOT / 'pubspec.yaml').read_text(encoding='utf-8'), original)

    def test_release_context_is_bound_to_both_commits_run_and_changelog(self):
        context = {'schema': 2, 'channel': 'harmonyos-beta', 'source_commit': '1' * 40,
                   'main_baseline': '2' * 40, 'release_commit': '3' * 40,
                   'version': '1.19.0', 'build': 245, 'tag': 'v1.19.0', 'run_id': '123', 'tagged': True,
                   'preview': False, 'caller_version': '1.19.0', 'caller_build': 245,
                   'changelog': '# Changelog', 'changelog_sha256': hashlib.sha256(b'# Changelog').hexdigest()}
        env = {'GITHUB_SHA': '3' * 40, 'GITHUB_RUN_ID': '123', 'GITHUB_REF_TYPE': 'tag', 'GITHUB_REF_NAME': 'v1.19.0'}
        self.assertEqual(validate_context(context, '1' * 40, env), context)
        for change in ({'source_commit': '4' * 40}, {'release_commit': '4' * 40}, {'run_id': 'other'},
                       {'tag': 'v0.0.0'}, {'changelog': 'tampered'}, {'channel': 'stable'},
                       {'tagged': False}, {'version': '1.19.0-harmony.4'}, {'build': 244}, {'build': 3}, {'build': True},
                       {'schema': 1}, {'preview': True}, {'preview': 0}, {'caller_build': 244}, {'caller_build': True}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                validate_context(context | change, '1' * 40, env)
        for build in (0, 1, 2, 3, 244, True, 2147483648):
            with self.assertRaises(ValueError):
                validate_version('1.19.0', build)

    def test_next_preview_can_validate_a_245_candidate_for_a_244_caller_but_never_a_tag(self):
        context = {'schema': 2, 'channel': 'harmonyos-beta', 'source_commit': '1' * 40,
                   'main_baseline': '2' * 40, 'release_commit': '3' * 40,
                   'version': '1.18.3', 'build': 245, 'tag': 'v1.18.3', 'run_id': '123', 'tagged': False,
                   'preview': True, 'caller_version': '1.18.3', 'caller_build': 244,
                   'changelog': '# Changelog', 'changelog_sha256': hashlib.sha256(b'# Changelog').hexdigest()}
        env = {'GITHUB_SHA': '3' * 40, 'GITHUB_RUN_ID': '123', 'GITHUB_REF_TYPE': 'branch'}
        self.assertEqual(validate_context(context, '1' * 40, env), context)
        with self.assertRaisesRegex(ValueError, 'preview'):
            validate_context(context, '1' * 40, env | {'GITHUB_REF_TYPE': 'tag'})
        with self.assertRaisesRegex(ValueError, 'caller version'):
            validate_context(context | {'preview': False}, '1' * 40, env)

    def test_linux_pdfium_or_other_unreviewed_libraries_are_never_accepted(self):
        with tempfile.TemporaryDirectory() as temporary:
            for name in ('libpdfium.so', 'libother.so', 'liblodepng_flutter.so', 'libflutter_7zip.so'):
                path, metadata, assets = self.make_hap(Path(temporary), extra=name)
                with self.assertRaisesRegex(ValueError, 'Unreviewed/missing'):
                    audit_full_hap(path, metadata, assets)

    def test_foreign_architecture_payload_cannot_hide_behind_a_complete_arm64_set(self):
        with tempfile.TemporaryDirectory() as temporary:
            path, metadata, assets = self.make_hap(Path(temporary))
            with zipfile.ZipFile(path, 'a') as archive:
                archive.writestr('libs/x86_64/libqjs.so', elf())
            with self.assertRaisesRegex(ValueError, 'Unreviewed/missing'):
                audit_full_hap(path, metadata, assets)

    def test_project_codec_abi_rejects_extra_exports_as_well_as_missing_exports(self):
        required = set(full_native_build.EXPORTS['libvenera_native.so'])
        for exports in (required, required | {'unreviewed_export'}, required - {'venera_7z_read'}):
            symbols = '\n'.join('0000 T ' + name for name in exports)
            with patch.object(full_native_build, 'inspect_library', return_value={'name': 'libvenera_native.so'}), \
                    patch.object(full_native_build, 'run', return_value=symbols):
                if exports == required:
                    result = full_native_build.inspect_reader_library(Path('sdk'), Path('libvenera_native.so'))
                    self.assertEqual(set(result['checked_exports']), required)
                else:
                    with self.assertRaises(ValueError):
                        full_native_build.inspect_reader_library(Path('sdk'), Path('libvenera_native.so'))

    def test_audit_rejects_probe_metadata_rewritten_assets_and_bad_elf(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for change in ({'purpose': 'xiaobai_sideload_lab'}, {'runtime_verified': True}, {'signed': True}):
                path, metadata, assets = self.make_hap(root, metadata_change=change)
                with self.assertRaises(ValueError):
                    audit_full_hap(path, metadata, assets)
            path, metadata, assets = self.make_hap(root, corrupt_library=True)
            with self.assertRaises(ValueError):
                audit_full_hap(path, metadata, assets)
            path, metadata, assets = self.make_hap(root)
            with self.assertRaises(ValueError):
                audit_full_hap(path, metadata, assets | {'assets/init.js': '0' * 64})


if __name__ == '__main__':
    unittest.main()
