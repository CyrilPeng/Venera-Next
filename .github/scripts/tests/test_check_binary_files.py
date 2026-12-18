from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import check_binary_files as guard


class BinaryFileGuardTest(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "commit.gpgsign", "false")
        self.write("README.md", b"start\n")
        self.base = self.commit()

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-C", str(self.root), *args], stderr=subprocess.PIPE, timeout=30,
        ).decode().strip()

    def write(self, path, data):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)

    def commit(self, title="Update fixture"):
        self.git("add", "-A")
        self.git("commit", "-qm", title)
        return self.git("rev-parse", "HEAD")

    def test_finds_artifacts_in_old_commits_even_after_deletion(self):
        paths = ("site/downloads/试读.CBZ", "scratch/VeneraNext.APK", "snapshot.zip")
        for path in paths:
            self.write(path, b"archive")
        introduced = self.commit()
        for path in paths:
            (self.root / path).unlink()
        head = self.commit()
        self.assertEqual(self.git("diff", "--name-only", self.base, head), "")
        violations = guard.check_range(self.root, self.base, head)
        self.assertEqual(len(violations), len(paths))
        for path in paths:
            self.assertTrue(any(introduced[:12] in row and path in row for row in violations), violations)

    def test_force_push_fetches_exact_missing_base_with_its_ancestry(self):
        self.write("site/downloads/existing.cbz", b"previously tracked")
        common = self.commit("Existing history")
        self.write("README.md", b"old display name\n")
        old_head = self.commit()
        self.git("update-ref", "refs/retained/previous", old_head)
        self.git("config", "transfer.hideRefs", "refs/retained")
        self.git("config", "uploadpack.allowReachableSHA1InWant", "true")
        self.git("reset", "--hard", common)
        self.write("README.md", b"new display name\n")
        self.write("scratch/new.apk", b"new installer")
        head = self.commit()

        with tempfile.TemporaryDirectory() as directory:
            checkout = Path(directory) / "checkout"
            subprocess.run(["git", "clone", "--no-local", str(self.root), str(checkout)],
                           check=True, capture_output=True, timeout=30)
            missing = subprocess.run(["git", "-C", str(checkout), "cat-file", "-e", old_head],
                                     capture_output=True, timeout=30)
            self.assertNotEqual(missing.returncode, 0)
            violations = guard.check_range(checkout, old_head, head)
            self.assertEqual(len(violations), 1)
            self.assertIn("scratch/new.apk", violations[0])
            self.assertNotIn("existing.cbz", violations[0])

    def test_fixture_allowance_is_small_and_never_applies_to_installers(self):
        self.write("test/fixtures/valid.zip", b"x" * guard.FIXTURE_LIMIT)
        self.write("packages/venera_native/test/fixtures/bad-crc.7z", b"fixture")
        self.write("spec/comic-subtitles/fixtures/preview.cbz", b"subtitle fixture")
        self.write("test/fixtures/too-big.cbz", b"x" * (guard.FIXTURE_LIMIT + 1))
        self.write("test/fixtures/installer.exe", b"fixture")
        self.write("test/fixtures-other/outside.7z", b"fixture")
        violations = guard.check_range(self.root, self.base, self.commit())
        self.assertEqual(len(violations), 3)
        for filename in ("too-big.cbz", "installer.exe", "outside.7z"):
            self.assertTrue(any(filename in row for row in violations), violations)

    def test_large_binaries_are_checked_only_when_introduced_or_replaced(self):
        image = "fastlane/metadata/android/en-US/images/phoneScreenshots/1.png"
        self.write(image, b"x" * (guard.BINARY_LIMIT + 1))
        base = self.commit("Existing large screenshot")
        self.write("site/assets/current.webp", b"x" * guard.BINARY_LIMIT)
        self.write("assets/translations.json", b" " * (guard.BINARY_LIMIT + 1))
        clean = self.commit()
        self.assertEqual(guard.check_range(self.root, base, clean), [])
        self.write(image, b"y" * (guard.BINARY_LIMIT + 1))
        self.write("assets/data", b"\0" + b"x" * guard.BINARY_LIMIT)
        violations = guard.check_range(self.root, base, self.commit())
        self.assertEqual(len(violations), 2)
        self.assertTrue(any(image in row for row in violations), violations)
        self.assertTrue(any("assets/data" in row for row in violations), violations)

    def test_merge_can_inherit_existing_file_but_new_resolution_is_checked(self):
        self.git("switch", "-qc", "topic")
        self.write("assets/cover.png", b"topic")
        self.commit()
        self.git("switch", "-q", "main")
        self.write("assets/cover.png", b"main")
        self.write("assets/preexisting.webp", b"x" * (guard.BINARY_LIMIT + 1))
        base = self.commit()
        merge = subprocess.run(
            ["git", "-C", str(self.root), "merge", "--no-ff", "topic"],
            capture_output=True, timeout=30,
        )
        self.assertEqual(merge.returncode, 1, merge.stderr)
        self.write("assets/cover.png", b"x" * (guard.BINARY_LIMIT + 1))
        merged = self.commit("Resolve merge")
        violations = guard.check_range(self.root, base, merged)
        self.assertEqual(len(violations), 1)
        self.assertIn(merged[:12], violations[0])
