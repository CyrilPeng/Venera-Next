import importlib.util
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[3]
spec = importlib.util.spec_from_file_location('windows_build', ROOT / 'windows/build.py')
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)


class WindowsBuildTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for name, value in [('ROOT', self.root), ('WINDOWS_BUILD_DIR', self.root / 'build/windows')]:
            patcher = patch.object(build, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def test_archive_contains_full_bundle_and_keeps_architectures_separate(self):
        for arch in ('x64', 'arm64'):
            runner, suffix, _ = build.architecture_paths(arch)
            release = runner / 'Release'
            (release / 'data').mkdir(parents=True)
            (release / 'VeneraNext.exe').write_bytes(arch.encode())
            (release / 'data/plugin.dll').write_bytes(b'plugin')
            path = build.create_portable_zip('1.2.3', arch)
            with zipfile.ZipFile(path) as archive:
                prefix = f'VeneraNext-1.2.3-{suffix}/'
                self.assertEqual(archive.read(prefix + 'VeneraNext.exe'), arch.encode())
                self.assertEqual(archive.read(prefix + 'data/plugin.dll'), b'plugin')
            self.assertFalse(path.with_suffix('').exists())
            self.assertTrue(release.exists())

    def test_build_failure_does_not_package_stale_outputs(self):
        with patch.object(build, 'read_version', return_value='1.2.3'), patch.object(build, 'validate_icon_resources'), patch.object(build, 'clean_windows_runner_build'), patch.object(build, 'run', side_effect=RuntimeError('build failed')), patch.object(build, 'create_portable_zip') as package:
            with self.assertRaisesRegex(RuntimeError, 'build failed'):
                build.main('arm64')
            package.assert_not_called()

    def test_subtitle_build_uses_same_profile_for_app_and_both_packages(self):
        runner, _, template = build.architecture_paths('x64')
        release = runner / 'Release'
        template.parent.mkdir(parents=True)
        template.write_bytes((ROOT / 'windows/build.iss').read_bytes())
        (self.root / 'pubspec.yaml').write_text('version: 1.2.3+42\n')
        stem = 'VeneraNext-SubtitleTest-1.2.3-windows'
        installer = build.WINDOWS_BUILD_DIR / (stem + '-installer.exe')

        def compiler(command):
            self.assertEqual(command, ['iscc', '/DSubtitleTest', str(template)])
            self.assertIn('VersionInfoProductTextVersion=1.2.3+42', template.read_text(encoding='utf-8'))
            installer.write_bytes(b'installer')

        with (
            patch.dict('os.environ', {'VENERA_SUBTITLE_TEST': 'true', 'GITHUB_SHA': 'abc12345' * 5}),
            patch.object(build, 'validate_icon_resources'),
            patch.object(build, 'ensure_chinese_translation'),
            patch.object(build, 'run') as run,
            patch.object(build, 'normalize_installer_metadata') as normalize,
        ):
            build.main(phase='compile')
            run.assert_called_once_with([
                'flutter', 'build', 'windows', '--dart-define=VENERA_SUBTITLE_TEST=true',
                '--dart-define=TEST_REVISION=abc12345abc1',
            ])
            release.mkdir(parents=True)
            (release / 'VeneraNext.exe').write_bytes(b'stable binary')
            with self.assertRaises(FileNotFoundError):
                build.main(phase='package')
            (release / 'VeneraNext.exe').unlink()
            (release / 'VeneraNextSubtitleTest.exe').write_bytes(b'test binary')
            run.side_effect = compiler
            build.main(phase='package')
        normalize.assert_called_once_with(installer, '1.2.3+42', 'VeneraNext Subtitle Test')
        with zipfile.ZipFile(build.WINDOWS_BUILD_DIR / (stem + '.zip')) as archive:
            self.assertEqual(archive.read(stem + '/VeneraNextSubtitleTest.exe'), b'test binary')
            self.assertNotIn(stem + '/VeneraNext.exe', archive.namelist())

    def test_installer_failure_restores_exact_template_bytes(self):
        for arch in ('x64', 'arm64'):
            _, _, template = build.architecture_paths(arch)
            template.parent.mkdir(parents=True, exist_ok=True)
            original = b'{{version}}\r\n{{root_path}}\r\n'
            template.write_bytes(original)
            with patch.object(build, 'ensure_chinese_translation'), patch.object(build, 'run', side_effect=RuntimeError('compiler failed')):
                with self.assertRaisesRegex(RuntimeError, 'compiler failed'):
                    build.build_installer('1.2.3', arch)
            self.assertEqual(template.read_bytes(), original)

    def test_rejects_external_cleanup_and_unknown_architecture(self):
        with self.assertRaises(ValueError):
            build.remove_build_directory(self.root)
        with self.assertRaises(ValueError):
            build.architecture_paths('../external')
        self.assertTrue(self.root.exists())

    def test_package_preserves_previously_signed_runner_and_version(self):
        runner, _, template = build.architecture_paths('x64')
        release = runner / 'Release'
        release.mkdir(parents=True)
        (release / 'VeneraNext.exe').write_bytes(b'signed binary')
        template.parent.mkdir(parents=True)
        template.write_bytes((ROOT / 'windows/build.iss').read_bytes())
        (self.root / 'pubspec.yaml').write_text('version: 1.2.3+42\n')

        def compiler(command):
            self.assertEqual(command, ['iscc', str(template)])
            text = template.read_text(encoding='utf-8')
            for key in ('VersionInfoVersion', 'VersionInfoProductVersion'):
                self.assertIn(key + '=1.2.3.42', text.splitlines())
            for key in ('VersionInfoTextVersion', 'VersionInfoProductTextVersion'):
                self.assertIn(key + '=1.2.3+42', text.splitlines())
            (build.WINDOWS_BUILD_DIR / 'VeneraNext-1.2.3-windows-installer.exe').write_bytes(b'installer')

        with patch.object(build, 'validate_icon_resources'), patch.object(build, 'ensure_chinese_translation'), \
                patch.object(build, 'run', side_effect=compiler), \
                patch.object(build, 'normalize_installer_metadata') as normalize:
            build.main(phase='package')
        normalize.assert_called_once_with(build.WINDOWS_BUILD_DIR / 'VeneraNext-1.2.3-windows-installer.exe', '1.2.3+42', 'VeneraNext')
        with zipfile.ZipFile(build.WINDOWS_BUILD_DIR / 'VeneraNext-1.2.3-windows.zip') as archive:
            self.assertEqual(archive.read('VeneraNext-1.2.3-windows/VeneraNext.exe'), b'signed binary')

    def test_installer_removes_only_inno_padding_before_signing(self):
        def wide(text):
            return (text + '\0').encode('utf-16le')

        resource = bytearray(struct.pack('<HHH', 0, 52, 0) + wide('VS_VERSION_INFO') + b'\0\0')
        resource.extend(struct.pack('<I', 0xFEEF04BD) + bytes(48))
        fields = [('ProductName', 'VeneraNext', 60), ('ProductVersion', '1.2.3+42', 50), ('FileVersion', '1.2.3+42', 20)]
        for key, text, width in fields:
            resource.extend(bytes(-len(resource) % 4))
            label = wide(key) + bytes(-(6 + len(wide(key))) % 4)
            value = wide(text.ljust(width))
            resource.extend(struct.pack('<HHH', 6 + len(label) + len(value), width + 1, 1) + label + value)
        struct.pack_into('<H', resource, 0, len(resource))
        path = self.root / 'setup.exe'
        payload = wide('ProductName') + wide('VeneraNext'.ljust(60))
        original = b'stub' + resource + payload
        path.write_bytes(original)
        with self.assertRaisesRegex(ValueError, 'ProductVersion'):
            build.normalize_installer_metadata(path, '1.2.3+43')
        self.assertEqual(path.read_bytes(), original)
        build.normalize_installer_metadata(path, '1.2.3+42')
        result = path.read_bytes()
        self.assertEqual(len(result), len(original))
        self.assertTrue(result.endswith(payload))
        for key, text, width in fields:
            offset = result.index(wide(key))
            self.assertEqual(struct.unpack_from('<H', result, offset - 4)[0], len(text) + 1)
            self.assertIn(wide(text), result[offset:offset + len(wide(key)) + 4 + 2 * width])

    def test_version_rejects_path_traversal(self):
        (self.root / 'pubspec.yaml').write_text('version: ../../outside+1\n')
        with self.assertRaises(ValueError):
            build.read_version()

    def test_checked_command_runs_from_repository_root(self):
        with patch.object(build.shutil, 'which', return_value='flutter.bat'), patch.object(build.subprocess, 'run') as run:
            build.run(['flutter', 'build', 'windows'])
            run.assert_called_once_with(['flutter.bat', 'build', 'windows'], check=True, cwd=self.root)


if __name__ == '__main__':
    unittest.main()
